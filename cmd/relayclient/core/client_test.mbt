///|
/// Integration tests for the relay client (S2-3, Issue #12): a real relay
/// in-process on an ephemeral port and two `run_once` loops driven by
/// in-memory stdin queues converge with the same bounded exchange the
/// browser adapter runs, and a dead relay is retried with the RFC §5
/// backoff.

///|
/// A stdin source that blocks until a line is queued (the blocking sleep is
/// cancelled by the run loop's poll timeout).  Never reports EOF, so the
/// run only ends via the linger budget.
fn queue_reader(queue : Ref[Array[String]], pos : Ref[Int]) -> async () -> String? {
  async fn() -> String? {
    if pos.val < queue.val.length() {
      let line = queue.val[pos.val]
      pos.val = pos.val + 1
      Some(line)
    } else {
      @async.sleep(3_600_000)
      None
    }
  }
}

///|
async test "S2-3 client integration: two CLI replicas converge through the relay" {
  let events : Ref[Array[String]] = Ref([])
  let outputs : Ref[Array[String]] = Ref([])
  let queue_a : Ref[Array[String]] = Ref([])
  let queue_b : Ref[Array[String]] = Ref([])
  let pos_a : Ref[Int] = Ref(0)
  let pos_b : Ref[Int] = Ref(0)
  let done_a : Ref[Bool?] = Ref(None)
  let done_b : Ref[Bool?] = Ref(None)
  let state_a = Ref(@core.ClientState::start("board-2", "cli-a", ""))
  let state_b = Ref(@core.ClientState::start("board-2", "cli-b", ""))
  state_a.val.add_card("From A", "todo")
  state_b.val.add_card("From B", "todo")
  let event = fn(line : String) -> Unit { events.val.push(line) }
  let output = fn(line : String) -> Unit { outputs.val.push(line) }
  let persist = async fn(_envelope : String) -> Unit { @async.pause() }
  @async.with_task_group() <| group => {
    let relay = @relaycore.Relay::new(None, 1_048_576, 64)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    group.spawn_bg(no_wait=true) <| () => {
      defer server.close()
      @relaycore.serve_with(server, relay)
    }
    @async.sleep(100)
    let addr = "127.0.0.1:\{port}"
    group.spawn_bg() <| () => {
      done_a.val = @core.run_once(
        addr,
        "board-2",
        "cli-a",
        "",
        state_a,
        2000,
        event,
        output,
        queue_reader(queue_a, pos_a),
        persist,
      )
    }
    group.spawn_bg() <| () => {
      done_b.val = @core.run_once(
        addr,
        "board-2",
        "cli-b",
        "",
        state_b,
        2000,
        event,
        output,
        queue_reader(queue_b, pos_b),
        persist,
      )
    }
  }
  assert_eq(done_a.val, Some(true))
  assert_eq(done_b.val, Some(true))
  assert_eq(state_a.val.render(), state_b.val.render())
  assert_true(state_a.val.render().contains("From A"))
  assert_true(state_b.val.render().contains("From B"))
  assert_eq(state_a.val.card_count(), 2)
  // The exchange settles: joins, answers and pulls are bounded.  An
  // unbounded request/reply ping-pong would flood the event log within the
  // two-second run.
  let sync_events = events
    .val
    .filter(
      fn(line : String) -> Bool {
        line.has_prefix("answered") || line.has_prefix("applied") || line.has_prefix("pull")
      },
    )
    .length()
  assert_true(sync_events <= 12, msg="sync traffic must settle: \{sync_events} sync events")
}

///|
async test "S2-3 client integration: a dead relay is retried with backoff" {
  let dead_port = {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    server.close()
    port
  }
  let state = Ref(@core.ClientState::start("board-3", "cli-a", ""))
  let events : Ref[Array[String]] = Ref([])
  let event = fn(line : String) -> Unit { events.val.push(line) }
  let output = fn(_line : String) -> Unit { }
  let persist = async fn(_envelope : String) -> Unit { @async.pause() }
  let queue : Ref[Array[String]] = Ref([])
  let pos : Ref[Int] = Ref(0)
  let result = @core.run_once(
    "127.0.0.1:\{dead_port}",
    "board-3",
    "cli-a",
    "",
    state,
    2400,
    event,
    output,
    queue_reader(queue, pos),
    persist,
  )
  assert_eq(result, Some(true))
  let reconnects = events
    .val
    .filter(fn(line : String) -> Bool { line.has_prefix("reconnecting in") })
  assert_true(reconnects.length() >= 2, msg="expected repeated backoff attempts, got \{reconnects.length()}")
  assert_true(
    reconnects[0].contains("0.6s"),
    msg="first wait is the 1 s base with jitter, got \{reconnects[0]}",
  )
}
