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
  #|     newSession, create, rename, deleteCard, moveCard, addTag, removeTag,
  #|     render, cardCount, snapshot, syncRequest, syncAnswer, syncApply,
  #|   };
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
}
