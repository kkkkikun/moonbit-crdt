# 实施队列

[长期路线](ROADMAP.md) · [交给实施模型的 goal](GOAL.md)

基线为 v0.1.0、提交 `d764e11`。状态由实施者在此维护。任务按组从上往下执行，除明确说明外依赖上一项。同组可拆小步交付。每个勾选项末尾补一行验收记录，写实际命令、结果和测试或样例路径。中断时在“接续记录”覆盖当前断点。规划者维护里程碑、验收语义和优先级。

## A · v0.2 最小可用引擎

- [x] **A01 基线和四个故事**。读现有 CI、四种原语与 replay；运行下方基线命令。在 `docs/scenarios.md` 写四张轨迹表，逐步列出 A、B 的输入、传输顺序、期望标题/列/可见性：改不同字段、抢改标题、删除遇到迟到编辑、断网保存并重开。固定身份与时钟，为同标题冲突写出具体赢家。验收：逐行可手算，无“最终一致即可”的空白期望。
  - 验收（2026-12-04，WSL Ubuntu 22.04，`moon 0.1.20261126`）：`docs/scenarios.md` 含四张逐步轨迹表，固定 `A`/`B` 与 wall 时钟，2a 写 `Beta`（wall 5 > 2）、2b 写 `Beta`（同 wall/counter，node `B` > `A`）；无空白期望。基线：`moon check` 通过；`moon test` 37/37 通过（实施前基线）；`moon run cmd/main` 输出预期；`python3 tools/fuzz_diff.py --cases 300 --seed 20261124 --max-ops 12 --moon-cmd "moon run cmd/replay --"` 得到 `1200 cases compared, 0 mismatch(es)`。
- [x] **A02 副本会话**。实现同一文档的两个独立写入会话，提供可注入的身份来源以便测试。用会话分配稳定卡片 ID 与单调操作时间。验收：两端从相同初始状态创建同名卡片得到不同 ID；接收更晚的时间后再次写入，其时间严格递增。
  - 验收：`session.mbt` 的 `ReplicaIdentity`/`Session`；测试 `A02: two replicas creating the same title get distinct stable ids` 断言 `A@1 != B@2` 且两端各有一张同名卡；`A02: after receiving a later time the next write is strictly later` 断言接收时钟 4 后新卡 ID 为 `A@5` 且时钟为 5。`moon test` 全部通过。
- [x] **A03 卡片与字段合并**。实现创建、改名、移列、读取稳定有序视图及全量状态合并。沿用现有原语。为 A01 的前两个故事写集成测试：验证具体字段值，以及交换顺序颠倒、重复合并后的结果。
  - 验收：`board.mbt` 的 `Card`/`Board`/`BoardView` 复用 `LWWRegister` 与 `ORSet`；`A03 story 1` 断言两端都显示标题 `Roadmap Q1` 和列 `doing`，重复/颠倒投递后快照仍相等；`A03 story 2a/2b` 断言同一标题冲突两端都得到 `Beta`。视图按 `(列, 卡片 ID)` 稳定排序。
- [x] **A04 标签与删除**。接入 OR-Set 和按稳定卡片 ID 的永久删除标记。验收：删除已观察到的标签添加，同时来自另一端的新添加保留；删除卡片后投递旧快照及迟到编辑均不复活，用同名新卡片得到新 ID。
  - 验收：`A04: a concurrent tag add survives an observed tag removal` 断言合并后两端都有 `urgent`，再次观察后删除则两端都为空；`A04: a deleted card is not resurrected by late edits or old snapshots` 断言旧卡 `A@1` 在迟到改名、重放旧快照后仍不可见，同名新卡为 `B@3` 且两端视图一致。
- [x] **A05 快照格式 v1**。分开定义可交换文档快照和本机恢复记录，保存版本、文档标识及所有因果状态，本机记录另含写入身份和进度。添加固定格式样本。验收：往返后再编辑与未中断轨迹等价；未知版本、截断输入、错误文档均返回错误且原状态完好。
  - 验收：`snapshot.mbt` 定义 `encode_snapshot`/`decode_snapshot`/`encode_local`/`decode_local` 与 `SnapshotError`；固定样本 `samples/snapshot_v1.txt` 由测试逐字节复现（`A05: the fixed v1 sample decodes and the encoder reproduces it`）。`A05: snapshot round-trip then editing equals the uninterrupted path` 断言往返后继续编辑得到同一快照和视图；`A05: unknown version, truncation and wrong document are errors` 断言三类错误且拒绝后本地快照不变。
- [x] **A06 恢复与克隆**。从本机记录恢复原身份；新设备导入可交换快照时保有自己的身份。验收：同设备重启不复用操作编号；两个克隆独立写入再合并都保留；导入远端快照不接管对方身份。
  - 验收：`session.mbt` 的 `Session::restore` 读取 writer 与 clock；`A06: a restart resumes the clock and never reuses operation times` 断言重启后新卡为 `A@3`、旧卡标题保留；`A06: two clones write independently and both edits survive a merge` 断言 `B` 导入快照后 writer 仍为 `B`，合并后标题 `from A` 与标签 `from B` 同时存在，新卡为 `B@3`。
- [x] **A07 命令行与独立消费者**。添加看板示例，串起离线编辑、保存、重启、交换、再次编辑；保留旧 replay 输入协议。用空目录里的 MoonBit 消费项目依赖本地候选包并运行，把准确命令写入快速入门。验收：重走 A01 四个故事，逐一核对视图。
  - 验收：新增 `cmd/board`（`moon run cmd/board`）输出重启前后 `A@1`/`A@4` 卡片、双方 `snapshots equal: true`，并保留 `cmd/replay` 原协议（差分 harness 仍通过）。`tools/consumer_smoke.sh` 在临时 workspace 中用独立模块导入本地包，实际输出 `todo\tC@1\tConsumer card v2\t` 并打印 `[ok] consumer smoke`。四个故事由 `board_test.mbt` 的 A03/A04/A06 用例逐一核对；准确命令见 `docs/QUICKSTART.md`。
- [x] **A08 v0.2 验收**。在干净副本按快速入门重跑 A07 和仓库 CI 对应检查；把快照样本纳入后续兼容性测试。保存版本、命令与实测结果，注明本地候选或已发布版本。完成后进入 B。
  - 验收（2026-12-04）：把工作树复制到 `/tmp/v02-accept`（去掉 `.git`/`_build`）后执行，全部 rc=0：`moon check`；`moon test` → `49 passed, 0 failed`；`check_consistency.py --test-log` → 49/49 与 README 一致；`provenance.py --selftest` → 26 files，指纹 `bcd87094…`；`moon bench` 4/4；`moon run cmd/main` 与 `moon run cmd/board`（两处 `snapshots equal: true`）；`fuzz_diff --cases 300 --seed 20261124` → 1200 cases / 0 mismatch；`coverage_report` → 覆盖全部声明分支；`fault_injection` 捕获 223 与 22 个 mismatch；`consistency_selftest.py` 全部 PASS；`tools/consumer_smoke.sh` 独立模块输出 `todo\tC@1\tConsumer card v2\t`。版本为**本地候选**：`moon.mod` 仍是 `0.1.0`，里程碑名 v0.2，未发布到 registry。固定样本 `samples/snapshot_v1.txt` 已由 `board_test.mbt` 作为兼容性测试读取复现。

## B · v0.3 半年度候选

- [x] **B01 浏览器宿主**。从 A07 的同一公共库构建可加载的浏览器入口，做能够离线重新打开的最小看板。验收：两个隔离浏览器配置使用不同写入身份；第一次在线加载后，关闭网络并重新打开页面仍能创建卡片。
  - 验收（2026-12-04，Windows Chrome headless + WSL 静态服务）：`cmd/web` 以 JS 后端编译（`moon build --target js cmd/web`），`web/index.html` + `web/sw.js` 提供页面与离线缓存；`tools/build_web.sh` 生成 `web/app.js`。`tools/web_smoke.cjs` 实测：两个隔离 context 分别显示 `web-a` 与 `web-b` 且存储互不可见；首次在线加载后 `context.setOffline(true)` 再 reload，页面由 service worker 提供，写入身份仍为 `web-a`，点击 Add 后视图从 1 张变为 2 张（`web-a@1`、`web-a@2`）。
- [x] **B02 持久化**。用 IndexedDB 事务同时保存文档和本机进度；提交成功才显示已保存。验收：保存后强制关闭、离线重开仍保有改动；事务失败不能出现已保存；同一配置双标签页不能复用操作 ID。
  - 验收：`web/host.js` 在同一个 IndexedDB `readwrite` 事务内完成“读记录 → MoonBit 变更 → 写回”，`tx.oncomplete` 之后才显示 `saved locally`。`tools/web_smoke.cjs` 实测：同一配置两个标签页并发 Add，重载后得到 `web-a@1`、`web-a@2`、`web-a@3` 三个不同操作时间；`?failtx=1` 模拟事务 abort，状态显示 `not saved`，重载后视图仍为空（回滚成立）；离线状态下关闭标签页再重开，4 张卡与 `web-a` 身份保持不变，继续 Add 得到 `web-a@4`。
- [x] **B03 重连**。最小传输适配器只交换同一文档的全量状态，复用核心合并。验收：两端断线编辑，一端重启，两端重连；模拟重复、乱序和再次断线，检查最终具体字段。
  - 验收（2026-12-04，Windows Chrome headless + WSL 静态服务）：`cmd/web` 注册 `moonWriter` / `moonSnapshot` / `moonMerge`，分别调用核心 `Session` 的 `writer`、`export_snapshot`、`receive_snapshot` + `save_local`；`web/host.js` 通过 BroadcastChannel 只投递全量快照，合并走同一个 IndexedDB `readwrite` 事务，记录未变化时不回播以避免消息环。`tools/web_smoke.cjs` 实测：`node-a`/`node-b` 两副本先经全量快照同步到 `node-a@1`、`node-b@2`；断开 B 后双方各加一卡得到 `node-a@3`/`node-b@3`（彼此不可见）；重启 B 后自动重连并收敛到 4 卡；再次断开 A、双方各加一卡，重连后收敛到 6 卡；随后连续三次同步（重复投递）再晚投递一份早期 2 卡旧快照，双方仍各自保有完全相同视图 `todo\t…` 6 行，具体字段为 `node-a@1 Card 1`、`node-a@3 Card 3`、`node-a@4 Card 5`、`node-b@2 Card 2`、`node-b@3 Card 3`、`node-b@4 Card 5`，且 `viewA === viewB`。命令：`bash tools/build_web.sh`；`python3 -m http.server 8765 --directory web`；`NODE_PATH=<playwright-core-node_modules> node tools/web_smoke.cjs http://localhost:8765 "<chrome.exe>"`，输出 `[ok] web smoke …` 与 `[ok] transport smoke: disconnect / restart / reconnect / duplicate sync / stale re-delivery converged`。
- [x] **B04 应用级重放**。从演示下载操作与投递轨迹，用命令行重放；扩展 Python 参考模型进行固定种子差分。验收：浏览器、命令行、参考模型对同一轨迹给出预期视图，失败时输出种子和可重跑的小案例。
  - 验收（2026-12-04）：`trace.mbt` 定义 `moonboard-trace-v1`（`start/create/rename/move/tag/untag/delete/deliver/restart`，制表符分隔）并由 `replay_trace` 驱动公共 `Session` API；固定样例在 `samples/trace_v1.txt`，`cmd/trace` 用 `moon run cmd/trace` 重放且不改变 `cmd/replay` 原协议。浏览器新增 `Download operations & delivery trace`：下载文本等于固定样例，页面同时显示 MoonBit 重放出的预期视图。`tools/reference_board.py` 独立实现同一格式（复用参考 ORSet/LWW 原语），`tools/trace_diff.py` 以固定种子生成多副本轨迹并逐例比较，失败时打印 `seed`、最小轨迹、`rerun` 与 `--trace` 重跑命令（用 `bash /tmp/fake_moon.sh` 的故障注入实测输出 `seed=777`、最小轨迹 `moonboard-trace-v1\ndoc\tgen\nstart\tnode-10\t1\nstart\tB\t2`）。实测：`python3 tools/trace_diff.py --cases 200 --seed 20261124 --moon-cmd "moon run cmd/trace --"` → `MoonBit and the Python reference agree`（200 例，约 10 s）；Playwright 中下载的轨迹与 `samples/trace_v1.txt` 一致，浏览器预期视图、CLI 输出、Python 输出逐字节相同，输出 `[ok] trace smoke: browser download, CLI and Python reference agree`。差分首次运行即抓到一个参考模型缺陷：多副本合并后共享 `Card` 对象并原地改字段，导致投递串改双方状态；改为不可变替换后一致。新增 3 个 B04 测试（共 52，28 unit + 10 property + 14 regression）。
- [x] **B05 参赛候选**。从空目录安装候选包，准备中文快速入门、双端演示入口、限制说明与可选演示录像；逐项实际运行或观看。向负责人交付试用脚本、邀请草稿和候选发布材料，分别记录本地完成与实际公开状态。
  - 进展（2026-12-04）：本地材料完成，任务保持未勾选，等待负责人录制并观看三分钟录像、决定是否公开发布。
    - 候选包：`bash tools/make_candidate.sh` 生成 `dist/moonbit-crdt-0.1.0-candidate.tar.gz` + `.sha256`（git-ignore）；`bash tools/candidate_install_smoke.sh` 在空目录解压并校验，独立消费者输出 `todo\tA@1\tCandidate v2\ttrial`、`snapshots equal: true`，包内 `moon run cmd/trace` 输出预期字段。最近一次运行（2026-12-04，含 C02/D01/同步故障注入/压力测试修正/P1 原型材料/标签与删除并发覆盖）归档 SHA-256 `b5e807ea…`（重新打包会变，以 `.sha256` 为准）。
    - 文档：`docs/QUICKSTART.md`（中文快速入门，含空目录接入、浏览器、轨迹）、`docs/CANDIDATE.md`（本地 vs 公开状态、安装、双端入口、限制、自检清单）、`docs/DEMO_SCRIPT.md`（三分钟分镜与旁白）、`docs/TRIAL.md`（试用步骤、常见卡点、反馈问题、邀请草稿）。
    - 本地已运行：61/61 测试、一致性门禁与自测、200 例轨迹差分 0 不一致、`consumer_smoke.sh`、`candidate_install_smoke.sh`、`moon run cmd/sync`、浏览器 B01–B04 烟测（C02/D01 后重跑通过，输出 `[ok] web smoke` / `[ok] transport smoke` / `[ok] trace smoke`）。另在 `/tmp/ci-sim` 干净副本（去掉 `.git`/`_build`/`dist`）按 CI 步骤全流程重跑通过：check、61/61、门禁自测、同步故障注入 2/2、指纹自测 36 files、bench 4/4、1200 例差分 0 不一致、轨迹样例+30 例种子差分、覆盖率全分支、原语故障注入 2/2、`cmd/main`/`cmd/board`、独立消费者。
    - 未发生（依赖负责人/账户）：外部邀请与真实下游接入。registry 发布与赛事报名已完成；三分钟录像由负责人降级为可选展示材料。`docs/CANDIDATE.md` §1 已逐项记录。
  - 进展（2026-12-09）：`0.1.0` 已发布。release-prep 完成（`repository`、registry 安装文档、CHANGELOG 首版说明、证据重生成）；`main` 已推送且 GitHub CI 全绿；`moon publish` 返回 200，registry 构建 `success`；GitHub [pre-release v0.1.0](https://github.com/kkkkikun/moonbit-crdt/releases/tag/v0.1.0) 附件 `moonbit-crdt-0.1.0.tar.gz`（SHA-256 `f11ba1c4…`）。空目录消费者 `moon add kkkkikun/moonbit-crdt@0.1.0` 编译运行输出 `3`。三分钟录像已由负责人降级为可选展示材料；外部试用待 B06。
  - 验收（2026-12-09）：负责人确认参赛方向为“新项目申报-参与季度评选”，申报书已通过初审；registry `0.1.0` 与 GitHub pre-release 已公开；限制说明、试用脚本、邀请草稿与合规材料（`docs/PROPOSAL.md`、`docs/PROPOSAL_ALIGNMENT.md`、`docs/PROVENANCE.md`、`docs/ECOSYSTEM.md`）齐备；CI 覆盖 check/build/test。三分钟录像按负责人决定降级为可选展示材料，不作为完成条件。
- [ ] **B06 外部试用**（依赖 B05，和 C01 可并行）。负责人邀请两位开发者，目标一位独立跑通；实施者根据真实反馈修复首个接入障碍，复测并记录耗时。等待反馈期间推进 C01。

## C · 2–4 月，增量同步与真实下游

- [x] **C01 建立全量基线**（依赖 B05）。构造小看板、大看板单卡变更、长期离线追赶三种固定负载，记录工具链、硬件、种子、字节和恢复耗时，给出一条复现命令。
  - 验收（2026-12-04，本地候选，未发布）：`cmd/loads` 用公共 `Session` API 构造三种确定性负载（seed `20261204`）；`moon run cmd/loads` 一条命令复现。环境：moon 0.1.20261126 / moonc / moonrun v1.0.0-rc1，WSL2 Linux 5.15，AMD Ryzen 7 8845H 16 vCPU，11.9 GB，当次 load `0.66`。实测：小看板 20 卡、快照 1,267 B、解码+启动 176 µs；大看板 2,000 卡、全量 122,624 B、全量合并 42,833 µs，单卡变更后 122,653 B、已持有基线的副本再合并 43,083 µs；长期离线 500 卡、每副本 1,000 次操作后交换 45 ms、最终 40,549 B、两侧 500 卡且快照逐字节相同。完整表格、内部断言与解释见 `docs/BASELINE.md`。关键观察：单卡变更的全量合并成本与全量合并基本相同（43.08 ms vs 42.83 ms），作为 C02 的对照基线。
- [x] **C02 增量同步**。实现同文档进度交换、缺失变更传输和历史缺失时的快照恢复。用 C01 三种轨迹和重复乱序投递比较全量、增量的最终状态及测量值。
  - 验收（2026-12-04，本地候选）：`sync.mbt` 定义 `Session::sync_request`、`Session::answer_sync`、`Session::apply_sync_reply`、`sync_pair` 与 `Session::forget_history`；变更序号取本地写入逻辑时钟（重启后严格递增、不复用），变更记录为“写后整张卡状态”或删除墓碑，按卡只发送最新一条；首次同步、历史为空或请求序号落在已裁剪断档（`oldest > n+1`）时，回答一次全量快照并把对方进度推进到该时钟。新增 5 个测试（C02 交付时共 57，33 unit + 10 property + 14 regression；当前总计 61，见下）：20 卡看板单卡改名的增量回复 246 B（全量 1,073 B）且两侧快照逐字节相同、删除增量传播且旧全量快照不能复活、重复/乱序回复保持较新标题、重启断档回退快照后下一次恢复增量、错文档/坏请求/坏回复均拒绝且本地状态不变；单卡用例同时驱动标签添加/删除、并发添加获胜与删除期间并发加标签的增量传输并断言快照逐字节相同。`moon run cmd/loads` 增补三种增量负载，实测（同机同日）：大看板 2,000 卡单卡变更回复 338 B、应用 66 µs（全量回复 122,653 B、合并 42,833 µs）；长离线 500 卡×每端 1,000 操作，增量交换 145,164 B/321 ms，高于两份全量快照约 81 KB/46 ms，边界已写入 `docs/BASELINE.md`。命令：`moon check`、`moon test`（61/61）、`moon run cmd/loads`。另加固定种子三副本压力测试（重启/乱序/旧回复重投，断言每卡 LWW 赢家、删除不可复活、三方收敛）：旧回复只投递给原请求者（回复按请求者进度裁剪，跨副本投递会把它未确认的变更跳过），重启也有独立操作而不再被旧回复分支遮蔽；修正后在临时副本跑 40 种子 × 400 步（含真实重启）全部通过，另跑 seed 41–140 × 600 步共 100 例，全部 `61 passed, 0 failed`。与 `tools/sync_fault_injection.py`：向临时副本注入“删除不再记录墓碑”和“去掉历史断档回退”两个缺陷，均被对应测试点名捕获（`[verdict] 2/2 sync faults detected`）。
- [ ] **C03 下游接入**（依赖 B06；可与 C02 并行）。与一个真实下游完成接入，按其实际需求修正接口；收集维护者独立安装、使用、发布的记录。维护者尚未参与时保留待办。
- [ ] **C04 阶段验收**。汇总 C01–C03，可重复演示一次全量回退，解释一次实测收益与代价。根据数据将首要瓶颈交给规划者确认年度优化范围。
  - 进展（2026-12-04，准备中，未验收）：新增 `moon run cmd/sync` 回退演示（20 卡：增量 286 B vs 全量 1,105 B；丢历史后回退 1,739 B 并恢复 `doing/Roadmap v3/urgent`；下一改回 285 B 增量，均断言收敛）。`docs/PHASE_C.md` 汇总 C01/C02/D01 实测收益与代价，并给出 P1 阈值选路、P2 浏览器增量、P3 历史压缩、P4 下游接口四个年度优化选项及最小复现。P1 已在临时副本做两步原型：仅阈值时 145,164→110,700 B 但 364→710 ms；阈值 + 原始快照块（`snapshot-begin … snapshot-end`）时 75,998 B/81–86 ms，副本内 61/61。代价是回复格式变更，需要版本/兼容策略；建议“P1 + 快照承载改造”或 P3，由规划者确认，原型未合并。**未勾选**：C03 真实下游尚未发生，缺少下游负载复测与规划者决定。

## D · 5–7 月，年度候选

- [x] **D01 升级与长离线矩阵**（依赖 A08、C02）。用历次真实发布的快照覆盖新引擎读取旧快照、离线追赶、重启再写与历史增长。把可支持的升级路径加入 CI。
  - 验收（2026-12-09）：用 registry 安装的 `0.1.0` 消费者生成真实快照 `samples/releases/0.1.0/board_snapshot_v1.txt`（可见卡 `R@1`、删除墓碑 `R@5`、peer 卡 `S@6`）；`upgrade_test.mbt` 第 1 例读取该样本，断言具体视图、墓碑不可见、新 writer `U` 从 clock 8 续写 `U@9`、重启后 `U@11`。旧快照/恢复记录、离线追赶、历史断档路径见同文件第 1–3 例与 `docs/UPGRADE.md`；`moon test` 61/61。后续每个发布版本按同一位置追加样本与断言。
  - 进展（2026-12-04，本地部分）：新增 `samples/local_v1.txt`（手写 v1 本机记录）与 `upgrade_test.mbt` 三例，覆盖旧快照被新 writer 读取并重启（`L@1` → `N@3`/`N@4`）、旧记录恢复 clock 后离线追赶（`Legacy v2`、`P@3`、逐字节收敛）、同一卡 500 次写入后丢弃历史触发 `fallback 1` 并恢复增量（`w199` → `after growth`）。矩阵、复现和未完成项见 `docs/UPGRADE.md`；CI 的 `moon test`（61/61）即包含这些路径。**未勾选**：历次真实发布的快照依赖 B05 registry 发布，发布后归档每版样本并扩充测试。
  - 进展（2026-12-09）：`0.1.0` 真实发布快照已归档并加入 CI；当前无待补发布版本。
- [ ] **D02 实测优化**（依赖 C04）。复现已确认的首要瓶颈，保留优化前后同负载对照及语义回归。历史压缩若立项，必须验证长期离线副本回归后已删除数据仍不可见。
- [ ] **D03 年度验收**（依赖 D01–D02、C03）。汇总真实下游升级、一个实际缺陷的缩减与修复、兼容性表、演示和限制。发布条件满足时交付 1.0 候选；仍有兼容性缺口时交付明确列出限制的 0.x 候选。公开发布、试用和赛事提交分别以实际结果记账。
- **赛后交接**。带回用户反馈、性能数据和未解决问题，由规划者选定下一季度目标，再扩写任务。

## E · 持续开发主线（2026-12 起）

定位与 Sprint 划分见 `docs/ROADMAP.md` 第六节；Issue 与 PR 拆分见 GitHub milestone。每个 Sprint 结束更新本节验收记录。

- [x] **E01 S1 浏览器接入库的增量同步**（Issues #5–#9，milestone `0.2.0`）。把 `sync.mbt` 的 `sync_request` / `answer_sync` / `apply_sync_reply` 接到 `cmd/web` 与 `web/host.js`，替换全量广播并保留断档回退。验收：两个浏览器只传变化卡；重复、乱序、断档回退后两端视图与快照一致；`tools/web_smoke.cjs` 覆盖增量路径。
  - 进展（2026-12-09）：#5 完成（PR #23 已合并）。新增非主包 `cmd/web/entry`，注册 `moonSyncRequest` / `moonSyncAnswer` / `moonSyncApply` / `moonSyncSeen`；应用结果用 `ok` / `error <原因>` 首行信封返回，被拒绝时返回原记录；入口层测试 3/3（`moon test --target js cmd/web/entry`），CI 已覆盖；默认 `moon test` 仍为 61/61；浏览器烟测三项全绿。
  - 进展（2026-12-10）：#6 与 #7 完成（PR #24 已合并）。核心新增 `Session::note_progress` / `progress_writers`；入口包新增 `seed_progress` / `progress_text`，`moonSyncApply` 成功时返回 `ok` + 进度行 + `record` 段；`web/host.js` 改为三消息成对握手（request → reply+request → reply），记录与进度在同一个 `readwrite` 事务内读写，回复按请求者投递，未知消息类型忽略。验证：入口层 5/5、默认 61/61、`check_consistency` 与自测通过、浏览器烟测三项全绿、重载前后进度块一致且请求携带 `have` 水位。下一步 #8（增量路径的 Playwright 覆盖）与 #9（文档与演示收尾）。
  - 进展（2026-12-10）：#8 完成（PR #25）。增量路径 Playwright 覆盖暴露出真实缺陷：浏览器宿主每次操作都从存储重建会话，保留变更日志永远为空，`answer_sync` 每次回退全量。修复：核心新增 `Session::export_history` / `import_history`（`moonbit-crdt-change-log-v1`，只接受本 writer、seq ≤ clock 的条目，乱序重排，外来/畸形日志忽略）；入口包新增 `history_payload` / `seed_history`；`web/host.js` 把变更日志与记录、进度放进同一个 IndexedDB 事务，`moonMutateState` 信封增加 `history` 行。验证：`tools/web_smoke.cjs` 新增增量场景——单卡增量回复（`fallback 0`、恰一条 `change`、无 `snapshot`）、重复投递与乱序状态不变、删除存储日志后断档回退 `fallback 1` 并恢复增量，全部断言具体卡片数据与两端收敛，输出 `[ok] incremental smoke`；入口层 7/7；默认 61/61（`C02: a restarted replica with a history gap…` 扩充了日志往返与再水化断言）。下一步 #9（文档与演示收尾）。
  - 进展（2026-12-10）：#9 完成（PR #26）。QUICKSTART §3/§8、CANDIDATE、PROPOSAL_ALIGNMENT、DEMO_SCRIPT 与实现对齐：IndexedDB 单事务改为“文档+进度+变更日志”，`moonSyncAnswer` 表项补 `history` 参数并说明 `moonMutateState` 信封的 `history` 行，烟测输出补 `[ok] incremental smoke` 段落（2026-12-10 实测），演示旁白删除“浏览器尚未接入增量同步”与“registry 未发布”两处过期声明。限制清单已无“浏览器只交换全量快照”类表述；ROADMAP 第 61 行“而不是只交换全量快照”为 S2 跨设备目标，保留。
  - 验收（2026-12-10）：S1 完成，Issues #5–#9 全部关闭（PR #23–#26 已合并，CI 全绿）。命令与结果：`moon test` → 61/61；`moon test --target js cmd/web/entry` → 7/7；`bash tools/build_web.sh` + `python3 -m http.server 8765 --directory web` + `NODE_PATH=… node tools/web_smoke.cjs http://localhost:8765 "<chrome>"` → 四段 `[ok]`（web / transport / trace / incremental smoke）。下一步 E02（S2 WebSocket relay 与跨设备同步，Issues #10–#13）。
- [ ] **E02 S2 WebSocket relay 与跨设备同步**（Issues #10–#13）。用 MoonBit 实现只转发不合并的 relay，浏览器与 CLI 共用同一套同步消息。验收：两个设备经 relay 同步；relay 断开重连后收敛；relay 不解析业务状态。
  - 进展（2026-12-10）：#10 完成（PR #27）。`docs/RELAY_RFC.md` 定稿：房间模型（`room = doc id`、`peer = writer id`、同 id 新连接顶替旧连接）、行式信封 `moonbit-crdt-relay-v1`（`join` / `send` / `ok` / `error` / `from`+`body`）、部署级令牌与帧率/大小/成员上限、心跳与指数退避重连、与 `moonboard-sync-*` 的复用方式（广播请求 + 定向回复，回复只对原请求者有效）、兼容性影响（核心零改动、BroadcastChannel 不变、relay 不进库包）、六个被否决方案与理由。评审记录：PR #27。
  - 进展（2026-12-10）：#11 完成（PR #28）。`cmd/relay/core`（帧编解码 + 房间注册表，纯逻辑）与 `cmd/relay/core/server.mbt`（`/ws` WebSocket 服务层：30s idle ping、20 fps 限流、同 `(room, peer)` 顶替、无状态）、可执行入口 `cmd/relay`（`--addr`、`RELAY_TOKEN`）。验证：`python3 tools/check_relay_tests.py` → 12/12（native 目标，数量由门禁断言）；`node tools/relay_manual_smoke.mjs` → 26/26 断言（auth / 广播 / 定向 / 房间隔离 / 顶替 / SIGKILL 重启后重连，body 字节级断言）；`moon test` 61/61 不变；`python3 tools/check_consistency.py` 全绿（证据管线新增 `relay_test.log`，指纹覆盖 `cmd/relay`）。QUICKSTART §9。下一步 #12（浏览器与 CLI 接入 relay）。
  - 进展（2026-12-11）：#12 两步落地（两个分支、未合并，PR #29 在 feat/s2-3-web-relay 上已含首笔提交）。**浏览器适配器修复**（feat/s2-3-web-relay，a0dcbb3）：BroadcastChannel 的捎带请求映射为以 `moonboard-pull-v1\n` 开头、指向单人的帧，接收方只回一条普通应答，双向交换各自收敛后终止；广播请求的应答附带一条条件 pull（请求方见过而我们没有的写入者）。实测 `tools/web_relay_smoke.cjs` 四段 `[ok]`（双写入者收敛 / 离线编辑不可见后重连收敛 / SIGKILL 重启退避重连再收敛 / 被动读者收敛且交换终止——transport 保持 joined，不再乒乓触发限流）；`tools/web_smoke.cjs` 四段 `[ok]` 无回归。**CLI 客户端**（feat/s2-3-cli-relay，44efe96，基于 main 03fb541）：新增 `cmd/relayclient`（core 包 + 入口，9 文件），复刻 `cmd/web` 交互（add/rename/move/sync/render/quit），经 relay 帧收发 `moonboard-sync-request/reply-v1`，断线按 RFC §5 退避，`--record` 落盘信封（进度 + 变更历史 + 快照），重启后增量应答。验证：`moon test --target native cmd/relayclient/core` → 7/7（帧对称、信封往返、命令执行、双副本经 relay 收敛、断线退避、重启后增量应答）；`python3 tools/check_relay_tests.py` → 12/12；`python3 tools/check_consistency.py` → 61/61 全绿；真 relay 烟测（`/tmp/cli_relay_smoke.sh`，relay 在 127.0.0.1:18092）：A（2 卡）+ B（1 卡）双端收敛（`cli-a@1 Card 1`、`cli-a@2 Card 3`、`cli-b@1 Card 1`），A2 以 `--record` 重启保留全部卡片并追加 `cli-a@3 Card 4`，三个进程退出码全 0，事件日志收敛无死循环。下一步 #12 步 3（浏览器与 CLI 经同一 relay 互通烟测）与 #13（跨设备端到端验收）。
  - 进展（2026-12-11）：#12 步 3 完成（`tools/web_cli_interop_smoke.cjs`，feat/s2-3-cli-relay，0d2c403，需合并两分支的树运行）。一个浏览器副本（web-x）+ 一个 CLI 副本（cli-x）经同一真 relay（127.0.0.1:18093）互通：页面加卡后 CLI 加入同房，`render` 显示页面卡片；CLI 的 add/rename/move 全部到达页面；双方收敛到相同具体行 `doing cli-x@2 Renamed` + `todo web-x@1 Card 1`，CLI 退出码 0、无页面错误。可观察语义：后加入方的时钟采用先加入方应答里的 clock hint（与两浏览器一致：web_relay_smoke 的 `relay-b@2`），故 CLI 首卡为 `cli-x@2`。烟测首次运行即暴露脚本缺陷（CLI 自身补 `ws://` 前缀与 `/ws` 后缀，传入完整 URL 会得到 `ws://ws://…` 而持续重连）——已修正并复跑通过。下一步 #13（跨设备端到端验收）。
- [ ] **E03 S3 历史压缩与墓碑回收**（Issues #14–#18）。定义长期离线副本回归语义，实现历史压缩与墓碑回收。验收：长期离线副本回归后已删除数据仍不可见；落后太多的副本回退全量；给出压缩前后字节与耗时对照。
- [ ] **E04 S4 JS/TS SDK、文档站与 0.2.0 发布**（Issues #19–#22）。提供 JS/TS 封装与类型、文档站骨架、示例集，并发布 0.2.0。验收：新项目在 10 分钟内跑通示例；`moon add` 与 npm 安装均可用；`CHANGELOG.md` 记录新增、验证与限制。

## 验收命令

在仓库根目录、配好 MoonBit 的 Linux 环境执行。首次基线记录工具链版本、实测测试数和失败项。开发时先运行该项的窄测试，再运行 `moon check` 与 `moon test`；每个候选版本按 `.github/workflows/ci.yml` 执行完整检查。新增能力的命令由实现该能力的任务补入记录。

```sh
moon version --all
moon check
moon test
moon run cmd/main
python3 tools/fuzz_diff.py --cases 300 --seed 20261124 --max-ops 12 --moon-cmd "moon run cmd/replay --"
```

仓库现有门禁会核对 README 声明、测试数和证据指纹。变更触及测量输入时，按 CI 和 `tools/regenerate_evidence.sh` 更新受影响的证据；新增包若参与测量，应纳入指纹范围。保留旧协议回归。文档任务检查内容、命令和链接即可。

## 接续记录

- 当前：A 组（v0.2）、B01–B05、C01、C02、D01、E01（S1）已完成；C04 演示与瓶颈选项已备好，等待 C03 与规划者决定；B06 待邀请。参赛方向为“新项目申报-参与季度评选”，申报书已通过初审。
- 最近验收：C02 增量同步——同文档进度交换、按卡合并的缺失变更传输与历史断档的全量回退。单卡变更回复 338 B/应用 66 µs（2,000 卡看板；全量 122,653 B/42,833 µs）；长离线大面积变更的增量交换 145,164 B/321 ms，高于两份全量快照，边界记录在 `docs/BASELINE.md`。D01 本地三例已加入 `upgrade_test.mbt`，另加固定种子三副本压力测试（61/61 测试，修正旧回复投递对象并让重启分支可达后 40 种子 × 400 步全过，另 100 种子 × 600 步全过），矩阵见 `docs/UPGRADE.md`；`tools/sync_fault_injection.py` 实测 2/2 同步缺陷被测试捕获。2026-12-04 另在 `/tmp/ci-sim` 干净副本按 CI 全流程重跑通过（check、61/61、两项门禁自测、同步故障注入 2/2、bench、差分/轨迹/覆盖率、原语故障注入 2/2、演示与独立消费者）；压力测试修正后又在新干净副本 `/tmp/ci-final` 按同一流程复核通过（check、61/61、两项门禁自测、同步故障注入 2/2、指纹 36 files、bench 4 项、1200 例差分 0 不一致、轨迹样例+30 例种子差分、覆盖率、原语故障注入 2/2、`cmd/main`/`cmd/board`、独立消费者）。C04 准备材料：`moon run cmd/sync` 与 `docs/PHASE_C.md`。2026-12-09：`0.1.0` 发布——`main` 推送后 GitHub CI 全绿，`moon publish` 返回 200，registry 构建 `success`；GitHub pre-release `v0.1.0` 附件 SHA-256 `f11ba1c4…`；空目录消费者 `moon add` 运行输出 `3`。同日 D01 完成：该消费者生成的发布快照进入 `upgrade_test.mbt`，`moon test` 61/61。
- 下一步：S1（E01）已完成（#5–#9 全部关闭，PR #23–#26 合并；两个浏览器只传变化卡，重复/乱序/断档回退后收敛，烟测四段 `[ok]`）。S2（E02）进行中：#10 完成（RFC，PR #27 合并）、#11 完成（`cmd/relay` 实现，PR #28 已开，等待 CI 与合并）、#12 两步落地（web 适配器 pull 帧修复在 feat/s2-3-web-relay，PR #29；CLI 客户端 `cmd/relayclient` 在 feat/s2-3-cli-relay，均未合并）、#12 步 3 完成（浏览器与 CLI 经同一 relay 互通烟测，双方收敛到相同具体行）；下一步 #13（跨设备端到端验收）。C03 下游接入仍依赖负责人邀请的真实下游（B06）；C04 需在下游负载上复测并等规划者确认年度优化范围（P1 原型：仅阈值 111 KB/710 ms，阈值+原始快照块 76 KB/81–86 ms，基线 145 KB/364 ms；选项为“P1 + 快照承载改造”或 P3，见 `docs/PHASE_C.md` §2.1）。D01 已完成：0.1.0 快照在 `samples/releases/0.1.0/` 并由 `upgrade_test.mbt` 覆盖。合规材料已补齐（PROPOSAL/PROPOSAL_ALIGNMENT/PROVENANCE/ECOSYSTEM、CI 构建覆盖、`.mailmap`）；持续开发主线已写入 ROADMAP 第六节，并在 GitHub 建立 milestone `0.2.0`/`0.3.0`/`1.0` 与 Issues #5–#22（S1–S4）。
- 外部依赖：B06 需要负责人邀请两位开发者；规划者需确认年度优化范围。浏览器测试使用本机 Chrome（headless）与 WSL 静态服务，已实测。三分钟录像为可选展示材料。
