# C01 全量、C02 增量与 S3-5 压缩基线

状态：2026-12-04，本地候选 `0.1.0`（未发布）；S3-5 压缩对照于 2026-12-11 在 0.2.0 主线（`moon 0.1.20261126`）同机补测。本文件只引用实际执行结果。C01 数字为 C02 实现同日的重跑（同一台机器，负载随任务波动）。

## 环境

| 项目 | 值 |
|---|---|
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)`；`moonc v1.0.0-rc1+3c0520448`；`moonrun 0.1.20261126` |
| 系统 | `Linux 5.15.167.4-microsoft-standard-WSL2 x86_64` |
| CPU | AMD Ryzen 7 8845H，16 vCPU |
| 内存 | 11,884,876 kB |
| 当次负载 | `0.66 0.44 0.36`（`evidence/environment.txt`） |
| 种子 | `20261204`（确定性 LCG，选择目标卡与操作类型） |

## 复现

```sh
moon run cmd/loads
```

一条命令依次运行三种固定负载；时间来自 `@env.now()` 的墙钟毫秒，平均值为微秒。计时粒度为 1 ms，短场景用多次迭代。快照字节数是 `String::length()`；本场景的 ID/标题/列名均为 ASCII，因此等于 UTF-8 字节数。没有预热，数字只与同一环境同次运行比较。

## 三种负载与实测输出

```text
scenario=small_board cards=20 snapshot_bytes=1267 recover_avg_us=193
scenario=large_board cards=2000 snapshot_bytes=122624 changed_snapshot_bytes=122653 full_merge_avg_us=42466 single_change_merge_avg_us=42833
scenario=long_offline base_cards=500 offline_ops_per_replica=1000 exchange_ms=46 final_snapshot_bytes=40549 converged=true
scenario=small_incremental cards=20 full_snapshot_bytes=1073 incremental_reply_bytes=246 bootstrap_reply_bytes=1695 converged=true
scenario=large_incremental cards=2000 full_snapshot_bytes=122611 bootstrap_reply_bytes=177115 incremental_reply_bytes=338 incremental_apply_avg_us=66 converged=true
scenario=offline_incremental base_cards=500 offline_ops_per_replica=1000 exchange_ms=321 exchange_bytes=145164 final_snapshot_bytes=40549 converged=true
```

- **小看板**：20 张卡，含重命名/移动/标签。快照 1,267 字节；解码快照并启动会话平均 193 µs（300 次迭代）。增量侧：20 卡引导回复 1,695 字节；单张改名后增量回复 246 字节，全量快照 1,073 字节。
- **大看板单卡变更**：2,000 张卡。全量快照 122,624 字节，从空副本合并平均 42,466 µs（60 次）；改一张卡的标题并加标签后快照 122,653 字节（+29），已持有基线的副本再合并平均 42,833 µs（60 次）。单卡变更的合并成本与全量合并基本相同——全量状态每次都要重并 2,000 张卡。增量侧：首次引导（一次全量回退）回复 177,115 字节（转义后的快照）；此后单卡标题+标签变更的增量回复 338 字节，应用平均 66 µs（60 次），约为全量合并的 1/650。
- **长期离线追赶**：500 张共享卡；A、B 各离线执行 1,000 次操作后交换全量快照，两次接收共 46 ms；最终快照 40,549 字节，两侧视图各 500 张卡、快照逐字节相同，`baseline` 标签保留。增量侧：同样负载用 `moonboard-sync-*` 协议双向交换，总字节 145,164（两请求+两回复），耗时 321 ms；最终状态与全量交换相同（500 卡、40,549 字节、逐字节相等）。
- **增量的代价**：当 1,000 次离线操作几乎触达全部 500 张卡时，按卡合并后的增量负载（145 KB）反而大于两份全量快照（约 81 KB），且逐卡小快照的解码开销使交换更慢（321 ms vs 46 ms）。这是本轮实测的边界：增量适合“少量卡变更”的常用路径；长离线且大面积变更时，应选择全量快照，或后续做历史压缩/批量编码。

内部断言：小看板必须 20 张；大看板变更后必须能查到 `Changed once` 标题与 `single-change` 标签；离线场景必须两侧 500 张、快照相等且 `baseline` 标签存在。任一条失败时命令以 `error scenario=…` 退出 1。

## S3-5 压缩前后对照（2026-12-11 实测）

负载：A 建 2,000 张卡（确定性 LCG，种子 `20261204`），改名 3 张幸存卡，删除 840 张，然后以屏障 `{A: 时钟}` 执行一次 `Session::compact`（S3-2）。同一负载分别在压缩前、后测量快照字节、解码+启动、全量合并与四类同步回复。复现：`moon run cmd/loads`（场景 `compaction_bench` / `compaction_sync_bench`）。

```text
scenario=compaction_bench cards=2000 deleted=840 snapshot_v1_bytes=125109 snapshot_v1_after_bytes=67555 snapshot_v2_bytes=67570 history_before=2843 history_after=1 tombstones_reclaimed=840 log_entries_trimmed=2843 compact_ms=1 recover_v1_avg_us=44936 recover_v2_avg_us=14620 merge_v1_avg_us=47250 merge_v2_avg_us=14933
scenario=compaction_sync_bench pre_catchup_incremental_reply_bytes=162333 pre_near_catchup_reply_bytes=272 post_catchup_fallback_reply_bytes=97853 post_near_catchup_fallback_reply_bytes=97853 post_bootstrap_reply_bytes=97853 post_single_change_reply_bytes=273 converged=true
```

- **字节**：快照从 125,109 B 降到 67,570 B（v2，含 `compact` 屏障行，约 −46%）；无屏障的 v1 快照 67,555 B，比 v2 少 15 B，但接收方失去回归检测（I7 文档化降级）。压缩报告：回收墓碑 840、裁剪变更日志 2,843 条，压缩本身单次 1 ms（1 ms 计时粒度）。
- **耗时**：解码快照并启动会话从平均 44,936 µs 降到 14,620 µs（约 3.1×，300 次迭代）；空副本全量合并从 47,250 µs 降到 14,933 µs（约 3.2×，60 次迭代）。成本随携带的墓碑隐藏卡数据线性下降。
- **同步**：压缩后的引导/回退回复 97,853 B（v2 快照转义后）；已越屏障副本的单卡变更回复 273 B，与压缩前一致（I5：不越过屏障就不受惩罚）。
- **变差场景——接近屏障的落后副本**：E 只差最后 1 条删除（水位 = 屏障 − 1）。压缩前它的追赶回复是 272 B 的增量；压缩后屏障判定不区分落后 1 条还是 1,000 条，强制回退全量 97,853 B（约 360×），之后恢复增量。这是压缩的真实代价，缓解手段是宿主把屏障推进时机控制在“落后窗口已关闭”之后（RFC §4 的认证语义），而不是引擎侧猜测。
- **对照——落后很多的副本**：R 只见过建卡、落后 843 条操作。压缩前增量追赶 162,333 B（840 条删除墓碑逐卡编码）；压缩后一次回退 97,853 B 反而更省。即“回退全量”只在少量落后时是代价，大量落后时可能比增量更优——与 C02 边界一致。

内部断言：回收数必须等于 840、裁剪数必须等于压缩前日志长度、压缩后日志只留 1 条；落后副本压缩后必须收到 `fallback 1` + `compact A`；已越屏障副本必须保持增量且视图收敛；两侧可见卡数必须等于 2,000 − 840。任一条失败即退出 1。

## 结论与下一步

C01 的基线给出了 C02 的直接对照：C02 之前“单卡变更合并”没有比全量合并便宜（43.08 ms vs 42.83 ms），快照也只从 122,624 增到 122,653 字节；全量状态在变更后仍需整体重并。

C02 已实现同文档进度交换、按卡合并的缺失变更传输和“历史缺失时回退全量快照”。同一负载下：大看板单卡变更从 42,833 µs 降到 66 µs 应用时间、回复从 122,653 字节降到 338 字节；历史缺失（重启后进度断档）自动回退为一次全量快照，之后恢复增量。长期离线大面积变更时增量反而更贵（见上），因此后续优化方向应是历史压缩或批量变更编码，而不是无条件下调快照阈值。

S3-5 实测压缩收益与代价：快照字节 −46%、解码与合并约 3×、压缩 1 ms；代价集中在“屏障以下落后少量操作的副本”首次同步强制全量（272 B → 97,853 B，一次），已越屏障副本不受影响，大量落后时回退可能反而更省。下一步：C03 下游接入（依赖 B06）与 C04 阶段验收。
