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

## 7. 宿主接入（G04，2026-12-21）

状态：已实现。浏览器宿主与 JS/TS SDK 共用一份文本契约（`cmd/web/entry/compact.mbt`），SDK 经 `cmd/sdk/core/compact.mbt` 暴露在 record / progress / history 三元组上。0.2.0 已有的函数、信封与 `toJSON()` 形状不变，以下全部为新增。

### 7.1 文本契约

| 名称 | 形状 | 说明 |
|---|---|---|
| 设备报告 | `member <writer> <v2\|v1\|unknown>` + 该设备自己的 `progress <writer> <seq>` 行 | 一台设备交给认证者的确认；能力标签由宿主核实，其他标签无效 |
| 名册 | 多份设备报告依次排列 | 由使用者显式提供；引擎在任一已知写者（进度、屏障，或看板中可证明存在的卡片 ID、字段 LWW 时间戳、标签点计数/点、v2 墓碑写者，G07-4 / D5）缺报告时拒绝 |
| 屏障 | `barrier <writer> <seq>` 行 | `certify` 的 `authorized` 之后的内容，或 `compactionCandidate` |
| 认证结果 | `authorized` + 屏障行，或单行 `refused <原因>` | 不改变任何状态；只对计算时的状态有效，是预览 |
| 认证并压缩信封（G04-A） | 变更信封，在 `ok` 后依次多出 `report tombstones <n> log_entries <m>` 与实际生效的 `barrier <writer> <seq>` 行 | 名册在这次调用里、在当时的状态上重新认证；拒绝时为单行 `refused <原因>`，三元组不变 |
| 压缩 / 裁剪信封 | 0.2.0 变更信封，在 `ok` 后多一行 `report tombstones <n> log_entries <m>` | 拒绝时为 `error <原因>`，三元组不变 |
| 导入快照信封 | 0.2.0 变更信封，在 `ok` 后多一行 `dropped <n>` | 新设备从备份启动并保留自己的身份 |
| 应答报告信封 | `ok`、`fallback <0\|1>`、`regressed <0\|1>`、`dropped <n>`，其后同 `syncApply` | `regressed` 与 `dropped` 只针对本次应用 |

`dropped` 是回归重置丢弃的“本副本对已删卡的屏障外编辑”数（RFC §5.3，删除胜）。它从保留的变更日志读出，因此 `syncApplyReport` 需要传入存储的 `history`；SDK 包装把它累加到 `session.droppedEdits`（会话生命周期内，不随 `toJSON()` 持久化），浏览器宿主把它累加并显示在同步报告行。

### 7.2 SDK（`sdk/index.js`、`sdk/index.d.ts`）

| 成员 | 作用 |
|---|---|
| `session.diagnostics()` | `writer`、`clock`、`tombstones`、`history`、自身 `progress` 与已压缩的 `barrier` |
| `session.deviceReport(capability = "v2")` | 本设备报告文本 |
| `session.compactionCandidate()` | 可假设的最保守屏障（仍需认证）；多设备房间里从不直接套用 |
| `session.certifyAndCompact(members)` | **默认入口**（G04-A）：认证与压缩在同一次调用里完成，返回 `{ compacted, reason, barrier, barrierText, tombstones, logEntries }`；拒绝时返回原因而不抛出，状态一个字节不变 |
| `session.certifyCompaction(members)` | 只要预览：`{ authorized, reason, barrier, barrierText }`，不改动状态 |
| `session.compact(barrier)` | 受信任的底层原语：给什么屏障就按什么压缩，不问来路；返回 `{ tombstones, logEntries }`，被拒绝时抛出且状态不变 |
| `session.trimHistory(floor)` | 只裁日志，不需要屏障 |
| `session.importSnapshot(snapshot)` | 合并可交换快照，返回 `{ droppedEdits }` |
| `session.answerSync(request, peerCapability = "v2")` | 对端能力为 `v1` 或 `unknown` 时回 v1 应答；省略时保持 0.2.0 的 v2 行为 |
| `session.applySyncReport(reply)` | 返回 `{ fallback, regressed, droppedEdits }`；`applySync` 等价并忽略返回值 |
| `session.snapshotV2()`、`session.writer`、`session.droppedEdits`、`session.lastApply` | 读取与诊断 |

`raw` 同步新增 `snapshotV2`、`diagnostics`、`compactionCandidate`、`deviceReport`、`certify`、`certifyAndCompact`、`compact`、`trimHistory`、`importSnapshot`、`syncAnswerFor`、`syncApplyReport`。调用示例：`node sdk/examples/compact.mjs`（Node）与 `sdk/examples/compact.html`（浏览器），两者共用 `sdk/examples/compact_flow.js`；MoonBit 侧的调用示例是 `cmd/certify`（`moon run cmd/certify`）与 `cmd/web/entry`、`cmd/sdk/core` 的测试。

三样东西始终分开（G04-A）：`compactionCandidate()` 只是本机自己可以假设的候选，没有别的设备确认过任何事；`certifyCompaction()` 是对当时状态算出的、已认证的屏障的**预览**；`compact()` 是不问来路的底层操作。屏障只对计算它的那份状态有效，而使用者可能在一分钟之后才点压缩——其间可能有设备加入房间、同步移动了进度、名册被改过。因此宿主压缩走 `certifyAndCompact()`：在写入的同一个事务里读取当时的名册、在当时的存储状态上认证，拒绝时存储的每一个字节都不动。

### 7.3 浏览器宿主（`web/host.js`，`?compact=1`）

- **能力协商**：宿主在连接建立时广播一次 `{ kind: "hello", from, proto: 2 }`（relay 上是 `moonboard-hello-v2 <proto>` 帧）；之后任何带 v2 头的应答也让对端被记为 v2。0.2.0 宿主忽略未知的消息种类与帧体。只发一次而不是逐请求发送：relay 对每条连接限速 20 帧/秒，突发额外帧会触发限速并导致重连。
- **按能力应答**：对已宣布 v2 的对端用 `moonSyncAnswerFor(..., true)`（v2 应答，带 `compact` 行与 v2 负载），其余对端用 v1 应答。relay 分支同时接受 `moonboard-sync-reply-v1` 与 `moonboard-sync-reply-v2`（0.2.0 只接受 v1）。
- **压缩面板**：显示诊断、生成设备报告、粘贴名册、认证、压缩、裁剪日志、导入备份快照。面板不读取在线列表，名册只来自使用者粘贴的内容；粘贴时丢失的报告间换行会被补回，标签与数字从不改写，引擎解析器保持严格。**Certify (preview) 只预览**：它让 **Compact** 可点，但 Compact 与 Trim 从不套用预览过的屏障——两者都在写入的同一个 IndexedDB 事务里读取名册框当前的内容、在当前存储状态上重新认证（`moonCertifyAndCompact` / `moonCertify`），预览之后加入的设备、移动过的进度或被改过的名册会让它们拒绝并显示 `… (stored state unchanged)`。
- **诊断行**：每次应用应答后显示 `fallback` / `regressed` / `dropped` 与累计丢弃数。

### 7.4 顺带修复

0.2.0 的 SDK 包把删除函数注册为 `deleteCard`，而包装与类型声明使用 `delete`，因此 JS 侧 `Session.deleteCard()` 一直抛出 `TypeError`（既有测试未经 JS 调用删除）。现在按文档名注册 `delete` 并保留 `deleteCard` 别名，`tools/sdk_smoke.cjs` 与 `sdk/examples/compact.mjs` 覆盖。

### 7.5 验证命令

```sh
moon test --target js cmd/web/entry      # 15：契约本身（拒绝、回收、重置、身份）
moon test --target js cmd/sdk/core       # 13：经 SDK 信封的同一组场景
bash tools/build_sdk.sh && node sdk/examples/compact.mjs
bash tools/build_web.sh && node tools/web_smoke.cjs http://localhost:8765 <chrome>   # 第六段 certify smoke
```
