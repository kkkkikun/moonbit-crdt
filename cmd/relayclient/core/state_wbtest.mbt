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

///|
async test "G04-C: parse_i64 reads a non-negative Int64 and nothing else" {
  assert_eq(parse_i64("0"), Some(0L))
  assert_eq(parse_i64("1"), Some(1L))
  assert_eq(parse_i64("9223372036854775807"), Some(9223372036854775807L))
  for text in [
       "",
       "-1",
       "9223372036854775808",
       "18446744073709551617",
       "1234567890123456789012345678901234567890",
       "12a",
       " 1",
       "+1",
     ].iter() {
    assert_eq(parse_i64(text), None, msg="parse_i64(\{text})")
  }
}

///|
async test "G04-C: record_refusal names a stored record that does not decode and clears a good one" {
  let a = ClientState::start("board-1", "cli-a", "")
  a.add_card("One", "todo")
  assert_eq(record_refusal(""), "")
  assert_eq(record_refusal(" \n"), "")
  assert_eq(record_refusal(a.envelope()), "", msg="the envelope this client writes")
  // A bare record, without the envelope, still loads.
  let (bare, _, _) = parse_envelope(a.envelope())
  assert_eq(record_refusal(bare), "")
  // The clock line beyond Int64 — which the old parser read with
  // wrap-around, as a small clock.
  let beyond = a.envelope().replace(
    old="writer cli-a\nclock 1\n",
    new="writer cli-a\nclock 9223372036854775808\n",
  )
  assert_true(
    record_refusal(beyond).has_prefix("undecodable record ("),
    msg=record_refusal(beyond),
  )
  // No record marker at all: judged as a whole, and named.
  assert_true(
    record_refusal("ok\nprogress cli-a 1\n").has_prefix("undecodable record ("),
    msg="a file without a record is not treated as a fresh replica",
  )
}

///|
async test "G04-C: a writer at the largest clock is refused by name, nothing changes, also after a restart" {
  let a = ClientState::start("board-1", "cli-a", "")
  a.add_card("One", "todo")
  let spent = ClientState::from_envelope(
    "board-1",
    "cli-a",
    a.envelope().replace(
      old="writer cli-a\nclock 1\n",
      new="writer cli-a\nclock 9223372036854775807\n",
    ),
  )
  assert_eq(spent.card_count(), 1, msg="the record still reads")
  assert_eq(record_refusal(spent.envelope()), "", msg="the largest clock is a legal state")
  let before = spent.envelope()
  let view = spent.render()
  let (_, added) = execute(spent, "add")
  let expected = ExecOutcome::Refused(
    "clock exhausted: the logical clock is at the largest Int64 and this writer has no later time",
  )
  assert_eq(added, expected)
  let (_, renamed) = execute(spent, "rename")
  assert_eq(renamed, expected)
  let (_, moved) = execute(spent, "move")
  assert_eq(moved, expected)
  assert_eq(spent.render(), view, msg="no card was added, none renamed or moved")
  assert_eq(spent.card_count(), 1)
  assert_eq(spent.envelope(), before, msg="the envelope is the one to save, unchanged")
  assert_eq(spent.writer(), "cli-a", msg="the identity is not changed")
  // Restarted from that envelope: the same refusal, the same board.
  let again = ClientState::from_envelope("board-1", "cli-a", before)
  assert_eq(again.card_count(), 1)
  let (_, once_more) = execute(again, "add")
  assert_eq(once_more, expected)
  assert_eq(again.envelope(), before)
}

///|
async test "G04-C: a have or progress number beyond Int64 is not read as a smaller one" {
  let a = ClientState::start("board-1", "cli-a", "")
  let request = fn(seq : String) -> String {
    "moonboard-sync-request-v1\ndoc board-1\nhave cli-b \{seq}\nend\n"
  }
  assert_true(a.needs_pull(request("1")), msg="a legal watermark is honoured")
  // 2^64 + 1 used to wrap to 1 here, and the largest Int64 + 1 to a
  // negative number.
  assert_false(a.needs_pull(request("18446744073709551617")))
  assert_false(a.needs_pull(request("9223372036854775808")))
  let (record, _, _) = parse_envelope(a.envelope())
  let seeded = ClientState::from_envelope(
    "board-1",
    "cli-a",
    "ok\nprogress cli-b 18446744073709551617\nrecord\n" + record,
  )
  assert_eq(seeded.session.synced_through("cli-b"), 0L)
  let legal = ClientState::from_envelope(
    "board-1",
    "cli-a",
    "ok\nprogress cli-b 9223372036854775807\nrecord\n" + record,
  )
  assert_eq(legal.session.synced_through("cli-b"), 9223372036854775807L)
}
