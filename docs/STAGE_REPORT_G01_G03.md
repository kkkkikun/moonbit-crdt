# G01–G03 阶段实施报告（供独立验收）

本报告对应 2026-12-21 在分支 `feat/f04-growth` 上的本地实施。G01 已提交为 `bee448b`（证据 `6c7d471`），G02 为 `0bf0827`，G03 为 `9434dab`，顶层证据重生成与 README 基准同步为 `733e517`，本报告为随后本地提交；未推送、未发布、未合并 PR、未修改路线或验收标准。

## 1. 提交范围

| 任务 | 提交 | 内容 |
|---|---|---|
| G01 | `bee448b` | `sync.mbt` v2 增量变更保留删除写者/序号；`snapshot.mbt` 拒绝 v1 四字段 `del`；`cmd/growth` 增加 `--exchange v1\|v2`；`tools/growth_bench.sh` 输出 exchange 列；新增 `sync_v2_test.mbt`、`docs/SYNC_DELETE_METADATA.md`、`samples/sync_reply_v1_delete.txt`、`samples/sync_reply_v2_delete.txt` |
| G01 证据 | `6c7d471` | `evidence/growth_g01_v1/`、`evidence/growth_g01_v2/`；恢复脚本可执行位 |
| G02 | `0bf0827` | `Board::from_parts` 与快照解码器就地填表（仅取 `exp/decoder-proto` 的解码改动）；新增 `decoder_test.mbt`；README/门禁/自测测试数更新到 101；`evidence/g02_loads/`、`evidence/growth_g02/` |
| G03 | `9434dab` | `tools/reference_v2.py`、`v2_diff.py`、`v2_model_selftest.py`、`v2_fault_injection.py`；固定反例样本；CI 接入可重复子集；`evidence/g03/` |
| 证据再生成 | `733e517` | 重生成顶层 `evidence/`（指纹 `d67e3e1c…`）并同步 README 基准 |
| 报告 | 本文件提交 | 命令、证据、未通过项与待决问题 |

## 2. G01 · 增量删除元数据（A3）

### 2.1 行为与兼容

- **v1 不变**：`answer_sync` 的 `moonboard-sync-reply-v1` 逐字节保持原格式，增量 `change` 内仍是 4 字段 `del <id>`，接收方合并为未知来源墓碑（`writer=""`、`seq=0`），永不回收。
- **v2 携带真实来源**：`answer_sync_v2` 的增量 `change` 使用 v2 单卡快照，删除行为 `del <id> <writer> <seq>`；`sync.mbt` 的 `mini_change_snapshot` 在 v2 分支从本地板墓碑复制真实写者与序号，未知来源仍编码为未知（不推断为可回收）。
- **能力协商与降级**：宿主机按对端/房间能力选择 `answer_sync_v2` 或 `answer_sync`；v2 应答不能发给仅理解 v1 的对端；v1 快照中四字段 `del` 被拒绝（`Truncated`）且失败不改变会话。未知字段/未知能力不授权回收。协议、降级与互通矩阵见 `docs/SYNC_DELETE_METADATA.md`。
- **固定线样本**：`samples/sync_reply_v1_delete.txt`（`del A@1`）与 `samples/sync_reply_v2_delete.txt`（`del A@1 A 2`）由 `sync_v2_test.mbt` 逐字节固定并验证解析出的墓碑来源。

### 2.2 测试

`sync_v2_test.mbt` 新增 4 个回归测试（固定线样本与解析；v1 快照拒绝 v2 del 且状态不变；新旧双方四向互通、未知来源永不回收 / 已知来源可回收；A、B 各删不同卡完整认证后双方回收，缺 C 确认或能力未知时禁止回收）。重放 F01 旧备份：X 不复活、首次丢弃 1、Y 为 Y2/done、随后恢复增量（固定样本 `samples/trace_v2_f01_backup.txt` 已纳入 G03 独立模型对比）。

### 2.3 growth 常规交换对照（G01 代码树，debug `moon run`）

本机环境：AMD Ryzen 7 8845H（16 核 WSL2），Linux 5.15.167.4-microsoft-standard-WSL2 x86_64，MoonBit `moon 0.1.20261126 (ccd306a 2026-11-26)`，Python 3.10.12。固定种子 `20261213`，2000 存活卡，每 50 步成对同步，每 500 步执行策略，恢复中位数为 7 次解码+启动的中位数。原始日志：`evidence/growth_g01_v1/`、`evidence/growth_g01_v2/`（各含 `summary.txt`、9 个 `.log`/`.time`、`check_1000.txt`）。

v1 基线（`GROWTH_EXCHANGE=v1`，代码指纹 `9f81d4fb…`）：

| 步数 | 策略 | 墙钟 s | 墓碑 A/B | 回收 A/B | 日志 A/B | 快照 v1 B | 追赶 B（回退） | 成对回复/回退 | 恢复中位 ms |
|---|---|---|---|---|---|---|---|---|---|
| 1 千 | none | 2.28 | 201/201 | 0/0 | 2603/598 | 126,795 | 189,308（否） | 42/1 | 46 |
| 1 千 | trim | 1.22 | 201/201 | 0/0 | 0/0 | 126,795 | 369,929（是） | 42/1 | 50 |
| 1 千 | reclaim | 1.12 | 98/103 | 103/98 | 0/0 | 119,858 | 348,333（是） | 42/1 | 39 |
| 1 万 | none | 4.15 | 2009/2009 | 0/0 | 7988/6009 | 245,056 | 1,121,215（否） | 402/1 | 190 |
| 1 万 | trim | 4.20 | 2009/2009 | 0/0 | 0/0 | 245,056 | 726,675（是） | 402/1 | 175 |
| 1 万 | reclaim | 3.02 | 1015/994 | 994/1015 | 0/0 | 178,838 | 513,067（是） | 402/1 | 108 |
| 10 万 | none | 290.90 | 19861/19861 | 0/0 | 61819/59942 | 1,524,972 | 7,553,795（否） | 4002/1 | 12,896 |
| 10 万 | trim | 265.53 | 19861/19861 | 0/0 | 0/0 | 1,524,972 | 4,517,506（是） | 4002/1 | 12,511 |
| 10 万 | reclaim | 95.50 | 9988/9873 | 9873/9988 | 0/0 | 826,291 | 2,309,874（是） | 4002/1 | 3,016 |

v1 的 1000 步独立核对：`evidence/growth_g01_v1/check_1000.txt`（A 视图 2000 卡与 `tools/reference_board.py` 逐字节一致）。

v2 对照（`GROWTH_EXCHANGE=v2`）：

| 步数 | 策略 | 墙钟 s | 墓碑 A/B | 回收 A/B | 日志 A/B | 快照 v1 B | 追赶 B（回退） | 成对回复/回退 | 恢复中位 ms |
|---|---|---|---|---|---|---|---|---|---|
| 1 千 | none | 1.20 | 201/201 | 0/0 | 2603/598 | 126,795 | 189,506（否） | 42/1 | 51 |
| 1 千 | trim | 1.20 | 201/201 | 0/0 | 0/0 | 126,795 | 372,140（是） | 42/1 | 47 |
| 1 千 | reclaim | 1.13 | 0/0 | 201/201 | 0/0 | 113,250 | 328,804（是） | 42/1 | 37 |
| 1 万 | none | 4.18 | 2009/2009 | 0/0 | 7988/6009 | 245,056 | 1,133,667（否） | 402/1 | 175 |
| 1 万 | trim | 3.77 | 2009/2009 | 0/0 | 0/0 | 245,056 | 748,774（是） | 402/1 | 172 |
| 1 万 | reclaim | 1.93 | 0/0 | 2009/2009 | 0/0 | 111,407 | 321,414（是） | 402/1 | 35 |
| 10 万 | none | 291.93 | 19861/19861 | 0/0 | 61819/59942 | 1,524,972 | 7,744,650（否） | 4002/1 | 13,150 |
| 10 万 | trim | 251.52 | 19861/19861 | 0/0 | 0/0 | 1,524,972 | 4,753,250（是） | 4002/1 | 11,955 |
| 10 万 | reclaim | 11.19 | 0/0 | 19861/19861 | 0/0 | 119,738 | 337,834（是） | 4002/1 | 35 |

v2 的 1000 步独立核对同样一致（`evidence/growth_g01_v2/check_1000.txt`）。

**v2 对照的观察**：

- `none` / `trim` 不执行压缩，墓碑数与 v1 相同（10 万步 19,861/19,861）；v2 增量携带删除来源与版本行，快照/追赶字节略大于 v1（10 万步追赶 7,744,650 vs 7,553,795；trim 4,753,250 vs 4,517,506），回退与收敛行为不变。
- `reclaim` 在 v2 下每个对端的删除来源都已知且被认证屏障覆盖，所以 10 万步 A/B 墓碑都回收到 0，双方各回收 19,861；对比 v1 只能回收本端写者、残留约一半（9,988/9,873）。相应快照 v1 从 826,291 降到 119,738，落后副本追赶从 2,309,874 降到 337,834，墙钟从 95.50 s 降到 11.19 s。
- 1 千/1 万步 v2 reclaim 同样清零并双方回收全部（201/201、2009/2009）；`reclaim` 的残留只在 v1 出现，原因是旧 v1 增量 `del` 无来源；v2 不改变未认证/未知来源不可回收的规则（见 G01 测试与 G03 反例 `trace_v2_uncovered_delete.txt`、`trace_v2_g01_metadata.txt` 中 E 的未知来源墓碑不回收）。
- 原始日志：`evidence/growth_g01_v1/`、`evidence/growth_g01_v2/` 各含 `summary.txt`、9 个 `.log`/`.time`、`check_1000.txt`；代码指纹均为 `9f81d4fb…`（G01 提交树），明确记录了这是旧解码器下的 G01 对照数据；G02 解码优化后的增长数据见 §3.3。

## 3. G02 · 快照解码器（B2）

### 3.1 改动与边界

仅提取本地参考分支 `exp/decoder-proto` 的解码器改动：`board.mbt` 增加包内 `Board::from_parts`，`snapshot.mbt` 的解码循环改为就地填充 `cards` / `deleted` / `compact` 三个 `Map`，最后一次性构造 `Board`；不再对每一行 `card` / `del` / `compact` 复制整张 `Map`。快照线格式、解析分支、错误码与拒绝顺序保持不变；重复行行为固定为旧实现语义（`card`、`del` 后者覆盖；重复 `compact` 取最大值）。新增 `decoder_test.mbt` 两个回归：重复行与畸形快照拒绝且失败后会话状态/导出快照不变；既有 `upgrade_test.mbt` 与压缩回归随 `moon test` 复跑。

### 3.2 同机前后对照

固定输入：`moon run cmd/loads`（种子 `20261204`，同一机器、同一工具链）。改动前树由 `git archive bee448b` 解压到 `/tmp/crdt-g02-before`（G01 提交，未含解码改动）；改动后为当前树（只含 `board.mbt` / `snapshot.mbt` 解码改动与 `decoder_test.mbt`）。同一时段交错执行，各跑 2 次；原始输出见 `evidence/g02_loads/loads_before_{1,2}.log`、`loads_after_{1,2}.log`。原始字节数完全一致，只有耗时变化。

| cmd/loads 指标（µs，除非注明） | 改动前 2 轮 | 改动后 2 轮 |
|---|---|---|
| `small_board` 解码+启动（300 次平均） | 166 / 166 | 156 / 160 |
| `large_board` 全量合并（60 次平均） | 38,983 / 39,633 | 6,583 / 7,316 |
| `large_board` 单卡变更快照合并（60 次平均） | 39,433 / 39,616 | 10,783 / 10,733 |
| `large_incremental` 单卡增量回复字节 | 338 / 338 | 338 / 338 |
| `large_incremental` 单卡增量应用（60 次平均） | 66 / 50 | 50 / 100 |
| `compaction_bench` 解码 v1（300 次平均） | 41,300 / 40,993 | 5,656 / 5,510 |
| `compaction_bench` 解码 v2（300 次平均） | 12,846 / 13,066 | 2,903 / 2,826 |
| `compaction_bench` 合并 v1（60 次平均） | 43,066 / 42,866 | 6,100 / 6,850 |
| `compaction_bench` 合并 v2（60 次平均） | 13,033 / 13,900 | 3,333 / 3,316 |
| `compaction_sync_bench` 压缩后越屏障单卡回复字节 | 273 | 273 |

- 字节不变：`small_board` 1,267；`large_board` 122,624 → 122,653；`compaction_bench` v1 125,109、v2 67,570，回收 840、裁剪日志 2,843、压缩后日志 1；`compaction_sync_bench` 回退 97,853、越屏障单卡 273。`compaction_bench` 内部断言（屏障后回退带 `compact A`、越屏障副本保持增量即 I5、视图收敛）全部通过。
- 追平后单卡指标：`large_incremental` 回复 338 B ≤ 400 B，应用两次运行 50 / 100 µs（计时粒度 1 ms、60 次迭代，命中 100 µs 上限，保留原始样本）；压缩后越屏障对端仍走增量且回复 273 B。字节硬约束满足，应用耗时处于阈值边界，见 §5 待决项。
- `moon test` 同时复跑 `upgrade_test.mbt` 旧样本写入、压缩回归与新增 `decoder_test.mbt` 两例（101/101）。

### 3.3 增长矩阵与恢复中位数

### 3.3 增长矩阵与恢复中位数

在隔离副本（排除 `.git`/`_build`/`evidence`）对 G02 树运行完整 `bash tools/growth_bench.sh /tmp/g02_growth`（默认 v1 成对交换，旧解码器改为就地填表的新解码器之外输入、种子、策略与追赶方式完全不变；代码指纹 `d67e3e1c…`），原始日志复制到 `evidence/growth_g02/`（含 `summary.txt`、9 个 `.log`/`.time`、`check_1000.txt`）。1 千/1 万/10 万全部 9 格收敛，存活卡 2000，`check_1000` 的 A 视图仍与 `reference_board.py` 逐字节一致。

| 步数 | 策略 | 墙钟 s | 峰值 RSS KB | 墓碑 A/B | 回收 A/B | 快照 v1 | 追赶 B（回退） | 成对回复/回退 | 恢复中位 ms |
|---|---|---|---|---|---|---|---|---|---|
| 1 千 | none | 0.90 | 156,660 | 201/201 | 0/0 | 126,795 | 189,308（否） | 42/1 | 8 |
| 1 千 | trim | 0.65 | 157,528 | 201/201 | 0/0 | 126,795 | 369,929（是） | 42/1 | 11 |
| 1 千 | reclaim | 0.64 | 150,912 | 98/103 | 103/98 | 119,858 | 348,333（是） | 42/1 | 8 |
| 1 万 | none | 2.75 | 222,616 | 2009/2009 | 0/0 | 245,056 | 1,121,215（否） | 402/1 | 12 |
| 1 万 | trim | 2.19 | 225,204 | 2009/2009 | 0/0 | 245,056 | 726,675（是） | 402/1 | 14 |
| 1 万 | reclaim | 1.84 | 215,948 | 1015/994 | 994/1015 | 178,838 | 513,067（是） | 402/1 | 9 |
| 10 万 | none | 185.78 | 657,464 | 19861/19861 | 0/0 | 1,524,972 | 7,553,795（否） | 4002/1 | 108 |
| 10 万 | trim | 134.83 | 513,596 | 19861/19861 | 0/0 | 1,524,972 | 4,517,506（是） | 4002/1 | 106 |
| 10 万 | reclaim | 61.17 | 388,064 | 9988/9873 | 9873/9988 | 826,291 | 2,309,874（是） | 4002/1 | 56 |

**结论**：10 万步三种策略恢复中位数降至 108 / 106 / 56 ms，均低于 200 ms 目标（对比 `docs/BASELINE.md` 中旧解码器 13.2 s / 12.4 s / 3.0 s）；10 万步墙钟也随恢复测量缩短而下降（none 290.90→185.78 s，trim 265.53→134.83 s，reclaim 95.50→61.17 s）。恢复中位数是在 debug 构建、同机测得，原始样本保留在 `evidence/growth_g02/growth_*.log`。10 万步 reclaim 的墓碑/回收/字节列与 G01 v1 基线一致，说明解码器改动只改变耗时，不改变快照或合并语义。

## 4. G03 · v2 独立参考模型

### 4.1 独立实现范围

`tools/reference_v2.py` 按书面契约独立实现 v2 预期语义，不调用 MoonBit 引擎，也不使用引擎输出生成预期；仅与 v1 参考模型共享语言层原语（`LWWRegister`、`ORSet`）。

- `certify`：写者集合封闭、所有成员具备压缩能力、逐写者最小已应用进度；缺成员、能力未知、进度落后均按规则拒绝或不覆盖删除。
- `compact`：本地前置条件、日志裁剪、仅当 `barrier[delete_writer] >= delete_seq` 且来源已知时回收墓碑（未知来源永不回收）。
- `sync`（v2）：决策优先级 no-progress > regression > history-gap > incremental；增量按卡选最新变更，携带 v2 删除来源；回退为带屏障的全量 v2 快照；回归重置执行删除胜、统计丢弃编辑。
- `deliver`：旧式 v1 快照交付，丢弃屏障与删除来源；`restart` 保留板/身份/时钟，清空历史、外部进度与丢弃计数。

### 4.2 固定反例与随机差分

固定样本（`samples/`）：

- `trace_recovery_v2.txt`（F02 回归重置、丢弃计数、恢复增量）；
- `trace_v2_f01_backup.txt`（F01 旧备份恢复：X 不复活、丢弃 1、Y2/done、后续增量）；
- `trace_v2_g01_metadata.txt`（G01 A/B 各删不同卡、v2 删除元数据、双方压缩可回收；E 经 v1 交付得到未知来源墓碑不可回收）；
- `trace_v2_uncovered_delete.txt`（屏障不覆盖删除时不得回收）。

随机生成器 `tools/v2_diff.py` 用模型驱动生成多副本轨迹并在检查点写入模型侧的 `expect-card`/`expect-dropped`，逐行比较完整的 `cmd/trace -- <trace>` 输出（认证屏障、压缩回收/裁剪数、同步回退原因/丢弃计数/屏障、最终字段与视图）。失败时保存原始轨迹并按同类差异贪心缩减到最小轨迹，原始与缩减文件同时落盘。

### 4.3 实测结果（2026-12-21，本机）

- 模型自检：`python3 tools/v2_model_selftest.py` →
  `[ok] v2 model selftest: F01 refusals/backup, G01 metadata/reclaim, F02 sample`。
- 固定反例：`python3 tools/v2_diff.py --moon-cmd "moon run cmd/trace --" --trace samples/trace_recovery_v2.txt --trace samples/trace_v2_f01_backup.txt --trace samples/trace_v2_g01_metadata.txt --trace samples/trace_v2_uncovered_delete.txt` → 4 条均 `[ok] ... MoonBit and the Python v2 model agree`。
- CI 随机子集：`python3 tools/v2_diff.py --moon-cmd "moon run cmd/trace --" --cases 12 --seed 20261221 --max-events 40` → `[ok] 12 generated v2 traces (seed=20261221, max_events=40): MoonBit and the Python v2 model agree`。
- 扩大随机规模：`python3 tools/v2_diff.py --moon-cmd "moon run cmd/trace --" --cases 40 --seed 20261221 --max-events 60` → `[ok] 40 generated v2 traces (seed=20261221, max_events=60): MoonBit and the Python v2 model agree`。
- 故障注入：`python3 tools/v2_fault_injection.py` →
  `[verdict] 3/3 injected v2 faults detected and restored`：
  1. `premature-reclaim`（忽略屏障覆盖条件）在 `samples/trace_v2_uncovered_delete.txt` 被检出，类别 `compact:tombstones`；缩减轨迹在变异树上复现同类差异；恢复原实现后通过。
  2. `delete-metadata-loss`（v2 增量丢失删除写者/序号）在 `samples/trace_v2_g01_metadata.txt` 被检出，类别 `compact:tombstones`；缩减轨迹复现；恢复后通过。
  3. `valid-edit-loss`（回归重置丢弃屏障后有效编辑）在 `samples/trace_recovery_v2.txt` 被检出，类别 `error:expect-card-mismatch`；缩减轨迹复现；恢复后通过。
- 原始日志：`evidence/g03/v2_model_selftest.log`、`v2_diff_fixed.log`、`v2_diff_ci.log`、`v2_diff_40.log`、`v2_fault_injection.log`；原始与缩减轨迹保存在 `evidence/g03/fault_artifacts/`（`v2_trace_raw_*` 与 `v2_trace_min_*`，缩减后分别在变异树上复现同类差异）。随机失败时 `v2_diff.py` 自动保存 `v2_trace_raw_*` 与 `v2_trace_min_*` 并用同类差异校验缩减结果。
- CI 子集（`.github/workflows/ci.yml`）：模型自检 → 4 条固定轨迹 → 12 例种子轨迹 → 3 项故障注入及恢复复验。要求保留的 v1 差分 `tools/trace_diff.py` 与既有同步/压缩故障注入测试未改动。

## 5. 未通过项与待决问题

- **G02 单卡应用耗时贴近阈值**：`large_incremental` 两次改动后运行应用平均为 50 µs 与 100 µs，第二次正好触及 ≤100 µs 上限；原因是计时粒度 1 ms、60 次迭代（步长约 16.7 µs）且主机噪声。字节 338 B 稳定 ≤400 B；未改动测试负载口径，保留两轮原始样本，若评审要求更严裕量可后续增加迭代或改用微秒计时器，但目前阈值未被超过。
- **增长矩阵为 debug 构建**：`bash tools/growth_bench.sh` 一律 `moon run` debug，时间只用于同机前后比较；不是生产构建数字。
- **P1 暂缓**：按 GOAL 未实施 P1 优化；保留 `docs/PHASE_C.md` 的决策等待规划者。
- **0.2.0 未发布**：本批未执行 `moon publish`/PR/外部联系；上游 0.2.0 仍待负责人发布，G04 浏览器/SDK 的 v2 认证与回收接入未做（明确停在 G04 前）。
- **G03 独立性的诚实边界**：`reference_v2.py` 独立实现 v2 认证/压缩/同步/重置语义，没有调用 MoonBit 引擎或复用其合并代码来生成预期；但它与 v1 参考模型共用 `tools/reference_crdt.py` 的 LWWRegister/ORSet 原语实现（与仓库既有 `fuzz_diff.py` 的诚实说明一致）。若需更强独立性，可再写一套不同数据结构的原语实现。
- **G01 v2 数据来自旧解码器**：`evidence/growth_g01_v1/v2` 都是 G01 提交树的旧解码器恢复耗时（10 万步为秒级），用于证明 G01 语义/字节/墓碑差异；G02 修复后的恢复中位数见 §3.3。

## 6. 下一阶段建议

1. 独立评审确认 G01–G03 实测结果与报告后，再安排 G04：浏览器与 SDK 接入认证、回收、缺确认与未知能力路径，并复用 G03 反例与故障注入。
2. 0.2.0 发布后归档 registry 快照样本并接入 `upgrade_test.mbt`，同步更新 QUICKSTART/TRIAL 安装版本与下游 `moonbit-rounds` 升级验证（恢复→再编辑→双端合并）。
3. 若继续优化，优先在 G02 已修复的解码器上处理 P1 降级决策（阈值/原始快照承载）或 P3；先由规划者确认取舍，再按 `tools/growth_bench.sh` 同口径对比，避免与 G02 结果混算。
4. 将 G03 随机规模（例如 seed 20261221 × 40 例）保持为可选手动命令，CI 保持 12 例子集以控制时长。
