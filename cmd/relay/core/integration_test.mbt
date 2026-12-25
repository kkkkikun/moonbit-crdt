///|
/// Integration tests for the relay (S2-2): real sockets, an in-process relay
/// server on an ephemeral port, and whole `moonboard-sync-*` exchanges driven
/// by two real `Session` instances on opposite sides of the relay.
///
/// These cover the issue #11 acceptance points: two clients complete one
/// incremental exchange through the relay, a disconnected client rejoins and
/// the exchange keeps converging, and the relay never merges or rewrites a
/// body (bodies are compared byte-for-byte after unescaping).

///|
fn join_frame(room : String, peer : String, auth : String) -> String {
  @moonbit-crdt.join_with(
    ["moonbit-crdt-relay-v1", "join \{room} \{peer} \{auth}", "end"],
    "\n",
  ) + "\n"
}

///|
fn send_frame(to : String?, body : String) -> String {
  let lines = ["moonbit-crdt-relay-v1"]
  match to {
    Some(target) => lines.push("send \{target}")
    None => lines.push("send")
  }
  lines.push("body \{body}")
  lines.push("end")
  @moonbit-crdt.join_with(lines, "\n") + "\n"
}

///|
fn unescape_ok(text : String) -> String {
  match @moonbit-crdt.unescape_field(text) {
    Some(value) => value
    None => abort("unescape failed: \{text}")
  }
}

///|
async fn recv_text(ws : @websocket.Conn) -> String {
  let msg = ws.recv()
  msg.text.read_all()
}

///|
async fn recv_frame(ws : @websocket.Conn) -> @core.Frame {
  let text = recv_text(ws)
  match @core.decode_frame(text) {
    @core.Decoded(frame) => frame
    @core.BadFrame => abort("bad frame: \{text}")
    @core.BadVersion => abort("bad version: \{text}")
    @core.Empty => abort("empty frame: \{text}")
  }
}

///|
async fn join_ok(
  ws : @websocket.Conn,
  room : String,
  peer : String,
  auth : String,
) -> Unit {
  ws.send_text(join_frame(room, peer, auth))
  match recv_frame(ws) {
    @core.Ack => ()
    other => assert_true(false, msg="expected Ok, got \{other}")
  }
}

///|
/// Runs the relay on the given server inside the task group; the task is
/// `no_wait`, so `with_task_group` cancels it (and its `server.close()`
/// defer) when the test body finishes.
fn spawn_server(group : @async.TaskGroup, server : @http.Server, relay : @core.Relay) -> Unit {
  group.spawn_bg(no_wait=true) <| () => {
    defer server.close()
    @core.serve_with(server, relay)
  }
}

///|
/// Two sessions on opposite sides of the relay: A broadcasts a sync request,
/// B answers with a targeted frame, and A applies it — bodies are forwarded
/// byte-for-byte.  Then B edits, the next exchange is incremental
/// (`fallback 0`), and finally B disconnects, edits offline, rejoins and the
/// exchange still converges.
async test "S2-2 integration: incremental sync exchange through the relay" {
  @async.with_task_group() <| group => {
    let relay = @core.Relay::new(None, 1_048_576, 64)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    spawn_server(group, server, relay)
    @async.sleep(100)
    let ws_a = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    let ws_b = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    join_ok(ws_a, "board-1", "relay-a", "dev")
    join_ok(ws_b, "board-1", "relay-b", "dev")

    let sa = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("board-1"),
      @moonbit-crdt.ReplicaIdentity::new("relay-a", 0L),
    )
    let sb = @moonbit-crdt.Session::start(
      @moonbit-crdt.Board::new("board-1"),
      @moonbit-crdt.ReplicaIdentity::new("relay-b", 0L),
    )
    let _ = sa.create_card("One", "todo")
    let _ = sa.create_card("Two", "todo")
    let _ = sb.create_card("Three", "doing")

    // A broadcasts a sync request; B receives the body byte-for-byte.
    let request = sa.sync_request()
    ws_a.send_text(send_frame(None, @moonbit-crdt.escape_field(request)))
    match recv_frame(ws_b) {
      @core.From(from="relay-a", body=body) => {
        assert_eq(unescape_ok(body), request)
      }
      other => assert_true(false, msg="expected From relay-a, got \{other}")
    }
    // B answers with a targeted frame; A applies it and converges.
    let answer = sb.answer_sync(request)
    ws_b.send_text(send_frame(Some("relay-a"), @moonbit-crdt.escape_field(answer)))
    match recv_frame(ws_a) {
      @core.From(from="relay-b", body=body) => {
        assert_eq(unescape_ok(body), answer)
        match sa.apply_sync_reply(unescape_ok(body)) {
          Synced => ()
          SyncFailed(_) => assert_true(false, msg="A rejected B's reply")
        }
      }
      other => assert_true(false, msg="expected From relay-b, got \{other}")
    }
    // Sync is pull-based in both directions: B has nothing to offer yet, so
    // B now broadcasts its own request and applies A's answer.
    let request_b = sb.sync_request()
    ws_b.send_text(send_frame(None, @moonbit-crdt.escape_field(request_b)))
    let answer_b = match recv_frame(ws_a) {
      @core.From(from="relay-b", body=body) => sa.answer_sync(unescape_ok(body))
      other => {
        assert_true(false, msg="expected From relay-b, got \{other}")
        ""
      }
    }
    ws_a.send_text(send_frame(Some("relay-b"), @moonbit-crdt.escape_field(answer_b)))
    match recv_frame(ws_b) {
      @core.From(from="relay-a", body=body) => match sb.apply_sync_reply(unescape_ok(body)) {
        Synced => ()
        SyncFailed(_) => assert_true(false, msg="B rejected A's reply")
      }
      other => assert_true(false, msg="expected From relay-a, got \{other}")
    }
    assert_eq(sa.view().render(), sb.view().render())
    assert_eq(sa.view().cards().length(), 3)

    // B edits; A's next request is answered incrementally (fallback 0).
    let _ = sb.create_card("Four", "doing")
    let request2 = sa.sync_request()
    ws_a.send_text(send_frame(None, @moonbit-crdt.escape_field(request2)))
    let answer2 = match recv_frame(ws_b) {
      @core.From(from="relay-a", body=body) => sb.answer_sync(unescape_ok(body))
      other => {
        assert_true(false, msg="expected From relay-a, got \{other}")
        ""
      }
    }
    assert_true(answer2.contains("fallback 0"))
    ws_b.send_text(send_frame(Some("relay-a"), @moonbit-crdt.escape_field(answer2)))
    match recv_frame(ws_a) {
      @core.From(from="relay-b", body=body) => match sa.apply_sync_reply(unescape_ok(body)) {
        Synced => ()
        SyncFailed(_) => assert_true(false, msg="A rejected the incremental reply")
      }
      other => assert_true(false, msg="expected From relay-b, got \{other}")
    }
    assert_eq(sa.view().cards().length(), 4)
    assert_eq(sa.view().render(), sb.view().render())

    // B drops off, keeps editing, and rejoins: the exchange still converges.
    ws_b.close()
    let _ = sb.create_card("Five", "todo")
    let ws_b2 = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    join_ok(ws_b2, "board-1", "relay-b", "dev")
    let request3 = sa.sync_request()
    ws_a.send_text(send_frame(None, @moonbit-crdt.escape_field(request3)))
    let answer3 = match recv_frame(ws_b2) {
      @core.From(from="relay-a", body=body) => sb.answer_sync(unescape_ok(body))
      other => {
        assert_true(false, msg="expected From relay-a after reconnect, got \{other}")
        ""
      }
    }
    ws_b2.send_text(send_frame(Some("relay-a"), @moonbit-crdt.escape_field(answer3)))
    match recv_frame(ws_a) {
      @core.From(from="relay-b", body=body) => match sa.apply_sync_reply(unescape_ok(body)) {
        Synced => ()
        SyncFailed(_) => assert_true(false, msg="A rejected the post-reconnect reply")
      }
      other => assert_true(false, msg="expected From relay-b after reconnect, got \{other}")
    }
    assert_eq(sa.view().cards().length(), 5)
    assert_eq(sa.view().render(), sb.view().render())
    assert_true(sa.view().render().contains("Five"))
    ws_a.close()
    ws_b2.close()
  }
}

///|
/// Auth, replacement and frame limits over real sockets: a wrong token is
/// rejected, a new join for the same (room, peer) replaces the old
/// connection with a farewell, the successor's frames flow, and an oversized
/// body is rejected.
async test "S2-2 integration: auth, replacement and oversized frames" {
  @async.with_task_group() <| group => {
    let relay = @core.Relay::new(Some("secret"), 64, 64)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    spawn_server(group, server, relay)
    @async.sleep(100)

    let bad = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    bad.send_text(join_frame("room-1", "peer-1", "wrong"))
    match recv_frame(bad) {
      @core.Error(reason="unauthorized") => ()
      other => assert_true(false, msg="expected unauthorized, got \{other}")
    }

    let a1 = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    let a2 = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    join_ok(a1, "room-1", "peer-1", "secret")
    a2.send_text(join_frame("room-1", "peer-1", "secret"))
    match recv_frame(a2) {
      @core.Ack => ()
      other => assert_true(false, msg="expected Ok for the successor, got \{other}")
    }
    match recv_frame(a1) {
      @core.Error(reason="replaced") => ()
      other => assert_true(false, msg="expected replaced for the old connection, got \{other}")
    }

    let b = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    join_ok(b, "room-1", "peer-2", "secret")
    a2.send_text(send_frame(None, "hello"))
    match recv_frame(b) {
      @core.From(from="peer-1", body="hello") => ()
      other => assert_true(false, msg="expected From peer-1, got \{other}")
    }

    a2.send_text(
      send_frame(None, "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"),
    )
    match recv_frame(a2) {
      @core.Error(reason="too-large") => ()
      other => assert_true(false, msg="expected too-large, got \{other}")
    }
  }
}

///|
/// A broadcast reaches every other member of the room, a targeted frame
/// reaches only its target, and the relay never echoes a frame back to the
/// sender.
async test "S2-2 integration: broadcast, targeted and no-echo delivery" {
  @async.with_task_group() <| group => {
    let relay = @core.Relay::new(None, 1_048_576, 64)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    spawn_server(group, server, relay)
    @async.sleep(100)
    let wa = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    let wb = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    let wc = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    join_ok(wa, "room-2", "peer-a", "dev")
    join_ok(wb, "room-2", "peer-b", "dev")
    join_ok(wc, "room-2", "peer-c", "dev")

    wa.send_text(send_frame(None, "broadcast"))
    match recv_frame(wb) {
      @core.From(from="peer-a", body="broadcast") => ()
      other => assert_true(false, msg="expected broadcast at B, got \{other}")
    }
    match recv_frame(wc) {
      @core.From(from="peer-a", body="broadcast") => ()
      other => assert_true(false, msg="expected broadcast at C, got \{other}")
    }

    wb.send_text(send_frame(Some("peer-a"), "targeted"))
    match recv_frame(wa) {
      @core.From(from="peer-b", body="targeted") => ()
      other => assert_true(false, msg="expected targeted frame at A, got \{other}")
    }
    // The sender gets no echo, and the non-targeted member gets nothing:
    // both would surface as a frame where none is expected.
    let echoed = @async.with_timeout_opt(300, () => recv_text(wb))
    assert_eq(echoed, None)
    let leaked = @async.with_timeout_opt(300, () => recv_text(wc))
    assert_eq(leaked, None)
    wa.close()
    wb.close()
    wc.close()
  }
}

///|
fn repeat_text(text : String, n : Int) -> String {
  let buf = StringBuilder()
  for _ in 0..<n {
    buf.write_string(text)
  }
  buf.to_string()
}

///|
/// H12: three members answer the same requester at once.  The relay handles
/// each connection in its own task, and whichever task forwards to a
/// connection writes to that connection directly.  `@websocket.Conn` cannot
/// run two `send_text` at once (the second `start_message` aborts with
/// "cannot start a new message before the last message end"), so a burst of
/// targeted frames from three senders to one recipient aborted the relay
/// process and dropped every connection.  Each round here is one such burst:
/// the requester broadcasts, the three senders each write two targeted
/// frames without waiting for anything, and the requester must receive all
/// six, byte for byte, in every round.
async test "S2-2 integration: three members answer one requester at once" {
  @async.with_task_group() <| group => {
    let relay = @core.Relay::new(None, 1_048_576, 64)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    spawn_server(group, server, relay)
    @async.sleep(100)
    let requester = @websocket.connect("ws://127.0.0.1:\{port}/ws")
    let senders = [
      @websocket.connect("ws://127.0.0.1:\{port}/ws"),
      @websocket.connect("ws://127.0.0.1:\{port}/ws"),
      @websocket.connect("ws://127.0.0.1:\{port}/ws"),
    ]
    join_ok(requester, "room-3", "requester", "dev")
    for i, ws in senders {
      join_ok(ws, "room-3", "sender-\{i}", "dev")
    }
    // Bodies of different lengths, like a reply carrying a snapshot, an
    // incremental reply and a pull.
    let bodies = [
      "reply: " + repeat_text("x", 700),
      "reply: " + repeat_text("y", 60),
      "pull: " + repeat_text("z", 30),
    ]
    // The relay allows 20 frames per second per connection and a sender
    // writes two frames per round, so the rounds are spaced out.
    for round in 0..<30 {
      let tag = "round \{round}: "
      let request = "request \{round}"
      requester.send_text(send_frame(None, request))
      for i, ws in senders {
        ws.send_text(send_frame(Some("requester"), tag + bodies[i]))
        ws.send_text(send_frame(Some("requester"), tag + "second frame from \{i}"))
      }
      // Both frames of every sender reach the requester, byte for byte.
      let expected = [
        tag + bodies[0],
        tag + "second frame from 0",
        tag + bodies[1],
        tag + "second frame from 1",
        tag + bodies[2],
        tag + "second frame from 2",
      ]
      expected.sort()
      let got = []
      for _ in 0..<6 {
        match recv_frame(requester) {
          @core.From(from=sender, body=body) => {
            assert_true(sender.has_prefix("sender-"), msg="unexpected sender \{sender}")
            got.push(body)
          }
          other => abort("expected a sender's frame at the requester, got \{other}")
        }
      }
      got.sort()
      assert_eq(got, expected)
      // And every sender got the requester's broadcast.
      for ws in senders {
        match recv_frame(ws) {
          @core.From(from=sender, body=body) =>
            {
              assert_eq(sender, "requester")
              assert_eq(body, request)
            }
          other => abort("expected the request at a sender, got \{other}")
        }
      }
      @async.sleep(130)
    }
    requester.close()
    for ws in senders {
      ws.close()
    }
  }
}
