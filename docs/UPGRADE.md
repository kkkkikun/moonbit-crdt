# D01 升级与长离线矩阵

状态：2026-12-21，`0.1.0` 已发布（registry + GitHub pre-release）；`0.2.0` 候选已完成本地验证但**尚未发布**（`moon add kkkkikun/moonbit-crdt@0.2.0` 返回 `has no version 0.2.0`），本文件只记录实际运行过的路径；后续版本的真实发布样本到达后继续扩充。

## 兼容矩阵

| 旧工件 | 新引擎读取 | 离线追赶 | 重启再写 | 历史增长 | 证据 |
|---|---|---|---|---|---|
| v1 可交换快照 `samples/snapshot_v1.txt` | 是 | 是 | 是 | — | `board_test.mbt` A05；`upgrade_test.mbt` D01 第 1 例 |
| v1 本机恢复记录 `samples/local_v1.txt` | 是 | 是 | 是 | — | `upgrade_test.mbt` D01 第 1/2 例 |
| 当前候选生成的 v1 工件 | 是 | 是 | 是 | 是 | `sync_test.mbt`、`upgrade_test.mbt` D01 第 3 例 |
| 真实发布 `0.1.0` 快照 `samples/releases/0.1.0/board_snapshot_v1.txt` | 是 | 是 | 是 | — | `upgrade_test.mbt` D01 第 1 例；样本由 registry 安装的 0.1.0 消费者生成 |
| 后续真实发布的快照 | 待发布 | 待发布 | 待发布 | 待发布 | 每版归档到 `samples/releases/<version>/` 并扩充测试 |

## 已覆盖的四条路径

1. **新引擎读取旧快照**：`upgrade_test.mbt` 第 1 例把固定 v1 快照解码为 `todo\tL@1\tLegacy\told`，用新身份 `N` 启动会话，新卡得到 `N@3`；重复投递旧快照不改变状态；重新编码后再解码逐字节稳定。同一例还读取 registry 发布的 0.1.0 快照：可见视图为 `backlog\tS@6\tPeer card\tpeer\ndoing\tR@1\tReleased\tv0.1.0`，删除卡 `R@5` 不可见；新身份 `U` 从 clock 8 继续写 `U@9`，重启后写 `U@11`。
2. **旧记录重启再写**：同一例从 `samples/local_v1.txt` 恢复 writer `L`/clock 2，重启后新卡 `L@4`，旧卡标题保留。
3. **离线追赶**：第 2 例让恢复后的 `L` 与只导入过快照的 `P` 各自离线编辑（`Legacy v2`、`P@3`），`sync_pair` 后两端具体字段一致且快照逐字节相同。
4. **历史增长**：第 3 例在同一张卡上累计 500 次写入，先增量同步一次，再丢弃整段历史；落后 200 条的副本收到一次全量回退（`fallback 1`），随后一次写入恢复增量（`fallback 0`），两端最终快照相同。

## 复现

```sh
moon test                       # 101/101，含 D01 三例与同步压力测试
moon run cmd/loads              # C01/C02 测量
```

CI 的 `moon test` 步骤即覆盖本矩阵的本地部分；没有单独的升级脚本。新增格式版本时，必须同时新增一份固定旧工件与至少一条读取/重启/追赶断言，并保持 `decode_snapshot` 对未知版本报错且不修改本地文档。

## 后续版本

`0.1.0` 的 registry 样本已归档并进入 CI。后续每次发布：

1. 把该版本的快照与本机记录归档到 `samples/releases/<version>/`；
2. 在 `upgrade_test.mbt` 的现有 D01 用例中追加读取/重启/追赶断言（保持测试计数不变）；
3. 把结果回填本表。

2026-12-21 候选验证：`0.2.0` 候选源码包（未发布）在独立 workspace 中被下游 `moonbit-rounds` 导入解析为 `0.2.0`；下游 `moon check`、`moon test` 7/7（含固定 0.1.0 样本迁移测试）、候选 JS 构建通过（候选包安装烟测与 `moon publish --dry-run` 通过，见 `docs/H05_*.log`、`docs/H08_RELEASE_BASELINE.log`）。该迁移测试以已发布 `0.1.0` 生成的固定本机记录和快照为输入，在 `0.2.0` 候选上完成恢复、继续编辑、保存/重启（clock 连续、`alpha@7`/`alpha@8`）、第二设备从旧快照启动（`beta@5`）、双向合并具体业务字段并逐字节收敛；下游固定样本与复现脚本见 `moonbit-rounds/docs/UPGRADE.md`。`moon add kkkkikun/moonbit-crdt@0.2.0` 仍返回 `has no version 0.2.0`，因此真实发布样本行继续保持“待发布”，正式升级复验待发布后执行；候选验证不替代正式发布版升级。
