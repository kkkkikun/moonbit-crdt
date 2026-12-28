# Changelog

All notable changes to `moonbit-crdt` are recorded here.

`0.1.0` is the first tagged public release. The entries below it name the
**states of `main`** that the independent reviews examined, with the commit
they were made at — the commit history and the tests carry the rest of the
record.

## 0.1.0 — first public release (2026-12-09)

Install with `moon add kkkkikun/moonbit-crdt@0.1.0`.

### Added

- Four CRDT primitives: `GCounter`, `PNCounter`, `ORSet`, `LWWRegister`.
- The offline board engine: `Board`, `Session`, stable `writer@time` card ids,
  LWW title/column, OR-Set tags, delete tombstones, and the v1 snapshot /
  local recovery codec.
- Incremental sync (`Session::sync_request`, `answer_sync`,
  `apply_sync_reply`, `sync_pair`) with per-writer progress and a full-snapshot
  fallback when the retained history has a gap.
- Application trace replay (`moonboard-trace-v1`), the independent Python
  reference model, and the browser host.

### Verification

- `moon test`: 61/61 (37 unit + 10 property + 14 regression).
- Differential harness: 1,200 fixed-seed cases against the Python reference,
  0 mismatches; 200 generated traces, 0 mismatches.
- Sync fault injection: 2/2 injected defects caught; stress campaigns of
  40 seeds × 400 steps and 100 seeds × 600 steps passed.
- Measured on WSL2 / AMD Ryzen 7 8845H; exact commands and numbers are in
  `docs/BASELINE.md` and `evidence/`.

### Known limitations

- The browser host still exchanges full snapshots; it does not yet use the
  library's incremental sync, and there is no cross-device transport.
- Offline history grows until `Session::forget_history`; a replica that falls
  behind a trimmed range receives one full snapshot.
- Columns are ordered by `(column, card id)`; no drag-and-drop ordering.
- External user trials have not happened yet.

## 0.2.1 — 宿主认证压缩、整数边界安全、relay 并发修复与联合压力测试 (2026-12-28)

Install with `moon add kkkkikun/moonbit-crdt@0.2.1`.

> 逐里程碑的详细记录与实测数据见下方 G04 / G04-A / G04-B / G04-C / G05 / H12 条目。0.2.0 的公开 MoonBit API、SDK 接口、信封与 `toJSON()` 形状保持向后兼容。

### Added

- **默认安全的宿主认证压缩**（G04 / G04-A）：`Session::certify_and_compact(members) -> CertifiedCompaction`、`sdk/` `Session.certifyAndCompact(reports)` 与浏览器宿主 `?compact=1` 认证面板；新增 `cmd/certify` 示例、`sdk/examples/compact.mjs` / `compact.html`。
- **整数边界上具名拒绝的 checked 写入**（G04-C）：`WriteRefusal` 与 `Session::try_create_card` / `try_rename_card` / `try_move_card` / `try_add_tag` / `try_remove_tag` / `try_delete_card`；全部序列号与逻辑时钟按非负 `Int64` 严格校验，越界或负数拒绝解码且状态不变。
- **多副本联合故障压力测试**（G05）：原生回放引擎 `cmd/stress`、`tools/joint_diff.py`、11 份固定样本、快速/中等/长时三层矩阵与 `tools/regenerate_g05_evidence.sh` 证据门禁（`docs/G05_JOINT_RELIABILITY.md`）。

### Fixed

- **同步回退/找回本写者操作后的变更日志回写**：`cmd/sdk/core/compact.mbt`、`cmd/web/main.mbt`、`sdk/index.js` 与 `web/host.js` 在 `sync_apply_report` 发生回归重置或找回本写者操作时同步回写更新后的 `history`（含 `floor` / `lost`）；`cmd/web/entry` 增补对应回归测试（20/20），`cmd/sdk/core` 增补 1 例（21/21）；`web/sw.js` 缓存版本升至 `moonbit-crdt-web-v6`。
- **relay 并发写帧 panic**（H12）：`cmd/relay/core/server.mbt` 为每个连接槽位加 `@async.Mutex` 串行化 `send_text`，消除多成员并发应答同一请求者时的 `start_message` 崩溃。
- **JS SDK 特殊写者名与安全整数边界**（G04-B）：无原型对象避免 `__proto__` 等写者名丢失，超出 `Number.MAX_SAFE_INTEGER` 时抛 `RangeError` 而不是静默舍入；同时补齐 `delete` / `deleteCard` 导出名。
- **会话恢复与墓碑回收边界**（G05）：修复空裁剪日志恢复 `floor`、崩溃后丢失区间 `lost <seq>` 保护、找回操作同步抬高时钟、以及创建未被屏障覆盖时过早回收墓碑等五处缺陷。
- **`moonc 1.0.0-rc3` 编译警告与文档站同步**：清理 `cmd/sdk/core` 中全部 `Warning: [0025]` 未限定包名警告；修正 `docs/site/api.html` 原语签名、同步 `docs/PROPOSAL_ALIGNMENT.md` 与 `docs/site/` 说明，并在 `moon 0.1.20261218` / `moonc 1.0.0-rc3` 下重新生成根证据与 G05 全套证据（代码指纹 `5ba3b4d1…`）。

### Verification

- `moon check`（根包 + 所有子包）零错误、零警告；`moon test` 132/132，`cmd/web/entry` 20/20，`cmd/sdk/core` 21/21，`cmd/relay/core` 13/13，`cmd/stress/core` 11/11，`cmd/relayclient/core` 11/11（合计 208/208）。
- 根证据（`evidence/`）与 G05 证据（`evidence/g05/`）全部基于 `moon 0.1.20261218` / `moonc 1.0.0-rc3` 与代码指纹 `5ba3b4d1…` 重新生成；`python3 tools/check_consistency.py`、`python3 tools/consistency_selftest.py`、`python3 tools/joint_fill_doc.py --check` 与全部 SHA-256 清单通过。

## Unreleased — 宿主认证接入 SDK 与浏览器（G04，2026-12-21）

未发布，基于 0.2.0（`main@23c3c29`）。0.2.0 的公开 MoonBit API、SDK 函数、信封与 `toJSON()` 形状不变，以下均为新增；一处 SDK 包注册缺陷的修复见 Fixed。契约说明在 [`docs/SYNC_DELETE_METADATA.md` §7](docs/SYNC_DELETE_METADATA.md)。

### Added

- 浏览器宿主与 SDK 共用的认证契约 `cmd/web/entry/compact.mbt`：设备报告与名册文本、`barrier <writer> <seq>` 文本、`certify`（`authorized` 加屏障，或单行 `refused <原因>`）、`compact`、`trim`、诊断文本、带 `fallback` / `regressed` / `dropped` 的应答报告，以及按对端能力选择应答版本的 `sync_answer_for`。名册只来自使用者显式提供的设备报告，任一已知写者缺报告、能力为 `v1` 或未知、标签拼写错误时一律拒绝且状态不变。
- JS/TS SDK（`cmd/sdk/core/compact.mbt`、`sdk/index.js`、`sdk/index.d.ts`）：`diagnostics()`、`deviceReport()`、`compactionCandidate()`、`certifyCompaction(members)`、`compact(barrier)`、`trimHistory(floor)`、`importSnapshot(snapshot)`、`snapshotV2()`、`answerSync(request, peerCapability)`、`applySyncReport(reply)`、`writer`、`droppedEdits`、`lastApply`，以及对应的 `raw` 函数 `snapshotV2`、`diagnostics`、`compactionCandidate`、`deviceReport`、`certify`、`compact`、`trimHistory`、`importSnapshot`、`syncAnswerFor`、`syncApplyReport`。`answerSync(request)` 省略能力时保持 0.2.0 的 v2 应答。
- 浏览器宿主 `web/host.js`：连接建立时广播一次能力公告（BroadcastChannel `{ kind: "hello", proto: 2 }`，relay 帧 `moonboard-hello-v2 <proto>`），对已宣布 v2 的对端回 v2 应答、其余回 v1；relay 分支同时接受 `moonboard-sync-reply-v2`。`?compact=1` 打开认证与压缩面板（诊断、设备报告、名册、认证、压缩、裁剪日志、导入备份快照、同步报告）。变更操作新增删除首张卡（op 3）。
- 示例：`node sdk/examples/compact.mjs` 与 `sdk/examples/compact.html`（共用 `sdk/examples/compact_flow.js`；G04-B 起再跑 `sdk/examples/special_names_flow.js`，G04-C 起再跑 `sdk/examples/clock_flow.js`）。
- **默认安全的认证压缩**（G04-A）：MoonBit `Session::certify_and_compact(members) -> CertifiedCompaction` 在同一次调用里认证名册并按刚认证的屏障压缩，返回实际生效的屏障、回收数量或拒绝原因；SDK `Session.certifyAndCompact(members)` 返回 `{ compacted, reason, barrier, barrierText, tombstones, logEntries }`（拒绝时返回而不抛出，`raw.certifyAndCompact` 的信封在 `ok` 后带 `report` 行与 `barrier` 行）；`cmd/web/entry` 的 `certify_and_compact`、浏览器全局 `moonCertifyAndCompact`。三样东西分开：`compactionCandidate()` 只是本机可假设的候选，`certifyCompaction()` 是对当时状态算出的已认证屏障的预览，`compact()` 是不问来路的受信任底层原语，三者都保留且语义不变。浏览器压缩面板的 **Certify (preview)** 只预览，**Compact** 与 **Trim** 在写入的同一个 IndexedDB 事务里按当时的名册与存储状态重新认证。MoonBit 调用示例 `moon run cmd/certify`（五段 `[ok]`，新增“认证展示之后加入的设备让同一次调用拒绝”）、Node 与浏览器示例 `sdk/examples/compact_flow.js`、`docs/QUICKSTART.md` §11。
- CI：`cmd/web/entry` 与 `cmd/sdk/core` 测试计数断言（15、13；G04-B 后为 17、15；G04-A 后为 19、17；G04-C 后为 19、20）、SDK Node 示例、SDK 浏览器冒烟（最小示例与认证示例两页）；G04-C 起 `cmd/relayclient/core` 套件同样由 `python3 tools/check_relay_tests.py --suite relayclient` 断言计数（联合引擎套件随 `--suite stress`，G04-C 后为 11）。
- **整数边界上具名拒绝的 checked 写入**（G04-C）：MoonBit `WriteRefusal`（`ClockExhausted`、`ClockInvalid`、`CounterExhausted`、`MissingCard`、`DeletedCard`，`message()` 给出可展示的原因）与 `Session::try_create_card` / `try_rename_card` / `try_move_card` / `try_add_tag` / `try_remove_tag` / `try_delete_card`（返回 `Result[_, WriteRefusal]`，被拒绝时状态不变）。0.2.0 的 `create_card` 等签名与返回类型不变：被拒绝时返回 `""` / `false`。SDK core 对“写者编号用尽”的写入返回单行 `error <原因>` 信封（JS `Session` 的写入方法因此抛 `Error`，`toJSON()` 不变）；时钟或标签计数以外的拒绝（卡片不存在、已删除）保持 0.2.0 的 `ok` 信封。示例：`sdk/examples/clock_flow.js`（Node 与浏览器共用，公开路径 `Session.fromJSON(saved).createCard("test")`）、`moon run cmd/certify` 第六段、`docs/QUICKSTART.md` §11 的 MoonBit 与 JS 片段。

### Fixed

- SDK 包把删除函数注册为 `deleteCard`，而 `sdk/index.js` 与 `sdk/index.d.ts` 使用 `delete`，因此 JS 侧 `Session.deleteCard()` 自 S4-1 起抛出 `TypeError: sdk.delete is not a function`（既有测试从未经 JS 调用删除）。现在同时注册 `delete`（文档名）与 `deleteCard`（别名）；`tools/sdk_smoke.cjs` 与 `sdk/examples/compact.mjs` 覆盖。
- **写者名与 `Object.prototype` 的属性同名时丢失**（G04-B，验收复现）：`sdk/index.js` 用普通对象按写者名存进度与屏障，写者叫 `__proto__` 时 `parseBarrier` 把 `barrier __proto__ 2` 丢掉——`certifyCompaction` 返回的 `barrier` 是空的而 `barrierText` 是对的，于是 `compact(certified.barrier)` 得到 `{ tombstones: 0, logEntries: 0 }`，`compact(certified.barrierText)` 得到 `{ tombstones: 1, logEntries: 2 }`。现在 SDK 返回的每个按写者键的对象（`diagnostics().progress`、`.barrier`、`compactionCandidate()`、`certifyCompaction().barrier`）都没有原型，`__proto__`、`constructor`、`toString`、`hasOwnProperty` 与 Unicode 名字都是普通键，对象与文本严格等价，JSON 序列化再读回也一样；输入方向接受对象、`Object.fromEntries`/`JSON.parse` 得到的对象。浏览器宿主的 `requestHaves` 有同一处缺陷（请求者叫 `__proto__` 时它的编辑不会被定向拉取），同样改掉。
- **Int64 到 JS Number 的静默舍入**（G04-B）：引擎打印的序列号与时钟经 `Number(text)` 转换，`9007199254740993` 变成 `9007199254740992`。现在不超过 `Number.MAX_SAFE_INTEGER` 的值照旧是 Number，超出时抛 `RangeError`；`raw` 文本接口保留每一位数字，这样的值以 `bigint` 或数字字符串传入（`trimHistory`、屏障与进度对象）；非整数、负数与非数字抛 `TypeError`/`RangeError`。同一类问题在文本进引擎的一侧：`cmd/web/entry` 的 `entry_parse_i64` 对超出 Int64 的数字按位回绕（2^64 + 4 读成 4），现在名册、屏障与裁剪下界里这样的数字是无效文本，整条拒绝。
- **已展示的认证结果可以被当作压缩输入**（G04-A，验收复现）：A 删除 X、B 尚未收到删除时，`certifyCompaction` 正确拒绝（缺 B 的确认），但 `alice.compact(alice.compactionCandidate())` 仍返回 `{ tombstones: 1, logEntries: 2 }`——认证只对计算它的那份状态有效，而底层操作不问屏障来路，浏览器面板的 Compact 也直接套用 Certify 展示过的屏障。现在 `certifyAndCompact(reports)` 是默认入口，每次都在当时的状态与名册上重新认证；面板的 Compact 与 Trim 不再使用预览结果。受信任的 `compact()` 保留给“在别处认证且确知状态未动”的宿主，文档与示例一律优先安全入口。
- **整数解析回绕与逻辑时钟溢出**（G04-C，验收复现）：`snapshot.mbt` 的 `parse_i64` 逐位累乘而不检查上界，也不拒绝负号——`9223372036854775808` 读成 `-9223372036854775808`、`18446744073709551617` 读成 1；`reserve_time` 在最大时钟上加一后回绕。公开 SDK 路径 `Session.fromJSON(saved).createCard("test")` 因此在记录时钟为 `9223372036854775807` 时返回 `alice@-9223372036854775808` 并把记录时钟写成负数，时钟为 `9223372036854775808` / `18446744073709551617` 时返回与更早发出的编号相同的 ID。同一处缺陷还在：同步请求的 `have` 水位与应答的 `clock`、`compact` 条目、`fallback` 标志，v2 快照的时钟、墓碑序号、屏障、时间与标签计数，变更日志的序号与 floor，压缩屏障与成员确认里的负进度，标签计数器的加一，trace 的起始时钟，`cmd/web/entry` 之外的 relay 客户端与联合故障引擎各自的解析函数，以及浏览器宿主和 relay 客户端在记录无法解码时悄悄换一个新会话、再把旧记录覆盖掉。现在：引擎读的每一个数字都是非负 Int64，其余一律按格式损坏拒绝；最大时钟是合法状态，可以读、检查、导出与接收，继续写入时明确失败且全部持久化状态前后一致；不回绕、不静默截断、不在饱和后复用编号，不自动重置时钟、不改写者身份、不靠丢弃旧数据恢复写入。记录里时钟越界的旧缺陷产物（例如负数 ID）现在无法解码，原样保留并报出原因，交给人处理。浏览器宿主对无法解码的非空记录显示 `the stored record cannot be read: …`，所有会落盘的入口返回 `error undecodable record (…)`，不对外发请求或应答；`mutate` 不再因为空引用显示 `TypeError`，而是 `not saved: <引擎原因>`。relay 客户端遇到无法解码的记录文件拒绝启动且不覆盖。回放引擎对被拒绝的 `create` 明确报 `op-rejected`（v1/v2）或记一条 `rejected\tcreate` 事件（联合故障格式），独立 Python 参考模型按同样的 Int64 规则实现，边界轨迹与固定样本逐字节一致。独立原语（`GCounter::inc`、PN-Counter、`ORSet::add` 的点计数、LWW 寄存器）在 Int64 最大值上仍会回绕且没有失败通道，不在看板写入路径上，未改，见下方验证条目。

- **relay 进程在多个成员同时应答同一请求者时退出**（H12）：`web_relay_smoke.cjs` 的 `proto` 场景修复前连续 20 次失败 3 次、完整五场景 20 次失败 4 次，全部停在 `waitCards` 的 30 s 超时；失败现场里 relay 进程已不在，日志尾部是 `cannot start a new message before the last message end`（`@websocket.Conn::start_message` ← `send_text` ← `cmd/relay/core/server.mbt` 的 `send_frame`）。relay 为每条连接起一个任务，任一任务都可以直接向任一成员 `conn.send_text` 转发；同一连接的两次 `send_text` 重叠时第二次 `start_message` 终止整个进程，所有连接随之以 1006 关闭。现在每个成员槽位带一把 `@async.Mutex`，转发与该连接自己的应答都在锁内 `send_text`，广播目标先取好再发送。回归测试 `cmd/relay/core/integration_test.mbt` “three members answer one requester at once”（三名成员每轮各发两帧给同一请求者，逐轮逐字节核对 6 帧）修复前首轮 SIGABRT，修复后 relay 套件 13/13；修复后 `--only proto` 20/20、完整运行 20/20 通过（`evidence/h12/`）。`docs/RELAY_RFC.md` §3 写明同一成员的帧按到达顺序逐帧写出。同轮补上冒烟失败诊断与可重复路径（`--only` / `--repeat` / `--diag-dir`），并修正两处现场失真（宿主在打开 socket 时即显示 `relay connecting`；relay 在端口绑定成功后才打印 `relay listening`）。

### Verification

- H12：修复前 `--only proto --repeat 20` 17 成功 3 失败（330.8 s）、完整运行 20 次 16 成功 4 失败（434.3 s），7 份现场的 relay 日志同为 `start_message` panic；修复后两组各 20/20（248.7 s、321.3 s）；`moon test --target native cmd/relay/core` 13/13、`python3 tools/check_relay_tests.py` 通过；`moon test` 132/132 不变；默认调用仍打印原来的五段 `[ok]`；诊断路径在旧宿主（`02d88b0`）与端口被占两种合成场景下都保留了现场（`evidence/h12/`）。
- G04-A：`moon test` 117/117（`certify_test.mbt` 新增三例：缺成员/未知能力/v1/空名册拒绝且状态不变、过期报告保留墓碑而完整报告回收、认证展示之后学到的写者让下一次调用拒绝），`moon test --target js cmd/web/entry` 19/19、`moon test --target js cmd/sdk/core` 17/17（各新增两例，覆盖无效/缺成员/未知/v1 名册、完整名册、认证后状态改变、拒绝后三元组逐字节不变）。浏览器 `web_smoke.cjs` 的 certify smoke 新增“预览之后第三台设备加入并留下一枚墓碑”：旧名册点 Compact 得到 `compact refused: no confirmation from writer k-e: … (stored state unchanged)`，存储快照逐字节不变；预览后删掉名册里的报告，Compact 与 Trim 同样拒绝；补齐报告后两枚墓碑一起回收，报告行写明实际生效的屏障。把 `web/host.js` 换回修复前的版本，这一步在等待 `compact refused:` 时超时（旧宿主套用了预览的屏障）。`sdk_smoke.cjs` 断言 `raw.certifyAndCompact` 存在且示例页跑完“预览后加入设备被拒绝”的流程。代码指纹变化后，根证据与 G05 证据按门禁规则整轮重新生成：`moon test` 117/117，差分 18,000 例零不一致，G05 各层的事件数与计数同前一批，只有计时数字不同；一致性门禁与自检通过。
- G04-B 提交（`38b60a3`）时：`moon test --target js cmd/web/entry` 17/17（G04 7 例 + G04-B 2 例），`moon test --target js cmd/sdk/core` 15/15（G04 7 例 + G04-B 2 例），根套件 `moon test` 114/114 不变；G04-A 之后的计数见本节第一条。
- `tools/web_smoke.cjs` 六段 `[ok]`（原五段不变，新增 certify smoke：缺确认/unknown/v1 拒绝、过期与完整认证对照、v2 与未知对端的应答版本、旧备份新设备重连 `fallback=1 regressed=1 dropped=1`、恢复后回增量）；`tools/sdk_smoke.cjs` 两段 `[ok]`（认证示例页在浏览器里同时跑完 G04-B 的特殊写者名与数值边界流程）；`web_relay_smoke.cjs` 五段（G04-B 新增：写者叫 `__proto__` 时双向收敛）、`cross_device_smoke.cjs` 两段、`web_cli_interop_smoke.cjs` 三段均通过。Chrome 159.0.8154.113、Node v22.21.0、WSL 静态服务。TypeScript 声明用 tsc 5.6.3 `--strict` 对照一份消费者文件核对（既有调用不变，新增的 `bigint`/数字字符串入参与被拒绝的误用各就各位）。
- G04-C 提交时（原始输出在 `evidence/g04c/`）：`moon test` 132/132（`integer_safety_test.mbt` 新增 15 例；修复前当时写下的 12 例里 11 例失败），`moon test --target js cmd/web/entry` 19/19，`moon test --target js cmd/sdk/core` 20/20（新增 3 例），`moon test --target native cmd/relayclient/core` 11/11（新增 4 例），`moon test --target native cmd/stress/core` 11/11（新增 1 例，拒绝表加 7 行），relay 12/12；`moon run cmd/certify` 六段 `[ok]`（新增“写者编号用尽”一段）；浏览器五份冒烟共 19 段 `[ok]`（`web_smoke.cjs` 七段，新增 integer smoke：最大时钟重启后照常读出，Add / Rename / Move 得到 `not saved: error clock exhausted: …`，存储记录逐字节不变；`clock 9223372036854775808` 的记录启动即报无法读取，Add 被拒，记录不变）。修复前对照（`5b20de0` 的构建）：公开 SDK 路径返回 `alice@-9223372036854775808` / `alice@2` / `alice@2` 并把记录时钟写成负数，浏览器宿主显示“已保存，clock 1”并写出 `g04c-broken@2`，relay 客户端把记录文件覆盖成 `clock 2`；修复后三处都报出原因、状态逐字节不变。Python 参考模型按同样的 Int64 规则实现：v1 / v2 / 联合格式共 19 条边界轨迹（负数、2^63、2^64 + 1、最大时钟及其下一个、2^53）引擎与模型逐字节一致，固定样本与种子差分（v1 30 条、v2 12 条、联合 ci 层 12 条 10,843 行、原语 1,200 例）零不一致。独立原语在 Int64 最大值上仍回绕、没有失败通道，未改（不在看板写入路径上）。

## Unreleased — 多副本联合故障压力测试（G05，2026-12-21）

未发布，基于 G04 之后的工作树。公开 MoonBit API 不变；联合故障压力工具见 Added，五处会话恢复与压缩路径的缺陷修复见 Fixed，一处应答选择的变化见 Changed。

### Added

- 多副本联合故障压力测试（G05）：原生引擎 `cmd/stress` 回放 `moonboard-trace-v3` 轨迹——多副本、不同离线时长、延迟/乱序/重复/丢失的消息、保存后退出与进程重启、旧备份恢复与独立设备导入、裁剪与认证墓碑回收、增量与快照回退交替；独立模型 `tools/reference_v2.py`（`JointMachine`）回放同一文本并逐字节比较。`tools/joint_diff.py` 用固定种子生成轨迹，每个检查点的期望取自模型状态而不是引擎输出，并在模型上断言三条业务不变量；快速（CI）、中等、长时三层矩阵，失败保留种子、原始与缩减轨迹。十一份固定样本 `samples/joint_v3_*.txt` 各钉住一条规则或边界。`tools/joint_summary.py` 汇总各层的运行时间、峰值内存、历史长度、墓碑数量、快照字节与恢复时间，`tools/joint_fill_doc.py` 据此生成可靠性文档的七张结果表（一致性门禁核对它们与证据一致）；`tools/joint_fault_injection.py` 证明过早回收、删除元数据丢失、有效编辑丢失会被检出；`tools/joint_progress.py` 看一条轨迹在生成过程中的写入、回滚与每台设备持有的墓碑数；`tools/joint_sweep.py` 只在模型上跑 58 条轨迹；`tools/joint_growth.sh` 对照两种压缩进度表的成本；`tools/joint_hash_order.py` 证明一个种子在任何进程里给出同一条轨迹（CI：快速层 12 条轨迹与 3、10 副本各一条 2,000 步的全集群压缩轨迹在 5 种 `PYTHONHASHSEED` 下逐字节比对，并确认比对能抓住“按集合顺序取等待设备”的旧写法；`--layers` 在本地把中等层与长时层的每条轨迹在另两种哈希种子下重新生成，按 sha256 与 JSON 里记下的 `trace_sha256` 对账）；`tools/regenerate_g05_evidence.sh` 一键重生成 `evidence/g05/`（整轮约两小时；`PROVENANCE.txt` 记代码指纹、引擎二进制与各阶段退出码，`SHA256SUMS` 覆盖每个文件）。CI 新增引擎套件计数断言、固定样本与快速层、种子可复现核对、联合故障注入四步；代码指纹纳入 `cmd/stress` 与两个 G05 脚本。一致性门禁新增对 `evidence/g05` 的五项核对（完整、清单、指纹、固定样本都在 CI 与记录里、文档表格等于证据），自测各有负向用例。
- 文档：`docs/G05_JOINT_RELIABILITY.md`；`docs/HISTORY_COMPACTION_RFC.md` §5.5 新增第 4 条（回滚丢弃的删除经备份回流）、第 5 条（恢复回滚点之后的存档带回已丢弃的操作）与第 6 条（回滚副本的快照抬高了对端对它的进度，再同步后永久分歧）三条边界、第 2 条补充“全部设备同时等待则永不再写入”、§4.2 实测补记（崩溃后名册遗漏写者）与长轨迹补记（墓碑数量不因压缩而自然有界：并集合并、最低报告、备份回流）、§9 新增九个待决决策点。

### Fixed

- `Session::import_history` 对「已裁剪到空、只剩 `floor` 行」的变更日志不恢复 floor（`newest` 为空时整段跳过，与注释「trimmed to nothing 时 floor 精确」矛盾）。宿主按「记录 + 进度 + 日志」重建会话后，这类副本的 floor 退成 0，对已经追平的对端每次都改回全量快照，直到下一次 `trim` / `compact` 之前不会自愈。现在空日志同样按导入的 floor 恢复；回归测试 `history_floor_test.mbt` “a rebuilt session keeps the floor of a log that was trimmed to nothing”。`tools/consistency_selftest.py` 的声明数与诱饵改为跟随门禁常量 `EXPECTED_TESTS`。
- 设备以同一身份恢复到旧存档后，经对端的全量快照或回退应答找回自己丢失的操作（建卡、改名移列、加标签、删除）。这些操作不在保留日志里，日志出现 floor 与首条记录都发现不了的内部空洞：水位低于空洞的对端来拉取时得到不含空洞变更的 `fallback 0` 应答，并把该写者记为已追平，变更此后不再传送。现在合并后若看板出现自身水位之上的本写者效果，就把自身水位与日志 floor 抬到该序号（`reacquire.mbt`）；正常同步不会出现这种效果，常规路径只多一次对合并涉及 id 的扫描。经 v1 快照找回的删除不带写者，仍无法识别。回归测试 `reacquire_test.mbt`；固定轨迹 `samples/joint_v3_rollback_reacquire.txt`；同身份回滚的另两条边界（回滚后先写入会复用序号、只靠增量拉取找不回自己的编辑）记录在 `docs/HISTORY_COMPACTION_RFC.md` §5.5 与 §9，交规划者决定。
- 会话只从记录恢复（崩溃：进度与日志没有落盘）后日志为空，按「空日志即断档」，水位低于记录时钟的对端本来都能得到全量快照。但随后一次回归重置、一次 `compact` 或一次 `trim_history` 会把 floor 抬进这段已丢失的区间，水位落在区间内的对端从此得到不含丢失变更的 `fallback 0` 应答并被记为已追平。崩溃后一次正常重启更隐蔽：宿主把这份空日志与记录一起存下，再按「记录 + 进度 + 日志」重建时，`import_history` 见到一条格式完好的日志就当作完整。现在会话记下丢失区间的上界（恢复时为记录时钟）：水位低于它一律判为断档，floor 只对区间之上的部分生效；上界随变更日志的可选 `lost <seq>` 行导出与导入，没有该行时，带自身写入的记录旁边一条空日志同样按丢失处理。回归测试 `history_floor_test.mbt` 五例（`G05:` 前缀：单独崩溃、崩溃后回归重置、压缩、裁剪、宿主重启存下空日志）；语义补记在 `docs/HISTORY_COMPACTION_RFC.md` §4.1。
- 自身水位被抬高时会话时钟不随之抬高。联合故障中等层（3 副本 × 4,000 步，种子 20264223）找出：找回的本写者操作经回归重置路径回到副本（该路径不把时钟抬到看板提示）后，水位升到 204 而时钟停在 93；本机记录只带时钟，按记录重建后水位退回 93、丢失区间也成了 (…, 93]，水位在 93 与 204 之间的对端得到空的增量应答、永远拿不到那段变更，认证屏障也随之偏低。现在 `advance_seen` 抬高本写者水位时同步抬高时钟（时钟永不低于自身水位），覆盖找回、回归重置与宿主回填进度三条路径。回归测试 `reacquire_test.mbt` 两例；去掉这段修复后两例均失败。
- 认证压缩回收了“卡的创建不被屏障覆盖”的墓碑，之后一份删除之前的旧备份能把卡复活。压缩感知合并只按“来访活卡的创建时间是否不高于屏障里创建者的条目”判定它是否过期，而经快照推送或导入拿到卡的成员对创建者没有进度，屏障里就没有它的条目或条目偏低；墓碑一旦回收，合并再也认不出这份过期状态。联合故障中等层找出（种子 20264223，3 副本 × 4,000 步），最小轨迹 `samples/joint_v3_reclaim_import.txt`（39 个事件：三副本各自认证压缩后导入旧备份，已删除的卡在三端全部复活）。现在 `Board::reclaim_tombstones` 只在屏障同时覆盖删除与卡的创建时回收；回归测试 `reclaim_test.mbt` 两例（创建不被覆盖时保留且旧备份无法复活；创建被覆盖时照旧回收且过期状态被丢弃），去掉这段修复后第一例失败。压缩报告里的 `tombstones` 在这类情形下会比之前少。
- 联合故障生成器（`tools/joint_diff.py`，未随版本发布）按 Python 的进程级哈希顺序遍历“等待再同步的设备”这个集合，同一种子在另一个进程里可能给出另一条轨迹：两台设备同时等待时，谁先收齐、谁先把自己的状态发回由进程决定——事件数不变，快照字节不同（提交前重跑快速层，12 条里 2 条的 `snapshot_bytes` 与记录不同）。固定种子因此只在一个进程内成立，失败种子本身不能重现失败。现在等待的设备按集群顺序处理，`tools/joint_hash_order.py` 在 CI 里用 5 种 `PYTHONHASHSEED` 生成快速层并逐字节比对；修复前记录的各层结果已作废并全部重跑。
- `tools/compaction_fault_injection.py` 的“回收过早”变异体还在找 `7395fde` 之前的回收条件，`7395fde` 把条件改成“删除与创建都被屏障覆盖”之后它找不到修改点，CI 的“压缩故障注入”一步会以 rc=2 失败（干净副本复核找出）。变异体改为去掉“删除被覆盖”这个条件，并新增“创建未被覆盖仍然回收”的变异体，由 `reclaim_test.mbt` 的 G05 用例抓住；三个变异体 3/3 被检出。
- 未随版本发布的文档与工具里的三处错（交回后的自查找出）：① `docs/G05_JOINT_RELIABILITY.md` 自 `9242155` 起丢失三张测量表——填表脚本靠表头里有没有 `restart` 区分测量表与恢复时间表，而测量表的表头有 `restarts / crashes`，六张表都成了恢复时间表；现在七张表由 `tools/joint_fill_doc.py` 生成并经门禁核对。② `evidence/g05/` 里长时层记录的轨迹不是 `--layer long` 生成的那三条：显式命令给的 `--seed` 已含“副本数 × 1000”，`joint_diff.py` 又加了一次；现在记录的就是 `--layer long` 的三条（种子 20264221、20266221、20271221）。③ `evidence/g05/` 此前由仓库之外的临时脚本产生、门禁不看它；现在由 `tools/regenerate_g05_evidence.sh` 写出并经门禁核对（见 Added）。另删去 `tools/joint_diff.py` 里重复定义的 `expect_tombstones`（两份内容相同）。

### Changed

- 只从记录恢复、尚未导入日志的会话，对已经应用到记录时钟的对端改回空的增量应答（`fallback 0`，此前因日志为空回退全量快照）；水位低于记录时钟的对端照旧得到全量快照。变更日志因此多一行可选的 `lost <seq>`，0.2.0 的读取方跳过它。入口层用例 `S1-4: without a seeded history a peer behind the saved clock falls back to a snapshot` 按新语义改写（entry 仍为 15 例）。

### Verification

- `moon check` 通过；根套件 `moon test` 在 G05 验收时为 114/114，G04-A 之后重跑为 117/117，G04-C 与 H12 之后重跑为 132/132；`moon test --target native cmd/stress/core` 10/10（G04-C 后 11/11），`python3 tools/check_relay_tests.py --suite stress` 通过；一致性门禁与自检通过。
- 固定样本 11/11 引擎与模型一致（含回滚后复用序号 `joint_v3_rollback_reuse_seq.txt` 与只拉取找不回自己编辑 `joint_v3_rollback_pull_only.txt` 两份补上的边界轨迹）。快速层 12 条 10,843 行、中等层 24 条 161,325 行、长时层 3 条 294,366 行（3 副本 120,000 步、5 副本 48,000 步、10 副本 24,000 步）全部逐字节一致，模型的三条不变量零违反；模型扫描 58 条全部保持不变量。`tools/joint_fault_injection.py` 3/3、`tools/v2_fault_injection.py` 3/3、`tools/sync_fault_injection.py` 4/4、`tools/compaction_fault_injection.py` 3/3；`tools/joint_hash_order.py`：快速层与两条全集群压缩轨迹在 5 种 `PYTHONHASHSEED` 下逐字节相同，旧写法被比对抓住；中等层与长时层 27 条轨迹在另两种哈希种子下重新生成，sha256 与记录一致。全部证据由 `tools/regenerate_g05_evidence.sh` 写出：2026-12-24 生成；G04-A 改动根包源码（代码指纹变化）后，于 2026-12-24 至 12-25 按门禁规则整轮重新生成，各层轨迹的事件数、`trace_sha256` 与全部计数、字节字段与前一批相同，只有计时、CPU 与内存数字不同；G04-C 与 H12 再次改动引擎与 `cmd/relay` 后，于 2026-12-25 11:24 至 13:26 整轮重新生成（代码指纹 `00fcff14…`），事件数、`trace_sha256`、计数与字节字段仍与前两批相同，只有计时、CPU 与内存数字不同。`evidence/g05/PROVENANCE.txt` 记当前这一批的代码指纹。
- 长时层资源（WSL2，AMD Ryzen 7 8845H，三条并行；数字取自 2026-12-25 的重跑）：引擎 127.3 s / 峰值 51.5 MB、83.1 s / 35.5 MB、318.2 s / 60.1 MB；模型生成加重放 1,120、740、3,151 s，Python 模型决定节奏；进程墙钟 1,248、823、3,470 s；每次事件引擎平均 0.79、1.14、5.25 ms。原始日志、JSON 与校验和在 `evidence/g05/`。
- 长时层的两处结论：第一次“3 副本 × 120,000 步”通过但第 13,000 步后无写入（全部设备同时等待），已作废并修正生成器（`evidence/g05/generator_stall.txt`）；墓碑数量不因压缩而自然有界，长时层因此带全集群压缩并把 5、10 副本的步数定为 48,000 与 24,000（`evidence/g05/tombstone_growth.txt`，RFC §4.2 长轨迹补记）。

## 0.2.0 — 离线恢复、跨设备同步与历史压缩 (2026-12-21)

Install with `moon add kkkkikun/moonbit-crdt@0.2.0`.

> 逐里程碑的详细记录见下方各 "Unreleased —" 开发记录。

### Added

- 离线看板引擎：`Board`/`Card`/`Session`，稳定 `writer@time` 卡片 ID，标题/列
  LWW 寄存器，标签 OR-Set，删除墓碑（单调合并），可交换快照 v1 与本机恢复
  记录分离。
- 增量同步（S1）：按 writer 进度交换、按卡合并、历史断档回退全量快照；
  浏览器宿主（`cmd/web` + `web/`）以 IndexedDB 单事务保存文档/进度/变更日志，
  service worker 离线可用，重复/乱序/断档投递均收敛。
- 跨设备传输（S2）：WebSocket relay（`cmd/relay`，native），房间模型与
  `moonbit-crdt-relay-v1` 信封（`docs/RELAY_RFC.md`），与浏览器宿主的
  `moonboard-sync-*` 消息复用。
- 历史压缩（S3）：认证屏障（`compact_barrier` / `with_compact_barrier`），
  屏障感知合并（迟到旧状态不再复活已删卡片），墓碑回收
  （`reclaim_tombstones`）与回归重置过滤（`filtered_for_barrier`）。
- 宿主认证（F01）：`certify_compaction` 把每个设备的进度与适配器能力汇报
  汇成屏障，或在写者集不闭合、汇报过期、能力未知/仅 v1 时拒绝；
  `compaction_candidate` 提供引擎侧候选水位；`moon run cmd/certify`
  演示完整认证、过期汇报对照与旧备份在新设备上的恢复。
- 可解释恢复轨迹（F02）：`moonboard-trace-v2` 新增 `certify` / `compact` /
  `sync` / `expect-card` / `expect-dropped`；回放输出记录版本、认证屏障、
  回退原因（`no-progress` / `regression` / `history-gap` / `incremental`）、
  丢弃计数与最终字段；`Session::sync_decision` 无副作用地给出原因。浏览器
  新增 Recovery trace 下载与 MoonBit 预览；`cmd/trace` 在检查点失败时退出 1。
- v2 增量删除元数据（G01）：`moonboard-sync-reply-v2` 的增量 `change` 保留真实
  删除写者与序号；v1 应答逐字节不变且未知来源墓碑永不回收；`snapshot.mbt`
  拒绝 v1 四字段 `del` 且失败不改状态；固定样本与互通矩阵见
  `docs/SYNC_DELETE_METADATA.md`。
- 快照解码器就地填表（G02）：`Board::from_parts` 与解码循环直接填充
  `cards`/`deleted`/`compact` 映射，线格式、错误路径与失败不改状态语义不变；
  10 万步增长矩阵恢复中位数降到 108/106/56 ms（none/trim/reclaim，旧解码器
  约 13.2/12.0/3.0 s），见 `docs/BASELINE.md`。
- v2 独立参考模型（G03）：`tools/reference_v2.py` 独立实现认证、压缩、增量与
  回归重置预期；`v2_diff.py` 支持固定反例、多副本随机差分与失败缩减；
  `v2_fault_injection.py` 验证过早回收、删除元数据丢失、有效编辑丢失均被检出；
  CI 接入模型自检、固定轨迹、12 例子集与故障注入。
- 同任务生态对照（F03）：两套最小消费者（本项目与 `mizchi/converge@0.3.1`）
  执行离线改名 + 离线移列、重连、保存/恢复与再编辑；脚本
  `tools/ecosystem_compare.sh` 编译运行并断言两边字段。结果、语义差异与未验证
  范围见 `docs/ECOSYSTEM_TRIAL.md`（作者自测，不构成第三方采用）。
- JS/TS SDK（S4-1）：`cmd/sdk` + `sdk/`（`globalThis.moonbitCrdtSDK`），与
  浏览器宿主一致的（记录、进度、变更日志）三元组契约，Node/浏览器示例。
- 文档站（S4-2）：`docs/site/` 七页静态站；`cmd/examples` 三个申报场景可执行
  示例。
- 赛事合规：`docs/PROPOSAL.md`（已过初审）、`PROPOSAL_ALIGNMENT.md`、
  `PROVENANCE.md`、`ECOSYSTEM.md`；CI 覆盖 wasm-gc/JS/native 检查与构建；
  `.mailmap`。

### Changed

- **公开字段类型变更**：`Board` 的公开只读字段 `deleted` 从 `Map[String, Bool]`
  变为 `Map[String, Tombstone]`（墓碑携带删除写者与序号，供压缩回收判定），并
  新增只读字段 `compact : Map[String, Int64]`（认证屏障）。直接读取这两个字段
  或对 `Board` 做全字段模式匹配的 0.1.0 调用方需改用 `Board::is_deleted`、
  `Board::tombstone` 与 `Board::compact_barrier`。快照、本机记录与同步应答的
  v1 文本格式保持可读。

### Verification

- `moon test` 101/101（43 单元 + 10 属性 + 48 回归）；relay 套件 12/12
  （native）；SDK 套件 6/6（JS，CI 计数断言）。
- `moon run cmd/certify`：完整认证回收墓碑（tombstones=1）、过期汇报保留
  墓碑（tombstones=0）、未知能力拒绝、旧备份在新设备上丢弃 1 条编辑并收敛。
- `moon run cmd/trace -- "$(cat samples/trace_recovery_v2.txt)"`：回归副本
  `fallback 1 reason=regression dropped=1`、随后恢复增量，最终字段
  `done B@2 Y2`；篡改任一检查点时命令退出 1。
- 差分 harness 四种子合计 18,000 例 0 不一致；轨迹差分 200 例 0 不一致；
  v2 独立模型 4 条固定反例 + 12 例种子子集（另测 40 例 max-events 60）
  全部一致；v2 故障注入 3/3 检出并恢复；原语/同步/压缩三套故障注入全部捕获
  注入缺陷（同步 3/3、压缩 2/2、原语 2/2）。
- 浏览器烟测五段 `[ok]`（web / transport / trace / incremental / recovery）；
  候选包安装烟测与独立消费者烟测通过；下游自有产品 `moonbit-rounds` 的
  `0.1.0` 公开包基线 `moon test` 7/7、`0.2.0` 候选固定 `0.1.0` 本机记录/快照
  迁移测试 7/7（恢复、继续编辑、保存重启、操作编号连续、第二设备旧快照与
  双端合并具体字段）通过；候选结果不替代正式发布后的 registry 升级复验，
  详见下游 `docs/UPGRADE.md` 与 `docs/ACCEPTANCE.md`。
- 基准与边界实测见 `docs/BASELINE.md` 与 `evidence/`（含压缩前后对照、
  G01 v1/v2 增长对照、G02 解码器前后对照与增量变差场景）。

### Known limitations

- 外部试用（B06）尚未进行；C04 年度优化范围待规划者确认。
- 压缩屏障覆盖整段历史：落后 1 条的副本也会收到全量回退（`docs/BASELINE.md`
  S3-5 记录缓解手段）。
- 列内无拖拽排序（`(column, card id)` 稳定序，v0.2 承诺范围）。
- SDK 与浏览器宿主要求宿主持有（记录、进度、变更日志）三元组；只存记录会
  失去增量能力。
- 宿主认证 API 目前由核心库与 `cmd/certify` 使用；浏览器宿主与 SDK 的接线
  属 F02 之后的工作。恢复设备若只保存本机记录、未保存变更日志，丢弃编辑
  计数会归零（可见结果仍正确）。
- v1 增量应答与未知来源墓碑仍不携带/不推断删除写者与序号，按规则永不回收；
  只有 v2 应答与已知来源墓碑可回收，旧式 v1 全量快照交换仍可能让已回收墓碑
  重新出现。
- RFC §9 冲突裁决按默认「删除胜」实现，待规划者确认。

## Unreleased — 历史水位与历史增长基准（2026-12-16）

### Fixed

- **裁剪后的虚假断档**：`Session::compact`、回归重置或 `Session::forget_history`
  之后，已追平的对端在下一次同步仍会收到一次全量快照。断档判定原以日志最老
  一条推断裁剪位置并假定自身序号连续，而同步把会话时钟抬到对端时钟提示后，
  自身序号会跳号。现在会话显式记录裁剪水位，按“请求方水位是否低于水位”判定；
  水位随 `export_history` 的可选 `floor` 行保存（旧版读取方忽略该行，没有该行
  的导入不会降低水位）。合并结果与应答格式不变。
- 同步故障注入新增第三个变体（把旧判定重新注入），由 `history_floor_test.mbt`
  的回归用例捕获，实测 `[verdict] 3/3 sync faults detected`。

### Changed（等价改动）

- 编码、反转义与视图渲染改用 `StringBuilder`，`answer_sync` 从变更日志尾部
  反向扫描到请求方水位为止，输出逐字节不变。长离线大面积变更的增量交换从约
  330 ms 降到约 26 ms（本机、debug 构建、改动前后各两轮，见
  `docs/BASELINE.md`）。

### Added

- `Session::trim_history(floor)`：不需要屏障的日志裁剪，返回裁掉的条目数；
  `Board::tombstone_count`。
- `cmd/growth` 与 `tools/growth_bench.sh`：固定 2,000 卡的历史增长基准，
  比较不压缩、仅裁日志、认证回收三种策略在 1 千 / 1 万 / 10 万步下的存活卡、
  墓碑、日志项、快照字节、追赶字节、回退次数、恢复耗时、墙钟与峰值内存；
  1,000 步的终态与独立 Python 参考逐字节一致。CI 以 `GROWTH_STEPS=1000`
  运行烟测。

## Unreleased — 赛事合规与可追溯性（2026-12-09）

### Added

- `docs/PROPOSAL.md`（已通过初审的申报书存档，联系方式已移除）与 `docs/PROPOSAL_ALIGNMENT.md`（申报承诺 vs 交付、三个使用场景的可运行证据、本期贡献）。
- `docs/PROVENANCE.md`：原创性、学术参考范围、第三方依赖许可证与仓库生成物来源。
- `docs/ECOSYSTEM.md`：mooncakes.io 重叠审计与差异化说明。
- `.mailmap`：统一三个提交身份。

### Changed

- CI 增加 `moon build`（wasm-gc）、`moon build --target js cmd/web` 与 `moon check --target native`，覆盖章程要求的检查、构建与测试。
- 三分钟演示录像降级为可选展示材料（负责人决定；赛事章程与初审通知均未要求视频）。

## Unreleased — v0.3 browser host (in progress, 2026-12-04)

### Added

- `cmd/web`: the same `Session`/`Board` API compiled to a JS browser entry;
  `web/index.html`, `web/host.js` and `web/sw.js` form a static page with a
  service worker and an IndexedDB store.
- B01: two isolated browser configurations get different writer ids; after the
  first online load the page reloads offline from the service worker and still
  creates cards (`web-a@1` → `web-a@2`).
- B02: `host.js` performs the whole read-modify-write in one IndexedDB
  transaction (`tx.oncomplete` gates "saved").  Two tabs of one configuration
  produce distinct operation times (`web-a@1`/`@2`/`@3`); a simulated abort
  (`?failtx=1`) shows "not saved" and leaves the store unchanged; an offline
  force-close/reopen keeps all four cards and the writer id.
- B03: `web/host.js` adds a minimal transport over `BroadcastChannel`
  (`?sync=1`) that exchanges only the exchangeable full snapshot and merges
  with the core `Session::receive_snapshot`; the "transport online" switch
  drops messages and reconnecting/restarting rebroadcasts the full state.
  Headless Chrome: disconnected edits stayed local (`node-a@3`/`node-b@3`),
  a restart reconverged to four cards, a second disconnect/reconnect reached
  six cards, and duplicate sync plus a late two-card snapshot left both sides
  identical (`node-a@1/@3/@4`, `node-b@2/@3/@4`).
- B04: `board-trace-v1` (in `trace.mbt`) records operations and snapshot
  deliveries; the browser downloads the demo trace and shows the MoonBit
  replay view, `cmd/trace` replays the same text through the public `Session`
  API (the `cmd/replay` grammar is untouched), and `tools/reference_board.py`
  replays it independently. `tools/trace_diff.py` runs a fixed-seed
  differential (200 generated traces: 0 mismatches) and prints the seed plus a
  minimal rerun case on failure. Headless Chrome: downloaded trace ==
  `samples/trace_v1.txt`, and browser preview == CLI == Python.
- `tools/build_web.sh`, `tools/web_smoke.cjs`; measured with headless Chrome on
  2026-12-04.
- C01: `cmd/loads` runs three deterministic board loads (20 cards, 2,000 cards
  with a single-card change, 500 shared cards with 1,000 offline operations per
  replica). `docs/BASELINE.md` records the measured bytes/times and the key
  observation that a full merge costs the same whether one card or all cards
  changed (43.08 ms vs 42.83 ms).
- C02: `sync.mbt` adds incremental sync — `Session::sync_request`,
  `answer_sync`, `apply_sync_reply`, `sync_pair`, plus `history_length` and
  `forget_history`. Change numbers use the persistent write clock, replies
  coalesce to the latest state per card (or the delete tombstone), and a
  missing history (first sync, restart gap) falls back to one full snapshot
  and advances the peer's watermark. Measured: a one-card change on a
  2,000-card board replies 338 B and applies in 66 µs (full snapshot 122,653 B
  / 42,833 µs); for 1,000 scattered offline edits per replica the coalesced
  exchange is 145,164 B / 321 ms, larger than two full snapshots — the
  documented boundary is in `docs/BASELINE.md`. The single-card test also
  drives tag add/removal and a concurrent add-wins case through incremental
  replies, asserting both user-visible tags and byte-identical snapshots. A
  tag added concurrently with a card's deletion is also rejected, and the
  deleted card stays invisible on both replicas.
- D01 (local matrix): `samples/local_v1.txt` is a fixed v1 recovery record;
  `upgrade_test.mbt` reads it and `samples/snapshot_v1.txt` with a new engine,
  resumes the clock (`N@3`/`N@4`, `L@4`), catches up across a restart via
  incremental sync, and drops a 500-change history to exercise the full
  snapshot fallback (`fallback 1` → `fallback 0`). Matrix and the pending
  real-release rows are in `docs/UPGRADE.md`.
- C04 preparation: `moon run cmd/sync` demonstrates on a 20-card board a
  286-byte incremental reply (full snapshot 1,105 B), a forced full-snapshot
  fallback after `forget_history` (1,739 B, `Roadmap v3` restored), and the
  return to incremental (285 B), exiting 1 on any mismatch. `docs/PHASE_C.md`
  aggregates the measured gains/costs and records the annual optimization
  choices (P1 threshold, P2 browser sync, P3 history compaction, P4 downstream
  interface) for the planner. C04 stays open until C03 and the planner's
  decision.
- Sync stress: `sync_stress_test.mbt` runs a fixed-seed (20261204) three-replica
  simulation with random offline edits, restarts and duplicate/out-of-order
  replies. It tracks the LWW winner for every title/column independently and
  asserts every deleted card stays invisible and all three snapshots converge.
- Sync fault injection: `tools/sync_fault_injection.py` copies the tree, removes
  the delete tombstone from `delete_card` in one mutant and the history-gap
  fallback in another, runs `moon test`, and requires each covering test to go
  red by name. Measured: baseline 61/61, verdict `2/2 sync faults detected`.
  Wired into CI after the consistency-gate self-test.
- Stress-harness correction: a sync reply is computed against the requester's
  progress, so the stale-reply replay now targets only the original requester.
  Delivering a reply to another replica advanced its watermark past changes it
  never received and produced a false "resurrected delete". The restart branch
  was also unreachable once replies existed; it now has its own operation.
  After both fixes a scratch campaign of 40 seeds x 400 steps with real
  restarts passes, asserting concrete LWW/deletion data and byte-identical
  snapshots; a further 100 seeds (41-140) x 600 steps also all pass.

### Still open in B

B05 candidate materials, B06 external trial (depends on the owner's
invitations).

## Unreleased — v0.2 offline board engine (2026-12-04)

The first application-level deliverable: two offline board replicas keep their
edits across a restart and a full-snapshot exchange.  The four v0.1 primitives
and the `cmd/replay` operation grammar are unchanged, so old replay inputs and
the differential harness keep working.

### Added

- `Board` / `Card` (`board.mbt`): cards with a stable id, per-field
  `LWWRegister` title/column, OR-Set tags, monotonic deletion tombstones and a
  deterministic `(column, card id)` view.
- `Session` (`session.mbt`): injected `ReplicaIdentity`, a logical write clock
  that never reuses a time after restart, create/rename/move/tag/delete, a
  full-state merge that raises the clock to the remote hint, and the rule that
  importing an exchangeable snapshot keeps the local writer id.
- Snapshot v1 (`snapshot.mbt`): separate exchangeable document snapshots and
  local recovery records, deterministic percent-encoded line format, explicit
  `SnapshotError` results for unknown versions, truncation and wrong documents.
  Fixed sample: `samples/snapshot_v1.txt`.
- `cmd/board`: offline edit → save → restart → exchange → edit-again demo.
- `docs/QUICKSTART.md` and `tools/consumer_smoke.sh`: a separate MoonBit module
  in a temporary workspace imports the local package and restores a session.
- 12 new integration tests in `board_test.mbt` (A02–A06); the suite is now
  **49 tests** (28 unit + 10 property + 11 regression).  `moon test` on the
  recorded tree: 49 passed, 0 failed.

### Compatibility

- No existing public primitive signature changed; `GCounter`, `PNCounter`,
  `ORSet` and `LWWRegister` tests still pass.
- Snapshot format v1 is the first version, so there is no older format to
  upgrade from yet; the fixed sample is now part of the compatibility test.

## Unreleased — the sixteenth-review fixes (2026-11-26)

Fixes for the **three m-level** findings of the **fourteenth** independent
review (`qa/independent_review_round14.md` in the project workspace) that the
guard itself was responsible for. The findings are about the *guard*, not
about the library: the fourteenth round's own fix for the thirteenth review
(m-1/m-2/m-3) had opened a wider false-positive surface and left a
separator-shaped escape, and the wording probe had anchored itself on text
that the guarded source also contains.

### Prose is no longer read as a breakdown (m-5)

The affinity test asked whether *any* of a triple's three category names
contained `unit` / `property` / `regression` / `test` / `case`. That is a
word-shape test, so ordinary prose was reported as a contradicting breakdown
and the gate exited 3 on a perfectly healthy README — for instance "The
harness reports 3 case classes, 2 case groups and 1 case family." or the
Chinese "我们运行了 3 单元测试, 2 单元测试 and 1 单元测试。".

The judgement is now a **category-kind** test: a triple is a breakdown of the
suite when its three category names fall on **three different kinds** of test.
Three names of the same kind are not a breakdown, and neither is a triple that
names no kind of test at all. The escape side is untouched: a contradicting
breakdown that *does* name three different kinds is still reported wherever it
appears, and a triple that is not a breakdown is still reported when its own
sentence declares a test count **outside the triple** (the counts of the
triple itself are not such a declaration).

The diagnostic no longer calls prose a "test breakdown", and the category
name no longer swallows the tail of the sentence: the last word of a category
name may not be a function word, so the third category of "… 1 test batch
during development." is `test batch`, not `test batch during`.

### The separator is no longer the only way in (m-6)

The separator set was `,` `+` `;` `、` `，` `and`. A contradicting breakdown
written as `16 unit test cases / 11 property test cases / 11 regression test
cases` — or with `&`, or with a dash — was therefore **invisible**, and the
gate exited 0 on a README that contradicts itself. `/`, `&` and the dashes
(`–`, `—`, `~`) are separators now; `&` excludes HTML entities, so an entity
cannot become a separator.

### The wording probe no longer anchors on text the source also contains (m-7)

The probe rewrote one literal phrase of a diagnostic message. The same phrase
also appeared in a **comment** of the guarded source, so rewriting the two
messages left the probe rewriting the comment instead: it compared the gate
with itself, reported PASS and verified nothing. Rewriting the comment as well
made the phrase disappear and the probe report FAIL — CI red over a change in
which not one line of behaviour moved.

The probes are anchored on **structure** now: the wording probe finds every
`problem(code, message)` call by AST and replaces the **message** argument,
the comment probe strips every comment token, and a third **control** probe
changes the declared test count — a criterion change the matrix must see, so
that the first two cannot be tautological. None of them refers to a phrase the
guarded source contains, so rewriting a message or a comment can no longer
turn the selftest red.

## Unreleased — the thirteenth-review fixes (2026-11-26)

Fixes for the **three m-level** findings of the thirteenth independent review
(`qa/independent_review_round13.md` in the project workspace). The one **S**
finding — the public history still contains commits signed with a real name —
is an outbound action and is tracked outside this file.

### The breakdown guard no longer misses a contradicting breakdown (m-1)

The generic probe read category names of at most **two** words and only judged
triples that sat in a sentence declaring a test count. A second, contradicting
breakdown written with three-word category names (`16 unit test cases, 11
property test cases and 11 regression test cases`, sum 38 against a declared
37) or with a category name outside the whitelist in a sentence that declares
no count was therefore **invisible** — the gate exited 0.

The probe now accepts up to three words per category name, and a triple whose
category names refer to a kind of test (`unit`, `property`, `regression`,
`test`, `case`) is judged wherever it appears: if its sum contradicts the
declared count, it is reported.

### The guard no longer calls a compliant statement a defect (m-2)

The same round found the opposite failure: the old sentence-level proxy
reported *any* triple with non-whitelist category names that sat next to a
test count, so the perfectly compliant sentence "The 37 tests are organised as
12 unit suites, 14 property suites and 11 regression suites." (sum 37) made
the gate exit 3.

The judgement is now made on the **sum**, not on the sentence: a triple whose
sum equals the declared count is a compliant statement and is not an error;
a triple whose sum contradicts it is. The scope of that rule — and what it
does *not* cover — is stated in `README.md` §4.8.

### The negative regression asserts behaviour, not wording (m-3)

The selftest matched the **error text** (`the same sentence declares`), so a
harmless rewording of one message turned CI red — and the cheapest way to
answer a red CI is to loosen the assertion, which is exactly how a tautological
regression comes back. Every diagnostic now carries a stable machine code
(`anchor-sum`, `anchor-missing`, `whitelist-sum`, `category-sum`,
`declared-sum`), the selftest asserts on the number of problems and the code,
and a selftest case re-runs the whole matrix against a copy of the gate whose
wording was changed — the verdicts must not move.

The selftest also grew the mutants the review used: three escaping breakdowns
and one compliant statement that the previous version of the gate mishandled.
Copied onto the previous tree the selftest **fails** (exit 1) with
different reasons per case, which is what makes it a regression test instead
of a tautology.

The evidence was regenerated on the build server after these changes
(`tools/regenerate_evidence.sh`, exit 0), so the recorded fingerprints match
the current tree again. Benchmark figures are load-dependent and differ per
run — that is stated in `README.md` §4.7.

## Unreleased — the eleventh- and twelfth-review fixes (2026-11-26)

Fixes for the findings of the **eleventh** and **twelfth** independent
reviews (`qa/independent_review_round11.md` and
`qa/independent_review_round12.md` in the project workspace). The one **S**
finding — the public history still contains commits signed with a real name —
is an outbound action and is tracked outside this file.

### The breakdown guard no longer depends on how the sentence is written (m-8)

Round eleven found that the guard which cross-checks the README's
`16 unit, 10 property, 11 regression` breakdown against the declared test
count could be **switched off by rewriting the sentence**: with the
parentheses changed to `16 unit + 10 property + 12 regression` (or `;`, or
`and`) neither the whitelist pattern nor the generic detector matched it, so
the sum of the breakdown was never verified at all — and a legal triple
planted elsewhere kept the fail-closed branch quiet.

The guard now **anchors** on the sentence that declares the count
(`N tests in total (...)`), takes the three numbers out of the anchor and
adds them up, whatever the separators are. If the anchor is missing or does
not list exactly three counts, the guard **fails closed**.

### The guard accepts every way of spelling the breakdown, and stops
### mistaking prose for a breakdown (m-5, m-6)

The whitelist probe now accepts `,` `+` `;` `and` `、` `，` as separators and
`unit tests` / `property tests` / `regression tests` as category names, so a
*second*, contradicting breakdown written in another style is checked as well.

The generic probe used to report **any** three numbers followed by three words
as a broken breakdown, which turned ordinary prose — "We ran 5 benchmarks, 3
suites and 2 oracles during development." — into a false positive. A triple
whose category names are outside the whitelist is now reported only when it
sits in a sentence that declares a test count.

### The negative regression can finally tell "fixed" from "not fixed" (m-8 / M-2)

`tools/consistency_selftest.py` runs the guard over mutated copies of the
README and requires every mutation to be caught. Its decoy is now a **legal**
triple (12 unit, 14 property, 11 regression — sum 37), so a mutation can only
be reported by the rule under test, and the mutations that change the
sentence's shape have to be reported by the **anchor** rule specifically.
Copied onto a tree without that rule the selftest **fails** (exit 1) — the
previous version passed on a vulnerable tree as well and therefore proved
nothing. CI runs it on every push.

The evidence was regenerated on the build server after these changes
(`tools/regenerate_evidence.sh`, exit 0), so the recorded fingerprints match
the current tree again. Benchmark figures are load-dependent and differ per
run — that is stated in `README.md` §4.7.

## Unreleased — the ninth- and tenth-review fixes (2026-11-25)

Fixes for the **n1** finding of the ninth independent review and the **n3**
finding of the tenth independent review (`qa/independent_review_round9.md` and
`qa/independent_review_round10.md` in the project workspace). The one **S**
finding — the public history still contains commits signed with a real name —
is an outbound action and is tracked outside this file.

### The test-breakdown guard can no longer be switched off by renaming a category (n1, n3)

The guard that cross-checks the README's `16 unit, 10 property, 11 regression`
breakdown against the declared test count used to **skip silently** when the
category names were not in its whitelist: the whitelist pattern matched
nothing, the loop body never ran, and the breakdown's sum was never verified
at all. Round nine changed it to **fail closed** — a generic
`N word, N word, N word` detector reports the breakdown as unverified when the
whitelist does not match.

Round ten found that this fix could still be **bypassed with a decoy**: the
fail-closed branch only fired when the whitelist matched *nothing*, so renaming
the real breakdown's categories while planting one legal whitelist triple
elsewhere kept the branch from running, and the real breakdown's sum went
completely unchecked.

The gate now judges **every generic triple on its own**: each one must be
covered by a whitelist match at the same position, or its sum counts as
unverified. A decoy can no longer hide the real breakdown. Verified on the
build server: renaming a category, renaming it together with a decoy, and
renaming it with a wrong sum are all rejected (exit 3); inserting a decoy
alone, keeping a correct breakdown and the prose "18,000 cases, 0 mismatches"
are all accepted (exit 0).

The evidence was regenerated on the build server after this change
(`tools/regenerate_evidence.sh`, exit 0), so the recorded fingerprints and the
README's benchmark figures match the current tree again. Benchmark figures are
load-dependent and differ per run — that is stated in `README.md` §4.7.

## Unreleased — the eighth-review fixes (2026-11-25)

Fixes for the **1 M + 8 m** findings of the eighth independent review
(`qa/independent_review_round8.md` in the project workspace). The one **S**
finding — the public history still contains commits signed with a real name —
is an outbound action and is tracked outside this file.

### The evidence script no longer fails on a healthy tree (M1)

The seventh review added a *second* consistency pass at the end of
`tools/regenerate_evidence.sh`, and that pass had two defects that made the
script **exit 3 on a perfectly healthy tree**:

* it checked `<repo>/evidence/` — the *previous* run's logs — instead of the
  `$OUT` directory it had just written;
* it required the README's benchmark figures to equal the freshly recorded
  ones. A benchmark value depends on the machine's load, so re-running the
  evidence **necessarily** produces a different number. Comparing them was
  comparing a fresh measurement with a frozen one.

The comparison now belongs where it can succeed — the clean-tree check (CI,
running against the committed `evidence/`) — while the regeneration run checks
the thing it is actually responsible for: *were these logs produced by the
current sources?* `check_consistency.py` gained `--evidence-dir` (which
directory to check) and `--skip-bench-cross-check` (skip the load-dependent
comparison); the script passes both and then prints the new benchmark line so
the README can be synced.

### The gate can no longer be walked around (m2, m3, m4, m5, m6)

* **m2** — a declaration inside a `~~~` fence, an indented code block or an
  HTML comment still satisfied the "the README declares N tests" check. All
  three are now stripped, and an unpaired fence of either flavour is reported
  instead of silently swallowing the rest of the file.
* **m3** — the suite breakdown was checked with a single regex match, so a
  correct triple early in the document masked a wrong one later on. Every
  triple is checked now.
* **m4** — the same pattern also matched the prose phrase *"18,000 cases, 0
  mismatches"* and reported a bogus breakdown of `[1, 0, 0]`. The category
  names are now an explicit whitelist and a thousands separator cannot satisfy
  the pattern. The coverage pattern likewise requires its family tag.
* **m5** — `evidence/environment.txt` was not in the freshness list even
  though the comment above the list said it was; it is checked now, and its
  `code-fp:` spelling is recognised.
* **m6** — the README-vs-evidence comparison could be defeated by changing
  the log *and* the README together. `evidence/MANIFEST.sha256` now lists the
  SHA-256 of every recorded log and the gate recomputes them, so a log
  changed without the manifest fails. The remaining limit — a change that
  updates log, manifest and README consistently — is stated in README §4.7
  rather than left implicit, because no comparison of numbers can rule it out
  while the benchmark values are load-dependent.

### Documentation (m7, m8)

* **m7** — this file had no entry for the seventh review's fixes.
* **m8** — README §4.7 showed a frozen fingerprint and a mutation command
  using `#` as a comment, which is not a MoonBit comment (`//` is), so the
  example could not be reproduced. Both are now placeholders plus the command
  that prints the live values.

### Outbound

The GitHub Support request (the only path to the remaining **S** finding) is
kept in the project workspace and is refreshed against the final commit of
this round — its quoted commit IDs must not outlive the commit they name.

---

## Unreleased — the seventh-review fixes (2026-11-25)

Fixes for the **1 M + 6 m** findings of the seventh independent review
(`qa/independent_review_round7.md` in the project workspace).

* **M1** — the Support request contained four statements that were not true
  of the repository: it named a commit that was no longer `main`, called all
  thirteen non-`noreply` commits pull-request commits (only one was), said
  the remote branches had been deleted (they were rewritten, not deleted), and
  quoted an `ls-remote` output that no longer matched. The local object store
  was genuinely pruned (`reflog expire --expire=now --all` plus
  `git gc --prune=now`), which took the local non-`noreply` commits from
  thirteen to one; the request now says exactly that.
* **m1** — the gate accepted a test-count declaration inside a fenced code
  block. A declaration only counts in the prose; an unpaired fence is now an
  error rather than a way to hide the rest of the file.
* **m2** — the code fingerprint was written into every log and never checked.
  The gate now recomputes the digest of the current tree and refuses to pass
  when a recorded log came from a different one.
* **m3** — README §4.5 quoted a dot-level figure that no independent
  implementation could reproduce. The figure is gone; the section states the
  order of magnitude and why the exact value is not reproducible.
* **m4** — README said "11" where the tooling said "77". The truth is 77
  (confirmed against the fourth review's own table), and the README now says
  77.
* **m5** — the benchmark, coverage and breakdown figures were not part of any
  gate. They are now cross-checked against the recorded logs.
* **m6** — a README that is not valid UTF-8 produced a traceback. It now
  produces a readable diagnostic and a distinct exit code.

The update record also gained this file, and `tools/check_consistency.py`
became the single entry point that the evidence script and CI both call.

---

## Unreleased — the sixth-review fixes (2026-11-25)

Fixes for the ten **m**-level findings of the sixth independent review
(`qa/independent_review_round6.md` in the project workspace). The one **S**
finding (public history still contains commits signed with a real name) is an
outbound action and is tracked outside this file.

### Verification chain

* **The evidence script can no longer die before it prints its diagnosis.**
  `moon test`'s output is captured, the exit code is kept, and the assertion
  block is always reached — so a genuinely failing suite now produces
  `error: 'moon test': total=37 passed=36 failed=1` instead of a bare
  non-zero exit. A missing README now produces a "README drift" diagnostic
  instead of `grep: README.md: No such file or directory`.
* **One test-count gate, shared by the script and CI.**
  `tools/check_consistency.py` is the single entry point that checks the
  number of tests the suite ran, the number the project declares, and the
  number the README declares, against each other. `tools/regenerate_evidence.sh`
  and `.github/workflows/ci.yml` both call it, so the evidence run and CI can
  no longer assert different numbers — and CI now cross-checks the README too,
  which it did not do before.
* **The `moon test` premise in the documentation is now the measured fact.**
  Deleting `moon.pkg` makes `moon test` **and** `moon check` exit **255**;
  only deleting the *test file* makes `moon test` exit 0 having found
  nothing. The previous wording claimed the opposite for the `moon.pkg`
  case. `README.md` §4.7 now tabulates all three measured behaviours.

### Evidence

* `evidence/fuzz_diff.long.log` — a stale pre-fix log with no fingerprint —
  was **removed** from the current `evidence/`; byte-identical copies remain
  in both archive directories (SHA-256 verified before the removal).
* `evidence/fuzz_summary.txt` now carries the code fingerprint header like
  every other file the script writes.
* `evidence/environment.txt` now records the commit of the checkout the tree
  was copied from when it runs inside one, and says plainly that it is *not* a
  checkout otherwise — pointing at the code fingerprint as the authoritative
  identity of the tree. No SHA is ever invented.
* The archive is now **complete**: all thirteen files that `evidence/` held at
  `3b66d8c` are in `evidence/archive/pre-round4-20261124/`, byte for byte
  (SHA-256 compared against `git ls-tree 3b66d8c evidence/`).

### Documentation

* The three places that described the value table as "`a` = 1 … `z` = 26" now
  describe the table that is actually implemented (`README.md` §6,
  `world.mbt`, `tools/reference_crdt.py`).
* `README.md` §8 lists the real layout, including `tools/provenance.py`,
  `tools/check_consistency.py`, `evidence/archive/` and this file — and no
  longer claims that the script regenerates *every* raw log in `evidence/`.
* `README.md` §4.5 now **discloses** that the coverage report's
  `resurrectable` metric is an element-level proxy: a dot-level simulation on
  the same traffic counts about 4084 against the element-level 4360 the tool
  reports — a gap of roughly 7 %.
* Both archive READMEs no longer claim that the script "writes every file in
  `evidence/`" and that it is "the same script CI runs".

## The fifth-review fixes (2026-11-24, `4b11da6`)

* **Evidence is bound to the code that produced it.** `tools/provenance.py`
  computes a fingerprint over every source file that can influence a recorded
  run and writes it into the header of every log the script produces.
* **The coverage report and the differential harness share one traffic
  source** (`fuzz_diff.generate_cases()`), so the reported coverage describes
  the cases that were actually compared.
* **The `resurrectable` metric implements its own written definition** — the
  earlier version over-counted by more than four times (343 against a true
  count of 11 on the same traffic).
* **The README's benchmark numbers are the measured ones**, copied verbatim
  from `evidence/bench.log`, with a note that the absolute values move with
  the machine's load.
* **A new regression test pins the merge publish semantics**:
  `regression: a merge does not publish a replica that never existed`. The
  earlier test could not see the defect it was meant to pin, because merging
  a replica that *already exists* changes nothing; injecting the mutation
  again makes the new test fail.
* The fingerprint's coverage was widened to include
  `tools/regenerate_evidence.sh` and `cmd/main/main.mbt` (18 → 20 files).

## The fourth-review fixes (2026-11-24, `6aa5fec` / `7481303`)

* **The value table grew from 27 to 57 tokens** — the letters `a` … `z`, the
  `0` token, the uppercase letters `A` … `Z`, and the symbol tokens `!` = -1,
  `@` = -2, `[` = 2^31 - 1, `]` = 2^31. The old alphabet could not express a
  negative number or a value above 26, which left whole classes of width and
  sign defects invisible to the harness.
* **The OR-Set removal became durable**: removed dots are kept as tombstones
  and merged like any other part of the state.
* **The LWW tie-break is plain lexicographic on both sides**, not the host
  language's numeric-aware comparison, and the canonical encoding was made
  **injective** (keys and values are percent-escaped).

## The first public state (2026-11-24)

* `792ea15` — the four CRDT types (GCounter, PNCounter, OR-Set, LWW-Register)
  and the canonical rendering.
* `568d148` — unit, property and regression tests, plus the benchmarks.
* `740bf0d`, `c92685e` — the runnable demo, the replay engine, and the
  cross-implementation differential harness with an independent Python
  reference.
* `3dab50b`, `9d60219`, `c0508af` — the README and the evidence logs;
  `.github/workflows/ci.yml` added.
