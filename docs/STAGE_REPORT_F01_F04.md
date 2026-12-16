# F01–F04 阶段实施报告（供独立验收）

日期：2026-12-16。这是实施者的自述，最终验收由独立评审负责。文中的数字都来自本阶段实际运行的命令，原始日志与复现命令见第 4、5 节。

## 1. 任务编号与提交范围

| 任务 | 提交 | 状态 |
|---|---|---|
| F00 年度重排 | `acfbd11`（原 `21dd8be`） | 规划文档，已在 `release/0.2.0` |
| F01 宿主认证与旧备份恢复 | `704de30`（原 `8ed114f`） | 完成，验收记录在 TASKS |
| F02 可解释恢复轨迹 | `4a4695a`（原 `0ae5fb2`） | 完成 |
| F03 生态同任务对照 | `e4525c9`（原 `93da464`） | 完成，作者自测 |
| E04 发布文档 | `d205962`、`8be999b` | [PR #44](https://github.com/kkkkikun/moonbit-crdt/pull/44) 的 CI 通过，发布未执行 |
| F04 等价性能改动 | `4a93790` | 完成 |
| F04 裁剪水位修复 | `a6bc778` | 完成 |
| F04 增长基准 | `71d74a2`、`c820ef0` | 合成负载完成 |

F00–F03 与发布文档在 `release/0.2.0`，代码与 `docs/public-0.2.0` 顶端逐字节一致。F04 的提交在 `feat/f04-growth`，基于 `release/0.2.0`。F04 仍有两个待办：C03 之后补真实分布；收益目标与退化上限待规划者约定。

## 2. 本阶段实际新增能力

- **宿主认证（F01）**：`Session::certify_compaction(members)` 把每个设备的进度与适配器能力汇成屏障，写者集不闭合、汇报过期、能力未知或仅 v1 时拒绝并给出原因；`Session::compaction_candidate` 给出引擎侧候选水位；`moon run cmd/certify` 四段演示。
- **可解释恢复（F02）**：`Session::sync_decision` 无副作用地给出回退原因（`incremental` / `no-progress` / `regression` / `history-gap`）；轨迹 v2 增加 `certify`、`compact`、`sync`、`expect-card`、`expect-dropped`；固定样本 `samples/trace_recovery_v2.txt`；浏览器可下载恢复轨迹；`cmd/trace` 在检查点不符时退出 1。
- **生态对照（F03）**：两套最小消费者与 `tools/ecosystem_compare.sh`，结果见 `docs/ECOSYSTEM_TRIAL.md`。
- **日志裁剪与墓碑计数（F04）**：`Session::trim_history(floor)`、`Board::tombstone_count`。
- **历史增长基准（F04）**：`cmd/growth` 与 `tools/growth_bench.sh`，CI 以 1,000 步烟测。
- **裁剪水位（F04 发现并修复的缺陷）**：见第 3 节。

## 3. 关键设计及取舍

**认证只授权，不代替压缩。** 引擎不自行压缩；认证失败返回可执行的原因；候选水位不等于授权。`compact` 保留自己的前置条件，公开 API 与 replay 协议未改。

**恢复轨迹的期望值由被测引擎执行。** v2 轨迹的独立性来自固定样本里的具体字段和 CLI 复核，目前没有 v2 的独立参考模型（v1 有）。这是已知限制，不是独立性声明。

**裁剪后的日志按水位判定。** 原判定用日志最老一条推断裁剪位置，默认自身序号连续。实际上同步会把会话时钟抬到对端的时钟提示，下一次写入跳号，日志一裁剪跳号就被当成断档；日志为空时更是无条件回退。现在会话显式记录水位，按“请求方水位是否低于水位”判定：

- 水位不超过自身最新序号，后续写入一定落在水位之上；
- 水位随 `export_history` 的可选 `floor` 行保存；没有该行的导入不降低水位，因为导入方分不清一份完整日志和旧版本写的后缀；
- 宿主只恢复记录、不恢复日志时，保持原来的保守回退。

合并结果与应答格式都没有变，只是少了不必要的全量快照。S3-1 RFC §4.1 写的目标规则（`n ≥ t` 增量）正是现在实现的行为。

**增长基准贴近产品现状。** 成对同步走 v1 应答，因为浏览器宿主目前就是 v1；认证回收经 `certify_compaction` 取对端认证的屏障；落后副本只拉取、从不应答。最后一点是被认证规则逼出来的：最初让落后副本与 A、B 双向同步，B 把它记作已知写者，认证因“缺 L 的汇报”拒绝，这符合 F01 的规则。墓碑数在“策略执行后”和“收尾同步后”各报一次，用来发现回流。

**证据的两种保存方式。** 门禁清单里的日志每次改代码都重生成；增长矩阵要 11 分钟，作为带日期的测量保存（`evidence/growth/`，文件头记代码指纹与工具链），不进门禁清单。

**没有做的事。** 没有改增量应答里删除负载的格式（需规划者决定，见第 7 节）；没有改回退快照的单行转义（P1 的范围）。解码器只在临时副本里做了原型并实测（第 5 节），没有合入分支，是否改动由 7.2 决定；P1 的两种原型同样只在临时副本里按当前代码重跑（第 5 节）。

## 4. 测试与复现命令

```sh
moon check
moon test                                   # 95/95（43 单元 + 10 属性 + 42 回归）
python3 tools/sync_fault_injection.py        # 3/3，新增“把旧判定重新注入”变体
python3 tools/compaction_fault_injection.py  # 2/2
python3 tools/fault_injection.py --project . --work /tmp/c05_fault --cases 300 --seed 20261124  # 2/2
python3 tools/check_consistency.py && python3 tools/consistency_selftest.py
moon run cmd/growth -- --steps 1000 --policy reclaim
GROWTH_STEPS=1000 bash tools/growth_bench.sh /tmp/growth   # 约 10 秒
bash tools/growth_bench.sh                                # 9 格，约 11 分钟
```

本阶段新增的回归测试：`history_floor_test.mbt` 七例（跳号不是断档；空日志对已追平对端返回增量；水位以下仍回退一次；导出携带水位且重建后保留；带更低水位的导出可降低水位；无水位行的导入不降低水位；`forget_history` 之后落后对端回退、追平对端得到空应答），`growth_test.mbt` 两例。

缺陷的最小复现（`history_floor_test.mbt` 第一例）：A 写 `A@1`、`A@2`，B 写 `B@1`，交换后 B 的下一条是 `B@3`；B 以屏障 {A:2, B:1} 压缩后日志只剩 `B@3`，A（已有 B:1）请求时修复前得到 `fallback 1`。把 `history_has_gap` 的首行换回按首条判定即可重现，`tools/sync_fault_injection.py` 的第三个变体就是这样做的。

## 5. 性能原始数据

**等价性能改动的前后对照**（`moon run cmd/loads`，同机背靠背两轮，debug 构建）：长离线增量交换 331 / 325 ms → 25 / 27 ms，全量快照交换 58 / 60 ms → 14 / 13 ms；字节不变；其余指标在两轮波动之内。完整表格见 `docs/BASELINE.md`“等价性能改动后的重测”。

**历史增长矩阵**（`evidence/growth/summary.txt`，2,000 卡，每格都收敛）：

| 步数 | 策略 | 墙钟 | 峰值内存 | 墓碑 A | 日志项 A | 快照 v1 | 追赶字节 | 成对回退 | 恢复中位数 |
|---|---|---|---|---|---|---|---|---|---|
| 1 千 | none | 1.2 s | 197 MB | 201 | 2,603 | 126,795 | 187,097（增量） | 1 | 49 ms |
| 1 千 | trim | 1.3 s | 202 MB | 201 | 0 | 126,795 | 369,929（回退） | 1 | 50 ms |
| 1 千 | reclaim | 1.2 s | 200 MB | 98 | 0 | 119,858 | 348,333（回退） | 1 | 41 ms |
| 1 万 | none | 4.6 s | 252 MB | 2,009 | 7,988 | 245,056 | 1,099,116（增量） | 1 | 197 ms |
| 1 万 | trim | 4.2 s | 251 MB | 2,009 | 0 | 245,056 | 726,675（回退） | 1 | 189 ms |
| 1 万 | reclaim | 3.1 s | 233 MB | 1,015 | 0 | 178,838 | 513,067（回退） | 1 | 92 ms |
| 10 万 | none | 317 s | 687 MB | 19,861 | 61,819 | 1,524,972 | 7,318,051（增量） | 1 | 13,224 ms |
| 10 万 | trim | 252 s | 563 MB | 19,861 | 0 | 1,524,972 | 4,517,506（回退） | 1 | 12,370 ms |
| 10 万 | reclaim | 95 s | 407 MB | 9,988 | 0 | 826,291 | 2,309,874（回退） | 1 | 2,951 ms |

解读见 `docs/BASELINE.md`“F04 历史增长与保留策略”。独立模型核对：1,000 步终态的 2,000 卡视图与 Python 参考逐字节相同。

**解码器原型的对照**（同日，临时副本，未合并）。原型只改解码循环：三张 `Map` 就地写入、结束时一次组装（附录 A，约 30 行），其余代码与 `46ca093` 相同，95 个测试全过。原型、探针与原始日志保存在本地分支 `exp/decoder-proto`（`8d0a78a`），没有推送。

探针（`cmd/decodeprobe`）：单写者建 2,000 张存活卡，再建 N 张卡并删除，得到 N 个带写者与序号的墓碑；对同一份 v2 快照做 7 次 `decode_snapshot` + `Session::start`，取中位数。两种解码器的输入相同（快照的 FNV-1a 一致）。

| 墓碑数 | 快照 v2（字节） | 现有解码器 | 原型 |
|---|---|---|---|
| 0 | 115,632 | 46 ms | 13 ms |
| 201 | 130,999 | 57 ms | 18 ms |
| 1,015 | 193,692 | 110 ms | 19 ms |
| 2,009 | 271,224 | 174 ms | 30 ms |
| 9,988 | 923,528 | 2,913 ms | 125 ms |
| 19,861 | 1,752,848 | 13,162 ms | 110 ms |

用原型跑同一 9 格矩阵（同一种子与负载，独立模型核对的 SHA-256 不变）。除墙钟、峰值内存、恢复耗时三列外，其余 153 个单元格与上面的矩阵逐项相同。

| 步数 | 策略 | 墙钟（基线 → 原型） | 恢复中位数（基线 → 原型） |
|---|---|---|---|
| 1 千 | none | 1.2 → 0.78 s | 49 → 8 ms |
| 1 千 | trim | 1.3 → 0.76 s | 50 → 13 ms |
| 1 千 | reclaim | 1.2 → 0.63 s | 41 → 8 ms |
| 1 万 | none | 4.6 → 2.9 s | 197 → 15 ms |
| 1 万 | trim | 4.2 → 2.4 s | 189 → 12 ms |
| 1 万 | reclaim | 3.1 → 2.0 s | 92 → 9 ms |
| 10 万 | none | 317 → 204 s | 13,224 → 113 ms |
| 10 万 | trim | 252 → 153 s | 12,370 → 121 ms |
| 10 万 | reclaim | 95 → 69 s | 2,951 → 60 ms |

两点说明。墙钟不是受控对比，只作参考。按恢复采样推算，不压缩一格应省 92 秒，实测省了 114 秒；`trim` 一格连同收尾时落后副本两次回退拉取的解码应省 111 秒，实测省了 99 秒；`reclaim` 一格推算与实测都是 27 秒。两次运行之间有十几秒的波动。峰值内存同理：10 万步为 687 → 631 MB（none）、563 → 471 MB（trim）、407 → 376 MB（reclaim），但 1 千步各格也降了近四成，而那里的解码不到 50 ms，受回收时机影响。原型在 9,988 与 19,861 个墓碑两格的解码耗时持平（125 与 110 ms），是毫秒计时下的波动。这些数字同样来自 debug 构建。

**P1 原型的重跑**（同日，临时副本，未合并；本地分支 `exp/p1-rerun`，`7d1e06d`）。按 `docs/PHASE_C.md` §2.1 的规则在当前代码上重跑，方法与数字记在那里。要点：长离线交换（500 卡 × 每端 1,000 操作）逐卡增量 145,164 B / 26–29 ms，阈值加原始快照块 75,996 B / 17–18 ms；增长矩阵 10 万步不压缩时，落后副本的追赶字节 7.32 → 3.21 MB，成对同步不受影响。字节优势不变，耗时优势缩到 10 ms 以内。原始块副本 95 个测试里 6 个失败，都是直接读应答文本的断言。

## 6. 尚未解决的问题

1. **另一写者的墓碑无法回收。** 增量应答里的删除不带写者与序号，多写者下墓碑只增不减；认证回收只能减半。
2. **恢复耗时随墓碑数超线性增长。** 10 万步不压缩时重新打开要 13.2 秒。原因是解码器每读一行复制整张 `Map`，已用原型实测确认（第 5 节）：只改解码循环后降到 113 ms。原型没有合入，等 7.2 的结论。
3. **回退快照有约 45% 的转义开销。** 整份快照被编码成一行。
4. **恢复耗时是 debug 构建的数字。** 没有测 release 构建。
5. **v2 轨迹没有独立参考模型。**
6. **浏览器宿主与 SDK 尚未接入认证 API 和 v2 应答。**
7. **没有真实下游的操作分布**（依赖 C03）。
8. **本地证据与 CI 的工具链不同。** 本地证据由 moon `0.1.20261126` 生成，CI 用更新的工具链。
9. **门禁对 README 基准行的检查偏松。** 本阶段一次同步时基准行多带了最小值与最大值两列，数字正确，门禁没有报错，人工改回。
10. **历史提交规范的欠账。** main 上 v0.1.0 之后的 37 个提交里 14 个没有类型前缀（PR 合并沿用的标题）；按 `Task:` 行只能找回 20 个任务里的 8 个。改写已合并的历史风险大于收益，建议从现在起 PR 标题用 `type(scope): 中文摘要` 并以保留提交的方式合并。
11. **两处出处待确认。** F00 重写了 ROADMAP 的战略内容，`docs/GOAL.md` 与负责人提供的版本不同，仓库里都查不到授权记录。

## 7. 需要规划者确认的决策

### 7.1 增量应答里的删除是否携带删除写者与序号

1. **最小复现**：两个写者各删除若干卡并互相增量同步，再各自用对端认证的屏障压缩。本写者的墓碑被回收，对端的删除以无写者墓碑留存。`moon run cmd/growth -- --steps 10000 --policy reclaim`：A 的墓碑 2,009 → 1,015，回收 994。
2. **可选方案**：
   - A1 保持现状，文档化为限制。
   - A2 v1 与 v2 应答里的删除负载都改成 v2 小快照（`del <id> <writer> <seq>`）。
   - A3 只在 v2 应答里换删除负载，v1 应答保持现状。
3. **收益与代价**：A1 零改动，多写者下墓碑只增不减。A2 能回收全部墓碑，但 v1 读取方对 v2 小快照报“未知版本”并拒绝整条应答，等于破坏 v1 兼容。A3 不动 v1 路径，v2 路径能回收全部墓碑；代价是应答的构造与解析按版本分支，需要固定样本和升级测试。浏览器宿主目前走 v1，A3 要等它切到 v2 才受益。
4. **兼容性与用户数据**：三种方案都不改变可见结果，墓碑只影响能否回收。A2 破坏 v1 读取方。A3 改变 v2 应答的内容；v2 应答在 0.1.0 里不存在，0.2.0 尚未发布，目前没有外部读取方。
5. **推荐 A3**，放进 0.2.0 之后的第一个版本，不为此推迟发布。理由：收益最大且不碰 v1 路径，改动集中在应答构造与解析，现有 9 格矩阵可以直接验收。

### 7.2 年度优化范围与收益目标（C04 / D02）

1. **最小复现**：`bash tools/growth_bench.sh` 与 `moon run cmd/loads`。解码器的部分：`moon run cmd/decodeprobe -- --cards 2000 --tombstones 19861`（分支 `exp/decoder-proto`）。P1 的部分：`moon run cmd/loads` 与 `moon run cmd/growth -- --steps 100000 --policy none`（分支 `exp/p1-rerun`）。
2. **可选方案**：
   - B1 P1：按变更卡占比选全量或增量，并把回退快照改为原始多行块。
   - B2 解码器不再逐行复制 `Map`，配合 7.1 让墓碑可以清零。
   - B3 不设专项，只随缺陷修复改进。
3. **收益与代价**（基于第 5 节）：
   - B1：长离线交换的字节 −48%（145 → 76 KB），增长矩阵 10 万步不压缩时落后副本的追赶字节 −56%（7.32 → 3.21 MB）；耗时优势在当前代码上只剩不到 10 ms（26–29 → 17–18 ms），已在计时波动的量级。代价是应答格式变更（现有 6 个测试直接读应答文本）和阈值定义；原型实测见第 5 节与 `docs/PHASE_C.md` §2.1。
   - B2：解码是恢复耗时的主因，原型已实测。10 万步三种策略的恢复中位数 13,224 / 12,370 / 2,951 ms → 113 / 121 / 60 ms，1 万步时不超过 15 ms。改动约 30 行，只动解码循环（附录 A），不改格式、不改合并语义，矩阵的其余 153 个单元格不变，95 个测试全过。转正时要补的事：重复 `card` 或 `del` 行的回归测试（现有行为是最后一行为准，原型按同样的 `Map.set` 保持，但没有专门的测试），以及在分支上重生成证据。它不触碰同步应答路径。
   - B3：零成本，10 万步后 13 秒的重新打开时间留在产品里，而修复它的改动已经写好并量过。
4. **兼容性与用户数据**：B1 改应答格式；B2 不改格式也不改语义；B3 无影响。
5. **推荐先做 B2**：不改任何格式，收益已实测，现有矩阵可直接验收。B1 押后到出现真实的回退带宽问题。建议的验收目标：收益目标——10 万步负载下任一策略的恢复中位数 ≤ 200 ms（原型 60–121 ms，留有余量）；单卡退化上限——已追平对端的单卡变更回复 ≤ 400 B、应用 ≤ 100 µs（现基线 338 B / 66 µs），压缩后不退化（I5）。

### 7.3 已记录、仍待确认的事项

- **RFC §9 的冲突裁决**（S3）：默认“删除胜”已实现并进入发布候选。
- **`Board.deleted` 公开字段类型变更**（负责人与规划者）：0.1.0 的 `Map[String, Bool]` 变为 `Map[String, Tombstone]`，另新增 `compact` 字段。建议接受，变更日志已写迁移方式。发布前需要结论。
- **F00 路线图重排与 `docs/GOAL.md` 的版本**（负责人）：见第 6 节第 11 条。

## 8. 下一阶段建议

1. **发布 0.2.0**（负责人确认后）：合并 PR #44、打 `v0.2.0`、`moon publish`、GitHub release；用 registry 的 0.2.0 生成快照样本接入 `upgrade_test`；按 F01 的记录用发布样本重跑认证与恢复路径。
2. **F04 合入**：PR #44 合并后把 `feat/f04-growth` 变基到 main 并开 PR。
3. **7.1 的结论落地**：不依赖 C03，约一个工作日量级，含固定样本、升级测试和矩阵复跑。
4. **7.2 的结论落地**：解码器改动作为 D02 的首个候选，用现有矩阵验收；原型在本地分支 `exp/decoder-proto`（`8d0a78a`），转正时补重复 id 行的回归测试并重生成证据。P1 若入选，从本地分支 `exp/p1-rerun`（`7d1e06d`）起步，先定应答格式的版本与兼容策略。
5. **B06**：公开征集帖与定向接触由负责人发出；补一个 GitHub 试用报告 issue 模板，让试用不依赖熟人。
6. **C03 → C04 → D02、F05、D03** 沿原依赖推进；C04 需要在当前代码上重跑 P1 原型后再比较。

## 附录 A　解码器原型的改动

相对 `46ca093` 的全部代码改动，只列增删的行（分支 `exp/decoder-proto` 里有完整文件）。`Board` 的字段是私有的，所以多了一个包内的构造函数；循环里每条 `return SnapshotResult::Failed(...)` 和字段数的校验都留在原处。

`snapshot.mbt`：

```diff
-  let mut board = Board::new(doc_id).with_clock_hint(clock_hint)
+  let cards : Map[String, Card] = Map([])
+  let deleted : Map[String, Tombstone] = Map([])
+  let compact : Map[String, Int64] = Map([])
-        board = board.with_deleted_by(id, writer, seq)
+        deleted.set(id, Tombstone::new(writer, seq))
-        board = board.with_deleted(id)
+        deleted.set(id, Tombstone::new("", 0L))
-      let one : Map[String, Int64] = Map([(writer, seq)])
-      board = board.with_compact_barrier(one)
+      match compact.get(writer) {
+        Some(current) => if seq > current { compact.set(writer, seq) }
+        None => compact.set(writer, seq)
+      }
-      board = board.with_card(id, card)
+      cards.set(id, card)
-  SnapshotResult::Decoded(board)
+  SnapshotResult::Decoded(
+    Board::from_parts(doc_id, clock_hint, cards, deleted, compact),
+  )
```

`board.mbt`：

```diff
+/// Builds a board from maps the caller has already filled; the result owns
+/// them (decoder prototype: the decoder fills the maps in place).
+fn Board::from_parts(
+  doc_id : String,
+  clock_hint : Int64,
+  cards : Map[String, Card],
+  deleted : Map[String, Tombstone],
+  compact : Map[String, Int64],
+) -> Board {
+  Board::{
+    doc_id,
+    clock_hint,
+    cards,
+    deleted,
+    compact,
+  }
+}
+
+///|
```

探针 `cmd/decodeprobe/main.mbt` 约 150 行：`Session::start` 后创建 `--cards` 张卡，再创建并删除 `--tombstones` 张卡，`export_snapshot_v2()`，然后对 `decode_snapshot` 与 `Session::start` 分别计时 `--samples` 次（默认 7），输出中位数、快照字节数、解码出的卡与墓碑数和快照的 FNV-1a。复现矩阵：在原型上 `bash tools/growth_bench.sh <dir>`，原始输出即分支里的 `docs/prototypes/decoder-inplace/summary.txt`。
