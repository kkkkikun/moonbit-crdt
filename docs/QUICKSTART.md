# v0.2 快速入门（离线看板）

本文件对应任务 A07/A08。命令在仓库根目录、配好 MoonBit 的 Linux/WSL 环境执行；记录用的工具链是 `moon 0.1.20261126 (ccd306a 2026-11-26)`。

## 1. 运行现有库和演示

```sh
moon version --all
moon check
moon test
moon run cmd/main    # 四个原语
moon run cmd/board   # 离线看板：编辑 -> 保存 -> 重启 -> 交换 -> 再编辑
moon run cmd/sync    # 增量 -> 全量回退 -> 恢复增量（C02/C04）
```

`moon test` 应输出 `Total tests: 132, passed: 132, failed: 0.`（46 unit + 10 property + 76 regression）。四个验收故事对应以下测试，测试名可以在 `board_test.mbt` 中直接搜索：

| 故事 | 测试名 | 要看到的具体数据 |
|---|---|---|
| 改不同字段 | `A03 story 1: concurrent title and column edits are both preserved` | 标题 `Roadmap Q1` 与列 `doing` 同时存在 |
| 抢改标题（后写赢） | `A03 story 2a: a later timestamp wins the same title` | 两端标题都是 `Beta` |
| 抢改标题（同时刻按身份） | `A03 story 2b: an equal wall time is broken by the writer id` | 两端标题都是 `Beta` |
| 删除遇到迟到编辑 | `A04: a deleted card is not resurrected by late edits or old snapshots` | 旧卡 `A@1` 不可见，同名新卡 `B@3` 可见 |
| 断网保存并重开 | `A06: a restart resumes the clock and never reuses operation times` | 重启后新卡 ID 是 `A@3`，不是 `A@1`/`A@2` |

`moon run cmd/board` 的预期末尾（实际运行于 2026-12-04）：

```text
[sync] exchange full snapshots
  A: doing	A@1	Roadmap v2	urgent
todo	A@4	Second
  B: doing	A@1	Roadmap v2	urgent
todo	A@4	Second
  snapshots equal: true
```

（空标签行的末尾还有一个制表符，上面的代码块为通过空白检查已省略；视图本身仍会用制表符标出空标签列。）

## 2. 从空目录接入（独立消费项目）

优先从 MoonBit registry 安装（目录需已是一个 MoonBit 模块：先 `moon new consumer` 或手写 `moon.mod`，否则 `moon add` 报 `not in a Moon project`；2026-12-11 实测）：

```sh
moon add kkkkikun/moonbit-crdt@0.2.0
```

公开版 0.2.0 可从 Mooncakes 安装。请在 workspace 外运行 `moon tree` 核对实际解析版本。

如果所在环境无法访问 registry（离线或只配置了镜像），把本仓库和一个空消费模块放进同一个 workspace；workspace 会用本地源码代替 registry。

最快的一键检查（会自行创建临时目录，不修改本仓库）：

```sh
bash tools/consumer_smoke.sh
```

参赛候选另提供源码归档与空目录安装验收：

```sh
bash tools/make_candidate.sh --commit HEAD # dist/moonbit-crdt-0.2.0-candidate.tar.gz (+ .sha256 + .manifest.txt)
bash tools/candidate_repro_test.sh HEAD    # 未跟踪/脏工作区不入包；两个干净克隆字节一致
bash tools/candidate_install_smoke.sh HEAD # 解压、校验、独立消费者、包内 cmd/trace
```

它等价于以下手工步骤：

```sh
WORK=$(mktemp -d)
cp -a . "$WORK/lib"
rm -rf "$WORK/lib/.git" "$WORK/lib/_build"
mkdir -p "$WORK/consumer"
```

`$WORK/consumer/moon.mod`：

```toml
name = "yourname/consumer"

version = "0.1.0"

license = "Apache-2.0"

import {
  "kkkkikun/moonbit-crdt@0.2.0",
}
```

`$WORK/consumer/moon.pkg`：

```text
import {
  "kkkkikun/moonbit-crdt",
}

pkgtype(kind: "executable")
```

`$WORK/consumer/main.mbt`：

```moonbit
fn main {
  let session = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("consumer-demo"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let id = session.create_card("Consumer card", "todo")
  let record = match @moonbit-crdt.decode_local(session.save_local()).record() {
    Some(r) => r
    None => return
  }
  let restored = @moonbit-crdt.Session::restore(record)
  let _ = restored.rename_card(id, "Consumer card v2")
  println(restored.view().render())
}
```

`$WORK/moon.work`：

```toml
members = [
  "./lib",
  "./consumer",
]
```

运行：

```sh
moon -C "$WORK/consumer" run .
```

预期输出：

```text
todo	C@1	Consumer card v2
```

（同样省略了空标签列末尾的制表符。）

workspace 内的本地源码优先于 registry。正式安装请在独立模块执行 `moon add kkkkikun/moonbit-crdt@0.2.0`。

## 3. 浏览器宿主（B01–B03）

```sh
bash tools/build_web.sh                 # 编译 cmd/web -> web/app.js
python3 -m http.server 8765 --directory web
# 浏览器打开 http://localhost:8765/?writer=web-a
```

页面第一次在线加载后会注册 service worker 并缓存页面和 JS。之后在浏览器 DevTools 里切到 Offline 再刷新，页面仍能加载，并且保存的卡片与写入身份不变；再次 Add 会继续使用同一 writer 和递增的操作时间。

两端传输用同一个页面的 `?sync=1` 开启，打开两个隔离配置（不同 writer）：

```text
http://localhost:8765/?writer=node-a&sync=1
http://localhost:8765/?writer=node-b&sync=1
```

页面底部的 `transport online` 开关控制是否收发消息；取消勾选即断线，重新勾选或重启页面会发起一次增量握手。传输使用库的增量同步协议（§8）：本地修改、重新上线与 `Sync now` 都会发出 `sync-request`，对端回答 `sync-reply` 并附带自己的请求，第三个消息完成成对交换后停止，因此不会形成消息环。回复按请求者地址投递；未知消息类型被忽略，旧的迟到消息不会删除卡片。文档、per-writer 进度与保留变更日志在同一个 IndexedDB `readwrite` 事务内读写；重启后水位仍在、变更日志随记录重建，同步继续增量而不是退回全量快照。消息经 BroadcastChannel 投递，因此两个页面需在同一个浏览器进程内。

**经 relay 传输（S2-3）**：加 `?relay=ws://host:port/ws`（可选 `&relaytoken=<令牌>`）后，页面改用 relay 帧传输（`docs/RELAY_RFC.md` §6 映射：`sync-request` → 广播帧、`sync-reply` → 定向 `send` 帧，body 为单行转义载荷），不再使用 BroadcastChannel；房间是 `web-board`（页面的 doc id），peer 是 writer id。断开后按指数退避 + 抖动重连（1 s 起，×2，上限 30 s），重连成功后重新 `join` 并广播自己的请求；收到 `error replaced` 停止重连。relay 用 §9 的命令启动后：

```text
http://localhost:8765/?writer=relay-a&relay=ws://127.0.0.1:18090/ws&relaytoken=dev
http://localhost:8765/?writer=relay-b&relay=ws://127.0.0.1:18090/ws&relaytoken=dev
```

自动验收（真实 relay 进程：SIGKILL 重启后两页退避重连并再次收敛）：

```sh
NODE_PATH=/path/to/node_modules \
  node tools/web_relay_smoke.cjs http://localhost:8765 "/path/to/chrome"
```

实测输出（2026-12-10）：

```text
[ok] relay smoke: two writers converged through the relay
[ok] relay smoke: offline edit invisible, reconnect converged
[ok] relay smoke: SIGKILL restart, backoff reconnect, converged again
     ids: ["relay-a@1","relay-a@3","relay-a@4","relay-b@2","relay-b@3"]
```



自动化验收（本机 Chrome/Edge + `playwright-core`；CI 也在 ubuntu-latest 上以 headless Chrome 运行同一脚本）：

```sh
# 只需一次：在一个临时目录 npm i playwright-core
NODE_PATH=/path/to/node_modules \
  node tools/web_smoke.cjs http://localhost:8765 "/path/to/chrome"
```

实测输出（2026-12-04）：

```text
[ok] web smoke: isolated writers; atomic two-tab times; failed tx rolled back; offline add
[ok] transport smoke: disconnect / restart / reconnect / duplicate sync / stale re-delivery converged
     ids online : ["web-a@1","web-a@2","web-a@3"]
     ids offline: ["web-a@1","web-a@2","web-a@3","web-a@4"]
```

它覆盖 B02 的四条验收：同一配置两个标签页并发写入得到不同操作时间；`?failtx=1` 的事务 abort 显示 `not saved` 且回滚；离线刷新后继续创建卡片；强制关闭标签页再打开仍保有 4 张卡与 `web-a` 身份。

B03 部分：`node-a`/`node-b` 断线期间各加一张卡，彼此不可见；重启 `node-b` 后自动重连并收敛到 4 张；再次断线、各加一张后重连收敛到 6 张；三次重复同步并晚投递一份早期 2 卡旧快照后，两侧视图仍逐行相同：`node-a@1 Card 1`、`node-a@3 Card 3`、`node-a@4 Card 5`、`node-b@2 Card 2`、`node-b@3 Card 3`、`node-b@4 Card 5`。

增量路径（S1-4，实测于 2026-12-10）：`inc-a`/`inc-b` 各写一张并收敛后，`inc-b` 再加一张——A 收到的回复是 `fallback 0`、恰一条 `change` 行、无 `snapshot `，且只携带变化卡；重复投递与乱序投递后视图和存储快照不变；删除 A 存储里的变更日志再刷新，开机交换回退为一次 `fallback 1` 全量快照并收敛，随后再加一张恢复 `fallback 0` 增量。输出：

```text
[ok] incremental smoke: incremental reply / duplicate / out-of-order / history-gap fallback / incremental again
```

整数边界（G04-C，实测于 2026-12-25）：把某个写者已存记录里的 `clock` 行改成 Int64 最大值 `9223372036854775807` 再刷新——状态栏照常显示 `saved locally (writer g04c-spent, clock 9223372036854775807)`、卡片还在；点 **Add card** / **Rename** / **Move** 得到 `not saved: error clock exhausted: the logical clock is at the largest Int64 and this writer has no later time`，存储记录逐字节不变，写者身份不变，再刷新仍然如此。把 `clock` 行改成 `9223372036854775808`（Int64 最大值加一，修复前被回绕读成很小的时钟）再刷新——状态栏显示 `the stored record cannot be read: undecodable record (snapshot is truncated or malformed); it has been left as it is, nothing was written over it`，看板不显示成“空看板已保存”；点 **Add card** 得到 `not saved: error undecodable record (snapshot is truncated or malformed)`，记录同样逐字节不变。输出：

```text
[ok] integer smoke: the largest clock reads after a restart and refuses Add, Rename and Move by name; a stored clock beyond Int64 is reported and never written over
```

## 4. 应用轨迹重放（B04）

浏览器页面底部的 `Download operations & delivery trace` 下载一份 `moonboard-trace-v1` 文本（操作与快照投递），并在页面上显示 MoonBit 重放出的预期视图。同一轨迹可以用命令行重放：

```sh
moon run cmd/trace                         # 内置样例的最终视图
moon run cmd/trace -- --sample-trace       # 只打印轨迹原文
moon run cmd/trace -- "$(cat samples/trace_v1.txt)"
```

独立比较（Python 参考模型与固定种子差分）：

```sh
python3 tools/reference_board.py --trace samples/trace_v1.txt
python3 tools/trace_diff.py --trace samples/trace_v1.txt \
  --moon-cmd "moon run cmd/trace --"
python3 tools/trace_diff.py --cases 200 --seed 20261124 \
  --moon-cmd "moon run cmd/trace --"
```

实测（2026-12-04）：固定样例在浏览器预期视图、`cmd/trace` 和 Python 参考模型三方逐字节一致；200 例固定种子生成轨迹 0 不一致（约 10 秒）。差分失败时会打印种子、最小轨迹以及 `python3 tools/trace_diff.py --trace <文件>` 的重跑命令。`cmd/replay` 的旧输入协议保持不变。

已知限制：下载的是演示内置的双副本场景，不是对任意点击序列的自动录制。

## 5. 格式与兼容性

- 可交换快照和本机恢复记录都是 v1，样例在 `samples/snapshot_v1.txt`；旧版本地记录样例在 `samples/local_v1.txt`，升级与长离线矩阵见 [UPGRADE.md](UPGRADE.md)。`board_test.mbt` 同时验证“样例能解码”和“编码器逐字节复现样例”。
- 本机恢复记录包含 writer 身份和时钟，**不要**把它复制到新设备当作共享快照；新设备应导入可交换快照并用自己的 `ReplicaIdentity`。
- 未知版本、截断输入和错误文档都会返回错误，且不会修改本地文档（见 `A05: unknown version, truncation and wrong document are errors`）。

## 6. 已知限制（0.2.0 候选）

- 列内顺序按 `(列名, 卡片 ID)` 稳定排序，尚未提供拖拽精确排序。
- 浏览器宿主已接入库的增量同步（见 §8）；跨设备传输经 relay 已实现并验收（浏览器 + CLI 两个副本，断线期间各编辑一卡，重连后收敛；`tools/cross_device_smoke.cjs` 输出 `[ok] cross-device smoke`，2026-12-11 实测），尚未经真人试用。
- 变更日志在调用 `Session::forget_history` 前会持续增长；历史压缩由宿主认证屏障触发（§8 与 `docs/HISTORY_COMPACTION_RFC.md`）：只回收屏障覆盖的墓碑与自有历史，屏障外永不回收，旧式 v1 墓碑不回收。
- 外部接入使用 Mooncakes 0.2.0。真人试用仍待反馈。

## 7. 全量基线（C01）

```sh
moon run cmd/loads
```

依次运行小看板、大看板单卡变更、长期离线追赶三种固定负载（seed `20261204`），打印快照字节、恢复/合并耗时与收敛断言；同一条命令还打印 C02 的三种增量负载。环境、原始输出和解释见 [BASELINE.md](BASELINE.md)。数字只与同机同次运行比较。

### 7.1 历史增长与保留策略（F04）

```sh
moon run cmd/growth -- --steps 1000 --policy reclaim   # 单格：none / trim / reclaim
bash tools/growth_bench.sh                             # 1k / 10k / 100k 步 × 三种策略，约 20 分钟
GROWTH_STEPS=1000 bash tools/growth_bench.sh /tmp/growth   # 烟测：只跑 1k
```

固定 2,000 卡与种子，每 50 步成对同步一次、每 500 步执行一次保留策略：`none` 不裁剪，`trim` 裁掉对端已确认的日志前缀（`Session::trim_history`），`reclaim` 用对端认证的屏障压缩并回收墓碑。每格记录存活卡、墓碑（策略执行后与收尾同步后）、日志项、快照字节、落后副本的追赶字节、成对同步中的回退次数、恢复耗时中位数，脚本另记墙钟时间与峰值内存；1,000 步的终态视图与独立的 Python 参考逐字节比对。结果默认写入 `evidence/growth/`，是带日期的测量（文件头记代码指纹与工具链），不进门禁清单；原始数据与解读见 [BASELINE.md](BASELINE.md)。

## 8. 增量同步（C02）

两个同文档会话可以只交换各自缺少的变更：

```moonbit
let reply = b.answer_sync(a.sync_request())
let _ = a.apply_sync_reply(reply)  // 或直接用 sync_pair(a, b)
```

协议是 `moonboard-sync-request-v1` / `moonboard-sync-reply-v1` 文本：请求列出每个 writer 已应用的序号；回答按卡只发最新状态（删除发墓碑）。首次同步、历史为空或请求方水位低于日志的裁剪水位时，回答回退为一次全量快照并把进度推进到该时钟。裁剪水位由 `compact`、回归重置或 `forget_history` 记录，并随 `export_history` 的可选 `floor` 行保存；只从记录恢复（崩溃后）的会话把自身序号在记录时钟以下的部分记为丢失，直到重新导入完整日志，期间水位低于记录时钟的对端仍得到全量快照，已追平的对端得到增量应答；自身序号不连续（同步后时钟被对端抬高）不会被误判为断档，已追平的对端在压缩后仍得到增量应答。变更序号取本地写入时钟，重启后严格递增，不复用。`Session::history_length` / `forget_history` 用于观察和模拟历史裁剪。同步是成对的：每个副本只回答自己的 writer，只导入过快照的副本不能替第三方转发另一个 writer 的历史。一条回复只对产生它的请求有效：请求携带请求者已应用的序号，回答按这些序号裁剪；把回复转交另一个副本会让它跳过未确认的变更，旧回复重投只应回到原请求者。实测边界：2,000 卡的单卡变更回复 338 B、应用 66 µs；长离线大面积变更时增量可能大于全量快照，见 BASELINE。`moon run cmd/sync` 用 20 卡演示“增量 → 丢历史回退 → 恢复增量”，任一步视图不符即退出 1；收益、代价和待规划者确认的年度优化选项见 [PHASE_C.md](PHASE_C.md)。`python3 tools/sync_fault_injection.py` 在临时副本注入“删除不再记录墓碑”“去掉历史断档回退”“裁剪后的日志按首条判定断档”和“崩溃后丢失的日志区间不再参与断档判定”四个缺陷，要求对应测试失败并点名，实测输出 `[verdict] 4/4 sync faults detected`；`python3 tools/compaction_fault_injection.py` 同样注入“回收无视屏障”和“移除回归重置”两个缺陷，要求 S3-2 未覆盖墓碑与 S3-3 I2/I3 测试失败并点名，实测输出 `[verdict] 2/2 compaction faults detected`。

浏览器入口（`cmd/web`）注册同一套同步接口，`web/host.js` 已接入：

| JS 入口 | 作用 |
|---|---|
| `moonSyncRequest(record, writer, progress)` | 生成 `moonboard-sync-request-v1`；存储记录无法解码时返回空串，宿主不发送 |
| `moonSyncAnswer(record, writer, request, progress, history)` | 生成 `moonboard-sync-reply-v1`；`history` 是保留变更日志，重建会话后先恢复再回答，避免每次全量回退；存储记录无法解码时返回空串 |
| `moonSyncApply(record, writer, reply, progress)` | 应用回复；成功时返回 `ok`、`progress <writer> <seq>` 行、`record` 行与本机记录；失败时只返回 `error <原因>`，宿主保持原记录与进度 |
| `moonSyncSeen(record, writer, peer, progress)` | 读取对某个 writer 已应用的序号 |

`progress` 与 `history` 是宿主与记录同事务保存的进度块与保留变更日志（`progress` 每行 `progress <writer> <seq>`，`history` 单行转义载荷；日志被裁剪后载荷多一行可选的 `floor <seq>`，崩溃后只从记录恢复的会话再写一行可选的 `lost <seq>`（自身序号到此为止不在日志里，G05），旧版读取方忽略它们）。`moonMutateState` 返回与 `moonSyncApply` 相同的信封，并在进度行与 `record` 之间多一行 `history <payload>`，两个信封由同一个宿主解析器处理。入口逻辑在 `cmd/web/entry`，测试用 `moon test --target js cmd/web/entry` 运行。

存储记录读不出来时（G04-C）：非空记录无法解码，引擎不再悄悄换一个新会话——`moonMutateState`、`moonSyncApply`、`moonSyncApplyReport`、`moonCompact`、`moonTrimHistory`、`moonImportSnapshot` 返回 `error undecodable record (<原因>)`，`moonCertifyAndCompact` 与 `moonCertify` 返回 `refused undecodable record (<原因>)`，只读的 `moonDiagnostics` / `moonCandidate` / `moonDeviceReport` 返回同样的 `error …` 行，`moonSyncRequest` / `moonSyncAnswer` / `moonSyncAnswerFor` / `moonSnapshot` / `moonSnapshotV2` 返回空串；`moonRender` 在状态栏写明记录无法读取、原样保留。宿主因此既不覆盖这份记录，也不拿一个空看板去应答对端。写者编号用尽时（本机时钟已是 Int64 最大值）`moonMutateState` 返回 `error clock exhausted: the logical clock is at the largest Int64 and this writer has no later time`，页面显示 `not saved: error clock exhausted: …`。

## 9. WebSocket relay（S2-2）

relay 只转发、不解析业务状态（`docs/RELAY_RFC.md`）。启动：

```bash
RELAY_TOKEN=dev moon run --target native cmd/relay -- --addr 127.0.0.1:18090
```

客户端是任意 WebSocket 客户端：先发一行式 `join`，之后 `send` 帧由 relay 按房间投递。信封是 `moonbit-crdt-relay-v1`（`join <room> <peer> <auth>` / `send [<to-peer>]` + `body <单行转义载荷>` / `ok` / `error <原因>` / `from <peer>` + `body`）。`room = doc id`、`peer = writer id`；同 `(room, peer)` 的新连接顶替旧连接（旧连接收到 `error replaced`）。广播不含发送者，定向帧只到目标；body 对 relay 是字节级原样转发。relay 无状态：重启只丢连接，客户端重连后照常同步。不设 `RELAY_TOKEN` 时任何 join 都放行（仅限本地开发）；TLS 由前置反向代理终结。

验收入口（都在仓库根目录）：

```bash
# 1. 单元 + 集成测试（13 条，native 目标；数量由 tools/check_relay_tests.py 断言）
python3 tools/check_relay_tests.py
# 2. 可执行级烟测：驱动真实 relay 进程（auth / 广播 / 定向 / 房间隔离 /
#    顶替 / SIGKILL 重启后重连），26 项断言，输出 `# all assertions held`
node tools/relay_manual_smoke.mjs
```

`moon test --target native cmd/relay/core` 的集成测试用真实 socket 驱动两个 `Session` 经 relay 完成一次成对增量交换（含断线重连后继续收敛），并对 body 做字节级断言；`cmd/relay` 为 native-only 包，不进入默认 wasm-gc 的 61 条门禁。

## 10. 浏览器与 CLI 接入 relay（S2-3）

同一套 `moonboard-sync-request/reply-v1` 消息经 relay 帧运送。浏览器加 `?relay=ws://host:port/ws[&relaytoken=…]`（`room` 固定 `web-board`）；CLI 是独立客户端 `cmd/relayclient`。广播请求由所有同房副本应答（定向回复只对原请求者有效），接收方在请求者缺进度时补一条**定向 pull**（`moonboard-pull-v1\n` 开头的帧），pull 只回一条普通应答——双方各自收敛后交换终止，不会请求/应答乒乓。

```bash
# relay（见 §9），然后：
bash tools/build_web.sh && python3 -m http.server 8765 --directory web
# 浏览器开两个标签：http://localhost:8765/?relay=ws://127.0.0.1:18090/ws&relaytoken=dev&writer=web-a / writer=web-b

# CLI：交互命令 add / rename / move / sync / render / quit
moon run --target native cmd/relayclient -- --addr ws://127.0.0.1:18090/ws \
  --room web-board --peer cli-a --token dev
# 断线按 RFC §5 退避重连；--record <文件> 落盘信封（进度 + 变更历史 + 快照），
# 重启后从记录恢复，增量应答而不是全量回退。
# 记录文件读不出来时（G04-C）客户端拒绝启动并原样保留该文件，不会用新看板把它覆盖掉；
# 写者编号用尽时 add / rename / move 输出 not saved: clock exhausted: …
```

验收入口：

```bash
# 1. CLI 客户端测试（11 条，native 目标；数量由 tools/check_relay_tests.py 断言）
python3 tools/check_relay_tests.py --suite relayclient
# 2. relay 门禁（13 条）与一致性门禁（默认 wasm-gc，数量见 README）不变
python3 tools/check_relay_tests.py && python3 tools/check_consistency.py
# 3. 浏览器 relay 烟测（五段 [ok]，含被动读者收敛、交换终止与写者叫 __proto__）
NODE_PATH=<playwright-core-node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 "<chrome.exe>"
# 4. BroadcastChannel 回归烟测（七段 [ok]，含 G04-C 的 integer smoke）
NODE_PATH=<playwright-core-node_modules> node tools/web_smoke.cjs http://localhost:8765 "<chrome.exe>"
```

记录文件的恢复路径（G04-C，实测于 2026-12-25）：客户端先正常写入一份 `--record` 文件，把其中记录的 `clock` 行改成 `9223372036854775808` 后带 `add` 再次启动——输出 `relay client: the record file <文件> cannot be read: undecodable record (snapshot is truncated or malformed)` 与 `relay client: it was left as it is, nothing was saved over it`，文件逐字节不变（修复前：按 `clock 1` 启动，`add` 得到 `cli-…@2`，文件被覆盖成 `clock 2`）。

`web_relay_smoke.cjs` 需要本机先起 relay（127.0.0.1:18090）与静态服务；CLI 真 relay 烟测步骤见 `docs/TASKS.md` E02 下 #12 的进展记录。

`web_relay_smoke.cjs` 的失败诊断（H12）。不带选项时仍跑完五段并打印原来的五段 `[ok]`；不增加任何等待，超时就是原来的超时。每次运行都记录轨迹（普通运行与诊断运行是同一份代码），失败时在关闭浏览器之前采集每个页面的现场，写入 `--diag-dir` 下的 `failure-NN/`（默认是系统临时目录里的 `relay-smoke-diag`，目录在输出里打印）：`scene.txt` 给人看，`scene.json` 是同一个现场的结构化版本；已有的 `failure-NN` 不会被覆盖。现场包含：测试做过的每一步操作与时间戳；每个页面的状态行及其每一次变化（带时间戳）、传输状态与在线开关；对存储记录按 `moonSyncSeen` 读出的各写者进度；同步报告、渲染出的卡片行与数量、存储记录里的卡片、墓碑、时钟与进度块；页面打开过的每个 WebSocket 的当前状态与时长；每一个收发的 relay 帧（信封、目标或来源、应答的版本与 `fallback`、快照字节数、请求的 `have` 行、`pull` 的目标）；页面异常与全部 console 行（宿主用 `console.log` 报告 relay 的 `error` 帧）；以及 relay 进程的日志尾部。

每个场景可以单独执行，也可以连续重复：

```bash
NODE_PATH=<playwright-core-node_modules> node tools/web_relay_smoke.cjs http://localhost:8765 "<chrome.exe>" \
  --only proto --repeat 20 --diag-dir /tmp/relay-smoke-diag
# --only converge|offline|restart|passive|proto  先跑它依赖的前置步骤，再跑该场景
#    （passive 与 proto 用“多一张卡”代替 relay 重启，房间里的五张卡与完整运行相同）
# --repeat N   连续 N 次，每次新建 relay 进程与浏览器上下文；失败的运行不重试，
#              汇总真实的成功/失败次数与每次耗时，有失败时退出码 1 并保留第一份现场
```

一次真实失败长这样：`--only proto` 的第 5 次在 `waitCards(pageP, 7)` 超时，现场里 relay 已经不在（`relay up when the scene was taken: false`），四份页面的帧轨迹停在同一个时刻，relay 日志尾部是 `cannot start a new message before the last message end` 的 panic 栈（原因是 relay 的多个任务并发写同一条连接；修复与回归测试见 `docs/TASKS.md` H12）。失败现场与修复前后的 20 次运行结果保存在 `evidence/h12/`。

## 11. 宿主认证接入 SDK 与浏览器（G04）

公开 MoonBit API 仍是 0.2.0 的那一套；本节全部是 SDK 与浏览器宿主的新增入口，契约见 `docs/SYNC_DELETE_METADATA.md` §7。名册只来自使用者显式提供的设备报告，不看在线列表。

```bash
# 1. SDK：构建并运行 Node 示例（拒绝 / 回收 / 旧备份恢复，逐步断言具体值）
bash tools/build_sdk.sh
node sdk/examples/minimal.mjs
node sdk/examples/compact.mjs          # sdk/examples/compact.html 在浏览器里跑同一流程；
                                       # 末尾还跑 special_names_flow.js：特殊写者名与数值边界（G04-B）
                                       # 以及 clock_flow.js：编号用尽的写者与 Int64 之外的时钟（G04-C）

# 2. 契约本身：浏览器入口包与 SDK 核心包（js 目标，数量由 CI 断言）
moon test --target js cmd/web/entry    # 19
moon test --target js cmd/sdk/core     # 20

# 3. 浏览器：压缩面板与认证冒烟（七段 [ok]：原五段 + certify smoke，含 G04-A 的“预览后加入设备”回归，
#    + integer smoke，G04-C）、SDK 两页冒烟（compact 页以 G04-C 的 clock boundaries 行结束）
bash tools/build_web.sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory web &
python3 -m http.server 8766 --bind 127.0.0.1 --directory sdk &
NODE_PATH=<playwright-core-node_modules> node tools/web_smoke.cjs http://127.0.0.1:8765 "<chrome>"
NODE_PATH=<playwright-core-node_modules> node tools/sdk_smoke.cjs http://127.0.0.1:8766 "<chrome>"
```

手动走一遍（标签 A：`http://localhost:8765/?writer=a&sync=1&compact=1`，标签 B 换成 `writer=b`）：

1. A 点 **Add card**，B 同步后出现同一张卡。A 点 **Delete first card**，B 同步后卡消失，A 的诊断显示 `tombstones 1`。
2. 两边各点 **Show this device's report**，把两份报告粘进 A 的名册框。只粘 A 自己 → **Certify (preview)** 显示 `refused no confirmation from writer b: …`，**Compact** 保持禁用；把 B 的 `v2` 改成 `unknown` 或 `v1` → 同样拒绝，状态字节不变。
3. 两份都是 `v2` → `authorized`，下面注明这只是预览，**Compact** 可用。点下去：`tombstones=1`，诊断变为 `tombstones 0` 并出现 `barrier` 行。把 B 报告里的 `progress a 2` 改成 `progress a 1`（过期确认）再认证，压缩会得到 `tombstones=0`。
4. **预览不是压缩时套用的屏障（G04-A）**：接着第 3 步（已删卡的墓碑还在），新标签 C：`?writer=c&sync=1&compact=1`，C 点 **Add card** 再点 **Delete first card**（C 自己的一张卡与墓碑）。回到 A，重新 **Certify (preview)**——名册还是只有 A、B 两份——显示 `authorized`；直接点 **Compact**：得到 `compact refused: no confirmation from writer c: the confirmed writer set is not closed (stored state unchanged)`，诊断里的 `tombstones` 不变，存储字节不变。在名册里补上 C 的报告再 **Certify (preview)** → **Compact**，两枚墓碑才一起回收。预览之后把名册里 C 的报告删掉再点 **Compact** 或 **Trim**，同样拒绝。
5. 新标签 D：`?writer=d&compact=1`（先不带 `sync=1`），把第 1 步后导出的旧快照粘进导入框 → **Import snapshot**。D 改名首张卡（对已删卡的编辑）并再加一张卡，然后带 `&sync=1` 重开：同步报告显示 `fallback=1 regressed=1 dropped=1`，已删卡不回来、新卡保留；D 再加一张卡，A 收到的是一条 `change`（回到增量）。

JavaScript 调用：

```js
import { Session } from "@moonbit-crdt/sdk";

const reports = () => [
  { writer: "alice", capability: "v2", progress: alice.toJSON().progress },
  { writer: "bob", capability: "v2", progress: bob.toJSON().progress },
];
// 默认入口：认证与压缩在同一次调用里完成；拒绝时返回原因，状态一个字节都不变
const done = alice.certifyAndCompact(reports());
if (!done.compacted) {
  console.log(done.reason); // "no confirmation from writer bob: the confirmed writer set is not closed"
} else {
  console.log(done.tombstones, done.logEntries, done.barrierText); // 例如 1 2 "barrier alice 4\nbarrier bob 2"
}
// 只要预览：certifyCompaction 只计算、不改动。certifyAndCompact 每次都在当时的状态与名册上
// 重新认证——预览之后加入的设备、丢掉的进度或被改过的名册，会让同一次调用拒绝，
// 而不是把预览过的屏障原样套上去
const preview = alice.certifyCompaction(reports());
// compact(barrier) 保留为受信任的底层原语：给什么屏障就按什么压缩，不问来路；
// compactionCandidate() 只是本机自己可以假设的候选，多设备房间里从不直接套用
// 能力未经核实的对端拿 v1 应答；省略第二个参数保持 0.2.0 的 v2 行为
const legacyReply = alice.answerSync(bob.syncRequest(), "unknown");
// applySyncReport 与 applySync 做同样的事，并报告这次应答做了什么
const applied = dana.applySyncReport(alice.answerSync(dana.syncRequest()));
// → { fallback: true, regressed: true, droppedEdits: 1 }
```

写者名与数值边界（G04-B）：引擎接受的任何写者名都可用，`__proto__`、`constructor`、`toString`、`hasOwnProperty` 也一样——SDK 返回的 `progress`、`barrier`、`compactionCandidate()` 都是没有原型的对象，这类名字是普通键，缺席的写者读出来是 `undefined`；用 `Object.keys`、`Object.entries` 或 `Object.hasOwn` 读，它们没有 `hasOwnProperty` 方法。要把这样的名字*传进去*，用 `Object.fromEntries([["__proto__", 2]])` 或 `JSON.parse('{"__proto__": 2}')` 构造对象，对象字面量放不下 `__proto__` 键。序列号与时钟在引擎里是 Int64，SDK 只在它们是安全整数（不超过 `Number.MAX_SAFE_INTEGER`，2^53 − 1）时给出 JS Number，再大就抛 `RangeError` 而不是舍入；这样的值从 `raw.diagnostics` / `raw.certify` / `raw.certifyAndCompact` 的文本读，以 `bigint` 或数字字符串传回去。输入方向同理：`trimHistory(9007199254740993n)` 精确，`trimHistory(2 ** 53)` 抛错。

整数与逻辑时钟（G04-C）：引擎读的每一个数字——时钟、序号、计数——都是非负的 Int64，再没有回绕：记录、快照、应答或 trace 里的时钟是负数或超出 Int64 时，按格式损坏拒绝。Int64 最大值 `9223372036854775807` 是合法状态：读得到、导得出、照样收到对端的卡片，但自己的每一次写入都被拒绝。公开签名保持 0.2.0 不变：`create_card` 等被拒绝时返回 `""` / `false`；新增的 checked 写入返回原因。修复前的公开 SDK 路径 `Session.fromJSON(saved).createCard("test")`：高级规划者以空看板记录复现，时钟 `9223372036854775807` / `9223372036854775808` / `18446744073709551617` 分别得到 `alice@-9223372036854775808`、`alice@1`、`alice@2`；实施者以已有一张卡 `alice@1` 的记录复现，得到 `alice@-9223372036854775808`（记录里的时钟被写成 `-9223372036854775808`）、`alice@2`、`alice@2`——都与早先发出的编号撞号。修复后三种输入都在写入处抛错，`toJSON()` 与保存前逐字节相同。

MoonBit（可运行示例：`moon run cmd/certify` 末段）：

```moonbit
// 写不进去时拿到原因（G04-C）。0.2.0 的 create_card 等签名不变：被拒绝时返回 "" / false
match session.try_create_card("标题", "todo") {
  Ok(id) => println("created \{id}")
  Err(refusal) =>
    match refusal {
      ClockExhausted => println("时钟已是 Int64 最大值：交给人决定，引擎不自动重置")
      ClockInvalid => ()      // 以负时钟构造的会话：不写负数时间
      CounterExhausted => ()  // try_add_tag：本写者的标签计数已是 Int64 最大值
      MissingCard => ()       // try_rename_card / try_move_card / try_*_tag / try_delete_card：卡片不存在
      DeletedCard => ()       // 卡片已删除
    }
}
```

JavaScript / TypeScript（Node 与浏览器共用的流程：`sdk/examples/clock_flow.js`）：

```js
// 写者编号用尽：本机记录的时钟已是 Int64 最大值时，看板照常读出、导出，对端的卡片照常收到，
// 但每一次自己的写入都抛错，toJSON() 仍是原来的三段。引擎不重置时钟、不改写者身份、不丢旧数据。
const spent = Session.fromJSON(savedAt("9223372036854775807"));
try {
  spent.createCard("test");
} catch (error) {
  console.log(error.message);
  // "moonbit-crdt SDK operation failed: error clock exhausted: the logical clock is at the largest Int64 and this writer has no later time"
}
// 时钟不在 Int64 内的记录（负数、9223372036854775808、更长的数字串）无法解码：fromJSON 原样接收，
// 第一次写入同样抛错，消息是 "moonbit-crdt SDK operation failed: error undecodable record"。
// 此时 render() / cardCount() / snapshot() 按空看板回答（0.2.0 的行为），不能当作“记录读到了”的证据；
// diagnostics() 抛错。这样的时钟用 raw.diagnostics(record, "", "") 读文本，每一位数字都在。
```

## 12. 多副本联合故障压力测试（G05）

原生引擎 `cmd/stress`（只走公开 `Session` API）与独立 Python 模型回放同一份 `moonboard-trace-v3`，逐字节比较；设计、宿主规则与各层结果见 `docs/G05_JOINT_RELIABILITY.md`。

```bash
# 1. 引擎与它的单元测试（10 例，数量由 CI 断言）
moon build --release --target native cmd/stress
moon test --target native cmd/stress/core
python3 tools/check_relay_tests.py --suite stress

# 2. 十一份固定轨迹：每条规则与每条边界各一份，引擎与模型必须一致
for t in samples/joint_v3_*.txt; do python3 tools/joint_diff.py --no-build --trace "$t" | tail -n 1; done

# 3. 快速层（CI 跑的就是它）与中等层；汇总表由 JSON 生成
python3 tools/joint_diff.py --no-build --layer ci
python3 tools/joint_diff.py --no-build --layer medium --keep-going --json medium.json
python3 tools/joint_summary.py medium.json --by-nodes
#    一个种子在任何进程里给出同一条轨迹：快速层与两条短的全集群压缩轨迹在 5 种 PYTHONHASHSEED 下
#    生成并逐字节比对，已知的回归必须被比对抓住（CI 也跑这一步）
python3 tools/joint_hash_order.py
#    中等层与长时层的每条轨迹在另外两种哈希种子下重新生成、按 sha256 核对，并与证据 JSON 的 trace_sha256 对账
python3 tools/joint_hash_order.py --layers medium long --recorded evidence/g05
#    可靠性文档的七张结果表等于证据里的 JSON（一致性门禁也核对这一条）
python3 tools/joint_fill_doc.py --check

# 4. 故障注入：过早回收、删除元数据丢失、有效编辑丢失都必须被检出，恢复后必须再通过
#    （另有 v2_fault_injection.py、sync_fault_injection.py、compaction_fault_injection.py，CI 各跑一步）
python3 tools/joint_fault_injection.py

# 5. 长时层（本地实验，不进 CI）：每个副本数一条轨迹，三条可以并行。步数按资源消耗定——
#    墓碑数量随累计删除增长，每次全量同步的成本随之增长（见第 6 步）
python3 tools/joint_diff.py --no-build --layer long --keep-going --json long.json
#    等价于（种子都是 20261221 + 副本数 × 1000，不要另给 --seed）：
python3 tools/joint_diff.py --no-build --nodes 3 --steps 120000 --cases 1 --campaigns 1 --json long_n3.json
python3 tools/joint_diff.py --no-build --nodes 5 --steps 48000 --cases 1 --campaigns 1 --json long_n5.json
python3 tools/joint_diff.py --no-build --nodes 10 --steps 24000 --cases 1 --campaigns 1 --json long_n10.json

# 6. 墓碑为什么决定长时层的步数：同一种子、同一长度下，各设备独立压缩对比每个收敛阶段后的全集群压缩
bash tools/joint_growth.sh /tmp/g05_growth

# 7. 一条轨迹在生成过程中做了什么（写入、回滚、每台设备持有的墓碑数），排查“轨迹是不是死了”
python3 tools/joint_progress.py 3 24000 20267221 0 2000

# 8. 重新生成 evidence/g05/ 的全部证据（约两小时；分阶段，-h 列出各阶段）。
#    任何对引擎、库或 tools/ 的改动都会让门禁判 G05 证据过期，改完要整轮重跑；
#    PROVENANCE.txt 记录指纹，SHA256SUMS 覆盖每个文件，收尾时重填可靠性文档的七张表
bash tools/regenerate_g05_evidence.sh
```

在本机提交（仓库在 WSL 文件系统里，经 `W:` 盘访问）：在 WSL 里运行 git。经 `W:` 盘的 Windows git 看不到可执行位，会把 `tools/` 下七个 100755 的脚本报告为已修改，这不是内容差异；从 Windows 一侧写入的文件则可能带上可执行位，样本、文档与 Python 工具应是 644——暂存后用 `git diff --cached --summary` 确认没有 `mode change`。

从 Windows 运行浏览器冒烟（`tools/web_smoke.cjs`、`tools/sdk_smoke.cjs`，Chrome 装在 Windows 一侧）时同理：`web_smoke.cjs` 会把下载下来的轨迹交给 WSL 里的 `tools/b04_browser_check.sh` 回放，它只认普通盘符（译成 `/mnt/<盘符>/…`）和 `\\wsl.localhost\<发行版>\…` 的 UNC 路径；经映射的 `W:` 盘启动会被译成不存在的 `/mnt/w/…`，这一段以退出码 127 失败。用 UNC 路径启动检出（或干净副本）里的脚本，并让当前目录落在 Windows 本地盘上，例如 `node '\\wsl.localhost\Ubuntu-22.04\home\kikun\Competition\moonbit-crdt\tools\web_smoke.cjs' http://127.0.0.1:8765`。

长时层从 12,000 步起默认带 `--campaigns 1`：每个收敛阶段全员回来、两轮完整拉取，随后每台设备以完整名册认证并压缩（期间不发生交换），导入备份文件后也先认证压缩。快速层与中等层不带（`--campaigns 0`）。原因是各设备独立压缩时墓碑不会真正减少：墓碑按并集合并，回收过的设备与尚未回收的对端交换一次就拿回来；认证屏障取全体成员的最低报告；旧备份文件又带回旧墓碑（RFC §4.2 长轨迹补记，最小轨迹 `samples/joint_v3_tombstone_returns.txt`）。这不减损任何检查，只决定一条十万步轨迹要花多久。

读一份轨迹（`samples/joint_v3_ghost_save.txt`，45 个事件）：A 删除卡 X 并保存，回滚到删除之前的存档，再同步、认证压缩，然后恢复到回滚点**之后**的那个存档；随后的全量再同步把唯一一份墓碑按屏障回收，两端都显示 X 活着且没有墓碑。`moon run --target native cmd/stress -- samples/joint_v3_ghost_save.txt` 打印引擎的事件日志与各副本最终视图（`size`、`time` 行是测量值，模型不产生），这就是宿主必须在回滚时删除其后存档的原因（RFC §5.5 第 5 条）。失败时 `joint_diff.py` 保存种子、原始轨迹与缩减后的最小轨迹，并打印复跑命令；同一种子在任何进程里给出同一条轨迹（第 3 步的 `joint_hash_order.py` 在 CI 里核对），所以复跑命令重现的就是失败的那条轨迹。