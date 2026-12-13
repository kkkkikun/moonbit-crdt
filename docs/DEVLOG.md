# 开发日志

按时间记录“做了什么、验证了什么、下一步是什么”。验收细节仍在 `docs/TASKS.md`。

## 2026-12-09

- **发布 `0.1.0`**：mooncakes.io registry + GitHub pre-release；空目录消费者 `moon add` 实测运行输出 `3`。
- **D01 完成**：用 registry 安装的 0.1.0 生成真实快照，归档到 `samples/releases/0.1.0/`，接入 `upgrade_test.mbt`（61/61）。
- **合规材料**：`docs/PROPOSAL.md`（已通过初审的申报书存档）、`docs/PROPOSAL_ALIGNMENT.md`、`docs/PROVENANCE.md`、`docs/ECOSYSTEM.md`；CI 增加 wasm-gc / JS / native 构建与检查；`.mailmap` 统一提交身份。
- **方向确认**：参赛方向为“新项目申报-参与季度评选”；三分钟录像降级为可选展示材料。
- **主线确定**：不做“又一个 CRDT 库”，改为“长期离线仍可靠的同步引擎 + 跨设备传输 + 参考应用”。本赛季度四个 Sprint 见 `docs/ROADMAP.md` 第六节。
- **路线落地**：GitHub milestone `0.2.0` / `0.3.0` / `1.0`，Issues #5–#22 覆盖 S1–S4，每个 Issue 内含可观察验收与建议 PR 拆分；新增 `CONTRIBUTING.md` 与 Issue/PR 模板。

## 2026-12-09（S1-1）

- **PR #23 合并，Issue #5 关闭**：新增 `cmd/web/entry` 非主包，注册四个同步入口；应用结果用 `ok` / `error <原因>` 首行信封返回，被拒绝时返回原记录。
- 验证：入口层 3/3（js 目标）、默认 `moon test` 61/61、`moon check --target native`、浏览器烟测三项全绿；CI 增加 js 目标入口包测试。
- 发现并修正：主包内放黑盒测试会触发工具链警告且访问不到私有函数，改为“入口包 + 主包只做注册”。

## 2026-12-10（S1-2 / S1-3）

- **PR #24 合并，Issues #6、#7 关闭**：浏览器宿主改为增量同步三消息握手，记录与 per-writer 进度同事务持久化。
- 核心新增 `Session::note_progress` / `progress_writers`；入口包新增 `seed_progress` / `progress_text`；`moonSyncApply` 信封带进度块。
- 验证：入口层 5/5、默认 61/61、门禁与自测通过、浏览器烟测三项全绿；重载前后进度块一致，请求携带 `have` 水位。
- 证据重生成并同步 README 基准数（指纹 `23f3b41b…`）。

## 2026-12-10（S1-4）

- **PR #25 合并，Issue #8 关闭**：`tools/web_smoke.cjs` 新增增量路径场景（增量回复、重复投递、乱序、断档回退、回退后再增量），失败时打印最小复现命令。
- 覆盖过程发现真实缺陷：浏览器宿主每次操作都从存储重建会话，保留变更日志永远为空，`answer_sync` 每次都回退全量——S1-2/S1-3 交付的传输其实从未走过增量分支。修复：核心新增 `Session::export_history` / `import_history`（变更日志 v1：只接受本 writer、seq ≤ clock 的条目，按 seq 重排，外来/畸形日志忽略）；入口包新增 `history_payload` / `seed_history`；`web/host.js` 把变更日志与记录、进度放进同一个 IndexedDB 事务，`moonMutateState` 信封新增 `history` 行。
- 验证：入口层 7/7；默认 61/61（`C02` 重启断档测试扩充日志往返与再水化断言）；`tools/web_smoke.cjs` 四项场景全绿（`[ok] incremental smoke`，逐场景断言卡片数据与两端收敛）；证据重生成。

## 2026-12-10（S1-5）

- **PR #26 合并，Issue #9 关闭**：文档与演示收尾——QUICKSTART §3/§8、CANDIDATE、PROPOSAL_ALIGNMENT、DEMO_SCRIPT 与实现对齐。IndexedDB 单事务改为“文档+进度+变更日志”；`moonSyncAnswer` 表项补 `history` 参数并说明 `moonMutateState` 信封的 `history` 行；QUICKSTART 增补增量烟测段落与 `[ok] incremental smoke` 输出；演示旁白删除“浏览器尚未接入增量同步”“registry 未发布”两处过期声明（S1-4 后浏览器已走增量，0.1.0 已发布）。
- 验证：文档命令均为实际执行过的命令；限制清单已无“浏览器只交换全量快照”类表述（ROADMAP 第 61 行为 S2 跨设备目标，保留）。

## 2026-12-10（S2-1）

- **PR #27 合并，Issue #10 关闭**：relay 协议与房间模型 RFC（`docs/RELAY_RFC.md`）——房间模型、`moonbit-crdt-relay-v1` 信封、部署级令牌与上限、心跳与退避重连、与现有 `moonboard-sync-*` 的复用方式、兼容性影响、六个被否决方案。评审记录在 PR 讨论。
- 验证：纯文档改动，无代码影响；`moon test` 61/61 不变。

## 2026-12-10（S2-2）

- **PR #28 已开，Issue #11 关闭待合并**：`cmd/relay` 实现——`core/relay_core.mbt`（帧编解码 + 房间注册表，纯逻辑）、`core/server.mbt`（`/ws` 服务层：30s idle ping、20 fps 限流、同 `(room, peer)` 顶替、无状态）、`main.mbt`（`--addr`、`RELAY_TOKEN`）；relay 不解析业务状态，body 字节级原样转发。（2026-12-11 补充：已合并进 main。）
- 验证：`python3 tools/check_relay_tests.py` → 12/12（8 条单元 + 3 条真实 socket 集成 + 1 条编码往返，native 目标，数量由门禁断言）；`node tools/relay_manual_smoke.mjs` → 26/26 断言（auth / 广播无回显 / 定向 / 房间隔离 / 顶替 / SIGKILL 重启后重连）；`moon test` 61/61 不变；`python3 tools/check_consistency.py` 全绿。证据管线新增 `relay_test.log`，指纹范围纳入 `cmd/relay`（provenance.py 现在 44 个文件）。
- 集成测试用真实 socket 驱动两个 `Session` 经 relay 完成成对增量交换，含断线重连后继续收敛，并对 body 做字节级断言。
- 文档：QUICKSTART §9（启动、信封、验收命令）；TASKS.md E02 进展与接续记录更新。

## 2026-12-11（S2-3）

- **#12 两步落地（分支未合并）**：
  - **web 适配器修复**（feat/s2-3-web-relay，a0dcbb3，PR #29 第二笔）：BroadcastChannel 的捎带请求映射为 `moonboard-pull-v1\n` 开头、指向单人的 relay 帧，接收方只回一条普通应答；广播请求的应答附带条件 pull（请求方见过而我们没有的写入者）。交换各自收敛后终止，不再乒乓触发 relay 限流。`tools/web_relay_smoke.cjs` 新增被动读者 + 交换终止断言。
  - **CLI 客户端**（feat/s2-3-cli-relay，44efe96，基于 main 03fb541）：`cmd/relayclient`（9 文件）——add/rename/move/sync/render/quit 交互、RFC §5 退避重连、`--record` 信封落盘（进度 + 变更历史 + 快照）、重启后增量应答。
- **#12 步 3 完成**（feat/s2-3-cli-relay，0d2c403）：`tools/web_cli_interop_smoke.cjs` 驱动一个浏览器副本（web-x）与一个 CLI 副本（cli-x）经同一真 relay 互通——CLI `render` 显示页面卡片，CLI 的 add/rename/move 全部到达页面，双方收敛到相同具体行（`doing cli-x@2 Renamed` + `todo web-x@1 Card 1`），CLI 退出码 0、无页面错误。可观察语义：后加入方采用先加入方应答的 clock hint（与两浏览器一致），故 CLI 首卡为 `cli-x@2`。首次运行暴露脚本缺陷（CLI 自身补 `ws://` 前缀，传完整 URL 导致 `ws://ws://…` 持续重连），修正后通过。
- 验证（2026-12-11 实测）：`moon test --target native cmd/relayclient/core` → 7/7；`python3 tools/check_relay_tests.py` → 12/12；`python3 tools/check_consistency.py` → 61/61；`tools/web_relay_smoke.cjs` 四段 `[ok]`（双写入者收敛 / 离线重连收敛 / SIGKILL 重启收敛 / 被动读者收敛且交换终止）；`tools/web_smoke.cjs` 四段 `[ok]`（BroadcastChannel 无回归；顺带修复烟测临时副本的 samples 相对路径问题——trace 样本需与脚本同目录树）；真 relay CLI 烟测（`/tmp/cli_relay_smoke.sh`）：A/B 双端收敛到 3 卡、A2 以 `--record` 重启保留全部卡片并追加第 4 卡、退出码全 0、事件日志收敛。
- 文档：QUICKSTART §10（浏览器与 CLI 接入 relay、验收命令）；TASKS.md E02 #12 进展与接续记录更新。

## 2026-12-11（S2-4）

- **#13 完成（feat/s2-4-cross-device，ebc31ea）**：`tools/cross_device_smoke.cjs` 驱动一个浏览器副本（web-dev）与一个 CLI 副本（cli-dev，`--record` 落盘）经同一真 relay 完成跨设备端到端验收——relay 在线收敛到 2 卡；relay 被杀死后两侧各编辑一卡（CLI 打印 `reconnecting in 0.6s` 退避消息并存活）；relay 恢复后双方重连并收敛到同一四行；重复 sync 与重启重广播不改变已收敛视图；页面无错误且 CLI 退出 0。
- 烟测过程修掉两个测试基建缺陷：stopRelay 原用 `pkill -f "--addr 127.0.0.1:PORT"` 匹配命令行，会连带 SIGKILL 掉自带同一 `--addr` 的 CLI 进程（表现成 exit 9，一度被误读为客户端缺陷）；改为 `fuser -k` 只杀监听端口的 relay 进程。`lastRender` 助手参数统一为文本串。
- 验证（2026-12-11 实测）：输出 `[ok] cross-device smoke: relay outage, both sides edited, converged` 与 `[ok] cross-device smoke: duplicate syncs and restart re-broadcast changed nothing`，最终四行 `[cli-dev@2 Card 2, cli-dev@3 Card 3, web-dev@1 Card 1, web-dev@3 Card 3]`。
- 文档：TASKS.md E02 #13 进展与接续记录、DEMO_SCRIPT.md 限制页更新（“跨设备传输未实现”→“已实现并验收，未做真人试用”）。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 未完成：推送分支并开 PR #35（base feat/s3-3-regression）；#17 第二步 `test(verification): 压缩故障注入`（"回收过早"变体：移除 `reclaim_tombstones` 屏障覆盖检查 → S3-2 "未覆盖屏障保留墓碑" 必须失败；移除回归重置 → I2/I3 必须失败）。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 收尾：恢复 `tools/sync_fault_injection.py` 执行位（Edit 重写曾误降为 644），推送分支并开 PR #35（base feat/s3-3-regression）。

## 2026-12-11（S3-4-2）

- **#17 第二步完成：压缩故障注入（tools/compaction_fault_injection.py，2/2，Issue #17 关闭待合并）**：与 `sync_fault_injection.py` 同模式——拷贝树到临时目录、基线 `moon test` 必须全绿、逐个注入缺陷并要求点名覆盖测试全部出现且运行失败：① 回收过早（移除 `reclaim_tombstones` 屏障覆盖检查）→ S3-2 "a barrier that does not cover a delete keeps the tombstone" 必须失败；② 移除回归重置（删掉 `apply_sync_reply` 的 `reset_for_barrier` 调用）→ S3-3 I2 与 I3 必须失败。实测 `[verdict] 2/2 compaction faults detected`，一次通过。
- CI 新增同名 job（sync 故障注入之后）；YAML 语法校验通过。
- 文档：README 验证步骤增补 6c、§4.1 增补 S3-4 用例与压缩故障注入工具说明、§5 基准表同步本次 bench.log；QUICKSTART/CANDIDATE/PROPOSAL_ALIGNMENT 同步。
- 验证：`python3 tools/compaction_fault_injection.py` → 2/2；`python3 tools/sync_fault_injection.py` → RC=0（2/2，回归）；`bash tools/regenerate_evidence.sh` → RC=0（指纹 `d149b60c…`，46 文件；门禁第一遍抓出 §4.1 新句被 `(\d+)\s+tests` 误读为 3 tests 的 README 漂移，改写后复跑全绿）；`python3 tools/check_consistency.py` → RC=0。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 收尾：恢复 `tools/sync_fault_injection.py` 执行位（Edit 重写曾误降为 644），推送分支并开 PR #35（base feat/s3-3-regression）。

## 2026-12-11（S3-4-2）

- **#17 第二步完成：压缩故障注入（tools/compaction_fault_injection.py，2/2，Issue #17 关闭待合并）**：与 `sync_fault_injection.py` 同模式——拷贝树到临时目录、基线 `moon test` 必须全绿、逐个注入缺陷并要求点名覆盖测试全部出现且运行失败：① 回收过早（移除 `reclaim_tombstones` 屏障覆盖检查）→ S3-2 "a barrier that does not cover a delete keeps the tombstone" 必须失败；② 移除回归重置（删掉 `apply_sync_reply` 的 `reset_for_barrier` 调用）→ S3-3 I2 与 I3 必须失败。实测 `[verdict] 2/2 compaction faults detected`，一次通过。
- CI 新增同名 job（sync 故障注入之后）；YAML 语法校验通过。
- 文档：README 验证步骤增补 6c、§4.1 增补 S3-4 用例与压缩故障注入工具说明、§5 基准表同步本次 bench.log；QUICKSTART/CANDIDATE/PROPOSAL_ALIGNMENT 同步。
- 验证：`python3 tools/compaction_fault_injection.py` → 2/2；`python3 tools/sync_fault_injection.py` → RC=0（2/2，回归）；`bash tools/regenerate_evidence.sh` → RC=0（指纹 `d149b60c…`，46 文件；门禁第一遍抓出 §4.1 新句被 `(\d+)\s+tests` 误读为 3 tests 的 README 漂移，改写后复跑全绿）；`python3 tools/check_consistency.py` → RC=0。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-5-1）

- **#18 完成（压缩基准场景 + BASELINE 对照，PR #37 已开，base feat/s3-4-fault-injection）**：同一确定性负载（2,000 卡、3 改名、840 删除）在压缩前后对照。实测：快照 125,109 B → 67,570 B（v2，−46%）；解码+启动 44,936 → 14,620 µs（3.1×）；全量合并 47,250 → 14,933 µs（3.2×）；压缩单次 1 ms（回收 840 墓碑、裁剪 2,843 条日志）。同步侧：接近屏障的落后副本（只差 1 条删除）追赶回复 272 B → 97,853 B 强制回退（约 360×，变差场景）；落后 843 条的副本 162,333 B 增量 → 97,853 B 回退反而更省（对照）；已越屏障副本单卡变更 273 B 不受影响（I5）。全部写入 `docs/BASELINE.md` S3-5 节（含变差原因：屏障不区分落后 1 条还是 1,000 条，缓解手段是宿主控制屏障推进时机）。
- 验证：`moon check` 通过；`moon run cmd/loads` RC=0（十场景全部内部断言通过）；`bash tools/regenerate_evidence.sh` RC=0（指纹 `d149b60c…` 不变——provenance 显式枚举不含 cmd/loads，属预期）；`python3 tools/check_consistency.py` RC=0（第一遍抓出 regen 重写 bench.log 后的 §5 漂移，同步后全绿：gcounter 80.17 µs ± 4.97 µs、orset merge 209.90 µs ± 13.93 µs、orset add 9.04 ms ± 379.28 µs、lwwregister 93.48 µs ± 3.13 µs）。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 收尾：恢复 `tools/sync_fault_injection.py` 执行位（Edit 重写曾误降为 644），推送分支并开 PR #35（base feat/s3-3-regression）。

## 2026-12-11（S3-4-2）

- **#17 第二步完成：压缩故障注入（tools/compaction_fault_injection.py，2/2，Issue #17 关闭待合并）**：与 `sync_fault_injection.py` 同模式——拷贝树到临时目录、基线 `moon test` 必须全绿、逐个注入缺陷并要求点名覆盖测试全部出现且运行失败：① 回收过早（移除 `reclaim_tombstones` 屏障覆盖检查）→ S3-2 "a barrier that does not cover a delete keeps the tombstone" 必须失败；② 移除回归重置（删掉 `apply_sync_reply` 的 `reset_for_barrier` 调用）→ S3-3 I2 与 I3 必须失败。实测 `[verdict] 2/2 compaction faults detected`，一次通过。
- CI 新增同名 job（sync 故障注入之后）；YAML 语法校验通过。
- 文档：README 验证步骤增补 6c、§4.1 增补 S3-4 用例与压缩故障注入工具说明、§5 基准表同步本次 bench.log；QUICKSTART/CANDIDATE/PROPOSAL_ALIGNMENT 同步。
- 验证：`python3 tools/compaction_fault_injection.py` → 2/2；`python3 tools/sync_fault_injection.py` → RC=0（2/2，回归）；`bash tools/regenerate_evidence.sh` → RC=0（指纹 `d149b60c…`，46 文件；门禁第一遍抓出 §4.1 新句被 `(\d+)\s+tests` 误读为 3 tests 的 README 漂移，改写后复跑全绿）；`python3 tools/check_consistency.py` → RC=0。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-5-1）

- **#18 完成（压缩基准场景 + BASELINE 对照，PR #37 已开，base feat/s3-4-fault-injection）**：同一确定性负载（2,000 卡、3 改名、840 删除）在压缩前后对照。实测：快照 125,109 B → 67,570 B（v2，−46%）；解码+启动 44,936 → 14,620 µs（3.1×）；全量合并 47,250 → 14,933 µs（3.2×）；压缩单次 1 ms（回收 840 墓碑、裁剪 2,843 条日志）。同步侧：接近屏障的落后副本（只差 1 条删除）追赶回复 272 B → 97,853 B 强制回退（约 360×，变差场景）；落后 843 条的副本 162,333 B 增量 → 97,853 B 回退反而更省（对照）；已越屏障副本单卡变更 273 B 不受影响（I5）。全部写入 `docs/BASELINE.md` S3-5 节（含变差原因：屏障不区分落后 1 条还是 1,000 条，缓解手段是宿主控制屏障推进时机）。
- 验证：`moon check` 通过；`moon run cmd/loads` RC=0（十场景全部内部断言通过）；`bash tools/regenerate_evidence.sh` RC=0（指纹 `d149b60c…` 不变——provenance 显式枚举不含 cmd/loads，属预期）；`python3 tools/check_consistency.py` RC=0（第一遍抓出 regen 重写 bench.log 后的 §5 漂移，同步后全绿：gcounter 80.17 µs ± 4.97 µs、orset merge 209.90 µs ± 13.93 µs、orset add 9.04 ms ± 379.28 µs、lwwregister 93.48 µs ± 3.13 µs）。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S4-1-1）

- **#19 进行中：JS/TS SDK 与类型定义（S4-1）**：结构 = `cmd/sdk/core`（库，纯函数，全部走公开 `Session` API，核心库零改动）+ `cmd/sdk`（可执行入口，按 cmd/web 同款 `extern "js"` 模式注册到 `globalThis.moonbitCrdtSDK`）。SDK 契约与浏览器宿主一致：状态是宿主自有的三元组（本机记录 / 每写者进度块 / 保留变更日志）——`save_local` 不持久化进度水位，纯记录 API 会在每次恢复后丢失进度并永远回退全量，所以状态函数全部透传三元组（这是本轮设计的核心决策，cmd/web 早已如此）。信封同 cmd/web：变更返回 `ok\n[card <id>\n]<progress>history <payload>\nrecord\n<record>`（create 额外带 `card <id>` 行）；`sync_apply` 返回 `ok\n<progress>record\n<record>` 或 `error <原因>\n`。
- 踩坑两条：① MoonBit JS 后端把 extern 参数名原样输出，`delete` 是 JS 保留字导致 bundle 直接 SyntaxError——extern 参数改 `deleteCard` 命名；② 可执行包（`pkgtype(kind: "executable")`）的测试是黑盒且即将被移除，按编译器建议把行为下沉到库包 `cmd/sdk/core`（与 cmd/web + cmd/web/entry 同构），测试留在库包白盒。另：`String::split` 返回 `Iter[StringView]` 不可下标，测试解析辅助用 `to_owned` 收集成数组。
- 测试：`cmd/sdk/core/core_test.mbt` 六个白盒用例——空会话渲染 + create 返回 `alice@1`；六种变更经信封往返（含未知 id 无操作）；两副本经 v2 同步信封收敛（bootstrap 回退全量 → 增量改名 → 回传全量 → 渲染/快照逐字节相同）；保留日志决定增量 vs 全量（有日志 `fallback 0`、无日志 `fallback 1`）；不可解码记录 `error undecodable record`；被拒应答不改动记录。首版判别用例挂在"全新副本第一次请求必回退全量"（`have alice 0` 即全量）上，改为请求方先 bootstrap 到 alice@1 后再比较。
- 验证：`moon test --target js cmd/sdk/core` → 6/6；`bash tools/build_sdk.sh` → sdk/dist/sdk.js；Windows `node sdk/examples/minimal.mjs` → RC=0（双向收敛渲染+快照相等、重启后 toJSON/fromJSON 恢复、重启后 `fallback 0` 增量含 `change ` 且无 `snapshot `）；WSL 静态服务 + Windows `node tools/sdk_smoke.cjs` → `[ok]`（`converged=true`、板面 `todo\talice@1\tSeen in the browser\t`、无页面错误、raw API 可用）。CI 新增 SDK build + test（计数断言 6/6）。README 更新 §1/§2(2b)/§8 布局。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 收尾：恢复 `tools/sync_fault_injection.py` 执行位（Edit 重写曾误降为 644），推送分支并开 PR #35（base feat/s3-3-regression）。

## 2026-12-11（S3-4-2）

- **#17 第二步完成：压缩故障注入（tools/compaction_fault_injection.py，2/2，Issue #17 关闭待合并）**：与 `sync_fault_injection.py` 同模式——拷贝树到临时目录、基线 `moon test` 必须全绿、逐个注入缺陷并要求点名覆盖测试全部出现且运行失败：① 回收过早（移除 `reclaim_tombstones` 屏障覆盖检查）→ S3-2 "a barrier that does not cover a delete keeps the tombstone" 必须失败；② 移除回归重置（删掉 `apply_sync_reply` 的 `reset_for_barrier` 调用）→ S3-3 I2 与 I3 必须失败。实测 `[verdict] 2/2 compaction faults detected`，一次通过。
- CI 新增同名 job（sync 故障注入之后）；YAML 语法校验通过。
- 文档：README 验证步骤增补 6c、§4.1 增补 S3-4 用例与压缩故障注入工具说明、§5 基准表同步本次 bench.log；QUICKSTART/CANDIDATE/PROPOSAL_ALIGNMENT 同步。
- 验证：`python3 tools/compaction_fault_injection.py` → 2/2；`python3 tools/sync_fault_injection.py` → RC=0（2/2，回归）；`bash tools/regenerate_evidence.sh` → RC=0（指纹 `d149b60c…`，46 文件；门禁第一遍抓出 §4.1 新句被 `(\d+)\s+tests` 误读为 3 tests 的 README 漂移，改写后复跑全绿）；`python3 tools/check_consistency.py` → RC=0。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-5-1）

- **#18 完成（压缩基准场景 + BASELINE 对照，PR #37 已开，base feat/s3-4-fault-injection）**：同一确定性负载（2,000 卡、3 改名、840 删除）在压缩前后对照。实测：快照 125,109 B → 67,570 B（v2，−46%）；解码+启动 44,936 → 14,620 µs（3.1×）；全量合并 47,250 → 14,933 µs（3.2×）；压缩单次 1 ms（回收 840 墓碑、裁剪 2,843 条日志）。同步侧：接近屏障的落后副本（只差 1 条删除）追赶回复 272 B → 97,853 B 强制回退（约 360×，变差场景）；落后 843 条的副本 162,333 B 增量 → 97,853 B 回退反而更省（对照）；已越屏障副本单卡变更 273 B 不受影响（I5）。全部写入 `docs/BASELINE.md` S3-5 节（含变差原因：屏障不区分落后 1 条还是 1,000 条，缓解手段是宿主控制屏障推进时机）。
- 验证：`moon check` 通过；`moon run cmd/loads` RC=0（十场景全部内部断言通过）；`bash tools/regenerate_evidence.sh` RC=0（指纹 `d149b60c…` 不变——provenance 显式枚举不含 cmd/loads，属预期）；`python3 tools/check_consistency.py` RC=0（第一遍抓出 regen 重写 bench.log 后的 §5 漂移，同步后全绿：gcounter 80.17 µs ± 4.97 µs、orset merge 209.90 µs ± 13.93 µs、orset add 9.04 ms ± 379.28 µs、lwwregister 93.48 µs ± 3.13 µs）。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S4-1-1）

- **#19 进行中：JS/TS SDK 与类型定义（S4-1）**：结构 = `cmd/sdk/core`（库，纯函数，全部走公开 `Session` API，核心库零改动）+ `cmd/sdk`（可执行入口，按 cmd/web 同款 `extern "js"` 模式注册到 `globalThis.moonbitCrdtSDK`）。SDK 契约与浏览器宿主一致：状态是宿主自有的三元组（本机记录 / 每写者进度块 / 保留变更日志）——`save_local` 不持久化进度水位，纯记录 API 会在每次恢复后丢失进度并永远回退全量，所以状态函数全部透传三元组（这是本轮设计的核心决策，cmd/web 早已如此）。信封同 cmd/web：变更返回 `ok\n[card <id>\n]<progress>history <payload>\nrecord\n<record>`（create 额外带 `card <id>` 行）；`sync_apply` 返回 `ok\n<progress>record\n<record>` 或 `error <原因>\n`。
- 踩坑两条：① MoonBit JS 后端把 extern 参数名原样输出，`delete` 是 JS 保留字导致 bundle 直接 SyntaxError——extern 参数改 `deleteCard` 命名；② 可执行包（`pkgtype(kind: "executable")`）的测试是黑盒且即将被移除，按编译器建议把行为下沉到库包 `cmd/sdk/core`（与 cmd/web + cmd/web/entry 同构），测试留在库包白盒。另：`String::split` 返回 `Iter[StringView]` 不可下标，测试解析辅助用 `to_owned` 收集成数组。
- 测试：`cmd/sdk/core/core_test.mbt` 六个白盒用例——空会话渲染 + create 返回 `alice@1`；六种变更经信封往返（含未知 id 无操作）；两副本经 v2 同步信封收敛（bootstrap 回退全量 → 增量改名 → 回传全量 → 渲染/快照逐字节相同）；保留日志决定增量 vs 全量（有日志 `fallback 0`、无日志 `fallback 1`）；不可解码记录 `error undecodable record`；被拒应答不改动记录。首版判别用例挂在"全新副本第一次请求必回退全量"（`have alice 0` 即全量）上，改为请求方先 bootstrap 到 alice@1 后再比较。
- 验证：`moon test --target js cmd/sdk/core` → 6/6；`bash tools/build_sdk.sh` → sdk/dist/sdk.js；Windows `node sdk/examples/minimal.mjs` → RC=0（双向收敛渲染+快照相等、重启后 toJSON/fromJSON 恢复、重启后 `fallback 0` 增量含 `change ` 且无 `snapshot `）；WSL 静态服务 + Windows `node tools/sdk_smoke.cjs` → `[ok]`（`converged=true`、板面 `todo\talice@1\tSeen in the browser\t`、无页面错误、raw API 可用）。CI 新增 SDK build + test（计数断言 6/6）。README 更新 §1/§2(2b)/§8 布局。

## 2026-12-11（S4-2-1）

- **#20 完成：文档站骨架与示例集（S4-2）**：`docs/site/` 7 页静态 HTML（index/install/quickstart/api/examples/limits/upgrade，同一导航、无构建步骤）；`cmd/examples/main.mbt` 把三个申报场景做成一个可执行示例，内部断言具体用户数据与最终收敛；`tools/check_site_links.py` 校验每页本地链接、锚点与七链接导航（外链不抓取，CI 无网络依赖）。
- 踩坑：内建 `assert_*` 要求 error 型调用签名、可执行 `main` 无法提供 → 自带 `check`/`check_eq` 走 `abort`；`not` 已弃用（改 `!`）；泛型函数语法是 `fn[T] f` 而非 `fn f[T]`。
- 验证：`moon run cmd/examples` → RC=0（场景 1 终态 `todo\tphone@1\tTrip plan 2027\tbudget,travel` 且 `family` 不复活；场景 2 `views=14 quota=11`；场景 3 bootstrap `fallback 1`、增量 `fallback 0` + `change ` 无 `snapshot `、终态两行且两端视图/快照逐字节相同）；`python3 tools/check_site_links.py` → `[ok] doc site links: 7 pages`；`moon test` 77/77、SDK 6/6；`bash tools/regenerate_evidence.sh` → RC=0（`check_site_links.py` 属指纹范围，指纹变为 `5cf44e9c…`，README §5 基准同步 79.56/216.68/9.24/95.52）；`python3 tools/check_consistency.py` → RC=0。

## 2026-12-11（S3-2）

- **#15 完成（feat/s3-2-compaction，两笔提交：引擎 + 测试）**：按 S3-1 RFC 落地因果稳定判定与墓碑回收。`board.mbt` 墓碑升级为 `Tombstone{writer,seq}`（已知写者优先、序号大的确定性合并），新增 `with_deleted_by`（旧原语 `with_deleted` 保留、永不回收）、屏障字段与 `reclaim_tombstones`（仅 `barrier[writer] >= seq` 且 `seq > 0` 时回收墓碑与隐藏卡数据）；`session.mbt` 新增 `Session::compact`（本地进度低于屏障即拒绝且状态不变；按 `barrier[self]` 裁剪变更日志，断档由既有 `fallback 1` 承接）与 `export_snapshot_v2`，`delete_card` 改记带写者序号的墓碑；`snapshot.mbt` 解码接受版本 2（`compact` 行、四字段 `del` 行），新增 `encode_snapshot_v2`，v1 编解码保持保守兼容。
- 测试：`compaction_test.mbt` 六个黑盒用例断言具体用户数据与收敛（回收报告数字、视图、增量同步不复活、全量快照重加墓碑但卡仍不可见、拒绝不变、v2 往返/v1 保守、裁剪后回退一次再增量、压缩后快照更短）；`board_test.mbt` A05 夹具改 `version 99`。总计 67/67（README、`check_consistency.py`、证据全部同步到 67）。
- 验证：`moon check` 通过；`moon test` 67/67；`bash tools/regenerate_evidence.sh` 全绿（指纹 `57e0fcf6…`，45 文件；relay 套件 12/12）；`python3 tools/check_consistency.py` 全绿（README §5 基准数已同步本次 bench.log）；浏览器四段烟测全绿（web / transport / trace / incremental，S1 宿主回归）。
- 文档：README §4.1 增补 `compaction_test.mbt` 说明；QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 的测试数声明同步到 67；TASKS.md E03 与接续记录更新。

## 2026-12-11（S3-3）

- **#16 完成（feat/s3-3-regression，三笔提交：引擎重置 + reply v2 + I2–I5 测试；PR #34 已开，依赖 #15）**：按 S3-1 RFC §8.2/§8.3/§5 落地回退全量路径。`sync.mbt` 新增 `answer_sync_v2`（`moonboard-sync-reply-v2`：`fallback 1` 时先发全屏障 `compact` 行再发 v2 快照，`fallback 0` 时发 `compact B[self]` 行；请求保持 v1），`parse_sync_reply` 双头接受、仅 v2 解析 `compact` 行；`session.mbt` 新增 `is_past_barrier`（∀w 水位 ≥ B[w]）、`reset_for_barrier`（过滤屏障内已删卡 → 裁剪自身历史到 seq > B[self] → 合并快照 → 水位推进）、`reset_dropped_edits` 计数（删除胜，RFC §9 默认）；`board.mbt` 新增 `card_created` / `covered_by_barrier` / `filtered_for_barrier`；本地记录 v2（`compact` 信封行 + 内嵌 v2 快照，无压缩状态仍逐字节 v1，`decode_local` 接受 v1/v2）。
- 测试：`compaction_test.mbt` 五个新用例（v2 记录重启往返；I2 回归重置保留屏障后编辑、快照逐字节收敛；I3 丢弃计数；I4 回退一次后恢复增量；I5 已越屏障对端路径与未压缩逐字节相同）。72/72（43 单元 + 10 属性 + 19 回归）。
- 验证：`moon check` 通过；`moon test` 72/72；`bash tools/regenerate_evidence.sh` 全绿（指纹 `f6c22f96…`；门禁第一遍抓出 README 分解 43+10+18=71 与 72 不符——修正为 19 回归并同步 §5 基准表）；`python3 tools/check_consistency.py` RC=0；`python3 tools/check_relay_tests.py` RC=0（12/12）；`python3 tools/sync_fault_injection.py` RC=0（2/2）；`bash tools/build_web.sh` 重建（发现 web/app.js 早于引擎提交——先以旧包烟测通过，重建后重跑，避免假绿）；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200` → 0 不一致；`moon run cmd/sync` → 增量 286 B → 回退 1739 B → 恢复增量 285 B，`converged=true`。
- 文档：README（§4.1 锚点与 `compaction_test.mbt` S3-3 说明、§5 基准表、测试数 72）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 72（43/10/19）；TASKS.md E03 进展与接续记录更新。

## 2026-12-11（S3-4-1）

- **#17 第一步：长期离线回归矩阵（5 条回归测试 + 2 个引擎缺陷修复，77/77；分支与 PR 待推送）**：按 Issue #17 先写矩阵再看红。新用例暴露两个真实缺陷——① `sync.mbt answer_sync_impl` 的回退判定只看请求者对本写者的水位：外写者落后于屏障时误给 `fallback 0`（`foreign_regression_world`：B 删除 Y 后 C 在墙 2 写入，R 对 A 的水位到 2 却从未见 B 的删除，A 压缩后日志非空、洞检查不触发 → 无修复时 R 永远看不到 Y 的删除，违反 I4）；修复为 v2 应答强制检查 `requester_below_barrier`（任一 `have[w] < B[w]` 即回退全量）。② `board.mbt Board::merge` 不感知屏障：回归副本的旧快照/变更流把已回收卡复活在压缩副本上（违反 I1）；修复为入向卡 id 被本地屏障覆盖且本地无卡无墓碑时丢弃，有墓碑或本地有卡照常合并（保持 S3-2"墓碑回归但卡不可见"语义）。旧 S3-2 用例的"再收全量快照后快照逐字节相同"断言更新为"墓碑回归但已回收卡数据不回归"（原断言隐含旧行为）。
- 测试：`compaction_test.mbt` +5——I4 外写者回归（回退 1 + 全屏障行、重置后无 B@1、水位 A=3/B=2/C=2、第二次回增量、逐字节收敛）；I1 迟到改名与旧快照不复活（v2 变更流、`receive_snapshot` v1、回退快照三条入口均不复活，随后 v2 交换重置 R 且 `reset_dropped_edits()==1`、逐字节收敛）；多副本并发删除 + 回归矩阵（A/B/C 互删、A 压缩 (A:2,B:2,C:2)、R 离线改名三张已删卡并新建 K；过期状态两次到达 A 不复活、R 重置丢 3 计数、四副本视图收敛 `todo\tA@3\tZ\t\ntodo\tR@5\tK\t`、压缩报告 tombstones=1/log_entries=2——B/C 的删除经 v1 变更负载到达 A 为旧式墓碑，按 RFC §8.2 永不回收）；I6 无删除压缩（视图与 v1 快照逐字节不变、压缩快照重启后编辑与未压缩轨迹逐字节相同）；I7 v1 降级（无 `compact` 行、回归请求者不重置——文档化降级）。77/77（43 单元 + 10 属性 + 24 回归）。
- 验证：`moon check` 通过；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`bash tools/regenerate_evidence.sh` 全绿（`[assert] moon test: 77 tests, 77 passed (README agrees)`）；`python3 tools/check_consistency.py` RC=0；`python3 tools/sync_fault_injection.py` RC=0（2/2——`let mut fallback` 改动后更新 history-gap 变体匹配模式并重跑）；`bash tools/build_web.sh` 重建；浏览器烟测四段 `[ok]`；`moon run cmd/board` → `snapshots equal: true`；`tools/trace_diff.py --cases 200 --seed 20261124` → 0 不一致；`moon run cmd/sync` → `converged=true`。
- 文档：README（测试数 77、分解 43/10/24、§5 基准表同步本次 bench.log）、QUICKSTART/CANDIDATE/DEMO_SCRIPT/UPGRADE/PROPOSAL_ALIGNMENT 同步到 77；TASKS.md E03 进展与接续记录更新。
- 收尾：恢复 `tools/sync_fault_injection.py` 执行位（Edit 重写曾误降为 644），推送分支并开 PR #35（base feat/s3-3-regression）。

## 2026-12-11（S3-4-2）

- **#17 第二步完成：压缩故障注入（tools/compaction_fault_injection.py，2/2，Issue #17 关闭待合并）**：与 `sync_fault_injection.py` 同模式——拷贝树到临时目录、基线 `moon test` 必须全绿、逐个注入缺陷并要求点名覆盖测试全部出现且运行失败：① 回收过早（移除 `reclaim_tombstones` 屏障覆盖检查）→ S3-2 "a barrier that does not cover a delete keeps the tombstone" 必须失败；② 移除回归重置（删掉 `apply_sync_reply` 的 `reset_for_barrier` 调用）→ S3-3 I2 与 I3 必须失败。实测 `[verdict] 2/2 compaction faults detected`，一次通过。
- CI 新增同名 job（sync 故障注入之后）；YAML 语法校验通过。
- 文档：README 验证步骤增补 6c、§4.1 增补 S3-4 用例与压缩故障注入工具说明、§5 基准表同步本次 bench.log；QUICKSTART/CANDIDATE/PROPOSAL_ALIGNMENT 同步。
- 验证：`python3 tools/compaction_fault_injection.py` → 2/2；`python3 tools/sync_fault_injection.py` → RC=0（2/2，回归）；`bash tools/regenerate_evidence.sh` → RC=0（指纹 `d149b60c…`，46 文件；门禁第一遍抓出 §4.1 新句被 `(\d+)\s+tests` 误读为 3 tests 的 README 漂移，改写后复跑全绿）；`python3 tools/check_consistency.py` → RC=0。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S3-5-1）

- **#18 完成（压缩基准场景 + BASELINE 对照，PR #37 已开，base feat/s3-4-fault-injection）**：同一确定性负载（2,000 卡、3 改名、840 删除）在压缩前后对照。实测：快照 125,109 B → 67,570 B（v2，−46%）；解码+启动 44,936 → 14,620 µs（3.1×）；全量合并 47,250 → 14,933 µs（3.2×）；压缩单次 1 ms（回收 840 墓碑、裁剪 2,843 条日志）。同步侧：接近屏障的落后副本（只差 1 条删除）追赶回复 272 B → 97,853 B 强制回退（约 360×，变差场景）；落后 843 条的副本 162,333 B 增量 → 97,853 B 回退反而更省（对照）；已越屏障副本单卡变更 273 B 不受影响（I5）。全部写入 `docs/BASELINE.md` S3-5 节（含变差原因：屏障不区分落后 1 条还是 1,000 条，缓解手段是宿主控制屏障推进时机）。
- 验证：`moon check` 通过；`moon run cmd/loads` RC=0（十场景全部内部断言通过）；`bash tools/regenerate_evidence.sh` RC=0（指纹 `d149b60c…` 不变——provenance 显式枚举不含 cmd/loads，属预期）；`python3 tools/check_consistency.py` RC=0（第一遍抓出 regen 重写 bench.log 后的 §5 漂移，同步后全绿：gcounter 80.17 µs ± 4.97 µs、orset merge 209.90 µs ± 13.93 µs、orset add 9.04 ms ± 379.28 µs、lwwregister 93.48 µs ± 3.13 µs）。引擎无改动，`moon test` 77/77 不变。

## 2026-12-11（S4-1-1）

- **#19 进行中：JS/TS SDK 与类型定义（S4-1）**：结构 = `cmd/sdk/core`（库，纯函数，全部走公开 `Session` API，核心库零改动）+ `cmd/sdk`（可执行入口，按 cmd/web 同款 `extern "js"` 模式注册到 `globalThis.moonbitCrdtSDK`）。SDK 契约与浏览器宿主一致：状态是宿主自有的三元组（本机记录 / 每写者进度块 / 保留变更日志）——`save_local` 不持久化进度水位，纯记录 API 会在每次恢复后丢失进度并永远回退全量，所以状态函数全部透传三元组（这是本轮设计的核心决策，cmd/web 早已如此）。信封同 cmd/web：变更返回 `ok\n[card <id>\n]<progress>history <payload>\nrecord\n<record>`（create 额外带 `card <id>` 行）；`sync_apply` 返回 `ok\n<progress>record\n<record>` 或 `error <原因>\n`。
- 踩坑两条：① MoonBit JS 后端把 extern 参数名原样输出，`delete` 是 JS 保留字导致 bundle 直接 SyntaxError——extern 参数改 `deleteCard` 命名；② 可执行包（`pkgtype(kind: "executable")`）的测试是黑盒且即将被移除，按编译器建议把行为下沉到库包 `cmd/sdk/core`（与 cmd/web + cmd/web/entry 同构），测试留在库包白盒。另：`String::split` 返回 `Iter[StringView]` 不可下标，测试解析辅助用 `to_owned` 收集成数组。
- 测试：`cmd/sdk/core/core_test.mbt` 六个白盒用例——空会话渲染 + create 返回 `alice@1`；六种变更经信封往返（含未知 id 无操作）；两副本经 v2 同步信封收敛（bootstrap 回退全量 → 增量改名 → 回传全量 → 渲染/快照逐字节相同）；保留日志决定增量 vs 全量（有日志 `fallback 0`、无日志 `fallback 1`）；不可解码记录 `error undecodable record`；被拒应答不改动记录。首版判别用例挂在"全新副本第一次请求必回退全量"（`have alice 0` 即全量）上，改为请求方先 bootstrap 到 alice@1 后再比较。
- 验证：`moon test --target js cmd/sdk/core` → 6/6；`bash tools/build_sdk.sh` → sdk/dist/sdk.js；Windows `node sdk/examples/minimal.mjs` → RC=0（双向收敛渲染+快照相等、重启后 toJSON/fromJSON 恢复、重启后 `fallback 0` 增量含 `change ` 且无 `snapshot `）；WSL 静态服务 + Windows `node tools/sdk_smoke.cjs` → `[ok]`（`converged=true`、板面 `todo\talice@1\tSeen in the browser\t`、无页面错误、raw API 可用）。CI 新增 SDK build + test（计数断言 6/6）。README 更新 §1/§2(2b)/§8 布局。

## 2026-12-11（S4-2-1）

- **#20 完成：文档站骨架与示例集（S4-2）**：`docs/site/` 7 页静态 HTML（index/install/quickstart/api/examples/limits/upgrade，同一导航、无构建步骤）；`cmd/examples/main.mbt` 把三个申报场景做成一个可执行示例，内部断言具体用户数据与最终收敛；`tools/check_site_links.py` 校验每页本地链接、锚点与七链接导航（外链不抓取，CI 无网络依赖）。
- 踩坑：内建 `assert_*` 要求 error 型调用签名、可执行 `main` 无法提供 → 自带 `check`/`check_eq` 走 `abort`；`not` 已弃用（改 `!`）；泛型函数语法是 `fn[T] f` 而非 `fn f[T]`。
- 验证：`moon run cmd/examples` → RC=0（场景 1 终态 `todo\tphone@1\tTrip plan 2027\tbudget,travel` 且 `family` 不复活；场景 2 `views=14 quota=11`；场景 3 bootstrap `fallback 1`、增量 `fallback 0` + `change ` 无 `snapshot `、终态两行且两端视图/快照逐字节相同）；`python3 tools/check_site_links.py` → `[ok] doc site links: 7 pages`；`moon test` 77/77、SDK 6/6；`bash tools/regenerate_evidence.sh` → RC=0（`check_site_links.py` 属指纹范围，指纹变为 `5cf44e9c…`，README §5 基准同步 79.56/216.68/9.24/95.52）；`python3 tools/check_consistency.py` → RC=0。

## 2026-12-11（S4-3-1）

- **#21 第一步完成：0.2.0 发布准备（可先行部分）**：CHANGELOG 新增 0.2.0 候选节（Added / Verification / Known limitations，发布时补日期与快照归档信息——逐里程碑细录仍在下方的 Unreleased 开发记录里）；PROPOSAL_ALIGNMENT 同步 §一 CI/registry 行、§三 S2–S4 四行与 §四（跨设备传输由 relay 提供、历史经屏障压缩，均标注"待合并进 main"）。
- 依赖记录：0.2.0 实际发布与快照样本归档需 S1–S3 PR（#28–#37）合并进 main；README/ECOSYSTEM 已核对与实现一致。
- 验证：纯文档修改，`python3 tools/check_consistency.py` RC=0、`moon test` 77/77 不变。

## 2026-12-11（S4-4-1）

- **#22 完成：外部试用材料更新（S4-4，B06 衔接）**：TRIAL.md 更新至 0.2.0 候选——§3 步骤 4 改为真实 registry 流程（空目录直接 `moon add` 报 `not in a Moon project`，需先 `moon new consumer` 或手写 `moon.mod`）；新增第 5 步 SDK 与第 6 步 relay（浏览器顺延第 7 步）；通过标准、反馈问题 5、常见卡点与 §7 记录表同步。QUICKSTART §2 补注"`moon add` 需已有模块"。
- 诊断记录：期间 `moon view kkkkikun/moonbit-crdt` 多次 404（`registry module request failed ... HTTP 404`），同刻 curl 同一 manifest URL 返回 200、`moon search` 可见（12 downloads）、对照包（moonbitlang/x、marianoguerra/llm）正常——判定为 mooncakes.io 清单服务偶发波动，冷却重试后 `moon add` 全流程恢复；已作为卡点写入 TRIAL §5.1（重试或 workspace 兜底）。
- 验证（2026-12-11 实测）：registry 全流程 `moon new consumer && moon add kkkkikun/moonbit-crdt@0.1.0` → `Using cached kkkkikun/moonbit-crdt@0.1.0` RC=0；QUICKSTART §2 消费者程序 `moon run .` → `todo\tC@1\tConsumer card v2\t` RC=0（cmd/main 布局与根包可执行布局两条路径均通过）；`bash tools/build_sdk.sh && node sdk/examples/minimal.mjs` → `[ok] minimal Node example finished` RC=0；`node tools/relay_manual_smoke.mjs` → `# all assertions held`（26/26）RC=0；`bash tools/consumer_smoke.sh` → `[ok] consumer smoke`（回归）。

## 2026-12-13（S2–S4 合并与 CI 修复）

- **13 个 PR 按序合并进 main**：S2 #29→#30→#31（#31 rebase 后强制推送，3 个重复提交被自动丢弃）；S3 #32→#33→#34→#35→#36→#37 与 S4 #38→#39→#40→#41（stacked 链逐个把 base 重定向到 main 再 squash）。S3/S4 分支统一 `git rebase -X ours origin/main`（patch-equivalent 的历史提交被自动 drop），每次合并前以 `moon check` 为门禁。合并后 origin/main 与已验证的 `feat/s4-4-trial` 树逐字节一致。
- **合并期冲突处理**：#31 的 DEVLOG/TASKS 冲突取 main 侧；#32 的 TASKS/DEVLOG 冲突取 main 侧；#41 分支因 -X ours 会吞掉最新交接文档，改用「新分支 cherry-pick 5 个提交 + -X theirs」落位，TRIAL/TASKS/DEVLOG 的新内容全部保留（提交标题与日期保持原样）。
- **main 干净检出全量门禁**：`moon check`；`moon test` 77/77；`moon test --target native cmd/relay/core` 12/12；`moon test --target js cmd/sdk/core` 6/6；`check_relay_tests.py`；`check_site_links.py`（7 页）；`check_consistency.py`；`consumer_smoke.sh` `[ok]`；`relay_manual_smoke.mjs` 26/26；`cmd/board`/`cmd/sync`/`cmd/examples` RC=0；轨迹 200 例 0 不一致。
- **CI 失败根因与修复**：main push 触发的 CI 在负向自测 `consistency_selftest.py` 失败（`AssertionError: + 变异未生效`）——自测把 README 分解锚点、合法诱饵与合规三元组硬编码为 61 测试时代（37/10/14），S3/S4 期间测试数升到 67/72/77 后 `text.replace(BREAKDOWN_LINE, …)` 不再生效（此前测试数变更时未同步更新本自测）。修复：锚点更新为 `**77 tests in total** (43 unit, 10 property, 24 regression)`；诱饵改为合法白名单三元组 50/10/17（和 = 77）；合规非白名单三元组同步；缺陷型变异体声明数 61→77（和值 50 与声明矛盾的结构不变）；X9/declared-sum 对照组与文案同步。`consistency_selftest.py` → RC=0。
- **版本与证据**：`moon.mod` 升到 0.2.0（发布必需）；因 `tools/*.py` 与 `moon.mod` 均在 provenance 指纹范围，重生成证据两次（最终指纹 `08636aa7…`），README §5 基准同步为 gcounter 111.85 µs ± 18.65 µs、orset merge 224.16 µs ± 19.30 µs、orset add 9.42 ms ± 720.68 µs、lwwregister 82.30 µs ± 5.35 µs；`check_consistency.py` RC=0（77/77 README agrees）。

## 下一步

- S1–S4 全部完成并已合并进 main（PR #23–#41，2026-12-13）。main 干净检出全量门禁通过；`moon.mod` = 0.2.0。剩余：0.2.0 实际发布（`moon publish`、GitHub release、快照样本归档 + `upgrade_test` 接入、发布后把 QUICKSTART/TRIAL 的 `@0.1.0` 安装命令更新为 `@0.2.0`）；B06 邀请等负责人确认对象。
- 外部输入：两位开发者试用（B06）、规划者确认年度优化范围、规划者确认 RFC §9 冲突裁决（默认删除胜，已按默认实现）。
- 最终交接（2026-12-13 更新）：实施者可执行部分全部完成——13 个 PR 已合并、main 全量门禁通过、版本 0.2.0、发布材料就绪。待办：0.2.0 发布（publish/release/快照归档/升级测试接入）→ B06 邀请与首个障碍修复 → C03 下游 → C04/D02 规划者确认优化范围 → RFC §9 确认 → D03 年度验收。详见 TASKS.md 接续记录“最终交接”。
