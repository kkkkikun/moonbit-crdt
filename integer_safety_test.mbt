// Integer parsing and the logical clock (G04-C).
//
// Every number a persisted or synced text carries is a non-negative Int64:
// a value outside that range — negative, beyond the maximum, or a digit string
// with no Int64 meaning — is refused as malformed instead of wrapping around.
// A session whose clock is at the maximum still reads and exports, but cannot
// write: the write fails and nothing changes.  The assertions name the id,
// field, error and state that must come out, never only that two replicas agree.

///|
fn g04c_snapshot() -> String {
  "moonbit-crdt-board-snapshot\nversion 1\ndoc g04c\nclock 2\ncard A@1\ntitle 1 0 A Card\ncolumn 1 0 A todo\ntaglive t A#0\ntagcount A 1\nend\n"
}

///|
fn g04c_empty_snapshot() -> String {
  "moonbit-crdt-board-snapshot\nversion 1\ndoc g04c\nclock 0\nend\n"
}

///|
fn g04c_record(clock : String) -> String {
  "moonbit-crdt-board-local\nversion 1\nwriter A\nclock " + clock +
  "\nsnapshot\n" +
  g04c_snapshot()
}

///|
fn g04c_empty_record(clock : String) -> String {
  "moonbit-crdt-board-local\nversion 1\nwriter A\nclock " + clock +
  "\nsnapshot\n" +
  g04c_empty_snapshot()
}

///|
fn g04c_restored(text : String) -> @moonbit-crdt.Session raise Error {
  match @moonbit-crdt.decode_local(text) {
    @moonbit-crdt.LocalResult::Restored(saved) => @moonbit-crdt.Session::restore(saved)
    @moonbit-crdt.LocalResult::LocalFailed(e) =>
      fail("the record must decode, got: \{e.message()}")
  }
}

///|
fn g04c_start() -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g04c"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
}

///|
/// Everything a session persists or sends: the local record, the exchange
/// snapshot, the change log, the progress report and the user's view.
struct G04cState {
  record : String
  snapshot : String
  history : String
  request : String
  view : String
}

///|
fn g04c_state(s : @moonbit-crdt.Session) -> G04cState {
  G04cState::{
    record: s.save_local(),
    snapshot: s.export_snapshot(),
    history: s.export_history(),
    request: s.sync_request(),
    view: s.view().render(),
  }
}

///|
/// Empty when every persisted artifact is as it was in `before`, else the
/// name of the first artifact that differs.
fn g04c_difference(before : G04cState, s : @moonbit-crdt.Session) -> String {
  let after = g04c_state(s)
  if after.record != before.record {
    return "the local record changed"
  }
  if after.snapshot != before.snapshot {
    return "the exchange snapshot changed"
  }
  if after.history != before.history {
    return "the change log changed"
  }
  if after.request != before.request {
    return "the progress report changed"
  }
  if after.view != before.view {
    return "the view changed"
  }
  ""
}

///|
/// The numbers no field may hold: negative (the Int64 minimum and its
/// neighbours among them), one past the maximum, and digit strings too long
/// or too large to be an Int64 at all.
fn g04c_out_of_range() -> Array[String] {
  [
    "-1",
    "-9223372036854775807",
    "-9223372036854775808",
    "-9223372036854775809",
    "9223372036854775808",
    "18446744073709551617",
    "9999999999999999999",
    "1234567890123456789012345678901234567890",
  ]
}

///|
test "G04-C: a local record's clock is read exactly from 0 to the Int64 maximum, and any other number is refused as malformed" {
  let accepted = [
    ("0", 2L),
    ("1", 2L),
    ("9007199254740991", 9007199254740991L),
    ("9007199254740992", 9007199254740992L),
    ("9223372036854775806", 9223372036854775806L),
    ("9223372036854775807", 9223372036854775807L),
  ]
  for entry in accepted.iter() {
    let (text, clock) = entry
    let session = g04c_restored(g04c_record(text))
    assert_eq(session.writer(), "A")
    // The board's own hint (2) wins while the record's clock is smaller.
    assert_eq(session.clock(), clock)
  }
  for text in g04c_out_of_range().iter() {
    let outcome = @moonbit-crdt.decode_local(g04c_record(text))
    if outcome.record() is Some(_) {
      fail("the clock \{text} was accepted")
    }
    assert_eq(outcome.error_message(), "snapshot is truncated or malformed")
  }
}

///|
test "G04-C: at the largest clock a session reads and exports, and every write fails leaving every stored artifact as it was" {
  let s = g04c_restored(g04c_record("9223372036854775807"))
  assert_eq(s.clock(), 9223372036854775807L)
  assert_eq(s.view().render(), "todo\tA@1\tCard\tt")
  let before = g04c_state(s)
  assert_true(before.record.contains("clock 9223372036854775807\n"))
  assert_eq(s.create_card("New", "todo"), "")
  assert_false(s.rename_card("A@1", "Renamed"))
  assert_false(s.move_card("A@1", "doing"))
  assert_false(s.add_tag("A@1", "n"))
  assert_false(s.remove_tag("A@1", "t"))
  assert_false(s.delete_card("A@1"))
  assert_eq(g04c_difference(before, s), "")
  // A second attempt fails the same way, and the record exported after the
  // failures restores to the same read-only session.
  assert_eq(s.create_card("Again", "todo"), "")
  assert_eq(s.save_local(), before.record)
  let again = g04c_restored(s.save_local())
  assert_eq(again.clock(), 9223372036854775807L)
  assert_eq(again.view().render(), "todo\tA@1\tCard\tt")
  assert_eq(again.create_card("Third", "todo"), "")
}

///|
test "G04-C: one below the largest clock allows exactly one more write, whose id carries the largest time" {
  let s = g04c_restored(g04c_record("9223372036854775806"))
  assert_eq(s.create_card("Last", "todo"), "A@9223372036854775807")
  assert_eq(s.clock(), 9223372036854775807L)
  let before = g04c_state(s)
  assert_eq(s.create_card("Over", "todo"), "")
  assert_false(s.rename_card("A@9223372036854775807", "Renamed"))
  assert_eq(g04c_difference(before, s), "")
  let again = g04c_restored(s.save_local())
  assert_eq(
    again.view().render(),
    "todo\tA@1\tCard\tt\ntodo\tA@9223372036854775807\tLast\t",
  )
}

///|
test "G04-C: clocks at 0 and around 2^53 save, restart and continue without losing a digit" {
  let cases = [
    ("0", "A@1", "A@2"),
    ("9007199254740991", "A@9007199254740992", "A@9007199254740993"),
    ("9007199254740992", "A@9007199254740993", "A@9007199254740994"),
  ]
  for entry in cases.iter() {
    let (clock, first, second) = entry
    let s = g04c_restored(g04c_empty_record(clock))
    assert_eq(s.create_card("One", "todo"), first)
    let saved = s.save_local()
    let time = first[2:].to_owned()
    assert_true(saved.contains("writer A\nclock " + time + "\n"))
    assert_true(saved.contains("card " + first + "\ntitle " + time + " 0 A One\n"))
    let again = g04c_restored(saved)
    assert_eq(again.writer(), "A")
    assert_eq(again.create_card("Two", "todo"), second)
  }
}

///|
test "G04-C: a sync request whose watermark is negative, beyond Int64 or absurdly long is a bad request and leaves the responder alone" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  ignore(a.create_card("Two", "todo"))
  let before = g04c_state(a)
  for text in g04c_out_of_range().iter() {
    let request = "moonboard-sync-request-v1\ndoc g04c\nhave A " + text + "\nend\n"
    assert_eq(a.answer_sync(request), "moonboard-sync-reply-v1\nerror bad-request\nend\n")
    assert_eq(a.sync_decision(request).label(), "invalid")
  }
  assert_eq(g04c_difference(before, a), "")
  // Watermarks inside the range keep their meaning, the largest one included.
  let full = a.answer_sync("moonboard-sync-request-v1\ndoc g04c\nhave A 0\nend\n")
  assert_true(full.contains("fallback 1\n"))
  let one = a.answer_sync("moonboard-sync-request-v1\ndoc g04c\nhave A 1\nend\n")
  assert_true(one.contains("fallback 0\n"))
  assert_eq(one.split("change ").count() - 1, 1)
  let all = a.answer_sync(
    "moonboard-sync-request-v1\ndoc g04c\nhave A 9223372036854775807\nend\n",
  )
  assert_false(all.contains("error"))
  assert_true(all.contains("fallback 0\n"))
  assert_eq(all.split("change ").count() - 1, 0)
}

///|
test "G04-C: a reply whose clock, fallback flag or barrier entry is out of range is a bad reply; the largest clock is applied and then stops local writes" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  let before = g04c_state(a)
  let malformed = a.apply_sync_reply("not a reply").error_message()
  let v1 = ["clock -1", "clock 9223372036854775808", "clock 18446744073709551617", "fallback -1"]
  for line in v1.iter() {
    let reply = "moonboard-sync-reply-v1\ndoc g04c\nwriter B\n" + line + "\nend\n"
    let outcome = a.apply_sync_reply(reply)
    assert_false(outcome.is_ok())
    assert_eq(outcome.error_message(), malformed)
  }
  let v2 = ["compact B -1", "compact B 9223372036854775808"]
  for line in v2.iter() {
    let reply = "moonboard-sync-reply-v2\ndoc g04c\nwriter B\nclock 1\nfallback 0\n" +
      line +
      "\nend\n"
    let outcome = a.apply_sync_reply(reply)
    assert_false(outcome.is_ok())
    assert_eq(outcome.error_message(), malformed)
  }
  assert_eq(g04c_difference(before, a), "")
  let largest = "moonboard-sync-reply-v1\ndoc g04c\nwriter B\nclock 9223372036854775807\nfallback 0\nend\n"
  assert_true(a.apply_sync_reply(largest).is_ok())
  assert_eq(a.clock(), 9223372036854775807L)
  let at_max = g04c_state(a)
  assert_eq(a.create_card("New", "todo"), "")
  assert_false(a.delete_card("A@1"))
  assert_eq(g04c_difference(at_max, a), "")
}

///|
/// A v2 snapshot with one card, one tombstone and one barrier entry, every
/// number given as text so a test can put one bad value in one slot.
fn g04c_v2_snapshot(
  clock : String,
  tomb : String,
  barrier : String,
  time : String,
  count : String,
) -> String {
  "moonbit-crdt-board-snapshot\nversion 2\ndoc g04c\nclock " + clock +
  "\ndel X B " + tomb + "\ncompact B " + barrier + "\ncard C@2\ntitle " + time +
  " 0 C Card\ncolumn " + time + " 0 C todo\ntaglive t C#0\ntagcount C " + count + "\nend\n"
}

///|
test "G04-C: an imported snapshot with an out-of-range clock, tombstone, barrier entry, time or tag count is rejected and changes nothing" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  let before = g04c_state(a)
  let reader = g04c_start()
  assert_true(
    reader.receive_snapshot(g04c_v2_snapshot("2", "2", "0", "2", "1")).is_ok(),
  )
  let malformed = "snapshot is truncated or malformed"
  for bad in g04c_out_of_range().iter() {
    let variants = [
      g04c_v2_snapshot(bad, "2", "0", "2", "1"),
      g04c_v2_snapshot("2", bad, "0", "2", "1"),
      g04c_v2_snapshot("2", "2", bad, "2", "1"),
      g04c_v2_snapshot("2", "2", "0", bad, "1"),
      g04c_v2_snapshot("2", "2", "0", "2", bad),
    ]
    for text in variants.iter() {
      let outcome = a.receive_snapshot(text)
      assert_false(outcome.is_ok())
      assert_eq(outcome.error_message(), malformed)
    }
  }
  assert_eq(g04c_difference(before, a), "")
  // The largest values are legal: they merge, and the document clock they
  // carry leaves this writer at the maximum.
  let largest = "moonbit-crdt-board-snapshot\nversion 2\ndoc g04c\nclock 9223372036854775807\ndel X B 9223372036854775807\nend\n"
  assert_true(a.receive_snapshot(largest).is_ok())
  assert_eq(a.clock(), 9223372036854775807L)
  assert_false(a.view().render().contains("X@"))
  assert_eq(a.create_card("New", "todo"), "")
}

///|
test "G04-C: change-log lines with a negative or wrapped number are ignored, and a wrapped floor does not lower the floor" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  ignore(a.create_card("Two", "todo"))
  let full = a.export_history()
  let mut second = ""
  for line in full.split("\n").iter() {
    if line.has_prefix("change 2 ") {
      second = line[9:].to_owned()
    }
  }
  assert_true(second.length() > 0)
  // The second card's entry labelled with 2^64 + 1 used to wrap to sequence 1
  // and replace the first card's entry.
  let forged = "moonbit-crdt-change-log-v1\nwriter A\nchange 18446744073709551617 " + second + "\nend\n"
  a.import_history(forged)
  assert_eq(a.export_history(), full)
  let drops = "moonbit-crdt-change-log-v1\nwriter A\ndrop -1 ghost\ndrop 9223372036854775808 ghost\nend\n"
  a.import_history(drops)
  assert_eq(a.export_history(), full)
  // A floor of 2^64 + 1 used to wrap to 1 and lower a floor of 2.
  assert_eq(a.trim_history(2), 2)
  let trimmed = g04c_state(a)
  assert_true(trimmed.history.contains("floor 2\n"))
  a.import_history("moonbit-crdt-change-log-v1\nwriter A\nfloor 18446744073709551617\nend\n")
  a.import_history("moonbit-crdt-change-log-v1\nwriter A\nfloor -1\nlost -1\nend\n")
  assert_eq(g04c_difference(trimmed, a), "")
}

///|
test "G04-C: a negative barrier entry and a negative confirmed progress are refused; a negative progress note is ignored" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  let before = g04c_state(a)
  let barrier : Map[String, Int64] = Map([])
  barrier.set("A", -1L)
  let outcome = a.compact(barrier)
  assert_false(outcome.is_ok())
  assert_eq(g04c_difference(before, a), "")
  a.note_progress("B", -7L)
  assert_eq(a.synced_through("B"), 0L)
  let applied : Map[String, Int64] = Map([])
  applied.set("A", -1L)
  let confirmation = @moonbit-crdt.MemberConfirmation::new(
    "A",
    @moonbit-crdt.AdapterCapability::CompactionCapable,
    applied,
  )
  let certification = a.certify_compaction([confirmation])
  assert_false(certification.is_authorized())
  assert_eq(certification.barrier().length(), 0)
  assert_eq(g04c_difference(before, a), "")
}

///|
test "G04-C: a tag counter at the Int64 maximum refuses one more tag instead of wrapping to a negative dot" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  assert_true(a.add_tag("A@1", "t"))
  let text = a.save_local().replace(old="tagcount A 1\n", new="tagcount A 9223372036854775807\n")
  let s = g04c_restored(text)
  let before = g04c_state(s)
  assert_false(s.add_tag("A@1", "n"))
  assert_eq(g04c_difference(before, s), "")
  assert_false(s.save_local().contains("#-"))
  // One below the maximum allows one more tag and then refuses.
  let near = g04c_restored(
    a.save_local().replace(old="tagcount A 1\n", new="tagcount A 9223372036854775806\n"),
  )
  assert_true(near.add_tag("A@1", "n"))
  assert_true(near.save_local().contains("A#9223372036854775806"))
  let after = g04c_state(near)
  assert_false(near.add_tag("A@1", "o"))
  assert_eq(g04c_difference(after, near), "")
  assert_false(near.save_local().contains("#-"))
}

///|
test "G04-C: a session built with a negative clock does not write negative times" {
  let s = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g04c").with_clock_hint(-9L),
    @moonbit-crdt.ReplicaIdentity::new("N", -5L),
  )
  assert_eq(s.create_card("Negative", "todo"), "")
  assert_eq(s.view().render(), "")
}

///|
test "G04-C: the replay engine refuses a start clock that is negative, beyond Int64 or absurdly long" {
  let good = "moonboard-trace-v1\ndoc\tg04c\nstart\tA\t0\ncreate\tA\tCard 1\ttodo\n"
  assert_true(@moonbit-crdt.replay_trace(good).contains("A@1\tCard 1"))
  for text in g04c_out_of_range().iter() {
    let trace = "moonboard-trace-v1\ndoc\tg04c\nstart\tA\t" + text + "\ncreate\tA\tCard 1\ttodo\n"
    assert_eq(@moonbit-crdt.replay_trace(trace), "error\t2\tbad-clock")
  }
  // The largest clock starts a replica that cannot create a card: the
  // replay stops with the code every refused write has, naming the event.
  for version in ["moonboard-trace-v1", "moonboard-trace-v2"].iter() {
    let at_max = version +
      "\ndoc\tg04c\nstart\tA\t9223372036854775807\ncreate\tA\tCard 1\ttodo\n"
    assert_eq(@moonbit-crdt.replay_trace(at_max), "error\t3\top-rejected")
    // One below: the largest time is issued once, and the next write is
    // refused the same way.
    let last = version +
      "\ndoc\tg04c\nstart\tA\t9223372036854775806\ncreate\tA\tCard 1\ttodo\nrename\tA\tA@9223372036854775807\tRenamed\n"
    assert_eq(@moonbit-crdt.replay_trace(last), "error\t4\top-rejected")
  }
}

///|
test "G04-C: the checked writes name the refusal, and the unchecked ones turn it into an empty id or false" {
  let exhausted = @moonbit-crdt.WriteRefusal::ClockExhausted
  let missing = @moonbit-crdt.WriteRefusal::MissingCard
  let s = g04c_restored(g04c_record("9223372036854775807"))
  let before = g04c_state(s)
  assert_eq(s.try_create_card("New", "todo"), Err(exhausted))
  assert_eq(s.try_rename_card("A@1", "Renamed"), Err(exhausted))
  assert_eq(s.try_move_card("A@1", "doing"), Err(exhausted))
  assert_eq(s.try_add_tag("A@1", "n"), Err(exhausted))
  assert_eq(s.try_remove_tag("A@1", "t"), Err(exhausted))
  assert_eq(s.try_delete_card("A@1"), Err(exhausted))
  assert_eq(s.try_rename_card("ghost", "Renamed"), Err(missing))
  assert_eq(s.try_delete_card("ghost"), Err(missing))
  assert_eq(exhausted.message(), "clock exhausted: the logical clock is at the largest Int64 and this writer has no later time")
  assert_eq(g04c_difference(before, s), "")
  // The unchecked writes report the same refusals their own way.
  assert_eq(s.create_card("New", "todo"), "")
  assert_false(s.add_tag("A@1", "n"))
  assert_false(s.delete_card("A@1"))
  assert_false(s.rename_card("ghost", "Renamed"))
  assert_eq(g04c_difference(before, s), "")
}

///|
test "G04-C: the checked writes succeed where a time exists and say missing, deleted, invalid clock or exhausted tag counter elsewhere" {
  let s = g04c_restored(g04c_record("2"))
  assert_eq(s.try_create_card("New", "doing"), Ok("A@3"))
  assert_eq(s.try_rename_card("A@1", "Renamed"), Ok(()))
  assert_eq(s.try_move_card("A@1", "doing"), Ok(()))
  assert_eq(s.try_add_tag("A@1", "n"), Ok(()))
  assert_eq(s.try_remove_tag("A@1", "t"), Ok(()))
  assert_eq(s.view().render(), "doing\tA@1\tRenamed\tn\ndoing\tA@3\tNew\t")
  assert_eq(s.try_delete_card("A@3"), Ok(()))
  // Deleting a card that is already deleted is not a refusal.
  assert_eq(s.try_delete_card("A@3"), Ok(()))
  let deleted = @moonbit-crdt.WriteRefusal::DeletedCard
  assert_eq(s.try_rename_card("A@3", "Again"), Err(deleted))
  assert_eq(s.try_move_card("A@3", "todo"), Err(deleted))
  assert_eq(s.try_add_tag("A@3", "t"), Err(deleted))
  assert_eq(s.try_remove_tag("A@3", "t"), Err(deleted))
  assert_eq(s.try_rename_card("A@1", "Fine"), Ok(()))
  // Six writes: create, rename, move, add tag, remove tag, delete; then one more.
  assert_eq(s.clock(), 9L)
  // A negative clock is named as such.
  let negative = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("g04c").with_clock_hint(-9L),
    @moonbit-crdt.ReplicaIdentity::new("N", -5L),
  )
  let invalid = @moonbit-crdt.WriteRefusal::ClockInvalid
  assert_eq(negative.try_create_card("Negative", "todo"), Err(invalid))
  assert_eq(invalid.message(), "clock invalid: the logical clock is negative")
  // A tag counter at the maximum is named before any time is reserved.
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  assert_true(a.add_tag("A@1", "t"))
  let counted = g04c_restored(
    a.save_local().replace(old="tagcount A 1\n", new="tagcount A 9223372036854775807\n"),
  )
  let counter = @moonbit-crdt.WriteRefusal::CounterExhausted
  assert_eq(counted.try_add_tag("A@1", "n"), Err(counter))
  assert_eq(counted.clock(), 2L)
  assert_eq(counted.try_rename_card("A@1", "Renamed"), Ok(()))
  assert_eq(counter.message(), "tag counter exhausted: this writer's tag counter is at the largest Int64")
}

///|
test "G04-C: a negative barrier entry and a negative confirmed progress are refused with a reason" {
  let a = g04c_start()
  ignore(a.create_card("One", "todo"))
  let barrier : Map[String, Int64] = Map([])
  barrier.set("A", -1L)
  assert_eq(
    a.compact(barrier).refusal_reason(),
    "compaction barrier must not be negative for A",
  )
  let applied : Map[String, Int64] = Map([])
  applied.set("A", -1L)
  let certification = a.certify_compaction([
    @moonbit-crdt.MemberConfirmation::new(
      "B",
      @moonbit-crdt.AdapterCapability::CompactionCapable,
      applied,
    ),
  ])
  assert_eq(
    certification.refusal_reason(),
    "member B reported a negative progress for writer A",
  )
  // The same confirmation with the progress at 0 is a valid report: it
  // authorizes an empty barrier, because the member has applied nothing.
  applied.set("A", 0L)
  assert_true(
    a.certify_compaction([
      @moonbit-crdt.MemberConfirmation::new(
        "B",
        @moonbit-crdt.AdapterCapability::CompactionCapable,
        applied,
      ),
    ]).is_authorized(),
  )
}
