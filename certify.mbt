///|
/// # Host certification for compaction (F01)
///
/// The engine reclaims a tombstone only inside a barrier the host certifies
/// (S3-1 RFC §4.2), and it never compacts on its own.  The host is the only
/// party that knows the room roster and which adapter each device runs, so
/// this module turns per-member confirmations into a barrier — or refuses
/// with a reason the user can act on.
///
/// Certification succeeds only when:
///
/// * every writer this replica has ever learned about (its progress map, an
///   inherited barrier, or itself) has a member report, so the writer set is
///   closed — a missing device means its confirmation is unknown;
/// * every member's adapter is compaction capable — a v1 adapter cannot
///   apply a barrier and would resurrect the reclaimed card (RFC §8.2);
/// * per writer the barrier is the minimum progress every member reported
///   and this replica reached, so one stale member keeps the tombstone.
///
/// A `Certification` only authorizes a barrier; the caller still hands it to
/// `Session::compact`, which keeps its own "this replica must be past the
/// barrier" precondition.

///|
/// What a host verified about one member's adapter before certifying.
pub(all) enum AdapterCapability {
  /// Answers and applies the v2 reply, so it can reset on regression.
  CompactionCapable
  /// Legacy v1 adapter: cannot apply a compaction barrier.
  CompactionLegacyV1
  /// The host has no capability information for this member.
  CompactionCapabilityUnknown
}

///|
pub fn AdapterCapability::label(self : AdapterCapability) -> String {
  match self {
    CompactionCapable => "v2"
    CompactionLegacyV1 => "v1"
    CompactionCapabilityUnknown => "unknown"
  }
}

///|
pub fn AdapterCapability::is_compaction_capable(self : AdapterCapability) -> Bool {
  match self {
    CompactionCapable => true
    CompactionLegacyV1 => false
    CompactionCapabilityUnknown => false
  }
}

///|
/// One member's confirmation: its writer id, the adapter capability the host
/// verified, and the per-writer progress the replica reported (`applied[w]`
/// is how far this member has applied writer `w`'s operations).
pub struct MemberConfirmation {
  writer : String
  capability : AdapterCapability
  applied : Map[String, Int64]
}

///|
pub fn MemberConfirmation::new(
  writer : String,
  capability : AdapterCapability,
  applied : Map[String, Int64],
) -> MemberConfirmation {
  MemberConfirmation::{
    writer: writer,
    capability: capability,
    applied: applied,
  }
}

///|
pub fn MemberConfirmation::writer(self : MemberConfirmation) -> String {
  self.writer
}

///|
pub fn MemberConfirmation::capability(self : MemberConfirmation) -> AdapterCapability {
  self.capability
}

///|
pub fn MemberConfirmation::applied(self : MemberConfirmation) -> Map[String, Int64] {
  self.applied.copy()
}

///|
/// The result of `Session::certify_compaction`: an authorized barrier, or the
/// reason reclamation must not happen yet.
pub enum CompactionCertification {
  CompactionAuthorized(Map[String, Int64])
  CompactionRefused(String)
}

///|
pub fn CompactionCertification::is_authorized(self : CompactionCertification) -> Bool {
  match self {
    CompactionAuthorized(_) => true
    CompactionRefused(_) => false
  }
}

///|
/// The certified barrier; empty when the certification was refused.
pub fn CompactionCertification::barrier(self : CompactionCertification) -> Map[String, Int64] {
  match self {
    CompactionAuthorized(barrier) => barrier.copy()
    CompactionRefused(_) => Map([])
  }
}

///|
pub fn CompactionCertification::refusal_reason(self : CompactionCertification) -> String {
  match self {
    CompactionAuthorized(_) => ""
    CompactionRefused(reason) => reason
  }
}

///|
fn member_report(
  members : Array[MemberConfirmation],
  writer : String,
) -> MemberConfirmation? {
  for report in members.iter() {
    if report.writer == writer {
      return Some(report)
    }
  }
  None
}

///|
/// The most conservative barrier from this replica's own watermarks (RFC
/// §4.3).  It is only a candidate: a multi-device host must certify it first,
/// and a single-device archive may adopt it directly.
pub fn Session::compaction_candidate(self : Session) -> Map[String, Int64] {
  let barrier : Map[String, Int64] = Map([])
  for writer in self.progress_writers().iter() {
    let seq = self.synced_through(writer)
    if seq > 0L {
      barrier.set(writer, seq)
    }
  }
  barrier
}

///|
/// Turns per-member confirmations into a barrier, or refuses.  See the module
/// comment for the rules; the local replica is trusted for its own progress
/// and does not need to appear in `members`.
pub fn Session::certify_compaction(
  self : Session,
  members : Array[MemberConfirmation],
) -> CompactionCertification {
  if members.length() == 0 {
    return CompactionRefused(
      "no member confirmation: the host must report every device in the room",
    )
  }
  for report in members.iter() {
    match report.capability {
      CompactionCapable => ()
      CompactionLegacyV1 =>
        return CompactionRefused(
          "member " + report.writer +
          " runs a v1 adapter that cannot apply compaction barriers",
        )
      CompactionCapabilityUnknown =>
        return CompactionRefused(
          "adapter capability unknown for member " + report.writer,
        )
    }
  }
  let known = self.progress_writers()
  for (writer, _) in self.board.compact_barrier().iter() {
    if !known.contains(writer) {
      known.push(writer)
    }
  }
  for writer in known.iter() {
    if writer != self.writer {
      match member_report(members, writer) {
        Some(_) => ()
        None =>
          return CompactionRefused(
            "no confirmation from writer " + writer +
            ": the confirmed writer set is not closed",
          )
      }
    }
  }
  let barrier : Map[String, Int64] = Map([])
  for writer in known.iter() {
    let mut floor = self.synced_through(writer)
    for report in members.iter() {
      let applied = match report.applied.get(writer) {
        Some(v) => v
        None => 0L
      }
      if applied < floor {
        floor = applied
      }
    }
    if floor > 0L {
      barrier.set(writer, floor)
    }
  }
  CompactionAuthorized(barrier)
}
