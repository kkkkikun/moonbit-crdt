# G01–G03 与 G06 联合验收报告

日期：2026-12-21　仓库：上游 `moonbit-crdt`（分支 `feat/f04-growth`）与自有下游 `moonbit-rounds`（`main`）。

> **自有下游声明**：巡记 `kkkkikun/moonbit-rounds` 由 moonbit-crdt 同一作者维护，仅作为公开包 `kkkkikun/moonbit-crdt@0.1.0` 的独立下游可用性验证，不计入 B06、C03 或 F05。全部下游数据为合成数据。本批未推送、未发布、未合并 PR、未联系外部人员，停在 G04 之前等待独立验收。

## 1. 提交范围

### 上游 `moonbit-crdt`

| 任务 | 提交 | 说明 |
|---|---|---|
| G01 | `bee448b` | v2 增量删除元数据（写者/序号）、v1 兼容与样本、growth v1/v2 对照、4 个回归测试 |
| G01 证据 | `6c7d471` | `evidence/growth_g01_v1/`、`evidence/growth_g01_v2/`、G01 任务记录 |
| G02 | `0bf0827` | 解码器就地填表（取 `exp/decoder-proto` 仅解码改动）、`decoder_test.mbt`、测试数锚点 101、loads/growth 前后对照 |
| G03 | `9434dab` | 独立 v2 参考模型、随机差分/缩减、固定反例、3 项故障注入、CI 接入 |
| G01–G03 报告 | `2446a96` | `docs/STAGE_REPORT_G01_G03.md`、TASKS 记录与接续 |
| G06 记录与联合报告 | 本文件提交 | 下游验证记录、接口问题、升级缺口与未验收项 |
| 证据再生成 | `733e517` | `tools/regenerate_evidence.sh` 更新顶层证据指纹与日志，同步 README 基准 |

### 下游 `moonbit-rounds`（起点 `0a3e4be`）

| 任务 | 提交 | 说明 |
|---|---|---|
| R01 | `177e2a7` | `moon.mod` 接入 Mooncakes 0.1.0；公开 API/领域测试 6 例 |
| R02 | `5cca215` | 离线 PWA 界面、IndexedDB、SW、Web Locks、构建脚本与 `web/rounds_core.js` |
| R03 | `10beecb` | 双端文件交班、预览/取消/确认、异常文件校验、浏览器端到端脚本与合成样本 |
| R04 | `fe28c1e` | CI 工作流、复现步骤、验收记录、12 张截图与证据 |
| R04 补录 | `da800f4` | 纳入浏览器与升级检查原始日志 |

## 2. 测试结果

### 上游

- `moon check`：0 errors。
- `moon test`：`Total tests: 101, passed: 101, failed: 0.`（43 unit + 10 property + 48 regression）；新增 `sync_v2_test.mbt` 4 例与 `decoder_test.mbt` 2 例；既有 `upgrade_test.mbt`、压缩回归全部通过。
- `python3 tools/v2_model_selftest.py`：通过。
- `python3 tools/v2_diff.py ...` 固定 4 条轨迹（F02、F01 旧备份、G01 元数据、未覆盖删除）：4/4 一致。
- 随机差分：seed `20261221`, max-events 40, 12 例通过；seed `20261221`, max-events 60, 40 例通过。
- `python3 tools/v2_fault_injection.py`：3/3 注入缺陷被检出（缩减轨迹在变异树上复现同类差异）并在恢复正确实现后通过。
- 原始日志：`evidence/g03/`、`evidence/g02_loads/`、`evidence/growth_g01_v1/`、`evidence/growth_g01_v2/`；详见 `docs/STAGE_REPORT_G01_G03.md`。

### 下游

- `moon check`：0 errors（97 个测试命名风格警告）；`moon test`：`Total tests: 6, passed: 6, failed: 0.`。
- 浏览器：`node tools/browser_test.cjs --screenshots docs/screenshots` 两个场景通过（`[r02] ok`、`[r03] ok`），覆盖离线刷新、关闭后离线重开、存储失败不误报并可重试、多标签只读、双隔离配置文件交班全故事、重复/迟到旧文件、损坏/错误单号/未知状态/空标题拒绝且本机记录不变。
- 干净副本（只本仓库、排除 `.git/_build/.mooncakes/node_modules/...`）：`moon check`、`moon test 6/6`、`tools/build_web.sh`、`tools/make_samples.sh`、Windows Node 浏览器两场景均通过；重新生成的 `web/rounds_core.js` 与样本 SHA-256 与仓库一致。
- 远程 GitHub Actions：工作流已写入下游 `.github/workflows/ci.yml`，因未授权推送**尚未远程运行**，列为待确认项。

## 3. 性能数据

### G02 解码器前后（同机 `moon run cmd/loads`，种子 20261204，各 2 轮）

| 指标（µs） | 改动前 | 改动后 |
|---|---|---|
| `small_board` 解码+启动 | 166 / 166 | 156 / 160 |
| `large_board` 全量合并 | 38,983 / 39,633 | 6,583 / 7,316 |
| `large_board` 单卡变更快照合并 | 39,433 / 39,616 | 10,783 / 10,733 |
| `large_incremental` 单卡增量回复字节 | 338 / 338 | 338 / 338 |
| `large_incremental` 单卡应用耗时 | 66 / 50 | 50 / 100 |
| `compaction_bench` 解码 v1 | 41,300 / 40,993 | 5,656 / 5,510 |
| `compaction_bench` 解码 v2 | 12,846 / 13,066 | 2,903 / 2,826 |
| `compaction_bench` 合并 v1 | 43,066 / 42,866 | 6,100 / 6,850 |
| `compaction_bench` 合并 v2 | 13,033 / 13,900 | 3,333 / 3,316 |

字节数全部不变；压缩后越屏障单卡回复 273 B 且保持增量（I5）。单卡回复 338 B ≤ 400 B；应用耗时两次为 50/100 µs（第二次触及上限，原始样本保留）。

### G02 增长矩阵恢复中位数（debug `moon run`）

| 步数 | none | trim | reclaim |
|---|---|---|---|
| 1 千 | 8 ms | 11 ms | 8 ms |
| 1 万 | 12 ms | 14 ms | 9 ms |
| 10 万 | 108 ms | 106 ms | 56 ms |

10 万步三策略均 ≤200 ms（旧解码器约 13,150 / 11,955 / 3,016 ms）；10 万步墙钟 185.78 / 134.83 / 61.17 s，墓碑、回收、快照与追赶字节不变，代码指纹 `d67e3e1c…`。原始日志 `evidence/growth_g02/summary.txt`；同机环境为 AMD Ryzen 7 8845H（16 核 WSL2）、MoonBit `moon 0.1.20261126`、Python 3.10.12，详见 `docs/BASELINE.md`。

### G01 v1/v2 增长对照

见 `docs/STAGE_REPORT_G01_G03.md` §2.3 及 `evidence/growth_g01_{v1,v2}/summary.txt`：v2 reclaim 在 10 万步双方墓碑清零（各回收 19,861，快照 119,738 B，追赶 337,834 B，恢复 35 ms），v1 残留约一半；none/trim 墓碑数一致、v2 略增字节。

## 4. 截图（下游 390×844 移动视口）

全部位于 `moonbit-rounds/docs/screenshots/`：

- `01-home-empty.png` 首页空状态；`02-list-issue.png` 清单异常优先/标签/计数/改名；`03-offline-edit.png` 离线编辑；`04-storage-failed.png` 存储失败与重试可见。
- `05-handover-initial.png` 交班初始导出；`06-import-preview.png` 新身份导入预览。
- `07-offline-reopen-list.png` 关闭后离线重开；`08-import-preview-changed.png` 合并预览（变更 1 项）；`09-handover-after-first-sync.png` 首次同步交班页（异常 1、待检 2）。
- `10-handover-review-ok.png` 复查后交班页（异常 0）；`11-list-review-ok.png` 复查后清单；`12-handover-final.png` 最终交班页。

## 5. 接口阻塞与升级缺口

- 上游阻塞性缺陷：本批未发现；下游仅使用公开 `Session`/`Board`/`CardView` API，无源码引用或内部字段。
- 非阻塞接口观察：0.1.0 无预览/差异 API（下游以临时 `Session::restore` + `receive_snapshot` + `view` 实现）；无 v2/压缩/历史公开 API（首版文件交班不需要）；同字段并发由库裁决且无法提示覆盖（实测同时钟不同写者保留写者序较大一方）。
- 升级缺口：`moon add kkkkikun/moonbit-crdt@0.2.0` 返回 `Error: Module \`kkkkikun/moonbit-crdt\` has no version 0.2.0`；0.2.0 尚未发布，下游升级→恢复→再编辑→双端合并验证标记待办。
- 未验收项：G04（浏览器与 SDK 接入认证/回收）未开始；下游远程 GitHub Actions 待推送确认；P1 优化按 GOAL 暂缓；G02 应用耗时贴近 100 µs 阈值（未超）。

## 6. 已知限制

- 性能均为 debug 构建同机测量，非生产构建；增长格数值依赖主机，已记录硬件/版本/原始日志。
- 独立 v2 模型与既有 v1 参考模型共用 `reference_crdt.py` 的 LWWRegister/ORSet 原语；v2 认证/压缩/同步/重置语义独立实现。
- 下游为自有产品，非第三方采用；仅合成数据；无账号/云/实时同步/照片/定位；快照含明文；首版无删除；同字段并发不保证保留双方备注；浏览器离线/重启为 Playwright 持久化配置模拟，未做真机人工试用。
- 下游未验证 0.2.0；`moonbit-crdt` 0.2.0 发布仍依赖负责人外部操作。

## 7. 下一阶段建议

1. 独立评审先验收 G01–G03 与 G06 材料；确认后安排 G04，并复用 G03 反例/故障注入。
2. 发布 0.2.0 后归档 registry 样本、更新 `upgrade_test.mbt`、复测下游升级路径并确认下游远程 CI。
3. 由规划者决定 P1（阈值/原始快照承载）或 P3，再同口径重测。
