// SDK core tests (S4-1).  White-box over the record/progress/history
// string contract: mutations, envelopes, convergence and failure modes.

///|
fn lines_of(text : String) -> Array[String] {
  let out = []
  for line in text.split("\n").iter() {
    out.push(line.to_owned())
  }
  out
}

///|
fn fields_of(line : String) -> Array[String] {
  let out = []
  for part in line.split(" ").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
struct Parsed {
  record : String
  progress : String
  history : String
  card : String
}

///|
/// Parses an `ok` envelope.  A malformed envelope yields an empty struct;
/// tests assert on the fields they expect to be present.
fn parse_ok(text : String) -> Parsed {
  let lines = lines_of(text)
  let empty = Parsed::{ record: "", progress: "", history: "", card: "" }
  if lines.length() == 0 || lines[0] != "ok" {
    return empty
  }
  let mut i = 1
  let progress_lines = []
  let mut history = ""
  let mut card = ""
  while i < lines.length() && lines[i] != "record" {
    let fields = fields_of(lines[i])
    let part0 = fields[0]
    if part0 == "progress" {
      progress_lines.push(lines[i])
    } else if part0 == "history" && fields.length() == 2 {
      history = fields[1]
    } else if part0 == "card" && fields.length() == 2 {
      card = fields[1]
    }
    i = i + 1
  }
  if i >= lines.length() {
    return empty
  }
  let record_lines = []
  let mut j = i + 1
  while j < lines.length() {
    record_lines.push(lines[j])
    j = j + 1
  }
  Parsed::{
    record: @moonbit-crdt.join_with(record_lines, "\n"),
    progress: if progress_lines.length() > 0 {
      @moonbit-crdt.join_with(progress_lines, "\n") + "\n"
    } else {
      ""
    },
    history: history,
    card: card,
  }
}

///|
test "S4-1: a new session renders empty and create returns the card id" {
  let record = @core.new_session("sdk-doc", "alice")
  assert_eq(@core.render(record), "")
  assert_eq(@core.card_count(record), 0)
  let parsed = parse_ok(@core.create(record, "", "", "Hello", "todo"))
  assert_eq(parsed.card, "alice@1")
  assert_true(parsed.progress.contains("progress alice 1"))
  assert_true(parsed.history != "")
  assert_true(@core.render(parsed.record).contains("Hello"))
  assert_eq(@core.card_count(parsed.record), 1)
}

///|
test "S4-1: mutations round-trip through the record envelope" {
  let record0 = @core.new_session("sdk-doc", "alice")
  let env1 = parse_ok(@core.create(record0, "", "", "First", "todo"))
  let env2 = parse_ok(@core.create(env1.record, env1.progress, env1.history, "Second", "todo"))
  assert_eq(env2.card, "alice@2")
  let env3 = parse_ok(@core.rename(env2.record, env2.progress, env2.history, "alice@1", "First!"))
  assert_true(@core.render(env3.record).contains("First!"))
  let env4 = parse_ok(@core.move_card(env3.record, env3.progress, env3.history, "alice@1", "doing"))
  assert_true(@core.render(env4.record).contains("doing\talice@1\tFirst!"))
  let env5 = parse_ok(@core.add_tag(env4.record, env4.progress, env4.history, "alice@1", "urgent"))
  assert_true(@core.render(env5.record).contains("urgent"))
  let env6 = parse_ok(@core.remove_tag(env5.record, env5.progress, env5.history, "alice@1", "urgent"))
  assert_false(@core.render(env6.record).contains("urgent"))
  let env7 = parse_ok(@core.delete(env6.record, env6.progress, env6.history, "alice@2"))
  let view7 = @core.render(env7.record)
  assert_false(view7.contains("Second"))
  assert_eq(@core.card_count(env7.record), 1)
  let noop = parse_ok(@core.rename(env7.record, env7.progress, env7.history, "nobody@9", "X"))
  assert_eq(@core.render(noop.record), view7)
}

///|
test "S4-1: two replicas converge through v2 sync envelopes" {
  let rec_a0 = @core.new_session("sdk-doc", "alice")
  let a1 = parse_ok(@core.create(rec_a0, "", "", "Draft", "todo"))
  let rec_b0 = @core.new_session("sdk-doc", "bob")

  // Bob bootstraps from Alice's one-card board: full fallback.
  let boot_reply = @core.sync_answer(a1.record, a1.progress, a1.history, @core.sync_request(rec_b0, ""))
  assert_true(boot_reply.contains("moonboard-sync-reply-v2"))
  assert_true(boot_reply.contains("fallback 1"))
  let b1 = parse_ok(@core.sync_apply(rec_b0, "", boot_reply))
  assert_true(b1.progress.contains("progress alice 1"))
  assert_true(@core.render(b1.record).contains("Draft"))

  // Alice renames; Bob adds his own card and pulls Alice incrementally.
  let a2 = parse_ok(@core.rename(a1.record, a1.progress, a1.history, "alice@1", "Final"))
  let b2 = parse_ok(@core.create(b1.record, b1.progress, b1.history, "From Bob", "todo"))
  assert_eq(b2.card, "bob@2")
  let pull = @core.sync_answer(a2.record, a2.progress, a2.history, @core.sync_request(b2.record, b2.progress))
  assert_true(pull.contains("fallback 0"))
  assert_true(pull.contains("change "))
  let b3 = parse_ok(@core.sync_apply(b2.record, b2.progress, pull))
  assert_true(@core.render(b3.record).contains("Final"))

  // Alice pulls Bob back: she has never seen bob, so full fallback.
  let back = @core.sync_answer(b3.record, b3.progress, b3.history, @core.sync_request(a2.record, a2.progress))
  assert_true(back.contains("fallback 1"))
  let a3 = parse_ok(@core.sync_apply(a2.record, a2.progress, back))

  assert_eq(@core.render(a3.record), @core.render(b3.record))
  assert_eq(@core.card_count(a3.record), 2)
  assert_eq(@core.card_count(b3.record), 2)
  assert_eq(@core.snapshot(a3.record), @core.snapshot(b3.record))
}

///|
test "S4-1: the history payload decides incremental vs full fallback" {
  let rec0 = @core.new_session("sdk-doc", "alice")
  let a1 = parse_ok(@core.create(rec0, "", "", "A", "todo"))
  // Bob bootstraps from Alice's first change: he has seen alice@1.
  let rec_b0 = @core.new_session("sdk-doc", "bob")
  let boot = @core.sync_answer(a1.record, a1.progress, a1.history, @core.sync_request(rec_b0, ""))
  let b1 = parse_ok(@core.sync_apply(rec_b0, "", boot))
  let a2 = parse_ok(@core.rename(a1.record, a1.progress, a1.history, "alice@1", "A!"))
  let request = @core.sync_request(b1.record, b1.progress)
  // With the retained log the responder has one change past alice@1: incremental.
  let with_hist = @core.sync_answer(a2.record, a2.progress, a2.history, request)
  assert_true(with_hist.contains("fallback 0"))
  // Without it the rebuilt session has an empty log: forced full snapshot.
  let without_hist = @core.sync_answer(a2.record, a2.progress, "", request)
  assert_true(without_hist.contains("fallback 1"))
}

///|
test "S4-1: undecodable records fail loudly with an error envelope" {
  let create_env = @core.create("garbage", "", "", "X", "todo")
  assert_eq(lines_of(create_env)[0], "error undecodable record")
  assert_eq(lines_of(@core.sync_apply("garbage", "", "moonboard-sync-reply-v2\n"))[0], "error undecodable record")
  assert_eq(@core.render("garbage"), "")
  assert_eq(@core.card_count("garbage"), 0)
  assert_eq(@core.snapshot("garbage"), "")
  assert_eq(@core.sync_request("garbage", ""), "")
  assert_eq(@core.sync_answer("garbage", "", "", ""), "")
}

///|
test "S4-1: a rejected sync reply leaves the record untouched" {
  let record = @core.new_session("sdk-doc", "alice")
  let before = @core.snapshot(record)
  let result = @core.sync_apply(record, "", "not a sync reply")
  assert_eq(lines_of(result)[0], "error bad sync reply")
  assert_eq(@core.snapshot(record), before)
}
