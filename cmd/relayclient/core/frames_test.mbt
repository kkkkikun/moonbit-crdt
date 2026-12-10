///|
/// Frame encoder round-trips (S2-3): what the CLI encodes is exactly what
/// the relay decodes.

///|
async test "S2-3 frames: client frames encode and decode symmetrically" {
  let join = @core.encode_join("web-board", "relay-a", "dev")
  assert_eq(join, "moonbit-crdt-relay-v1\njoin web-board relay-a dev\nend\n")
  match @relaycore.decode_frame(join) {
    @relaycore.Decoded(@relaycore.Join(room="web-board", peer="relay-a", auth="dev")) => ()
    @relaycore.Decoded(other) => assert_true(false, msg="join must decode, got frame \{other}")
    _ => assert_true(false, msg="join must decode, got a non-frame result")
  }
  let broadcast = @core.encode_send("hello world", to=None)
  match @relaycore.decode_frame(broadcast) {
    @relaycore.Decoded(@relaycore.Send(to=None, body="hello world")) => ()
    @relaycore.Decoded(other) =>
      assert_true(false, msg="broadcast must decode, got frame \{other}")
    _ => assert_true(false, msg="broadcast must decode, got a non-frame result")
  }
  let targeted = @core.encode_send("hello world", to=Some("relay-a"))
  match @relaycore.decode_frame(targeted) {
    @relaycore.Decoded(@relaycore.Send(to=Some("relay-a"), body="hello world")) => ()
    @relaycore.Decoded(other) =>
      assert_true(false, msg="targeted send must decode, got frame \{other}")
    _ => assert_true(false, msg="targeted send must decode, got a non-frame result")
  }
  match @relaycore.decode_frame(@core.encode_bye()) {
    @relaycore.Decoded(@relaycore.Bye) => ()
    @relaycore.Decoded(other) => assert_true(false, msg="bye must decode, got frame \{other}")
    _ => assert_true(false, msg="bye must decode, got a non-frame result")
  }
}
