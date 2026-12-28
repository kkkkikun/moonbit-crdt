// SDK core: integer boundaries and a writer that has run out of numbers
// (G04-C).  The record is text the caller owns, so the first line of defence
// is the engine's parser: a clock outside Int64 makes the record undecodable
// and every SDK write answers with that error.  At the largest clock the
// record still reads and exports; a write answers `error <reason>` and, the
// functions being pure over their strings, the caller's triple is untouched.

///|
fn g04c_sdk_record(clock : String) -> String {
  "moonbit-crdt-board-local\nversion 1\nwriter alice\nclock " + clock +
  "\nsnapshot\nmoonbit-crdt-board-snapshot\nversion 1\ndoc sdk\nclock 2\ncard alice@1\ntitle 1 0 alice Card\ncolumn 1 0 alice todo\ntaglive t alice#0\ntagcount alice 1\nend\n"
}

///|
test "G04-C: a record whose clock is negative, beyond Int64 or absurdly long is undecodable, and every SDK write says so" {
  let undecodable = "error undecodable record\n"
  for clock in [
       "-1",
       "-9223372036854775808",
       "9223372036854775808",
       "18446744073709551617",
       "1234567890123456789012345678901234567890",
     ].iter() {
    let record = g04c_sdk_record(clock)
    assert_true(@core.restore(record) is None)
    assert_eq(@core.create(record, "", "", "test", "todo"), undecodable)
    assert_eq(@core.rename(record, "", "", "alice@1", "Renamed"), undecodable)
    assert_eq(@core.move_card(record, "", "", "alice@1", "doing"), undecodable)
    assert_eq(@core.add_tag(record, "", "", "alice@1", "n"), undecodable)
    assert_eq(@core.remove_tag(record, "", "", "alice@1", "t"), undecodable)
    assert_eq(@core.delete(record, "", "", "alice@1"), undecodable)
    assert_eq(@core.render(record), "")
  }
}

///|
test "G04-C: a writer at the largest clock reads and exports but refuses every write by name; one below allows exactly one" {
  let record = g04c_sdk_record("9223372036854775807")
  match @core.restore(record) {
    Some(session) => assert_eq(session.clock(), 9223372036854775807L)
    None => fail("the record at the largest clock must restore")
  }
  assert_eq(@core.render(record), "todo\talice@1\tCard\tt")
  // Exported again through a write that has nothing to do — the card is not
  // there, so this is 0.2.0's unchanged `ok` envelope — the record keeps
  // every digit of the clock.
  let exported = parse_ok(@core.rename(record, "", "", "ghost", "Renamed"))
  assert_true(
    exported.record.contains("writer alice\nclock 9223372036854775807\n"),
  )
  let exhausted = "error clock exhausted: the logical clock is at the largest Int64 and this writer has no later time\n"
  assert_eq(@core.create(record, "", "", "test", "todo"), exhausted)
  assert_eq(@core.rename(record, "", "", "alice@1", "Renamed"), exhausted)
  assert_eq(@core.move_card(record, "", "", "alice@1", "doing"), exhausted)
  assert_eq(@core.add_tag(record, "", "", "alice@1", "n"), exhausted)
  assert_eq(@core.remove_tag(record, "", "", "alice@1", "t"), exhausted)
  assert_eq(@core.delete(record, "", "", "alice@1"), exhausted)
  // One below the largest clock: one write goes through, with the largest
  // time in its id; the record it produced restores and refuses the next one.
  let first = @core.create(g04c_sdk_record("9223372036854775806"), "", "", "Last", "todo")
  assert_true(first.has_prefix("ok\ncard alice@9223372036854775807\n"))
  let parsed = parse_ok(first)
  assert_true(parsed.record.contains("writer alice\nclock 9223372036854775807\n"))
  assert_true(parsed.progress.contains("progress alice 9223372036854775807\n"))
  assert_eq(@core.create(parsed.record, parsed.progress, parsed.history, "Over", "todo"), exhausted)
  assert_eq(@core.add_tag(parsed.record, parsed.progress, parsed.history, "alice@1", "n"), exhausted)
  assert_eq(
    @core.render(parsed.record),
    "todo\talice@1\tCard\tt\ntodo\talice@9223372036854775807\tLast\t",
  )
}

///|
test "G04-C: a tag counter at the largest Int64 refuses one more tag by name and leaves the other writes alone" {
  let counted = g04c_sdk_record("2").replace(
    old="tagcount alice 1\n",
    new="tagcount alice 9223372036854775807\n",
  )
  assert_eq(
    @core.add_tag(counted, "", "", "alice@1", "n"),
    "error tag counter exhausted: this writer's tag counter is at the largest Int64\n",
  )
  let renamed = @core.rename(counted, "", "", "alice@1", "Renamed")
  assert_true(renamed.has_prefix("ok\n"))
  let parsed = parse_ok(renamed)
  assert_eq(@core.render(parsed.record), "todo\talice@1\tRenamed\tt")
  assert_false(parsed.record.contains("#-"))
}
