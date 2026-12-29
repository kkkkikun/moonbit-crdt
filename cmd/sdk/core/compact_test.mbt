// G04: the certified-compaction contract over the SDK triple.  These tests
// are the MoonBit calling example for `cmd/sdk/core/compact.mbt`: every step
// goes through the public SDK functions and the envelopes a JavaScript
// caller sees, and asserts on concrete fields, barrier numbers, report lines
// and byte-identical state after a refusal.

///|
/// One SDK "device": the stored triple.
struct Dev {
  mut record : String
  mut progress : String
  mut history : String
}

///|
struct G04Envelope {
  ok : Bool
  first : String
  mut record : String
  mut progress : String
  mut history : String
  mut card : String
  mut tombstones : Int
  mut log_entries : Int
  mut dropped : Int
  mut fallback : Int
  mut regressed : Int
  ///| The `barrier <writer> <seq>` lines a `certifyAndCompact` ran under.
  mut barrier : String
}

///|
/// Decimal digits only; anything else is -1, which no envelope line uses.
fn g04_int(text : String) -> Int {
  let units = text.code_units()
  if units.length() == 0 {
    return -1
  }
  let mut value = 0
  for unit in units {
    if unit < 48 || unit > 57 {
      return -1
    }
    value = value * 10 + (unit.to_int() - 48)
  }
  value
}

///|
/// Parses every envelope the SDK returns: mutation envelopes (with their
/// optional `card`, `report`, `barrier` and `dropped` lines), the apply
/// report and the plain `error <reason>` line.
fn g04_parse(text : String) -> G04Envelope {
  let lines = []
  for line in text.split("\n").iter() {
    lines.push(line.to_owned())
  }
  let env = G04Envelope::{
    ok: lines.length() > 0 && lines[0] == "ok",
    first: if lines.length() > 0 { lines[0] } else { "" },
    record: "",
    progress: "",
    history: "",
    card: "",
    tombstones: -1,
    log_entries: -1,
    dropped: -1,
    fallback: -1,
    regressed: -1,
    barrier: "",
  }
  let progress_lines = []
  let barrier_lines = []
  let mut i = 1
  while i < lines.length() && lines[i] != "record" {
    let fields = fields_of(lines[i])
    if fields.length() > 0 {
      match fields[0] {
        "progress" => progress_lines.push(lines[i])
        "barrier" => barrier_lines.push(lines[i])
        "history" => env.history = fields[1]
        "card" => env.card = fields[1]
        "report" => {
          env.tombstones = g04_int(fields[2])
          env.log_entries = g04_int(fields[4])
        }
        "dropped" => env.dropped = g04_int(fields[1])
        "fallback" => env.fallback = g04_int(fields[1])
        "regressed" => env.regressed = g04_int(fields[1])
        _ => ()
      }
    }
    i = i + 1
  }
  env.progress = if progress_lines.length() > 0 {
    @moonbit-crdt.join_with(progress_lines, "\n") + "\n"
  } else {
    ""
  }
  env.barrier = @moonbit-crdt.join_with(barrier_lines, "\n")
  let record_lines = []
  let mut j = i + 1
  while j < lines.length() {
    record_lines.push(lines[j])
    j = j + 1
  }
  env.record = @moonbit-crdt.join_with(record_lines, "\n")
  env
}

///|
fn dev_new(doc : String, writer : String) -> Dev {
  Dev::{ record: @core.new_session(doc, writer), progress: "", history: "" }
}

///|
fn dev_take(d : Dev, envelope : G04Envelope) -> Unit {
  d.record = envelope.record
  d.progress = envelope.progress
  if envelope.history != "" {
    d.history = envelope.history
  }
}

///|
fn dev_create(d : Dev, title : String) -> String raise Error {
  let env = g04_parse(@core.create(d.record, d.progress, d.history, title, "todo"))
  assert_true(env.ok)
  dev_take(d, env)
  env.card
}

///|
fn dev_rename(d : Dev, id : String, title : String) -> Unit raise Error {
  let env = g04_parse(@core.rename(d.record, d.progress, d.history, id, title))
  assert_true(env.ok)
  dev_take(d, env)
}

///|
fn dev_move(d : Dev, id : String, column : String) -> Unit raise Error {
  let env = g04_parse(
    @core.move_card(d.record, d.progress, d.history, id, column),
  )
  assert_true(env.ok)
  dev_take(d, env)
}

///|
fn dev_delete(d : Dev, id : String) -> Unit raise Error {
  let env = g04_parse(@core.delete(d.record, d.progress, d.history, id))
  assert_true(env.ok)
  dev_take(d, env)
}

///|
/// `puller` applies one reply; the stored change log is the caller's and is
/// kept, exactly as the 0.2.0 `Session.applySync` wrapper does.
fn dev_apply(puller : Dev, reply : String) -> Unit raise Error {
  let env = g04_parse(@core.sync_apply(puller.record, puller.progress, reply))
  assert_true(env.ok)
  dev_take(puller, env)
}

///|
fn dev_request(d : Dev) -> String {
  @core.sync_request(d.record, d.progress)
}

///|
/// `puller` pulls from `answerer` with the reply version the 0.2.0 SDK uses.
fn dev_pull(puller : Dev, answerer : Dev) -> Unit raise Error {
  dev_apply(
    puller,
    @core.sync_answer(answerer.record, answerer.progress, answerer.history, dev_request(puller)),
  )
}

///|
fn dev_pair(a : Dev, b : Dev) -> Unit raise Error {
  dev_pull(a, b)
  dev_pull(b, a)
}

///|
fn dev_view(d : Dev) -> String {
  @core.render(d.record)
}

///|
fn dev_writer(d : Dev) -> String {
  fields_of(lines_of(@core.diagnostics(d.record, d.progress, d.history))[0])[1]
}

///|
fn dev_report(d : Dev, capability : String) -> String {
  @core.device_report(d.record, d.progress, capability)
}

///|
struct G04SdkWorld {
  a : Dev
  b : Dev
  c : Dev
  x : String
  y : String
  w : String
  backup : String
  b_before_delete : String
}

///|
fn g04_sdk_world() -> G04SdkWorld raise Error {
  let a = dev_new("g04", "A")
  let b = dev_new("g04", "B")
  let c = dev_new("g04", "C")
  let x = dev_create(a, "X")
  dev_pair(a, b)
  dev_pair(a, c)
  let y = dev_create(b, "Y")
  dev_pair(a, b)
  dev_pair(b, c)
  let w = dev_create(c, "W")
  dev_pair(a, c)
  dev_pair(b, c)
  let backup = @core.snapshot_v2(c.record)
  let b_before_delete = dev_report(b, "v2")
  dev_delete(a, x)
  dev_pair(a, b)
  dev_pair(a, c)
  assert_eq(dev_view(a), "todo\t" + y + "\tY\t\ntodo\t" + w + "\tW\t")
  assert_eq(@core.diagnostics(a.record, a.progress, a.history).contains("tombstones 1"), true)
  G04SdkWorld::{
    a: a,
    b: b,
    c: c,
    x: x,
    y: y,
    w: w,
    backup: backup,
    b_before_delete: b_before_delete,
  }
}

///|
fn g04_sdk_roster(world : G04SdkWorld) -> String {
  dev_report(world.a, "v2") + dev_report(world.b, "v2") + dev_report(world.c, "v2")
}

///|
fn barrier_of(certified : String) -> String {
  let rest = []
  let mut first = true
  for line in certified.split("\n").iter() {
    if first {
      first = false
    } else {
      rest.push(line.to_owned())
    }
  }
  @moonbit-crdt.join_with(rest, "\n")
}

///|
test "G04: certify and compact reclaim a fully confirmed delete through the record envelope" {
  let world = g04_sdk_world()
  assert_eq(
    dev_report(world.b, "v2"),
    "member B v2\nprogress A 4\nprogress B 4\nprogress C 3\n",
  )
  let certified = @core.certify(world.a.record, world.a.progress, g04_sdk_roster(world))
  assert_eq(certified, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  let before = @core.snapshot_v2(world.a.record)
  assert_true(before.contains("del " + world.x + " A 4"))
  let compacted = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, barrier_of(certified)),
  )
  assert_true(compacted.ok)
  assert_eq(compacted.tombstones, 1)
  assert_eq(compacted.log_entries, 2)
  dev_take(world.a, compacted)
  // The tombstone is gone, the live cards and their fields are intact.
  assert_eq(dev_view(world.a), "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t")
  assert_eq(@core.card_count(world.a.record), 2)
  let after = @core.snapshot_v2(world.a.record)
  assert_true(!after.contains("del "))
  assert_true(after.contains("compact A 4"))
  assert_eq(
    @core.diagnostics(world.a.record, world.a.progress, world.a.history),
    "writer A\nclock 4\ntombstones 0\nhistory 0\n" +
    "progress A 4\nprogress B 2\nprogress C 3\n" +
    "barrier A 4\nbarrier B 2\nbarrier C 3\n",
  )
  // The stored record is a v2 local record, so a restart keeps the barrier.
  assert_true(world.a.record.contains("version 2"))
  assert_true(world.a.record.contains("compact A 4"))
  assert_eq(
    @core.diagnostics(world.a.record, world.a.progress, world.a.history).contains("barrier A 4"),
    true,
  )
}

///|
test "G04: a missing confirmation, a legacy or unknown adapter and bad text refuse without changing the triple" {
  let world = g04_sdk_world()
  let before = world.a.record
  let progress_before = world.a.progress
  let history_before = world.a.history
  let without_b = @core.certify(
    world.a.record,
    world.a.progress,
    dev_report(world.a, "v2") + dev_report(world.c, "v2"),
  )
  assert_true(without_b.has_prefix("refused no confirmation from writer B"))
  let legacy = @core.certify(
    world.a.record,
    world.a.progress,
    dev_report(world.a, "v2") +
    dev_report(world.b, "v1") +
    dev_report(world.c, "v2"),
  )
  assert_true(legacy.has_prefix("refused member B runs a v1 adapter"))
  let unknown = @core.certify(
    world.a.record,
    world.a.progress,
    dev_report(world.a, "v2") +
    dev_report(world.b, "unknown") +
    dev_report(world.c, "v2"),
  )
  assert_eq(unknown, "refused adapter capability unknown for member B")
  assert_true(
    @core.certify(world.a.record, world.a.progress, "").has_prefix("refused"),
  )
  assert_true(
    @core.certify(world.a.record, world.a.progress, "member A yes\nprogress A 4\n").has_prefix(
      "refused invalid roster",
    ),
  )
  assert_eq(
    @core.certify("garbage", "", ""),
    "refused undecodable record\n",
  )
  // Compacting under a barrier nobody certified, or one not reached, is an
  // error envelope and the triple is untouched.
  let garbage = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, "nonsense"),
  )
  assert_false(garbage.ok)
  assert_true(garbage.first.has_prefix("error invalid barrier text"))
  let not_reached = g04_parse(
    @core.compact(
      world.a.record, world.a.progress, world.a.history, "barrier C 99",
    ),
  )
  assert_false(not_reached.ok)
  assert_true(not_reached.first.has_prefix("error compaction barrier not satisfied for C"))
  // A forged roster cannot help: the barrier is recomputed from the reports.
  let forged = @core.certify(
    world.a.record,
    world.a.progress,
    "member B v2\nprogress A 99\nprogress B 2\nprogress C 3\n" +
    dev_report(world.c, "v2"),
  )
  assert_eq(forged, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  assert_eq(world.a.record, before)
  assert_eq(world.a.progress, progress_before)
  assert_eq(world.a.history, history_before)
  assert_eq(
    @core.diagnostics(world.a.record, world.a.progress, world.a.history).contains("tombstones 1"),
    true,
  )
  assert_true(dev_view(world.a) == "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t")
}

///|
test "G04: a stale confirmation keeps the tombstone and a later complete one reclaims it" {
  let world = g04_sdk_world()
  let certified = @core.certify(
    world.a.record,
    world.a.progress,
    dev_report(world.a, "v2") + world.b_before_delete + dev_report(world.c, "v2"),
  )
  assert_eq(certified, "authorized\nbarrier A 1\nbarrier B 2\nbarrier C 3")
  let kept = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, barrier_of(certified)),
  )
  assert_true(kept.ok)
  assert_eq(kept.tombstones, 0)
  assert_eq(kept.log_entries, 1)
  dev_take(world.a, kept)
  assert_true(@core.snapshot_v2(world.a.record).contains("del " + world.x + " A 4"))
  assert_false(dev_view(world.a).contains(world.x))
  // B caught up in the meantime: the next certification covers the delete.
  dev_pair(world.a, world.b)
  let again = @core.certify(world.a.record, world.a.progress, g04_sdk_roster(world))
  assert_eq(again, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  let reclaimed = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, barrier_of(again)),
  )
  assert_true(reclaimed.ok)
  assert_eq(reclaimed.tombstones, 1)
  dev_take(world.a, reclaimed)
  assert_true(!@core.snapshot_v2(world.a.record).contains("del "))
  assert_false(dev_view(world.a).contains(world.x))
}

///|
test "G04: syncAnswerFor degrades to the v1 reply for unknown or v1 peers and keeps v2 for verified ones" {
  let world = g04_sdk_world()
  let fresh = dev_new("g04", "L")
  let request = dev_request(fresh)
  let v1_unknown = @core.sync_answer_for(
    world.a.record, world.a.progress, world.a.history, request, "unknown",
  )
  assert_true(v1_unknown.has_prefix("moonboard-sync-reply-v1\n"))
  assert_true(!v1_unknown.contains("compact "))
  assert_eq(
    @core.sync_answer_for(
      world.a.record, world.a.progress, world.a.history, request, "v1",
    ),
    v1_unknown,
  )
  // Any unrecognised label is "unknown", never "capable".
  assert_eq(
    @core.sync_answer_for(
      world.a.record, world.a.progress, world.a.history, request, "sure",
    ),
    v1_unknown,
  )
  let v2 = @core.sync_answer_for(
    world.a.record, world.a.progress, world.a.history, request, "v2",
  )
  assert_true(v2.has_prefix("moonboard-sync-reply-v2\n"))
  assert_true(v2.contains("del%20" + world.x + "%20A%204"))
  // The 0.2.0 answerSync still answers v2, byte for byte.
  assert_eq(
    @core.sync_answer(world.a.record, world.a.progress, world.a.history, request),
    v2,
  )
  // The degraded path converges and the deleted card cannot come back.
  dev_apply(fresh, v1_unknown)
  assert_eq(dev_view(fresh), dev_view(world.a))
  assert_false(dev_view(fresh).contains(world.x))
  dev_rename(fresh, world.x, "late edit")
  assert_false(dev_view(fresh).contains("late edit"))
  dev_pair(world.a, fresh)
  assert_eq(dev_view(world.a), dev_view(fresh))
  assert_eq(@core.snapshot(world.a.record), @core.snapshot(fresh.record))
}

///|
test "G04: an old backup imported on a new device resets once, drops the deleted edit and returns to incremental" {
  let world = g04_sdk_world()
  let certified = @core.certify(world.a.record, world.a.progress, g04_sdk_roster(world))
  let compacted = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, barrier_of(certified)),
  )
  dev_take(world.a, compacted)
  assert_eq(compacted.tombstones, 1)
  dev_move(world.a, world.y, "done")
  // A new device imports the old backup: its own writer, the backup's cards.
  let d = dev_new("g04", "D")
  let imported = g04_parse(
    @core.import_snapshot(d.record, d.progress, d.history, world.backup),
  )
  assert_true(imported.ok)
  assert_eq(imported.dropped, 0)
  dev_take(d, imported)
  assert_eq(dev_writer(d), "D")
  assert_true(dev_view(d).contains("todo\t" + world.x + "\tX\t"))
  assert_false(dev_view(d).contains("done"))
  // Offline: it edits the deleted card and the live card, then "restarts".
  dev_rename(d, world.x, "X2")
  dev_rename(d, world.y, "Y2")
  assert_true(dev_view(d).contains("X2"))
  let restarted = Dev::{ record: d.record, progress: d.progress, history: d.history }
  assert_eq(dev_writer(restarted), "D")
  // First exchange: one full snapshot, a regression reset, one dropped edit.
  let first = @core.sync_answer(
    world.a.record, world.a.progress, world.a.history, dev_request(restarted),
  )
  assert_true(first.contains("fallback 1"))
  assert_true(first.contains("snapshot "))
  let report = g04_parse(
    @core.sync_apply_report(
      restarted.record, restarted.progress, restarted.history, first,
    ),
  )
  assert_true(report.ok)
  assert_eq(report.fallback, 1)
  assert_eq(report.regressed, 1)
  assert_eq(report.dropped, 1)
  dev_take(restarted, report)
  assert_eq(
    dev_view(restarted),
    "done\t" + world.y + "\tY2\t\ntodo\t" + world.w + "\tW\t",
  )
  assert_false(dev_view(restarted).contains(world.x))
  dev_rename(restarted, world.x, "still gone")
  assert_false(dev_view(restarted).contains("still gone"))
  // Second exchange: incremental, nothing regressed, nothing dropped.
  let second = @core.sync_answer(
    world.a.record, world.a.progress, world.a.history, dev_request(restarted),
  )
  assert_true(second.contains("fallback 0"))
  assert_false(second.contains("snapshot "))
  let again = g04_parse(
    @core.sync_apply_report(
      restarted.record, restarted.progress, restarted.history, second,
    ),
  )
  assert_true(again.ok)
  assert_eq(again.fallback, 0)
  assert_eq(again.regressed, 0)
  assert_eq(again.dropped, 0)
  dev_take(restarted, again)
  // The device keeps writing under its own identity and the edit reaches A.
  let created = dev_create(restarted, "From D")
  assert_eq(created, "D@6")
  dev_pull(world.a, restarted)
  assert_true(dev_view(world.a).contains("From D"))
  dev_pair(world.a, restarted)
  assert_eq(dev_view(world.a), dev_view(restarted))
  assert_eq(
    @core.snapshot_v2(world.a.record),
    @core.snapshot_v2(restarted.record),
  )
  assert_false(dev_view(world.a).contains(world.x))
  // A rejected reply is an error envelope and leaves the triple untouched.
  let before = restarted.record
  let rejected = g04_parse(
    @core.sync_apply_report(
      restarted.record, restarted.progress, restarted.history, "not a reply",
    ),
  )
  assert_false(rejected.ok)
  assert_eq(rejected.first, "error bad sync reply")
  assert_eq(restarted.record, before)
}

///|
test "G04: the restarted device keeps its identity and an imported backup writes under the new one" {
  let world = g04_sdk_world()
  // Same device: the stored triple restarts and the next time is new.
  let restarted = Dev::{
    record: world.a.record,
    progress: world.a.progress,
    history: world.a.history,
  }
  assert_eq(dev_writer(restarted), "A")
  assert_eq(dev_create(restarted, "After restart"), "A@5")
  assert_eq(dev_writer(restarted), "A")
  // New device from the backup: its own writer, strictly later times.
  let e = dev_new("g04", "E")
  let imported = g04_parse(
    @core.import_snapshot(e.record, e.progress, e.history, world.backup),
  )
  assert_true(imported.ok)
  dev_take(e, imported)
  assert_eq(dev_writer(e), "E")
  assert_eq(dev_create(e, "From the new device"), "E@4")
  // Another document is rejected and nothing changes.
  let before = e.record
  let other = g04_parse(
    @core.import_snapshot(e.record, e.progress, e.history, @core.snapshot_v2(dev_new("elsewhere", "Z").record)),
  )
  assert_false(other.ok)
  assert_true(other.first.has_prefix("error snapshot belongs to another document"))
  assert_eq(e.record, before)
  let garbage = g04_parse(
    @core.import_snapshot(e.record, e.progress, e.history, "not a snapshot"),
  )
  assert_false(garbage.ok)
  assert_eq(e.record, before)
  // Both keep writing after merges and each edit survives on both sides.
  dev_pair(restarted, e)
  dev_rename(e, world.w, "W renamed on E")
  dev_rename(restarted, world.y, "Y renamed on A")
  dev_pair(restarted, e)
  let view = dev_view(restarted)
  assert_true(view.contains("Y renamed on A"))
  assert_true(view.contains("W renamed on E"))
  assert_true(view.contains("After restart"))
  assert_true(view.contains("From the new device"))
  assert_eq(dev_view(e), view)
  assert_eq(@core.snapshot_v2(e.record), @core.snapshot_v2(restarted.record))
  assert_false(view.contains(world.x))
}

///|
test "G04: trimming the change log sends a lagging peer one full snapshot and keeps incremental for the rest" {
  let a = dev_new("g04-trim", "A")
  let _ = dev_create(a, "First")
  let _ = dev_create(a, "Second")
  let _ = dev_create(a, "Third")
  let b = dev_new("g04-trim", "B")
  dev_pair(a, b)
  let before = @core.snapshot_v2(a.record)
  let history_before = a.history
  let bad = g04_parse(@core.trim_history(a.record, a.progress, a.history, "x"))
  assert_false(bad.ok)
  assert_eq(bad.first, "error invalid history floor: expected a non-negative integer")
  assert_eq(a.history, history_before)
  // The peers confirmed A@2: entries up to it may go; tombstones are untouched.
  let trimmed = g04_parse(@core.trim_history(a.record, a.progress, a.history, "2"))
  assert_true(trimmed.ok)
  assert_eq(trimmed.tombstones, 0)
  assert_eq(trimmed.log_entries, 2)
  dev_take(a, trimmed)
  assert_eq(@core.snapshot_v2(a.record), before)
  assert_true(
    @core.diagnostics(a.record, a.progress, a.history).contains("history 1"),
  )
  let _ = dev_create(a, "Fourth")
  let lag_request = "moonboard-sync-request-v1\ndoc g04-trim\nhave A 1\nend\n"
  let behind = @core.sync_answer(a.record, a.progress, a.history, lag_request)
  assert_true(behind.contains("fallback 1"))
  assert_true(behind.contains("snapshot "))
  let caught_up = @core.sync_answer_for(
    a.record,
    a.progress,
    a.history,
    "moonboard-sync-request-v1\ndoc g04-trim\nhave A 3\nend\n",
    "v2",
  )
  assert_true(caught_up.contains("fallback 0"))
  assert_false(caught_up.contains("snapshot "))
  let reply = @core.sync_answer(a.record, a.progress, a.history, dev_request(b))
  assert_true(reply.contains("fallback 0"))
  assert_true(reply.contains("Fourth"))
  dev_apply(b, reply)
  assert_eq(dev_view(b), dev_view(a))
}

///|
/// G04-B: a number beyond `Int64` is invalid text for a roster, a barrier and
/// a history floor — it used to wrap around (2^64 + 4 read as 4).  Int64's
/// maximum is still valid, and a refusal leaves the triple untouched.
test "G04: a number beyond Int64 is refused instead of wrapping around" {
  let world = g04_sdk_world()
  let before = @core.snapshot_v2(world.a.record)
  let beyond = ["9223372036854775808", "18446744073709551620", "99999999999999999999"]
  for i = 0; i < beyond.length(); i = i + 1 {
    let roster = "member A v2\nprogress A " + beyond[i] + "\n" +
      dev_report(world.b, "v2") +
      dev_report(world.c, "v2")
    assert_true(@core.certify(world.a.record, world.a.progress, roster).has_prefix("refused invalid roster"))
    assert_eq(
      @core.compact(world.a.record, world.a.progress, world.a.history, "barrier A " + beyond[i]),
      "error invalid barrier text: expected barrier <writer> <seq> lines\n",
    )
    assert_eq(
      @core.trim_history(world.a.record, world.a.progress, world.a.history, beyond[i]),
      "error invalid history floor: expected a non-negative integer\n",
    )
    assert_eq(@core.snapshot_v2(world.a.record), before)
  }
  // Int64's maximum is a valid number: the roster is well formed and the
  // engine refuses it only for the member that is still missing.
  let top = "member A v2\nprogress A 9223372036854775807\n"
  assert_true(@core.certify(world.a.record, world.a.progress, top).has_prefix("refused no confirmation from writer B"))
  let trimmed = g04_parse(
    @core.trim_history(world.a.record, world.a.progress, world.a.history, "9223372036854775807"),
  )
  assert_true(trimmed.ok)
  assert_eq(trimmed.log_entries, 2)
}

///|
/// G04-B: a writer named like a property every plain object inherits — or
/// with non-ASCII letters — is an ordinary string all along the envelope
/// contract: its report, its barrier entry and its compaction are exact.
test "G04: a writer named like an Object.prototype property certifies and compacts under its own name" {
  let names = ["__proto__", "constructor", "toString", "hasOwnProperty", "小林-①"]
  for i = 0; i < names.length(); i = i + 1 {
    let name = names[i]
    let device = dev_new("g04-names", name)
    let peer = dev_new("g04-names", "peer")
    let card = dev_create(device, "card")
    assert_eq(card, name + "@1")
    dev_pair(device, peer)
    dev_delete(device, card)
    dev_pair(device, peer)
    let report = @core.device_report(device.record, device.progress, "v2")
    assert_true(report.has_prefix("member " + name + " v2\n"))
    assert_true(report.contains("progress " + name + " 2\n"))
    assert_true(report.contains("progress peer 1\n"))
    let certified = @core.certify(device.record, device.progress, dev_report(peer, "v2"))
    assert_true(certified.has_prefix("authorized\n"))
    assert_true(certified.contains("barrier " + name + " 2"))
    let compacted = g04_parse(
      @core.compact(device.record, device.progress, device.history, barrier_of(certified)),
    )
    assert_true(compacted.ok)
    assert_eq(compacted.tombstones, 1)
    assert_eq(compacted.log_entries, 2)
    dev_take(device, compacted)
    assert_true(
      @core.diagnostics(device.record, device.progress, device.history).contains(
        "barrier " + name + " 2\n",
      ),
    )
    assert_true(dev_writer(device) == name)
  }
}

///|
/// G04-A: one call certifies the roster and compacts under the barrier it
/// certified, on the triple as it is given.  The envelope is the mutation
/// envelope with the `report` line and then the `barrier` lines after `ok`;
/// every refusal is one `refused <reason>` line and leaves the triple as it
/// was.
test "G04-A: certify_and_compact returns the barrier it ran under, and a refused line that leaves the triple untouched" {
  let world = g04_sdk_world()
  let before = (world.a.record, world.a.progress, world.a.history)
  let without_b = dev_report(world.a, "v2") + dev_report(world.c, "v2")
  let refusals = [
    ("member A v3\nprogress A 4\n", "invalid roster: expected member <writer> <v2|v1|unknown> lines each followed by progress <writer> <seq> lines"),
    (without_b, "no confirmation from writer B: the confirmed writer set is not closed"),
    (
      dev_report(world.a, "v2") + dev_report(world.b, "unknown") +
      dev_report(world.c, "v2"),
      "adapter capability unknown for member B",
    ),
    (
      dev_report(world.a, "v2") + dev_report(world.b, "v1") +
      dev_report(world.c, "v2"),
      "member B runs a v1 adapter that cannot apply compaction barriers",
    ),
  ]
  for i = 0; i < refusals.length(); i = i + 1 {
    let (roster, reason) = refusals[i]
    assert_eq(
      @core.certify_and_compact(world.a.record, world.a.progress, world.a.history, roster),
      "refused " + reason + "\n",
    )
    assert_eq((world.a.record, world.a.progress, world.a.history), before)
  }
  // An undecodable record is refused the same way, never compacted.
  assert_eq(
    @core.certify_and_compact("not a record", "", "", "member A v2\n"),
    "refused undecodable record\n",
  )
  // A complete roster: the `report` line, the barrier it ran under, then the
  // 0.2.0 envelope.
  let reply = @core.certify_and_compact(
    world.a.record, world.a.progress, world.a.history, g04_sdk_roster(world),
  )
  assert_true(
    reply.has_prefix(
      "ok\nreport tombstones 1 log_entries 2\nbarrier A 4\nbarrier B 2\nbarrier C 3\n" +
      "progress A 4\nprogress B 2\nprogress C 3\nhistory ",
    ),
  )
  let run = g04_parse(reply)
  assert_true(run.ok)
  assert_eq(run.tombstones, 1)
  assert_eq(run.log_entries, 2)
  assert_eq(run.barrier, "barrier A 4\nbarrier B 2\nbarrier C 3")
  dev_take(world.a, run)
  assert_eq(dev_view(world.a), "todo\t" + world.y + "\tY\t\ntodo\t" + world.w + "\tW\t")
  assert_true(!@core.snapshot_v2(world.a.record).contains("del "))
  // The caller that stored the reply keeps the barrier across a restart.
  assert_true(world.a.record.contains("compact A 4"))
}

///|
/// G04-A: a barrier is good only for the state it was computed on.  A learns
/// writer D after a complete certification was shown.  The same roster, handed
/// to `certifyAndCompact`, is refused on the triple as it is now — while the
/// trusted `compact` still applies the barrier as it was shown.  With D's
/// confirmation the same call compacts.
test "G04-A: a device learned after a certification was shown is refused, and its report makes the same call compact" {
  let world = g04_sdk_world()
  let roster = g04_sdk_roster(world)
  let shown = @core.certify(world.a.record, world.a.progress, roster)
  assert_eq(shown, "authorized\nbarrier A 4\nbarrier B 2\nbarrier C 3")
  let d = dev_new("g04", "D")
  let z = dev_create(d, "Z")
  dev_pair(world.a, d)
  assert_true(dev_report(world.a, "v2").contains("progress D 1\n"))
  let before = (world.a.record, world.a.progress, world.a.history)
  assert_eq(
    @core.certify_and_compact(world.a.record, world.a.progress, world.a.history, roster),
    "refused no confirmation from writer D: the confirmed writer set is not closed\n",
  )
  assert_eq((world.a.record, world.a.progress, world.a.history), before)
  // The trusted primitive applies the barrier as it was shown; only its
  // reply is looked at here, the stored triple stays as it is.
  let as_shown = g04_parse(
    @core.compact(world.a.record, world.a.progress, world.a.history, barrier_of(shown)),
  )
  assert_true(as_shown.ok)
  assert_eq(as_shown.tombstones, 1)
  assert_eq((world.a.record, world.a.progress, world.a.history), before)
  // With D's confirmation the same call certifies and compacts.
  let run = g04_parse(
    @core.certify_and_compact(
      world.a.record, world.a.progress, world.a.history, roster + dev_report(d, "v2"),
    ),
  )
  assert_true(run.ok)
  assert_eq(run.tombstones, 1)
  assert_eq(run.log_entries, 2)
  // D confirms A through the delete and nothing of B's or C's own writes, so
  // the barrier holds that one entry.
  assert_eq(run.barrier, "barrier A 4")
  dev_take(world.a, run)
  assert_true(dev_view(world.a).contains(z))
  assert_true(!@core.snapshot_v2(world.a.record).contains("del "))
}

///|
test "regression: sync_apply_report returns the updated history after a regression reset" {
  let world = g04_sdk_world()
  // B saves a pre-compaction state, then A compacts under a complete roster
  // covering B's own card creation B@2.
  let b_old = Dev::{
    record: world.b.record,
    progress: world.b.progress,
    history: world.b.history,
  }
  assert_true(
    @core.diagnostics(b_old.record, b_old.progress, b_old.history).contains("history 1"),
  )
  let run = g04_parse(
    @core.certify_and_compact(
      world.a.record, world.a.progress, world.a.history, g04_sdk_roster(world),
    ),
  )
  assert_true(run.ok)
  dev_take(world.a, run)
  // Simulate a stale B that is below the barrier (progress A 1): its own
  // retained log entry B@2 is covered by barrier B 2 and must be trimmed by
  // the regression reset, and `sync_apply_report` must return the trimmed log.
  let reply = @core.sync_answer(
    world.a.record,
    world.a.progress,
    world.a.history,
    "moonboard-sync-request-v1\ndoc g04\nhave A 1\nend\n",
  )
  assert_true(reply.contains("fallback 1"))
  let applied = g04_parse(
    @core.sync_apply_report(b_old.record, "progress A 1\n", b_old.history, reply),
  )
  assert_true(applied.ok)
  assert_eq(applied.fallback, 1)
  assert_eq(applied.regressed, 1)
  assert_true(applied.history != "")
  assert_true(applied.history != b_old.history)
  dev_take(b_old, applied)
  assert_true(
    @core.diagnostics(b_old.record, b_old.progress, b_old.history).contains("history 0"),
  )
}

///|
test "G07: restore_as_recovery assigns a fresh writer, clears progress, and refuses invalid writers" {
  let a = dev_new("g07-sdk", "A")
  let c1 = dev_create(a, "X")
  assert_eq(c1, "A@1")
  assert_true(@core.restore_as_recovery(a.record, "").has_prefix("error "))
  assert_true(@core.restore_as_recovery(a.record, "A").has_prefix("error "))
  assert_true(@core.restore_as_recovery("not a record", "A2").has_prefix("error "))
  let rec = g04_parse(@core.restore_as_recovery(a.record, "A2"))
  assert_true(rec.ok)
  assert_eq(rec.progress, "")
  assert_true(
    @core.diagnostics(rec.record, rec.progress, rec.history).contains("writer A2"),
  )
  assert_true(@core.render(rec.record).contains("A@1\tX"))
}

///|
test "G07: restore_as_recovery recovers a saturated-clock record when card timestamps are below Int64 max" {
  let a = dev_new("g07-sdk-sat", "A")
  let _ = dev_create(a, "X")
  let peer_reply = "moonboard-sync-reply-v2\ndoc g07-sdk-sat\nwriter P\nclock 9223372036854775807\nfallback 0\nend\n"
  let applied = g04_parse(
    @core.sync_apply_report(a.record, a.progress, a.history, peer_reply),
  )
  assert_true(applied.ok)
  dev_take(a, applied)
  assert_true(
    @core.create(a.record, a.progress, a.history, "Blocked", "todo").has_prefix("error "),
  )
  let rec = g04_parse(@core.restore_as_recovery(a.record, "A2"))
  assert_true(rec.ok)
  let next = g04_parse(@core.create(rec.record, rec.progress, rec.history, "Y", "doing"))
  assert_true(next.ok)
  assert_true(@core.render(next.record).contains("A2@2\tY"))
}
