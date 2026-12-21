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
fn render(session : @moonbit-crdt.Session) -> Unit {
  set_text("writer", session.writer())
  set_text("view", session.view().render())
}

///|
fn apply_op(session : @moonbit-crdt.Session, op : Int) -> Unit {
  if op == 0 {
    let next = session.view().length() + 1
    let _ = session.create_card("Card \{next}", "todo")
  } else if op == 1 {
    let cards = session.view().cards()
    if cards.length() > 0 {
      let _ = session.rename_card(cards[0].id(), "Renamed")
    }
  } else if op == 2 {
    let cards = session.view().cards()
    if cards.length() > 0 {
      let next_column = if cards[0].column() == "doing" { "todo" } else { "doing" }
      let _ = session.move_card(cards[0].id(), next_column)
    }
  }
}

///|
/// Applies one local operation and returns the state envelope the host
/// stores: progress, the retained change log, and the local record.  The
/// envelope matches `moonSyncApply`'s so one host-side parser serves both.
fn mutate_state(
  record : String,
  fallback_writer : String,
  progress : String,
  history : String,
  op : Int,
) -> String {
  let session = session_from(record, fallback_writer)
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  apply_op(session, op)
  "ok\n" +
    @entry.progress_text(session) +
    "history " + @entry.history_payload(session) + "\n" +
    "record\n" + session.save_local()
}

///|
fn render_record(record : String, fallback_writer : String, saved : Bool) -> Unit {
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
fn snapshot_of(record : String, fallback_writer : String) -> String {
  session_from(record, fallback_writer).export_snapshot()
}

///|
fn merge_records(record : String, fallback_writer : String, remote : String) -> String {
  let session = session_from(record, fallback_writer)
  let _ = session.receive_snapshot(remote)
  session.save_local()
}

///|
fn sync_request_of(
  record : String,
  fallback_writer : String,
  progress : String,
) -> String {
  let session = session_from(record, fallback_writer)
  @entry.seed_progress(session, progress)
  @entry.sync_request(session)
}

///|
fn sync_answer_of(
  record : String,
  fallback_writer : String,
  request : String,
  progress : String,
  history : String,
) -> String {
  let session = session_from(record, fallback_writer)
  @entry.seed_progress(session, progress)
  @entry.seed_history(session, history)
  @entry.sync_answer(session, request)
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
  let session = session_from(record, fallback_writer)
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
}
