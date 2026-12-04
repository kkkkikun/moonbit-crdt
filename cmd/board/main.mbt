///|
/// Offline board demo (v0.2).
///
/// It walks the shortest path that matters for the product:
///
///   1. A creates a card and B receives the initial snapshot.
///   2. Both edit offline: B moves the card, A renames it and adds a tag.
///   3. A saves a local recovery record and "restarts" from it; the restored
///      session keeps the writer id and the write clock.
///   4. The two replicas exchange full snapshots and converge.
///   5. A edits again after the sync, restarts once more, and the exchange
///      still keeps every field.
///
/// Run with:
/// ```
/// moon run cmd/board
/// ```

///|
fn main {
  let doc = "board-demo"
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new(doc),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new(doc),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )

  println("=== moonbit-crdt offline board (v0.2) ===")
  let card = a.create_card("Roadmap", "backlog")
  println("A creates card " + card + " (writer A, clock \{a.clock()})")
  let _ = b.receive_snapshot(a.export_snapshot())
  println("B imports the initial snapshot")
  println("  A: " + a.view().render())
  println("  B: " + b.view().render())

  println("")
  println("[offline] B moves the card; A renames it and adds a tag")
  let _ = b.move_card(card, "doing")
  let _ = a.rename_card(card, "Roadmap v2")
  let _ = a.add_tag(card, "urgent")

  println("[A] saves a local recovery record and the process stops")
  let record_text = a.save_local()
  println("  local record: \{record_text.length()} bytes, writer A, clock \{a.clock()}")
  let record = match @moonbit-crdt.decode_local(record_text).record() {
    Some(r) => r
    None => {
      println("ERROR: local record did not decode")
      return
    }
  }
  let a_restarted = @moonbit-crdt.Session::restore(record)
  println("  restarted as writer \{a_restarted.writer()} at clock \{a_restarted.clock()}")
  let second = a_restarted.create_card("Second", "todo")
  println("  A creates " + second + " after restart (id must not reuse " + card + ")")

  println("")
  println("[sync] exchange full snapshots")
  let _ = a_restarted.receive_snapshot(b.export_snapshot())
  let _ = b.receive_snapshot(a_restarted.export_snapshot())
  println("  A: " + a_restarted.view().render())
  println("  B: " + b.view().render())
  println("  snapshots equal: " + (a_restarted.export_snapshot() == b.export_snapshot()).to_string())

  println("")
  println("[after sync] A moves the card to done, saves, restarts, reconnects")
  let _ = a_restarted.move_card(card, "done")
  let record2 = match @moonbit-crdt.decode_local(a_restarted.save_local()).record() {
    Some(r) => r
    None => {
      println("ERROR: second local record did not decode")
      return
    }
  }
  let a_final = @moonbit-crdt.Session::restore(record2)
  let _ = b.receive_snapshot(a_final.export_snapshot())
  println("  A: " + a_final.view().render())
  println("  B: " + b.view().render())
  println("  snapshots equal: " + (a_final.export_snapshot() == b.export_snapshot()).to_string())
  println("  next write after restart would be at clock \{a_final.clock() + 1L}")
}
