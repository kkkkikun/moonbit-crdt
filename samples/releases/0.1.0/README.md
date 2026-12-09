# 0.1.0 release snapshot

`board_snapshot_v1.txt` was produced on 2026-12-09 by a fresh consumer project
that installed `kkkkikun/moonbit-crdt@0.1.0` from mooncakes.io — no local
workspace or source checkout was involved.

Scenario: writers `R` and `S` exchange snapshots on `board-release-0.1.0`.
The final state has a visible card `R@1` (`doing`, title `Released`, tag
`v0.1.0`), a deleted card `R@5` carrying a `del` tombstone, and a visible peer
card `S@6` (`backlog`, tag `peer`). `clock 8` is the highest write time.

`upgrade_test.mbt` embeds the same bytes as `RELEASE_0_1_0_SNAPSHOT` and checks
that the current engine reads it, keeps the deleted card invisible, continues
writing with a strictly later clock, and survives a restart.
