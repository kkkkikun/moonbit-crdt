///|
/// Unit tests for the relay protocol core (S2-2): frame decoding, room
/// registry, replacement semantics, limits and auth.  No sockets involved.

///|
fn ok_of(effects : @core.Effects) -> Bool {
  effects.reply == Some(@core.encode_ok())
}

///|
fn error_of(effects : @core.Effects) -> String? {
  match effects.reply {
    Some(_) => None
    None => effects.close_sender
  }
}

///|
test "S2-2: join, send and bye frames round-trip" {
  let relay = @core.Relay::new(None, 1024, 64)
  let join = @core.decode_frame("moonbit-crdt-relay-v1\njoin room-1 A token\nend\n")
  match join {
    @core.Decoded(@core.Frame::Join(room="room-1", peer="A", auth="token")) => ()
    _ => assert_true(false, msg="join frame")
  }
  let effects = relay.handle_join("room-1", "A", "token", 1)
  assert_true(ok_of(effects))
  assert_true(relay.peer_known("room-1", "A"))
  let send = @core.decode_frame("moonbit-crdt-relay-v1\nsend B\nbody sync request text\nend\n")
  match send {
    @core.Decoded(@core.Frame::Send(to=Some("B"), body="sync request text")) => ()
    _ => assert_true(false, msg="send frame")
  }
  let broadcast = @core.decode_frame("moonbit-crdt-relay-v1\nsend\nbody hello\nend\n")
  match broadcast {
    @core.Decoded(@core.Frame::Send(to=None, body="hello")) => ()
    _ => assert_true(false, msg="broadcast frame")
  }
  let bye = @core.decode_frame("moonbit-crdt-relay-v1\nbye\nend\n")
  match bye {
    @core.Decoded(@core.Frame::Bye) => ()
    _ => assert_true(false, msg="bye frame")
  }
}

///|
test "S2-2: malformed, mixed and unknown-version frames are rejected" {
  match @core.decode_frame("moonbit-crdt-relay-v1\nsend B\nend\n") {
    @core.Decoded(_) => assert_true(false, msg="send without body")
    _ => ()
  }
  match @core.decode_frame("moonbit-crdt-relay-v1\nsend B\nbody x\nend\n") {
    @core.Decoded(@core.Frame::Send(to=Some("B"), body="x")) => ()
    _ => assert_true(false, msg="send with body must decode")
  }
  match @core.decode_frame("moonbit-crdt-relay-v1\njoin r A t\nbody x\nend\n") {
    @core.Decoded(_) => assert_true(false, msg="join with body")
    _ => ()
  }
  match @core.decode_frame("moonbit-crdt-relay-v1\nunknown line\nend\n") {
    @core.Decoded(_) => assert_true(false, msg="unknown field")
    _ => ()
  }
  match @core.decode_frame("moonbit-crdt-relay-v2\njoin r A t\nend\n") {
    @core.BadVersion => ()
    _ => assert_true(false, msg="unknown version must be bad-version")
  }
  match @core.decode_frame("not-a-frame\n") {
    @core.BadFrame => ()
    _ => assert_true(false, msg="missing header")
  }
  match @core.decode_frame("") {
    @core.Empty => ()
    _ => assert_true(false, msg="empty text")
  }
  // Text after `end` is rejected; blank lines are skipped.
  match @core.decode_frame("moonbit-crdt-relay-v1\n\nsend\nbody x\nend\njunk\n") {
    @core.Decoded(_) => assert_true(false, msg="trailing junk")
    _ => ()
  }
  match @core.decode_frame("moonbit-crdt-relay-v1\n\nsend\nbody x\nend\n\n") {
    @core.Decoded(@core.Frame::Send(to=None, body="x")) => ()
    _ => assert_true(false, msg="blank lines must be allowed")
  }
}

///|
test "S2-2: auth rejects a wrong token and admits the right one" {
  let relay = @core.Relay::new(Some("secret"), 1024, 64)
  let wrong = relay.handle_join("room-1", "A", "not-secret", 1)
  assert_eq(error_of(wrong), Some(@core.encode_error("unauthorized")))
  assert_false(relay.peer_known("room-1", "A"))
  let right = relay.handle_join("room-1", "A", "secret", 1)
  assert_true(ok_of(right))
  assert_true(relay.peer_known("room-1", "A"))
  // No token configured: every join is admitted.
  let open_relay = @core.Relay::new(None, 1024, 64)
  let open = open_relay.handle_join("room-1", "B", "", 2)
  assert_true(ok_of(open))
}

///|
test "S2-2: a replaced connection cannot evict its successor" {
  let relay = @core.Relay::new(None, 1024, 64)
  assert_true(ok_of(relay.handle_join("room-1", "A", "", 1)))
  let replaced = relay.handle_join("room-1", "A", "", 2)
  assert_eq(
    replaced.replaced,
    [("A", @core.encode_error("replaced"))],
  )
  assert_true(ok_of(replaced))
  // The old connection (id 1) leaves; the new one (id 2) stays registered.
  relay.leave("room-1", "A", 1)
  assert_true(relay.peer_known("room-1", "A"))
  relay.leave("room-1", "A", 2)
  assert_false(relay.peer_known("room-1", "A"))
}

///|
test "S2-2: send routes to the target, broadcasts to the rest, never echoes" {
  let relay = @core.Relay::new(None, 1024, 64)
  let _ = relay.handle_join("room-1", "A", "", 1)
  let _ = relay.handle_join("room-1", "B", "", 2)
  let _ = relay.handle_join("room-2", "C", "", 3)
  let targeted = relay.handle_send("room-1", "A", Some("B"), "to B")
  assert_eq(targeted.deliveries, [("B", @core.encode_delivery("A", "to B"))])
  assert_true(targeted.broadcast is None)
  let broadcast = relay.handle_send("room-1", "A", None, "to all")
  assert_eq(broadcast.deliveries, [])
  assert_eq(broadcast.broadcast, Some(@core.encode_delivery("A", "to all")))
  // A reply addressed to oneself is dropped, and an unknown target is
  // silently dropped — both leave the registry untouched.
  let self_send = relay.handle_send("room-1", "A", Some("A"), "me")
  assert_eq(self_send.deliveries, [])
  assert_true(self_send.broadcast is None)
  let unknown = relay.handle_send("room-1", "A", Some("ghost"), "nobody")
  assert_eq(unknown.deliveries, [])
  assert_true(unknown.broadcast is None)
  // Room isolation: a member of room-2 cannot be reached from room-1.
  let cross = relay.handle_send("room-1", "A", Some("C"), "across")
  assert_eq(cross.deliveries, [])
}

///|
test "S2-2: unjoined senders and oversized bodies are closed" {
  let relay = @core.Relay::new(None, 8, 64)
  let unjoined = relay.handle_send("room-1", "ghost", None, "hi")
  assert_eq(error_of(unjoined), Some(@core.encode_error("not-joined")))
  let _ = relay.handle_join("room-1", "A", "", 1)
  let big = relay.handle_send("room-1", "A", None, "0123456789")
  assert_eq(error_of(big), Some(@core.encode_error("too-large")))
  let _ = relay.handle_join("room-1", "B", "", 2)
  let fits = relay.handle_send("room-1", "A", Some("B"), "01234567")
  assert_eq(fits.deliveries, [("B", @core.encode_delivery("A", "01234567"))])
}

///|
test "S2-2: room membership is capped" {
  let relay = @core.Relay::new(None, 1024, 2)
  assert_true(ok_of(relay.handle_join("room-1", "A", "", 1)))
  assert_true(ok_of(relay.handle_join("room-1", "B", "", 2)))
  let full = relay.handle_join("room-1", "C", "", 3)
  assert_eq(error_of(full), Some(@core.encode_error("room-full")))
  assert_false(relay.peer_known("room-1", "C"))
  // A replacement join is not a new member and is still admitted.
  assert_true(ok_of(relay.handle_join("room-1", "A", "", 4)))
}

///|
test "S2-2: bye and leave clean up the registry" {
  let relay = @core.Relay::new(None, 1024, 64)
  let _ = relay.handle_join("room-1", "A", "", 1)
  let _ = relay.handle_join("room-1", "B", "", 2)
  let bye = relay.handle_bye("room-1", "A", 1)
  assert_true(bye.just_close_sender)
  assert_false(relay.peer_known("room-1", "A"))
  assert_true(relay.peer_known("room-1", "B"))
  relay.leave("room-1", "B", 2)
  assert_false(relay.peer_known("room-1", "B"))
}

///|
test "S2-2: relay-side frames decode symmetrically" {
  match @core.decode_frame(@core.encode_ok()) {
    @core.Decoded(@core.Frame::Ack) => ()
    _ => assert_true(false, msg="ok frame")
  }
  match @core.decode_frame(@core.encode_error("unauthorized")) {
    @core.Decoded(@core.Frame::Error(reason="unauthorized")) => ()
    _ => assert_true(false, msg="error frame")
  }
  // Bodies on the wire are single-line: the caller escapes before framing,
  // and the relay forwards the escaped body byte-for-byte.
  let body = @moonbit-crdt.escape_field("moonboard-sync-reply-v1\nend\n")
  let frame = @core.encode_delivery("node-a", body)
  assert_eq(
    frame,
    "moonbit-crdt-relay-v1\nfrom node-a\nbody \{body}\nend\n",
  )
  match @core.decode_frame(frame) {
    @core.Decoded(@core.Frame::From(from="node-a", body=decoded)) => assert_eq(decoded, body)
    _ => assert_true(false, msg="delivery frame must decode as a from frame")
  }
}
