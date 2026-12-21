# 增量应答的删除元数据（G01，A3）

状态：已实现（2026-12-21）。对应 [F01–F04 阶段报告 §7.1](STAGE_REPORT_F01_F04.md) 的 A3 决策与 [S3-1 RFC §8.2](HISTORY_COMPACTION_RFC.md)。

## 1. 问题与范围

v1 增量应答的 `change` 负载是 v1 单卡快照，墓碑只有 `del <id>`，接收方无法知道删除写者与序号，因此多写者下另一写者删除的墓碑永远不能回收。G01 只在 **v2 应答** 的增量 `change` 负载保留真实删除写者与序号；v1 应答保持原有字节，不改变旧版本互操作。

## 2. 协议与能力协商

- **请求始终是 v1**：`moonboard-sync-request-v1` 不变，新、旧实现发出的请求逐字节相同。
- **应答由宿主按对端能力选择**：确认支持 v2 应答的对端调用 `Session::answer_sync_v2`；旧版 v1 适配器或能力未知的对端调用 `Session::answer_sync`。引擎不会把 v2 应答发给 v1 读取方。
- **v1 应答（降级路径）**：`moonboard-sync-reply-v1`，`change` 负载仍是 `version 1` 单卡快照，删除为 `del <id>`（来源未知）。旧读取方行为不变；新读取方收到的墓碑写者为空、序号为 0，**永远不推断为可回收**。
- **v2 应答**：`moonboard-sync-reply-v2`。`fallback 0` 时 `change` 负载是 `version 2` 单卡快照；墓碑来自本副本看板的真实墓碑，写者与序号已知时编码为 `del <id> <writer> <seq>`，来源未知的旧墓碑仍编码为 `del <id>`。`fallback 1` 本来就是 v2 全量快照，继续携带完整屏障与墓碑元数据。
- **认证与降级**：回收仍须宿主调用 `certify_compaction`。v1 适配器（`CompactionLegacyV1`）或能力未知（`CompactionCapabilityUnknown`）的成员会使认证拒绝，不会授权回收；缺少任一已知写者的确认同样拒绝。

## 3. 构造、解析与合并路径

- 构造：`sync.mbt` 的 `answer_sync_impl` 按 `v2` 分支调用 `mini_change_snapshot`；v2 从 `Board::tombstone(id)` 取写者与序号写入单卡 v2 快照，v1 继续调用 v1 编码。
- 解析：`parse_sync_reply` 对每条 `change`/`snapshot` 调用 `decode_snapshot_for`；v2 快照的 `del <id> <writer> <seq>` 解码为 `Tombstone::{writer, seq}`。
- 未知字段：所有行严格校验，未知行或错误字段数返回 `Truncated`/`BadReply` 且不改变本地状态；**v1 头下出现 4 字段 `del` 被拒绝**（该字段只属于 v2），v1 头下 `compact` 行继续拒绝。
- 合并：`Board::merge` 用 `Tombstone::merge` 保留更易回收的墓碑（已知写者优先，其次较大序号，再按写者字典序决胜）；`reclaim_tombstones` 只回收 `barrier[writer] >= seq` 且序号大于 0 的墓碑。

## 4. 固定样本

- `samples/sync_reply_v1_delete.txt`：doc `sync-sample`，A 在 `A@1` 建卡 X，B 同步后 A 在 `A@2` 删除；v1 应答的 `change` 为 `del A@1`。
- `samples/sync_reply_v2_delete.txt`：同一状态与操作，v2 应答的 `change` 为 `version 2` 且 `del A@1 A 2`。

`sync_v2_test.mbt` 的 “G01: fixed v1 and v2 incremental delete replies match the wire samples” 断言引擎对这组固定操作生成的应答与两份样本逐字节相同，并检查解码后的墓碑元数据。

## 5. 互通矩阵与残留解释

| 应答方 / 请求方 | 线格式 | 墓碑元数据 | 可回收性 |
|---|---|---|---|
| 旧 / 旧 | v1 | 无 | 否（来源未知） |
| 新 / 旧 | v1（宿主降级） | 无 | 否；回收认证会因 v1 能力拒绝 |
| 旧 / 新 | v1 | 无 | 否；新解析器接受 v1 应答并收敛 |
| 新 / 新 | v2 | `del <id> <writer> <seq>` | 覆盖且来源明确的墓碑可回收 |

残留来源：v1 路径传播的墓碑来源未知；甚至在本副本自身创建的墓碑可以回收时，从旧路径并入的他写者墓碑仍会保留。v2 新新路径下，等待认证屏障覆盖后残留为 0（见 `cmd/growth --exchange v2` 的 9 格矩阵）。

## 6. 验证命令

```sh
moon check
moon test
moon run cmd/growth -- --steps 1000 --policy reclaim --exchange v1
moon run cmd/growth -- --steps 1000 --policy reclaim --exchange v2
```

G01–G03 阶段报告记录完整的 1 千 / 1 万 / 10 万步 × 三种策略 × v1/v2 对照数字。
