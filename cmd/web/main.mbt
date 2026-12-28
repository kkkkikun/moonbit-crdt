///|
/// Minimal browser host (B01/B02).
///
/// The page is a static HTML file; this package compiles to JavaScript and is
/// loaded by it.  All board logic is the *same* public `Session`/`Board` code
/// used by the CLI and tests — the browser layer only does DOM, storage and
/// button wiring.
///
/// Storage is orchestrated by `web/host.js` in one IndexedDB read-modify-write
/// transaction: the document snapshot, the per-writer progress and the
/// retained change log live in the same store, so a tab either commits all of
/// them or none.  The MoonBit side stays synchronous and pure over record
/// strings; this file registers the functions the host calls.
///
/// Identity:
/// * `?writer=<id>` injects a stable id (used by the isolated-config test);
/// * otherwise the id saved in the record is reused;
/// * first load generates one and stores it in localStorage.
///
/// B02's acceptance is covered by `tools/web_smoke.cjs`: success is shown only
/// after the transaction completes, a simulated abort is not shown as saved,
/// and two tabs of the same configuration get distinct operation times.
///
/// S1-1/S1-2 register the incremental-sync entry points (`moonSyncRequest`,
/// `moonSyncAnswer`, `moonSyncApply`, `moonSyncSeen`).  Each takes the stored
/// progress block so a restarted tab keeps its per-writer watermarks, and
/// S1-4 adds the stored change log: `moonSyncAnswer` rehydrates it before
/// answering, and `moonMutateState` returns it, so a rebuilt session answers
/// incrementally instead of always falling back to a full snapshot.  They
/// are thin wrappers over the same `Session` methods the CLI uses; the host
/// decides when to call them.  `moonSyncApply` answers with an envelope whose
/// first line is `ok` or `error <reason>`, so a rejected reply can never be
/// mistaken for a successful one.
///
/// G04 registers the certified-compaction entry points next to them
/// (`moonDeviceReport`, `moonSnapshotV2`, `moonDiagnostics`, `moonCandidate`,
/// `moonCertify`, `moonCertifyAndCompact`, `moonCompact`, `moonTrimHistory`,
/// `moonImportSnapshot`, `moonSyncAnswerFor`, `moonSyncApplyReport`).  They
/// are the text contract of `cmd/web/entry/compact.mbt` over the stored
/// triple; the 0.2.0 names keep their envelopes.  The host — never the
/// engine — supplies the roster of device reports a certification needs, and
/// picks the reply version by the capability it verified for the requester.
/// `moonCertifyAndCompact` (G04-A) is the one the panel compacts with: it
/// certifies the roster and applies the certified barrier in the same call.

const DOC_ID : String = "web-board"

///|
const WRITER_KEY : String = "moonbit-crdt.web.writer"

///|
extern "js" fn set_text(id : String, text : String) -> Unit =
  #| function(id, text) {
  #|   const el = document.getElementById(id);
  #|   if (el) el.textContent = text;
  #| }

///|
extern "js" fn storage_get(key : String) -> String =
  #| function(key) {
  #|   try { return globalThis.localStorage.getItem(key) ?? ""; }
  #|   catch (e) { return ""; }
  #| }

///|
extern "js" fn storage_set(key : String, value : String) -> Unit =
  #| function(key, value) {
  #|   try { globalThis.localStorage.setItem(key, value); } catch (e) {}
  #| }

///|
extern "js" fn query_param(name : String) -> String =
  #| function(name) {
  #|   try { return new URLSearchParams(globalThis.location.search).get(name) ?? ""; }
  #|   catch (e) { return ""; }
  #| }

///|
extern "js" fn generated_writer() -> String =
  #| function() {
  #|   return "web-" + Math.random().toString(36).slice(2, 10);
  #| }

///|
extern "js" fn register_mutate(f : (String, String, String, String, Int) -> String) -> Unit =
  #| function(f) { globalThis.moonMutateState = f; }

///|
extern "js" fn register_render(f : (String, String, Bool) -> Unit) -> Unit =
  #| function(f) { globalThis.moonRender = f; }

///|
extern "js" fn register_writer(f : (String, String) -> String) -> Unit =
  #| function(f) { globalThis.moonWriter = f; }

///|
extern "js" fn register_snapshot(f : (String, String) -> String) -> Unit =
  #| function(f) { globalThis.moonSnapshot = f; }

///|
extern "js" fn register_merge(f : (String, String, String) -> String) -> Unit =
  #| function(f) { globalThis.moonMerge = f; }

///|
extern "js" fn register_trace(f : () -> String) -> Unit =
  #| function(f) { globalThis.moonTrace = f; }

///|
extern "js" fn register_trace_replay(f : () -> String) -> Unit =
  #| function(f) { globalThis.moonTraceReplay = f; }

///|
extern "js" fn register_recovery_trace(f : () -> String) -> Unit =
  #| function(f) { globalThis.moonRecoveryTrace = f; }

///|
extern "js" fn register_recovery_trace_replay(f : () -> String) -> Unit =
  #| function(f) { globalThis.moonRecoveryReplay = f; }

///|
extern "js" fn register_sync_request(f : (String, String, String) -> String) -> Unit =
  #| function(f) { globalThis.moonSyncRequest = f; }

///|
extern "js" fn register_sync_answer(
  f : (String, String, String, String, String) -> String,
) -> Unit =
  #| function(f) { globalThis.moonSyncAnswer = f; }

///|
extern "js" fn register_sync_apply(
  f : (String, String, String, String) -> String,
) -> Unit =
  #| function(f) { globalThis.moonSyncApply = f; }

///|
extern "js" fn register_sync_seen(
  f : (String, String, String, String) -> String,
) -> Unit =
  #| function(f) { globalThis.moonSyncSeen = f; }

///|
/// G04: the certified-compaction entry points.  Registered as separate
/// globals so the 0.2.0 names above are untouched.
extern "js" fn register_compaction(
  device_report : (String, String, String, String) -> String,
  snapshot_v2 : (String, String) -> String,
  diagnostics : (String, String, String, String) -> String,
  candidate : (String, String, String) -> String,
  certify : (String, String, String, String) -> String,
  certify_and_compact : (String, String, String, String, String) -> String,
  compact : (String, String, String, String, String) -> String,
  trim_history : (String, String, String, String, String) -> String,
  import_snapshot : (String, String, String, String, String) -> String,
  sync_answer_for : (String, String, String, String, String, Bool) -> String,
  sync_apply_report : (String, String, String, String, String) -> String,
) -> Unit =
  #| function(deviceReport, snapshotV2, diagnostics, candidate, certify, certifyAndCompact, compact, trimHistory, importSnapshot, syncAnswerFor, syncApplyReport) {
  #|   globalThis.moonDeviceReport = deviceReport;
  #|   globalThis.moonSnapshotV2 = snapshotV2;
  #|   globalThis.moonDiagnostics = diagnostics;
  #|   globalThis.moonCandidate = candidate;
  #|   globalThis.moonCertify = certify;
  #|   globalThis.moonCertifyAndCompact = certifyAndCompact;
  #|   globalThis.moonCompact = compact;
  #|   globalThis.moonTrimHistory = trimHistory;
  #|   globalThis.moonImportSnapshot = importSnapshot;
  #|   globalThis.moonSyncAnswerFor = syncAnswerFor;
  #|   globalThis.moonSyncApplyReport = syncApplyReport;
  #| }

///|
/// The adapter capability a label names; anything else is "unknown", which
/// makes the host answer with the v1 reply.
fn capability(label : String) -> @moonbit-crdt.AdapterCapability {
  match @entry.capability_of(label) {
    Some(found) => found
    None => @moonbit-crdt.CompactionCapabilityUnknown
  }
}

///|
fn choose_writer() -> String {
  let injected = query_param("writer")
  if injected != "" {
    return injected
  }
  let stored = storage_get(WRITER_KEY)
  if stored != "" {
    return stored
  }
  let fresh = generated_writer()
  storage_set(WRITER_KEY, fresh)
  fresh
}

///|
fn session_from(record : String, fallback_writer : String) -> @moonbit-crdt.Session {
  match @moonbit-crdt.decode_local(record) {
    @moonbit-crdt.LocalResult::Restored(saved) => @moonbit-crdt.Session::restore(saved)
    @moonbit-crdt.LocalResult::LocalFailed(_) => {
      let writer = if fallback_writer != "" {
        fallback_writer
      } else {
        choose_writer()
      }
      @moonbit-crdt.Session::start(
        @moonbit-crdt.Board::new(DOC_ID),
        @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
      )
    }
  }
}

///|
/// Why the host must leave `record` as it is: empty when there is nothing to
/// object to — the record decodes, or there is none yet — and otherwise what
/// is wrong with it.  A stored record that does not decode is never replaced
/// by a fresh board (G04-C): every operation whose result the host stores
/// answers with this reason instead, and the read-only ones say so too
/// rather than describe an empty board.
fn record_refusal(record : String) -> String {
  if record == "" {
    return ""
  }
  match @moonbit-crdt.decode_local(record) {
    @moonbit-crdt.LocalResult::Restored(_) => ""
    @moonbit-crdt.LocalResult::LocalFailed(e) =>
      "undecodable record (" + e.message() + ")"
  }
}

///|
/// The stored record as a session, for an operation whose result the host
/// stores — or the reason the record must be left alone.
fn stored_session(
  record : String,
  fallback_writer : String,
) -> Result[@moonbit-crdt.Session, String] {
  let refusal = record_refusal(record)
  if refusal != "" {
    return Err(refusal)
  }
  Ok(session_from(record, fallback_writer))
}

///|
fn render(session : @moonbit-crdt.Session) -> Unit {
  set_text("writer", session.writer())
  set_text("view", session.view().render())
}

///|
/// One local operation, through the checked writes (G04-C): a writer with no
/// number left is refused by name instead of being skipped silently, and a
/// board without a card leaves nothing to do.
fn apply_op(
  session : @moonbit-crdt.Session,
  op : Int,
) -> Result[Unit, @moonbit-crdt.WriteRefusal] {
  if op == 0 {
    let next = session.view().length() + 1
    match session.try_create_card("Card \{next}", "todo") {
      Ok(_) => Ok(())
      Err(refusal) => Err(refusal)
    }
  } else if op == 1 {
    let cards = session.view().cards()
    if cards.length() > 0 {
      return session.try_rename_card(cards[0].id(), "Renamed")
    }
    Ok(())
  } else if op == 2 {
    let cards = session.view().cards()
    if cards.length() > 0 {
      let next_column = if cards[0].column() == "doing" { "todo" } else { "doing" }
      return session.try_move_card(cards[0].id(), next_column)
    }
    Ok(())
  } else if op == 3 {
    // G04: delete the first card, so the compaction panel has a tombstone.
    let cards = session.view().cards()
    if cards.length() > 0 {
      return session.try_delete_card(cards[0].id())
    }
    Ok(())
  } else {
    Ok(())
  }
}

///|
/// Applies one local operation and returns the state envelope the host
/// stores: progress, the retained change log, and the local record.  The
/// envelope matches `moonSyncApply`'s so one host-side parser serves both.
///
/// `error <reason>` alone — the writer has no number left, or the stored
/// record does not decode — means the host keeps every stored byte as it
/// was (G04-C).
fn mutate_state(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  op : Int,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match apply_op(session, op) {
    Ok(_) =>
      "ok\n" +
      @entry.progress_text(session) +
      "history " + @entry.history_payload(session) + "\n" +
      "record\n" + session.save_local()
    Err(refusal) => "error " + refusal.message() + "\n"
  }
}

///|
fn render_record(record : String, fallback_writer : String, saved : Bool) -> Unit {
  // G04-C: a stored record that does not decode is said so where the user
  // looks for the state of the board — it is not shown as an empty board.
  let refusal = record_refusal(record)
  if refusal != "" {
    set_text("writer", session_from(record, fallback_writer).writer())
    set_text("view", "")
    set_text(
      "status",
      "the stored record cannot be read: " + refusal +
      "; it has been left as it is, nothing was written over it",
    )
    return
  }
  let session = session_from(record, fallback_writer)
  render(session)
  if saved {
    set_text(
      "status",
      "saved locally (writer \{session.writer()}, clock \{session.clock()})",
    )
  } else {
    set_text(
      "status",
      "not saved yet (writer \{session.writer()}, clock \{session.clock()})",
    )
  }
}

///|
fn writer_of(record : String, fallback_writer : String) -> String {
  session_from(record, fallback_writer).writer()
}

///|
/// The v1 exchange snapshot; empty for a stored record that does not decode,
/// so that nothing is handed out as a backup of an empty board (G04-C).
fn snapshot_of(record : String, fallback_writer : String) -> String {
  match stored_session(record, fallback_writer) {
    Ok(session) => session.export_snapshot()
    Err(_) => ""
  }
}

///|
/// The 0.2.0 merge of a snapshot into the stored record, returned as the
/// record to store.  A stored record that does not decode is returned as it
/// is: this function has no way to say why, so it says nothing and changes
/// nothing (G04-C).  The host page merges through `moonSyncApply` instead.
fn merge_records(record : String, fallback_writer : String, remote : String) -> String {
  match stored_session(record, fallback_writer) {
    Ok(session) => {
      let _ = session.receive_snapshot(remote)
      session.save_local()
    }
    Err(_) => record
  }
}

///|
/// The sync request; empty for a stored record that does not decode — there
/// is nothing to ask with, and the host sends nothing (G04-C).
fn sync_request_of(
  record : String,
  fallback_writer : String,
  progress : String,
) -> String {
  match stored_session(record, fallback_writer) {
    Ok(session) => {
      @entry.seed_progress(session, progress)
      @entry.sync_request(session)
    }
    Err(_) => ""
  }
}

///|
/// The 0.2.0 answer; empty for a stored record that does not decode, so that
/// a fresh empty board never answers a peer (G04-C).
fn sync_answer_of(
  record : String,
  fallback_writer : String,
  request : String,
  progress : String,
  history : String,
) -> String {
  match stored_session(record, fallback_writer) {
    Ok(session) => {
      @entry.seed_progress(session, progress)
      @entry.seed_history(session, history)
      @entry.sync_answer(session, request)
    }
    Err(_) => ""
  }
}

///|
/// Applies a reply produced by `moonSyncAnswer`.  The envelope is:
///
/// ```
/// ok
/// progress <writer> <seq>
/// record
/// <local record>
/// ```
///
/// or a single `error <reason>` line, in which case the host keeps both its
/// record and its progress untouched.  `moonMutateState` returns the same
/// envelope with one extra `history <payload>` line between progress and
/// record: the retained change log, so the host can answer incrementally
/// after a restart.
fn sync_apply_of(
  record : String,
  fallback_writer : String,
  reply : String,
  progress : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  match @entry.sync_apply(session, reply) {
    @entry.ApplyOutcome::Applied(next) =>
      "ok\n" + @entry.progress_text(session) + "record\n" + next
    @entry.ApplyOutcome::Rejected(message) => "error " + message + "\n"
  }
}

///|
fn sync_seen_of(
  record : String,
  fallback_writer : String,
  writer : String,
  progress : String,
) -> String {
  let session = session_from(record, fallback_writer)
  @entry.seed_progress(session, progress)
  "\{@entry.sync_seen(session, writer)}"
}

///|
/// G04: this device's report for the operator; `error <reason>` for a stored
/// record that does not decode, like the panel's other readings (G04-C).
fn device_report_of(
  record : String,
  fallback_writer : String,
  progress : String,
  adapter : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.device_report(session, capability(adapter))
}

///|
/// G04: the v2 exchange snapshot (barrier and tombstone writers included);
/// empty for a stored record that does not decode, as `snapshot_of`.
fn snapshot_v2_of(record : String, fallback_writer : String) -> String {
  match stored_session(record, fallback_writer) {
    Ok(session) => session.export_snapshot_v2()
    Err(_) => ""
  }
}

///|
/// G04: writer, clock, tombstone and history counts, progress and barrier —
/// or `error <reason>` for a stored record that does not decode (G04-C).
fn diagnostics_of(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  @entry.diagnostics_text(session)
}

///|
/// G04: the barrier this replica may assume, as `barrier` lines — or
/// `error <reason>` for a stored record that does not decode (G04-C).
fn candidate_of(
  record : String,
  fallback_writer : String,
  progress : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.candidate_text(session)
}

///|
/// G04: `authorized` plus barrier lines, or `refused <reason>`.  Read-only.
/// A stored record that does not decode is refused by name (G04-C).
fn certify_of(
  record : String,
  fallback_writer : String,
  progress : String,
  roster : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "refused " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.certify(session, roster)
}

///|
/// G04-A: certify the roster and compact under the certified barrier in the
/// same operation, on the stored state as it is given.  The success envelope
/// is the 0.2.0 mutation grammar with `report` and then the `barrier` lines
/// right after `ok`; `refused <reason>` leaves the stored triple as it was
/// — also for a stored record that does not decode (G04-C).
fn certify_and_compact_of(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  roster : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "refused " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match @entry.certify_and_compact(session, roster) {
    @entry.HostCertifyCompact::HostCertifiedCompaction(barrier, tombstones, log_entries) =>
      "ok\nreport tombstones \{tombstones} log_entries \{log_entries}\n" +
      (if barrier.length() > 0 {
        barrier + "\n"
      } else {
        ""
      }) +
      @entry.progress_text(session) +
      "history " + @entry.history_payload(session) + "\n" +
      "record\n" + session.save_local()
    @entry.HostCertifyCompact::HostCertifyRefused(reason) => "refused " + reason + "\n"
  }
}

///|
/// The mutation envelope with a `report` line right after `ok` — the 0.2.0
/// grammar with one addition the host's parser reads explicitly.
fn report_envelope(
  tombstones : Int,
  log_entries : Int,
  session : @moonbit-crdt.Session,
) -> String {
  "ok\nreport tombstones \{tombstones} log_entries \{log_entries}\n" +
  @entry.progress_text(session) +
  "history " + @entry.history_payload(session) + "\n" +
  "record\n" + session.save_local()
}

///|
/// G04: the trusted primitive — compact under a barrier the host certified
/// elsewhere.  A refusal is `error <reason>` and the stored triple must stay
/// as it was.  The panel compacts through `certify_and_compact_of`, which
/// certifies again on the state as it is now.
fn compact_of(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  barrier_text : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match @entry.compact(session, barrier_text) {
    @entry.HostCompact::HostCompacted(tombstones, log_entries) =>
      report_envelope(tombstones, log_entries, session)
    @entry.HostCompact::HostRefused(reason) => "error " + reason + "\n"
  }
}

///|
/// G04: trim the retained change log to a floor the peers confirmed.
fn trim_history_of(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  floor_text : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match @entry.trim(session, floor_text) {
    @entry.HostTrim::HostTrimmed(dropped) =>
      report_envelope(0, dropped, session)
    @entry.HostTrim::HostTrimRefused(reason) => "error " + reason + "\n"
  }
}

///|
/// G04: merge an exchangeable snapshot — how a new device starts from a
/// backup while keeping its own identity.  The envelope adds `dropped <n>`
/// after `ok`.
fn import_snapshot_of(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  remote : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match session.receive_snapshot(remote) {
    @moonbit-crdt.ReceiveResult::Merged =>
      "ok\ndropped \{session.reset_dropped_edits()}\n" +
      @entry.progress_text(session) +
      "history " + @entry.history_payload(session) + "\n" +
      "record\n" + session.save_local()
    @moonbit-crdt.ReceiveResult::Rejected(e) => "error " + e.message() + "\n"
  }
}

///|
/// G04: answer with the version the requester's adapter can apply; empty for
/// a stored record that does not decode, as `sync_answer_of` (G04-C).
fn sync_answer_for_of(
  record : String,
  fallback_writer : String,
  request : String,
  progress : String,
  history : String,
  peer_v2 : Bool,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(_) => return ""
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  @entry.sync_answer_for(
    session,
    request,
    if peer_v2 {
      @moonbit-crdt.CompactionCapable
    } else {
      @moonbit-crdt.CompactionCapabilityUnknown
    },
  )
}

///|
/// G04: apply a reply and report what it did:
///
/// ```
/// ok
/// fallback <0|1>
/// regressed <0|1>
/// dropped <n>
/// progress <writer> <seq>
/// history <payload>
/// record
/// <local record>
/// ```
///
/// or `error <reason>`.  The retained change log is passed in and returned
/// updated so a regression reset or re-acquired own operation persists its
/// trimmed log and floor alongside the record.
fn sync_apply_report_of(
  record : String,
  fallback_writer : String,
  reply : String,
  progress : String,
  history : String,
) -> String {
  let session = match stored_session(record, fallback_writer) {
    Ok(session) => session
    Err(refusal) => return "error " + refusal + "\n"
  }
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  match @entry.sync_apply_report(session, reply) {
    @entry.SyncApplyReport::ReportApplied(report) =>
      "ok\nfallback " +
      (if report.fallback { "1" } else { "0" }) +
      "\nregressed " +
      (if report.regressed { "1" } else { "0" }) +
      "\ndropped \{report.dropped_edits}\n" +
      @entry.progress_text(session) +
      "history " + @entry.history_payload(session) + "\n" +
      "record\n" +
      report.record
    @entry.SyncApplyReport::ReportRejected(message) => "error " + message + "\n"
  }
}

///|
fn main {
  register_mutate(fn(
    record : String,
    fallback_writer : String,
    progress : String,
    history : String,
    op : Int,
  ) -> String {
    mutate_state(record, fallback_writer, progress, history, op)
  })
  register_render(fn(record : String, fallback_writer : String, saved : Bool) -> Unit {
    render_record(record, fallback_writer, saved)
  })
  register_writer(fn(record : String, fallback_writer : String) -> String {
    writer_of(record, fallback_writer)
  })
  register_snapshot(fn(record : String, fallback_writer : String) -> String {
    snapshot_of(record, fallback_writer)
  })
  register_merge(fn(record : String, fallback_writer : String, remote : String) -> String {
    merge_records(record, fallback_writer, remote)
  })
  register_trace(fn() -> String { @moonbit-crdt.sample_trace() })
  register_trace_replay(fn() -> String {
    @moonbit-crdt.replay_trace(@moonbit-crdt.sample_trace())
  })
  register_recovery_trace(fn() -> String {
    @moonbit-crdt.sample_recovery_trace()
  })
  register_recovery_trace_replay(fn() -> String {
    @moonbit-crdt.replay_trace(@moonbit-crdt.sample_recovery_trace())
  })
  register_sync_request(fn(
    record : String,
    fallback_writer : String,
    progress : String,
  ) -> String {
    sync_request_of(record, fallback_writer, progress)
  })
  register_sync_answer(fn(
    record : String,
    fallback_writer : String,
    request : String,
    progress : String,
    history : String,
  ) -> String {
    sync_answer_of(record, fallback_writer, request, progress, history)
  })
  register_sync_apply(fn(
    record : String,
    fallback_writer : String,
    reply : String,
    progress : String,
  ) -> String {
    sync_apply_of(record, fallback_writer, reply, progress)
  })
  register_sync_seen(fn(
    record : String,
    fallback_writer : String,
    writer : String,
    progress : String,
  ) -> String {
    sync_seen_of(record, fallback_writer, writer, progress)
  })
  register_compaction(
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      adapter : String,
    ) -> String {
      device_report_of(record, fallback_writer, progress, adapter)
    },
    fn(record : String, fallback_writer : String) -> String {
      snapshot_v2_of(record, fallback_writer)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      history : String,
    ) -> String {
      diagnostics_of(record, fallback_writer, progress, history)
    },
    fn(record : String, fallback_writer : String, progress : String) -> String {
      candidate_of(record, fallback_writer, progress)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      roster : String,
    ) -> String {
      certify_of(record, fallback_writer, progress, roster)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      history : String,
      roster : String,
    ) -> String {
      certify_and_compact_of(record, fallback_writer, progress, history, roster)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      history : String,
      barrier_text : String,
    ) -> String {
      compact_of(record, fallback_writer, progress, history, barrier_text)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      history : String,
      floor_text : String,
    ) -> String {
      trim_history_of(record, fallback_writer, progress, history, floor_text)
    },
    fn(
      record : String,
      fallback_writer : String,
      progress : String,
      history : String,
      remote : String,
    ) -> String {
      import_snapshot_of(record, fallback_writer, progress, history, remote)
    },
    fn(
      record : String,
      fallback_writer : String,
      request : String,
      progress : String,
      history : String,
      peer_v2 : Bool,
    ) -> String {
      sync_answer_for_of(
        record, fallback_writer, request, progress, history, peer_v2,
      )
    },
    fn(
      record : String,
      fallback_writer : String,
      reply : String,
      progress : String,
      history : String,
    ) -> String {
      sync_apply_report_of(record, fallback_writer, reply, progress, history)
    },
  )
}
