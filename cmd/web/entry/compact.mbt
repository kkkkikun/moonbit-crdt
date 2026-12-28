///|
/// # Host-side compaction contract (G04).
///
/// The browser host and the JS/TS SDK share one text contract for the
/// certified compaction path (S3-1 RFC §4.2), so the same MoonBit code serves
/// both:
///
/// * **device report** — what one device hands to the person certifying:
///   `member <writer> <v2|v1|unknown>` followed by that device's own
///   `progress <writer> <seq>` lines;
/// * **roster** — the reports of every device, one after another.  The
///   operator supplies it explicitly; nothing here derives a roster from who
///   is online, and the engine refuses when a writer this replica knows about
///   has no report;
/// * **barrier** — `barrier <writer> <seq>` lines;
/// * **certify** — `authorized` plus the barrier lines, or `refused <reason>`;
/// * **certify and compact** — the default for a host (G04-A): the roster is
///   certified and the certified barrier is applied in the same operation, on
///   the session as it is given.  A refusal changes nothing;
/// * **diagnostics** — writer, clock, tombstone and history counts, the own
///   progress block and the barrier this replica already compacted under;
/// * **apply report** — whether a reply was a full fallback, whether this
///   replica regressed and how many of its own edits on deleted cards the
///   reset dropped.
///
/// Every function is pure over the session it is given and only calls the
/// public `Session` API.

///|
/// The adapter capability a report names.  Anything but these three labels is
/// invalid, so a typo can never turn into "capable".
pub fn capability_of(label : String) -> @moonbit-crdt.AdapterCapability? {
  match label {
    "v2" => Some(@moonbit-crdt.CompactionCapable)
    "v1" => Some(@moonbit-crdt.CompactionLegacyV1)
    "unknown" => Some(@moonbit-crdt.CompactionCapabilityUnknown)
    _ => None
  }
}

///|
fn text_lines(text : String) -> Array[String] {
  let out = []
  for line in text.split("\n").iter() {
    out.push(line.to_owned())
  }
  out
}

///|
/// This device's report for the operator: its writer, the capability the host
/// verified for its own adapter, and its own progress block.
pub fn device_report(
  session : @moonbit-crdt.Session,
  capability : @moonbit-crdt.AdapterCapability,
) -> String {
  "member " + session.writer() + " " + capability.label() + "\n" +
  progress_text(session)
}

///|
fn member_known(
  members : Array[@moonbit-crdt.MemberConfirmation],
  writer : String,
) -> Bool {
  for confirmation in members.iter() {
    if confirmation.writer() == writer {
      return true
    }
  }
  false
}

///|
/// Parses a roster of device reports.  Every non-empty line must be a
/// `member` header or a `progress` line that follows one; an unknown
/// capability label, an empty or duplicated writer, a `progress` line before
/// any header and a malformed number all make the whole roster invalid
/// (`None`), so a typo can never widen the barrier.
pub fn parse_members(
  text : String,
) -> Array[@moonbit-crdt.MemberConfirmation]? {
  let members : Array[@moonbit-crdt.MemberConfirmation] = []
  let mut open = false
  let mut writer = ""
  let mut capability = @moonbit-crdt.CompactionCapabilityUnknown
  let mut applied : Map[String, Int64] = Map([])
  let mut invalid = false
  for line in text_lines(text) {
    if invalid {
      break
    }
    if line.length() == 0 {
      continue
    }
    let fields = entry_fields(line)
    if fields.length() == 3 && fields[0] == "member" {
      if open {
        members.push(
          @moonbit-crdt.MemberConfirmation::new(writer, capability, applied.copy()),
        )
      }
      open = false
      writer = ""
      capability = @moonbit-crdt.CompactionCapabilityUnknown
      applied = Map([])
      match capability_of(fields[2]) {
        Some(cap) =>
          if fields[1] != "" && !member_known(members, fields[1]) {
            writer = fields[1]
            capability = cap
            open = true
          } else {
            invalid = true
          }
        None => { invalid = true }
      }
    } else if fields.length() == 3 && fields[0] == "progress" && open {
      match entry_parse_i64(fields[2]) {
        Some(seq) => applied.set(fields[1], seq)
        None => invalid = true
      }
    } else {
      invalid = true
    }
  }
  if invalid {
    return None
  }
  if open {
    members.push(
      @moonbit-crdt.MemberConfirmation::new(writer, capability, applied.copy()),
    )
  }
  if members.length() == 0 {
    None
  } else {
    Some(members)
  }
}

///|
/// Encodes a barrier as `barrier <writer> <seq>` lines in lexical writer
/// order, without a trailing newline.  An empty barrier encodes as "".
pub fn barrier_text(barrier : Map[String, Int64]) -> String {
  let writers = []
  for (writer, _) in barrier.iter() {
    writers.push(writer)
  }
  let lines = []
  for writer in @moonbit-crdt.sort_strings(writers).iter() {
    match barrier.get(writer) {
      Some(seq) => lines.push("barrier " + writer + " " + "\{seq}")
      None => ()
    }
  }
  @moonbit-crdt.join_with(lines, "\n")
}

///|
/// Parses `barrier <writer> <seq>` lines.  Empty lines are skipped; any
/// other line, an empty writer or a malformed number makes the text invalid
/// (`None`), so garbage is never compacted under.
pub fn parse_barrier(text : String) -> Map[String, Int64]? {
  let barrier : Map[String, Int64] = Map([])
  let mut invalid = false
  for line in text_lines(text) {
    if invalid {
      break
    }
    if line.length() == 0 {
      continue
    }
    let fields = entry_fields(line)
    if fields.length() == 3 && fields[0] == "barrier" && fields[1] != "" {
      match entry_parse_i64(fields[2]) {
        Some(seq) => barrier.set(fields[1], seq)
        None => invalid = true
      }
    } else {
      invalid = true
    }
  }
  if invalid {
    None
  } else {
    Some(barrier)
  }
}

///|
/// The roster as member confirmations, or the text `certify` refuses it with.
fn roster_members(
  roster : String,
) -> Result[Array[@moonbit-crdt.MemberConfirmation], String] {
  match parse_members(roster) {
    Some(members) => Ok(members)
    None =>
      Err(
        "invalid roster: expected member <writer> <v2|v1|unknown> lines each followed by progress <writer> <seq> lines",
      )
  }
}

///|
/// Turns a roster into a certified barrier or a refusal (RFC §4.2).  The
/// session is the certifying replica; its own progress is trusted and needs
/// no report of its own.  The result is `authorized` plus barrier lines, or
/// one `refused <reason>` line — an invalid roster is refused as well.  The
/// session is not modified.  The barrier is good for the state as it is at
/// this moment; a host that applies it later cannot tell whether it still
/// holds, which is what `certify_and_compact` is for.
pub fn certify(session : @moonbit-crdt.Session, roster : String) -> String {
  match roster_members(roster) {
    Err(reason) => "refused " + reason
    Ok(members) =>
      match session.certify_compaction(members) {
        @moonbit-crdt.CompactionCertification::CompactionAuthorized(barrier) =>
          "authorized\n" + barrier_text(barrier)
        @moonbit-crdt.CompactionCertification::CompactionRefused(reason) =>
          "refused " + reason
      }
  }
}

///|
/// What one `certify_and_compact` did: the barrier every member confirmed,
/// as `barrier <writer> <seq>` lines, and what compacting under it removed —
/// or the reason nothing changed.
pub enum HostCertifyCompact {
  HostCertifiedCompaction(String, Int, Int)
  HostCertifyRefused(String)
}

///|
/// The default for a host (G04-A): certify the roster and, when every member
/// confirmed, compact under the certified barrier in the same operation.  The
/// barrier is computed on the session as it is given, never taken from an
/// earlier `certify`, so a writer learned since, progress lost since or an
/// edited roster is judged as things are now.  A refusal — an invalid roster,
/// a missing member, an unknown or v1 adapter — changes nothing: `compact`
/// is not reached.
pub fn certify_and_compact(
  session : @moonbit-crdt.Session,
  roster : String,
) -> HostCertifyCompact {
  let members = match roster_members(roster) {
    Ok(members) => members
    Err(reason) => return HostCertifyRefused(reason)
  }
  let outcome = session.certify_and_compact(members)
  if outcome.is_compacted() {
    HostCertifiedCompaction(
      barrier_text(outcome.barrier()),
      outcome.report().tombstones(),
      outcome.report().log_entries(),
    )
  } else {
    HostCertifyRefused(outcome.refusal_reason())
  }
}

///|
/// What one host-side compaction did: the tombstones and change-log entries
/// it removed, or the reason it was refused.
pub enum HostCompact {
  HostCompacted(Int, Int)
  HostRefused(String)
}

///|
/// The trusted primitive: compacts under a barrier the host certified
/// elsewhere.  `text` is the barrier part of an `authorized` reply; anything
/// else is refused, and `Session::compact` keeps its own precondition (this
/// replica must be past every entry) and leaves the session untouched on
/// refusal.  The barrier is merged into the one the board already carries
/// (per-writer maximum), so a later, narrower barrier can never withdraw
/// protection an earlier compaction established.  It does not certify: a
/// barrier an earlier `certify` showed may no longer hold for the state as it
/// is now.  `certify_and_compact` is the default; keep this for a host that
/// certifies elsewhere and knows the state has not moved since.
pub fn compact(
  session : @moonbit-crdt.Session,
  text : String,
) -> HostCompact {
  match parse_barrier(text) {
    Some(barrier) =>
      match session.compact(barrier) {
        @moonbit-crdt.CompactResult::Compacted(report) =>
          HostCompacted(report.tombstones(), report.log_entries())
        @moonbit-crdt.CompactResult::Refused(reason) => HostRefused(reason)
      }
    None =>
      HostRefused("invalid barrier text: expected barrier <writer> <seq> lines")
  }
}

///|
/// The barrier this replica may already assume (RFC §4.3): how far it has
/// applied every writer it knows about.  A candidate only — no other device
/// has confirmed anything.  A multi-device host certifies a roster instead
/// (`certify_and_compact`); only a single-device archive adopts it directly.
pub fn candidate_text(session : @moonbit-crdt.Session) -> String {
  barrier_text(session.compaction_candidate())
}

///|
/// What trimming the retained change log did.
pub enum HostTrim {
  HostTrimmed(Int)
  HostTrimRefused(String)
}

///|
/// Drops retained change-log entries up to `floor_text` (RFC §4.1).  No
/// barrier is needed: a peer below the floor is answered with one full
/// snapshot.  The host passes only what the peers confirmed, e.g. the
/// certifying replica's own entry in a certified barrier.  Tombstones and
/// progress are untouched.
pub fn trim(session : @moonbit-crdt.Session, floor_text : String) -> HostTrim {
  if floor_text.length() == 0 {
    return HostTrimRefused("invalid history floor: expected a non-negative integer")
  }
  match entry_parse_i64(floor_text) {
    Some(value) => HostTrimmed(session.trim_history(value))
    None =>
      HostTrimRefused("invalid history floor: expected a non-negative integer")
  }
}

///|
/// Diagnostics for the host: writer, clock, tombstone and history counts,
/// the own progress block (the writers that must confirm) and the barrier
/// this replica already compacted under.
pub fn diagnostics_text(session : @moonbit-crdt.Session) -> String {
  let board = session.board()
  let barrier = board.compact_barrier()
  let lines = [
    "writer " + session.writer(),
    "clock \{session.clock()}",
    "tombstones \{board.tombstone_count()}",
    "history \{session.history_length()}",
  ]
  let mut text = @moonbit-crdt.join_with(lines, "\n") + "\n" + progress_text(session)
  if barrier.length() > 0 {
    text = text + barrier_text(barrier) + "\n"
  }
  text
}

///|
/// What applying a reply did to this replica.
pub struct ApplyReport {
  record : String
  fallback : Bool
  regressed : Bool
  dropped_edits : Int
}

///|
pub enum SyncApplyReport {
  ReportApplied(ApplyReport)
  ReportRejected(String)
}

///|
/// Reads the reply's `fallback` flag and, for a v2 full snapshot, whether the
/// session is below any barrier entry — the same test the engine applies
/// before a regression reset (RFC §5.1), spelled out over public state.
fn reply_outcome(
  session : @moonbit-crdt.Session,
  reply : String,
) -> (Bool, Bool) {
  let lines = text_lines(reply)
  let v2 = lines.length() > 0 && lines[0] == "moonboard-sync-reply-v2"
  let mut fallback = false
  let mut regressed = false
  for line in lines.iter() {
    let fields = entry_fields(line)
    if fields.length() == 2 && fields[0] == "fallback" {
      fallback = fields[1] == "1"
    } else if v2 && fields.length() == 3 && fields[0] == "compact" {
      match @moonbit-crdt.unescape_field(fields[1]) {
        Some(writer) =>
          match entry_parse_i64(fields[2]) {
            Some(seq) => if session.synced_through(writer) < seq {
              regressed = true
            }
            None => ()
          }
        None => ()
      }
    }
  }
  (fallback, fallback && regressed)
}

///|
/// Like `sync_apply`, and reports whether the reply was a full fallback,
/// whether this replica was below the reply's barrier (a regression, RFC
/// §5.1) and how many of its own post-barrier edits on deleted cards the
/// reset dropped (§5.3).  The dropped count covers this application only: a
/// host rebuilds the session from stored text, so the counter starts at zero.
/// A rejected reply leaves the session untouched.
pub fn sync_apply_report(
  session : @moonbit-crdt.Session,
  reply : String,
) -> SyncApplyReport {
  let (fallback, regressed) = reply_outcome(session, reply)
  match session.apply_sync_reply(reply) {
    @moonbit-crdt.SyncResult::Synced =>
      ReportApplied(
        ApplyReport::{
          record: session.save_local(),
          fallback: fallback,
          regressed: regressed,
          dropped_edits: session.reset_dropped_edits(),
        },
      )
    @moonbit-crdt.SyncResult::SyncFailed(e) => ReportRejected(e.message())
  }
}

///|
/// Answers with the reply version the requester's adapter can apply (G01,
/// `docs/SYNC_DELETE_METADATA.md` §2): a verified v2 requester gets the v2
/// reply with barrier and tombstone metadata; a legacy v1 adapter or an
/// unknown capability gets the v1 reply.  The host verifies the capability;
/// "unknown" is the safe default because a v1 reader rejects a v2 reply.
pub fn sync_answer_for(
  session : @moonbit-crdt.Session,
  request : String,
  peer : @moonbit-crdt.AdapterCapability,
) -> String {
  if peer.is_compaction_capable() {
    session.answer_sync_v2(request)
  } else {
    session.answer_sync(request)
  }
}
