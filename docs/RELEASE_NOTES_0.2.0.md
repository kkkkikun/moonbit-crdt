# moonbit-crdt 0.2.0

在空目录安装 Mooncakes 公开包后，已验证两端并发修改标题和标签可以合并。

发布日期 2026-12-21

发布提交 `0f1b2d955fe5a10647efccad34486d2727f23f2c`

源码归档：`moonbit-crdt-0.2.0-candidate.tar.gz`（SHA-256 与逐文件清单随 GitHub Release 附件提供）

SHA-256 `240b5e51d204141084441b1a417467089f39651412e570442185dc9ade96f8c8`

## 安装

```sh
moon add kkkkikun/moonbit-crdt@0.2.0
```



## 亮点

`0.2.0` 在 `0.1.0` 的四原语与离线看板基础上，补齐离线恢复、跨设备同步与历史压缩能力：

- **离线看板引擎**：`Board` / `Card` / `Session`，稳定 `writer@time` 卡片 ID，标题/列 LWW，标签 OR-Set，删除墓碑单调合并，v1 快照与本机恢复记录分离；`Board` 公开字段类型在 0.2.0 有变更（详见 `CHANGELOG.md`）。
- **增量同步**：按 writer 进度交换、按卡合并、历史断档回退全量快照；浏览器宿主以 IndexedDB 单事务保存文档、进度与变更日志，Service Worker 离线可用，重复/乱序/断档投递收敛。
- **跨设备传输**：WebSocket relay（`cmd/relay`，native）与 `moonbit-crdt-relay-v1` 信封；浏览器 `?relay=` 与 CLI 双端可断线编辑后重连收敛。
- **历史压缩**：宿主认证屏障、屏障感知合并、墓碑回收与回归重置过滤；屏障不满足时 `Session::compact` 整体拒绝，旧式 v1 墓碑永不回收。
- **宿主认证与可解释恢复轨迹**：`certify_compaction` 汇总设备进度与适配器能力或在异常时拒绝；`moonboard-trace-v2` 新增认证、压缩、同步与卡片检查点，输出回退原因、丢弃计数与最终字段。
- **v2 增量删除元数据**：`moonboard-sync-reply-v2` 保留真实删除写者与序号；v1 应答逐字节不变，旧式 v1 墓碑保持不回收。
- **快照解码器优化**：`Board::from_parts` 与就地填表降低恢复耗时；提供 v2 独立参考模型与故障注入，保留 v1 差分。
- **历史增长基准与插件化治理**：新增 F04 增长基准、`trim_history`、墓碑计数与裁剪水位修复；P1 列为待规划者决策，不在本版本承诺。
- **工具链与生态**：JS/TS SDK、静态文档站、应用轨迹回放 CLI（`cmd/trace`）、宿主认证 CLI（`cmd/certify`）、可复现固定提交候选归档与独立消费者烟测。

## 验证摘要

[发布提交的 GitHub Actions](https://github.com/kkkkikun/moonbit-crdt/actions/runs/50742500286) 与本地复核结果如下。

- `moon check` 通过；`moon test` **101/101**（43 unit + 10 property + 48 regression）。
- relay 测试 12/12；SDK 6/6；同步故障注入 3/3、压缩故障注入 2/2、v2 故障注入 3/3 均检出并恢复。
- 原语差分 1200 例、轨迹差分 30 例、v2 固定反例 4 条与 12 例种子差分 0 不一致；1000 步增长烟测通过。
- 固定提交可复现打包负向回归通过：未跟踪文件与脏工作区修改不入包，两个干净克隆字节一致，归档元数据/顺序/清单可核对（H10 证据 `docs/H10_REPRODUCIBLE_CANDIDATE.log`）。
- 巡记是同一作者的独立下游，使用合成数据验证公开包升级，未计为第三方采用。

## 已知限制

- 浏览器同进程传输使用 BroadcastChannel；跨设备经 relay 已验收但尚未经真人试用；列内顺序固定按 `(列名, 卡片 ID)`，没有拖拽精确排序。
- 历史压缩是宿主职责，只有认证屏障覆盖的墓碑与自有历史会被回收；屏障不满足时拒绝压缩；v1 旧墓碑永不回收。
- 轨迹下载是演示内置的双副本场景，不是任意点击序列的自动录制。
- 已公开招募试用，仍待外部反馈。
- 兼容性变更涉及 `Board.deleted` 从 `Map[String, Bool]` 变为 `Map[String, Tombstone]`。请改用 `is_deleted` 和 `tombstone`，并留意新增的 `compact` 字段。

## 源码归档与复现

正式发布归档由最终发布提交构建，可用以下命令复现（需对应 Git 提交）：

```sh
bash tools/make_candidate.sh --commit 0f1b2d955fe5a10647efccad34486d2727f23f2c --output-dir dist
bash tools/candidate_repro_test.sh 0f1b2d955fe5a10647efccad34486d2727f23f2c
```

脚本输出并校验版本号 `0.2.0`、提交 SHA、压缩包 SHA-256 与 `.manifest.txt`；归档使用固定时间戳、属主、路径排序与 gzip mtime，同一提交在不同干净目录构建应得到相同字节。
