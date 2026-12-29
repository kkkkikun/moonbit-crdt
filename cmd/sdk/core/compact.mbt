///|
/// # Certified compaction over the SDK triple (G04).
///
/// The host-side contract of `cmd/web/entry` exposed over the SDK's three
/// stored strings.  Everything here is additive: the 0.2.0 functions and
/// their envelopes are unchanged.
///
/// * `snapshotV2` — the exchange snapshot that carries the compaction
///   barrier and every tombstone's writer (RFC §8.1);
/// * `diagnostics` — writer, clock, tombstone and history counts, the own
///   progress block and the barrier already compacted under;
/// * `compactionCandidate` — the barrier this replica may assume (RFC §4.3);
/// * `deviceReport` — this device's confirmation for the operator;
/// * `certify` — `authorized` + barrier lines, or `refused <reason>`;
/// * `certifyAndCompact` — the default: certify and compact in the same
///   operation, on the triple as it is given (G04-A);
/// * `compact` — the trusted primitive: a mutation envelope whose `report`
///   line says how many tombstones and log entries were reclaimed, or
///   `error <reason>`;
/// * `trimHistory` — the same envelope for a change-log trim (RFC §4.1);
/// * `importSnapshot` — merge an exchangeable snapshot, the way a new device
///   starts from a backup while keeping its own identity;
/// * `syncAnswerFor` — the reply version the requester's adapter can apply;
/// * `syncApplyReport` — `syncApply` plus `fallback`, `regressed` and
///   `dropped` lines.  It also takes the stored change log, which the dropped
///   count is read from.
///
/// None of it decides a roster: the caller supplies every device report, and
/// the engine refuses when a writer this replica knows about is missing.

///|
/// The adapter capability a label names; anything else is "unknown", which
/// is the safe default because a v1 reader rejects a v2 reply.
fn peer_capability(label : String) -> @moonbit-crdt.AdapterCapability {
  match @entry.capability_of(label) {
    Some(capability) => capability
    None => @moonbit-crdt.CompactionCapabilityUnknown
  }
}

///|
fn flag(value : Bool) -> String {
  if value {
    "1"
  } else {
    "0"
  }
}

///|
/// The v2 exchange snapshot: the compaction barrier and each tombstone's
/// writer and sequence, so a receiving replica can detect regression.
pub fn snapshot_v2(record : String) -> String {
  match restore(record) {
    Some(session) => session.export_snapshot_v2()
    None => ""
  }
}

///|
/// Diagnostics for the caller, or `error undecodable record` for a record
/// that does not decode.
pub fn diagnostics(
  record : String,
  progress : String,
  history : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) => @entry.diagnostics_text(session)
    None => "error undecodable record\n"
  }
}

///|
/// The barrier this replica may already assume (RFC §4.3) as
/// `barrier <writer> <seq>` lines.  A candidate only: a multi-device caller
/// certifies it first with `certify`.
pub fn compaction_candidate(record : String, progress : String) -> String {
  match prepare(record, progress, "") {
    Some(session) => @entry.candidate_text(session)
    None => ""
  }
}

///|
/// This device's confirmation for the operator: `member <writer>
/// <capability>` followed by its own progress block.  The capability is the
/// one the caller verified for this adapter (`v2`, `v1` or `unknown`).
pub fn device_report(
  record : String,
  progress : String,
  capability : String,
) -> String {
  match prepare(record, progress, "") {
    Some(session) =>
      @entry.device_report(session, peer_capability(capability))
    None => ""
  }
}

///|
/// Turns a roster of device reports into a certified barrier or a refusal.
/// The result is `authorized` plus `barrier <writer> <seq>` lines, or one
/// `refused <reason>` line; it never modifies the record.  The barrier is
/// good for the state as it is at this moment.
pub fn certify(record : String, progress : String, roster : String) -> String {
  match prepare(record, progress, "") {
    Some(session) => @entry.certify(session, roster)
    None => "refused undecodable record\n"
  }
}

///|
/// The default for a host (G04-A): certify the roster and, when every member
/// confirmed, compact under the certified barrier in the same operation — on
/// the triple as it is given, never with a barrier an earlier `certify`
/// showed.  On success the envelope is the mutation envelope with two
/// additions after `ok`: `report tombstones <n> log_entries <m>` and the
/// `barrier <writer> <seq>` lines the compaction ran under.  A refusal — an
/// invalid roster, a missing member, an unknown or v1 adapter — is one
/// `refused <reason>` line and leaves the triple untouched.
pub fn certify_and_compact(
  record : String,
  progress : String,
  history : String,
  roster : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match @entry.certify_and_compact(session, roster) {
        @entry.HostCertifyCompact::HostCertifiedCompaction(barrier, tombstones, log_entries) =>
          envelope(
            "ok\nreport tombstones \{tombstones} log_entries \{log_entries}\n" +
            (if barrier.length() > 0 {
              barrier + "\n"
            } else {
              ""
            }),
            session,
          )
        @entry.HostCertifyCompact::HostCertifyRefused(reason) =>
          "refused " + reason + "\n"
      }
    None => "refused undecodable record\n"
  }
}

///|
/// The trusted primitive: compacts under a barrier the caller certified
/// elsewhere (RFC §4.2).  `barrier_text` is the barrier part of an
/// `authorized` reply.  It does not certify — a barrier an earlier `certify`
/// showed may no longer hold for the state as it is now — so prefer
/// `certify_and_compact`; keep this for a host that certifies elsewhere and
/// knows the state has not moved since.  On success the envelope is the
/// mutation envelope with one extra line after `ok`:
/// `report tombstones <n> log_entries <m>`.  A refusal — garbage text, or a
/// barrier this replica has not reached — is `error <reason>` and leaves
/// the triple untouched.
pub fn compact(
  record : String,
  progress : String,
  history : String,
  barrier_text : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match @entry.compact(session, barrier_text) {
        @entry.HostCompact::HostCompacted(tombstones, log_entries) =>
          envelope(
            "ok\nreport tombstones \{tombstones} log_entries \{log_entries}\n",
            session,
          )
        @entry.HostCompact::HostRefused(reason) => "error " + reason + "\n"
      }
    None => "error undecodable record\n"
  }
}

///|
/// Drops retained change-log entries up to `floor_text` (RFC §4.1).  No
/// barrier is needed: a peer below the floor gets one full snapshot.  Pass
/// only what the peers confirmed.  The envelope matches `compact` with
/// `tombstones 0`.
pub fn trim_history(
  record : String,
  progress : String,
  history : String,
  floor_text : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match @entry.trim(session, floor_text) {
        @entry.HostTrim::HostTrimmed(dropped) =>
          envelope("ok\nreport tombstones 0 log_entries \{dropped}\n", session)
        @entry.HostTrim::HostTrimRefused(reason) => "error " + reason + "\n"
      }
    None => "error undecodable record\n"
  }
}

///|
/// Merges an exchangeable snapshot (v1 or v2) into the session.  A new device
/// starts from `newSession` and imports the snapshot: it keeps its own writer
/// identity, so a copied snapshot never produces two writers with one id.
/// The envelope is the mutation envelope with one extra line after `ok`,
/// `dropped <n>`, counting own edits a regression reset discarded (RFC §5.3).
/// A rejected snapshot — another document, or undecodable — is
/// `error <reason>` and leaves the triple untouched.
pub fn import_snapshot(
  record : String,
  progress : String,
  history : String,
  remote : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match session.receive_snapshot(remote) {
        @moonbit-crdt.ReceiveResult::Merged =>
          envelope("ok\ndropped \{session.reset_dropped_edits()}\n", session)
        @moonbit-crdt.ReceiveResult::Rejected(e) =>
          "error " + e.message() + "\n"
      }
    None => "error undecodable record\n"
  }
}

///|
/// Answers with the reply version the requester's adapter can apply (G01,
/// `docs/SYNC_DELETE_METADATA.md` §2): a verified `v2` requester gets the v2
/// reply; `v1`, `unknown` or any other label gets the v1 reply.  The caller
/// verifies the capability; `answerSync` keeps answering v2 as in 0.2.0.
pub fn sync_answer_for(
  record : String,
  progress : String,
  history : String,
  request : String,
  peer : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) => @entry.sync_answer_for(session, request, peer_capability(peer))
    None => ""
  }
}

///|
/// Like `sync_apply`, and reports what the reply did:
///
/// ```
/// ok
/// fallback <0|1>
/// regressed <0|1>
/// dropped <n>
/// <progress block>
/// history <payload>
/// record
/// <local record>
/// ```
///
/// `regressed` is 1 when this replica was below the reply's barrier and was
/// reset (RFC §5.1); `dropped` counts its own post-barrier edits on cards the
/// compacted world no longer shows (§5.3) — for this application only, so a
/// caller that wants a running total adds the values up.  The retained change
/// log is passed in and returned updated so a regression reset or re-acquired
/// own operation persists its trimmed log and floor alongside the record.  A
/// rejected reply is `error <reason>` and leaves the triple untouched.
pub fn sync_apply_report(
  record : String,
  progress : String,
  history : String,
  reply : String,
) -> String {
  match prepare(record, progress, history) {
    Some(session) =>
      match @entry.sync_apply_report(session, reply) {
        @entry.SyncApplyReport::ReportApplied(report) =>
          envelope(
            "ok\nfallback " +
            flag(report.fallback) +
            "\nregressed " +
            flag(report.regressed) +
            "\ndropped \{report.dropped_edits}\n",
            session,
          )
        @entry.SyncApplyReport::ReportRejected(reason) =>
          "error " + reason + "\n"
      }
    None => "error undecodable record\n"
  }
}

///|
/// Restores an old local recovery record under a fresh writer identity for
/// safe recovery (G07-1 / D1, G07-6).  Returns the standard mutation envelope
/// with the new writer identity, empty progress and empty history, or
/// `error <reason>` when the record does not decode, the new writer is empty,
/// matches the old writer or already appears in the board, or existing card
/// timestamps have already reached Int64 max.
pub fn restore_as_recovery(record : String, new_writer : String) -> String {
  match @moonbit-crdt.decode_local(record).record() {
    Some(local_rec) =>
      match @moonbit-crdt.Session::restore_as_recovery(local_rec, new_writer) {
        Ok(session) => envelope("ok\n", session)
        Err(reason) => "error " + reason + "\n"
      }
    None => "error undecodable record\n"
  }
}
