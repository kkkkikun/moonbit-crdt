# 申报书对照与本期贡献

对照 [PROPOSAL.md](PROPOSAL.md)（已通过初审）与当前交付。

## 一、申报承诺 vs 当前交付

| 申报承诺 | 当前交付 | 证据 |
|---|---|---|
| 四种状态型 CRDT、`Int64`、dot+墓碑、`(wall, counter, node)` 全序 | 全部实现 | `gcounter.mbt`、`pncounter.mbt`、`orset.mbt`、`lwwregister.mbt` |
| `canonical` 确定性输出 + `cmd/main` + `cmd/replay` | 已实现，旧 replay 协议未破坏 | `canonical.mbt`；差分 harness 仍通过 |
| 37 个测试（16 单元 + 10 属性 + 11 回归） | 132 个根套件（46 单元 + 10 属性 + 76 回归），另加 JS/Native 子包测试共 208 个 | `moon test` 132/132；entry 20/20；SDK 21/21；relay 13/13；stress 11/11；relayclient 11/11 |
| 4 项 `moon bench` | 4 项 | `evidence/bench.log` |
| 18,000+ 差分用例零分歧、失败自动缩减 | 保持 | `tools/regenerate_evidence.sh`；CI 跑 1,200 例子集 |
| 故障注入与覆盖率门禁 | 保持，并新增同步与压缩故障注入 | `tools/fault_injection.py`、`tools/sync_fault_injection.py`、`tools/compaction_fault_injection.py`、`tools/coverage_report.py` |
| 仅依赖标准库、不绑定传输/存储/前端 | 核心库仍无第三方依赖；同步协议与浏览器宿主为适配层与示例 | `moon.mod` 无第三方 import |
| 多后端（wasm-gc / JS / native） | 实测通过 | `moon build`、`moon build --target js cmd/web`、`moon check --target native` |
| GitHub Actions CI | 覆盖 check、build、test、bench、差分、故障注入 | `.github/workflows/ci.yml` |
| 发布到 mooncakes.io | `kkkkikun/moonbit-crdt@0.1.0`、`@0.2.0` 与 `@0.2.1` 均已发布 | registry 空目录安装实测通过；GitHub Release `v0.2.1` |

## 二、三个预期使用场景的可运行证据

### 场景 1：本地优先笔记与离线草稿多端同步

标签用 `ORSet`、标题与元数据用 `LWWRegister`，断网编辑后合并。

```sh
moon run cmd/board      # 离线编辑 → 保存 → 重启 → 交换快照，两次 snapshots equal: true
moon run cmd/sync       # 增量 → 丢历史回退全量 → 再恢复增量
```

断言位置：`board_test.mbt`（A03/A04/A06）、`sync_test.mbt`（C02，含标签增删、并发添加获胜、删除期间并发加标签）。

### 场景 2：分布式边缘节点与多端无协调计数

`GCounter` / `PNCounter` 在弱网下独立累计，事后任意拓扑合并。

```sh
moon run cmd/main
python3 tools/fuzz_diff.py --cases 300 --seed 20261124 --max-ops 12 \
  --moon-cmd "moon run cmd/replay --"     # 1200 cases compared, 0 mismatch(es)
bash tools/regenerate_evidence.sh          # 四个种子合计 18,000 例
```

断言位置：`crdt_test.mbt`（代数律属性测试与回归测试）。

### 场景 3：多人协同应用状态与实时配置同步

并发修改条目集合与键值属性，无中心锁仲裁。

```sh
moon run cmd/trace
python3 tools/reference_board.py --trace samples/trace_v1.txt
bash tools/build_web.sh && python3 -m http.server 8765 --directory web
```

断言位置：`trace.mbt` + `tools/trace_diff.py`（200 例差分 0 不一致）；浏览器 `tools/web_smoke.cjs` 覆盖断线、重启、重连、重复与迟到投递收敛，以及增量回复、重复/乱序投递、历史断档回退与回退后恢复增量。

## 三、本期新增贡献（第二赛季度 11 月—次年 1 月）

| 能力 | 说明 |
|---|---|
| 离线看板引擎 | `Board` / `Session`、稳定 `writer@time` 卡片 ID、LWW 标题与列、OR-Set 标签、删除墓碑 |
| 快照与恢复 | 可交换快照 v1 与本机恢复记录分离；未知版本、截断、错文档均报错且不修改本地状态 |
| 浏览器宿主 | 同一 `Session` API 编译到 JS；IndexedDB 单事务保存文档、进度与变更日志；断线重连收敛，重启后继续增量同步 |
| 轨迹重放 | `moonboard-trace-v1` 协议、CLI 重放、独立 Python 参考模型与固定种子差分 |
| 增量同步 | 按 writer 进度交换、按卡合并、历史断档回退全量快照 |
| 跨设备传输（S2） | WebSocket relay（`cmd/relay`，native）、房间模型与 `moonbit-crdt-relay-v1` 信封、心跳与退避重连（`docs/RELAY_RFC.md`） |
| 历史压缩（S3） | 认证屏障合并、墓碑回收、回归重置过滤；压缩前后对照基准在 `docs/BASELINE.md` S3-5 |
| JS/TS SDK（S4-1） | `cmd/sdk` + `sdk/`，`globalThis.moonbitCrdtSDK`，与浏览器宿主一致的三元组契约，Node/浏览器示例 |
| 文档站（S4-2） | `docs/site/` 七页静态站与 `cmd/examples` 三个申报场景可执行示例 |
| 升级矩阵 | 旧快照/旧本机记录读取、离线追赶、重启再写、历史增长；含真实发布快照样本 |
| 发布与合规 | registry 0.1.0、GitHub pre-release、消费者安装验证、CI 构建覆盖、来源与生态重叠说明 |

## 四、明确不做的部分

- 不做 Yjs 兼容富文本或序列 CRDT；不做 EG-Walker 操作日志；不做数据库行级同步（见 [ECOSYSTEM.md](ECOSYSTEM.md)）。
- 浏览器宿主已接入增量同步；跨设备经 relay 同步已实现并验收（`tools/cross_device_smoke.cjs`，2026-12-11），尚未经真人试用。
- 列内无拖拽排序（按 `(列, 卡片 ID)` 稳定排序）。
- 尚无外部试用与真实下游接入。
