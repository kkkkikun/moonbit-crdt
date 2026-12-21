# Mooncakes 0.2.0 registry sample

Captured on 2026-12-21 from an empty consumer outside any workspace. Run the following in a new directory. The two views must both show Registry v2 and formal. Compare the snapshot after the equality line with board_snapshot_v2.txt, ignoring the extra newline from println.

```sh
cat > moon.mod <<'EOF'
name = "kkkkikun/registry-consumer"

version = "0.1.0"

license = "Apache-2.0"
EOF
moon add kkkkikun/moonbit-crdt@0.2.0
moon tree
cat > moon.pkg <<'EOF'
import {
  "kkkkikun/moonbit-crdt",
}

pkgtype(kind: "executable")
EOF
cat > main.mbt <<'EOF'
///|
fn main {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("registry-demo"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("registry-demo"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let id = a.create_card("Registry", "todo")
  let _ = b.receive_snapshot(a.export_snapshot())
  let _ = a.rename_card(id, "Registry v2")
  let _ = b.add_tag(id, "formal")
  let _ = a.receive_snapshot(b.export_snapshot())
  let _ = b.receive_snapshot(a.export_snapshot())
  println(a.view().render())
  println(b.view().render())
  println("snapshots equal: " + (a.export_snapshot() == b.export_snapshot()).to_string())
  println(a.export_snapshot_v2())
}
EOF
moon run .
```
