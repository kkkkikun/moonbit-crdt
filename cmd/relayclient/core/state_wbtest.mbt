///|
/// State and command tests for the relay client (S2-3, Issue #12): the
/// envelope round-trips, a restarted replica answers incrementally from the
/// stored envelope (S1-4), `needs_pull` asks only for changes of other
/// writers the requester has seen beyond us, and the command set mirrors the
/// web demo's buttons.

///|
async test "S2-3 state: envelope round-trip keeps writer, cards and progress" {
  let a = ClientState::start("board-1", "cli-a", "")
  a.add_card("One", "todo")
  a.add_card("Two", "todo")
  let envelope = a.envelope()
  assert_true(envelope.contains("record"))
  let b = ClientState::from_envelope("board-1", "cli-a", envelope)
  assert_eq(b.writer(), "cli-a")
  assert_eq(b.render(), a.render())
  assert_eq(b.card_count(), 2)
}

///|
async test "S2-3 state: a restarted replica answers incrementally from the envelope" {
  let a = ClientState::start("board-1", "cli-a", "")
  a.add_card("One", "todo")
  let b = ClientState::start("board-1", "cli-b", "")
  b.add_card("Two", "todo")
  // One exchange each way (the first answers are full snapshots, as the
  // requester has seen nothing yet); afterwards both have seen change 1 of
  // the other writer.
  assert_true(a.apply_reply(b.answer(a.request())))
  assert_true(b.apply_reply(a.answer(b.request())))
  // A' is A restarted from its stored envelope, then edited once more.
  let a2 = ClientState::from_envelope("board-1", "cli-a", a.envelope())
  a2.add_card("Three", "todo")
  assert_true(a2.render().contains("One"), msg="restart keeps the own card")
  assert_true(a2.render().contains("Two"), msg="restart keeps the merged card")
  // B has seen cli-a change 1, so the restarted replica answers with only
  // the post-restart delta — the envelope restored its history (S1-4).
  let reply = a2.answer(b.request())
  assert_true(reply.contains("fallback 0"), msg="restarted replica answers incrementally")
  assert_true(reply.contains("Three"))
  assert_true(!reply.contains("snapshot "), msg="no full-snapshot fallback")
  assert_true(!reply.contains("One"), msg="no re-send of the already-seen change")
}

///|
async test "S2-3 state: needs_pull only for unseen changes of other writers" {
  let a = ClientState::start("board-1", "cli-a", "")
  let b = ClientState::start("board-1", "cli-b", "")
  b.add_card("Two", "todo")
  assert_true(a.needs_pull(b.request()))
  let reply = b.answer(a.request())
  assert_true(a.apply_reply(reply))
  assert_true(!a.needs_pull(b.request()), msg="no pull once the change is applied")
  assert_true(!a.needs_pull(a.request()), msg="never pull from the own writer")
}

///|
async test "S2-3 state: commands match the web demo buttons" {
  let state = ClientState::start("board-1", "cli-a", "")
  let (s1, o1) = execute(state, "add")
  assert_eq(o1, ExecOutcome::Changed)
  assert_eq(s1.card_count(), 1)
  assert_true(s1.render().contains("Card 1"))
  let (s2, o2) = execute(s1, "rename")
  assert_eq(o2, ExecOutcome::Changed)
  assert_true(s2.render().contains("Renamed"))
  let (s3, o3) = execute(s2, "move")
  assert_eq(o3, ExecOutcome::Changed)
  assert_true(s3.render().contains("doing"))
  let (s4, o4) = execute(s3, "sync")
  assert_eq(o4, ExecOutcome::Request)
  let (s5, o5) = execute(s4, "render")
  assert_eq(o5, ExecOutcome::Render)
  let (s6, o6) = execute(s5, "quit")
  assert_eq(o6, ExecOutcome::Quit)
  let (_, o7) = execute(s6, "bogus")
  assert_eq(o7, ExecOutcome::Nothing)
}
