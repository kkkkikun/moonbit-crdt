///|
/// Three proposal-scenario examples (S4-2), runnable with `moon run
/// cmd/examples`.  Every scenario asserts concrete user data and final
/// convergence; the printed output is the evidence quoted on the doc site
/// (`docs/site/examples.html`).

///|
/// Runtime checks with a message: the builtin `assert_*` helpers need an
/// error-typed caller, which an executable `main` cannot provide.
fn check(cond : Bool, what : String) -> Unit {
  if !(cond) {
    abort("check failed: \{what}")
  }
}

///|
fn[T : Eq + Show] check_eq(got : T, want : T, what : String) -> Unit {
  if got != want {
    abort("check failed: \{what}\n  got:  \{got}\n  want: \{want}")
  }
}

///|
fn session(doc : String, writer : String) -> @moonbit-crdt.Session {
  @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new(doc),
    @moonbit-crdt.ReplicaIdentity::new(writer, 0L),
  )
}

///|
/// 场景 1：本地优先笔记与离线草稿多端同步 —— 卡片标题走 LWW，标签走
/// ORSet（已观测删除持久不复活）。
fn scenario_notes() -> Unit {
  println("=== scenario 1: local-first notes (ORSet tags + LWW title) ===")
  let phone = session("notes", "phone")
  let laptop = session("notes", "laptop")
  let id = phone.create_card("Trip plan", "todo")
  check_eq(id, "phone@1", "first card id")
  let _ = phone.add_tag(id, "travel")
  let _ = phone.add_tag(id, "family")
  let _ = phone.remove_tag(id, "family")
  // Laptop bootstraps, then both keep editing offline.
  let _ = laptop.receive_snapshot(phone.export_snapshot())
  let _ = laptop.add_tag(id, "budget")
  let _ = laptop.rename_card(id, "Trip plan 2027")
  // Reconnect: exchange snapshots in both directions.
  let _ = phone.receive_snapshot(laptop.export_snapshot())
  let _ = laptop.receive_snapshot(phone.export_snapshot())
  let view_phone = phone.view().render()
  let view_laptop = laptop.view().render()
  check_eq(view_phone, "todo\tphone@1\tTrip plan 2027\tbudget,travel", "scenario 1 view")
  check_eq(view_phone, view_laptop, "scenario 1 views converge")
  check_eq(
    phone.export_snapshot(),
    laptop.export_snapshot(),
    "scenario 1 snapshots converge",
  )
  // The observed removal is durable: "family" never comes back.
  check(!(view_phone.contains("family")), "removed tag stays removed")
  println(view_phone)
  println("[ok] scenario 1: tags merged, observed removal durable, converged")
}

///|
/// 场景 2：分布式边缘节点与多端无协调计数 —— 浏览量走 GCounter，配额走
/// PNCounter，任意拓扑汇合后增量恰好计一次。
fn scenario_counters() -> Unit {
  println("=== scenario 2: edge counters (GCounter + PNCounter) ===")
  let views_a = @moonbit-crdt.GCounter::new().inc("edge-a", 5L)
  let views_b = @moonbit-crdt.GCounter::new().inc("edge-b", 7L)
  let views_c = @moonbit-crdt.GCounter::new().inc("edge-c", 2L)
  let views = @moonbit-crdt.GCounter::merge(
    @moonbit-crdt.GCounter::merge(views_a, views_b),
    views_c,
  )
  check_eq(views.value(), 14L, "GCounter sum")
  let quota_a = @moonbit-crdt.PNCounter::new().pinc("edge-a", 10L).ninc("edge-a", 3L)
  let quota_b = @moonbit-crdt.PNCounter::new().pinc("edge-b", 4L)
  let quota = @moonbit-crdt.PNCounter::merge(quota_a, quota_b)
  check_eq(quota.value(), 11L, "PNCounter sum")
  println("views=14 quota=11")
  println("[ok] scenario 2: increments merged exactly once, no loss or double count")
}

///|
/// 场景 3：多人协同应用状态与实时配置同步 —— 无中心锁仲裁，两副本经 v2
/// 增量同步交换并发编辑，最终严格收敛。
fn scenario_collab() -> Unit {
  println("=== scenario 3: collaborative board (v2 incremental sync) ===")
  let a = session("collab", "alice")
  let b = session("collab", "bob")
  let id = a.create_card("Wireframe", "todo")
  check_eq(id, "alice@1", "first card id")
  // Bob joins: the first contact is one full snapshot.
  let boot_reply = a.answer_sync_v2(b.sync_request())
  check(boot_reply.contains("fallback 1"), "bootstrap is a full fallback")
  match b.apply_sync_reply(boot_reply) {
    @moonbit-crdt.SyncResult::Synced => ()
    @moonbit-crdt.SyncResult::SyncFailed(_) => panic()
  }
  // Both edit concurrently.
  let _ = a.rename_card(id, "Wireframe v2")
  let _ = b.create_card("Spec draft", "doing")
  // Incremental exchange: Bob pulls one changed card, Alice pulls Bob's
  // card via a full fallback (she has never seen him), then both converge.
  let reply_to_b = a.answer_sync_v2(b.sync_request())
  check(reply_to_b.contains("fallback 0"), "known peer syncs incrementally")
  check(reply_to_b.contains("change "), "the reply carries a changed card")
  check(!(reply_to_b.contains("snapshot ")), "no full snapshot on the incremental path")
  match b.apply_sync_reply(reply_to_b) {
    @moonbit-crdt.SyncResult::Synced => ()
    @moonbit-crdt.SyncResult::SyncFailed(_) => panic()
  }
  let reply_to_a = b.answer_sync_v2(a.sync_request())
  check(reply_to_a.contains("fallback 1"), "unknown peer gets a full fallback")
  match a.apply_sync_reply(reply_to_a) {
    @moonbit-crdt.SyncResult::Synced => ()
    @moonbit-crdt.SyncResult::SyncFailed(_) => panic()
  }
  let view_a = a.view().render()
  let view_b = b.view().render()
  check_eq(
    view_a,
    "doing\tbob@2\tSpec draft\t\ntodo\talice@1\tWireframe v2\t",
    "scenario 3 view",
  )
  check_eq(view_a, view_b, "scenario 3 views converge")
  check_eq(a.export_snapshot(), b.export_snapshot(), "scenario 3 snapshots converge")
  println(view_a)
  println("[ok] scenario 3: bootstrap fallback, incremental changes, converged")
}

///|
fn main {
  scenario_notes()
  scenario_counters()
  scenario_collab()
  println("[ok] three proposal scenarios finished")
}
