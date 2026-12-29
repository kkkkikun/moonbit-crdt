///|
/// JS/TS SDK entry point (S4-1).
///
/// This executable package only registers the SDK functions on
/// `globalThis.moonbitCrdtSDK`; all behaviour lives in `cmd/sdk/core`, which
/// is also where the tests live.  The host loads the emitted bundle and
/// either calls the global directly or goes through the `sdk/index.js`
/// wrapper (see the `sdk/` directory).
///
/// Board state is the same three strings as the browser host: the local
/// record, the per-writer progress block and the retained change log.
///
/// G04 adds the certified-compaction functions to the same object (see
/// `cmd/sdk/core/compact.mbt`), among them `certifyAndCompact`, the default
/// that certifies and compacts in one operation (G04-A); the 0.2.0 names are
/// registered exactly as before.

///|
extern "js" fn register_sdk(
  new_session : (String, String) -> String,
  create : (String, String, String, String, String) -> String,
  rename : (String, String, String, String, String) -> String,
  delete_card : (String, String, String, String) -> String,
  move_card : (String, String, String, String, String) -> String,
  add_tag : (String, String, String, String, String) -> String,
  remove_tag : (String, String, String, String, String) -> String,
  render : (String) -> String,
  card_count : (String) -> Int,
  snapshot : (String) -> String,
  sync_request : (String, String) -> String,
  sync_answer : (String, String, String, String) -> String,
  sync_apply : (String, String, String) -> String,
) -> Unit =
  #| function(newSession, create, rename, deleteCard, moveCard, addTag, removeTag, render, cardCount, snapshot, syncRequest, syncAnswer, syncApply) {
  #|   globalThis.moonbitCrdtSDK = {
  #|     newSession, create, rename,
  #|     // The wrapper (`sdk/index.js`) and `index.d.ts` call `delete`; the
  #|     // 0.2.0 registration only exposed `deleteCard`, so `Session.deleteCard`
  #|     // threw.  Register the documented name and keep the old one.
  #|     delete: deleteCard, deleteCard, moveCard, addTag, removeTag,
  #|     render, cardCount, snapshot, syncRequest, syncAnswer, syncApply,
  #|   };
  #| }

///|
/// G04: the certified-compaction functions, added to the same SDK object.  A
/// caller that never touches the new names sees the 0.2.0 object.
extern "js" fn register_sdk_compaction(
  snapshot_v2 : (String) -> String,
  diagnostics : (String, String, String) -> String,
  compaction_candidate : (String, String) -> String,
  device_report : (String, String, String) -> String,
  certify : (String, String, String) -> String,
  certify_and_compact : (String, String, String, String) -> String,
  compact : (String, String, String, String) -> String,
  trim_history : (String, String, String, String) -> String,
  import_snapshot : (String, String, String, String) -> String,
  sync_answer_for : (String, String, String, String, String) -> String,
  sync_apply_report : (String, String, String, String) -> String,
  restore_as_recovery : (String, String) -> String,
) -> Unit =
  #| function(snapshotV2, diagnostics, compactionCandidate, deviceReport, certify, certifyAndCompact, compact, trimHistory, importSnapshot, syncAnswerFor, syncApplyReport, restoreAsRecovery) {
  #|   Object.assign(globalThis.moonbitCrdtSDK, {
  #|     snapshotV2, diagnostics, compactionCandidate, deviceReport,
  #|     certify, certifyAndCompact, compact, trimHistory, importSnapshot, syncAnswerFor, syncApplyReport, restoreAsRecovery,
  #|   });
  #| }

///|
fn main {
  register_sdk(
    @sdkcore.new_session,
    @sdkcore.create,
    @sdkcore.rename,
    @sdkcore.delete,
    @sdkcore.move_card,
    @sdkcore.add_tag,
    @sdkcore.remove_tag,
    @sdkcore.render,
    @sdkcore.card_count,
    @sdkcore.snapshot,
    @sdkcore.sync_request,
    @sdkcore.sync_answer,
    @sdkcore.sync_apply,
  )
  register_sdk_compaction(
    @sdkcore.snapshot_v2,
    @sdkcore.diagnostics,
    @sdkcore.compaction_candidate,
    @sdkcore.device_report,
    @sdkcore.certify,
    @sdkcore.certify_and_compact,
    @sdkcore.compact,
    @sdkcore.trim_history,
    @sdkcore.import_snapshot,
    @sdkcore.sync_answer_for,
    @sdkcore.sync_apply_report,
    @sdkcore.restore_as_recovery,
  )
}
