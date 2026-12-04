# C01 全量基线

状态：2026-12-04，本地候选 `0.1.0`（未发布）。本文件只引用实际执行结果。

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
scenario=small_board cards=20 snapshot_bytes=1267 recover_avg_us=176
scenario=large_board cards=2000 snapshot_bytes=122624 changed_snapshot_bytes=122653 full_merge_avg_us=42833 single_change_merge_avg_us=43083
scenario=long_offline base_cards=500 offline_ops_per_replica=1000 exchange_ms=45 final_snapshot_bytes=40549 converged=true
```

- **小看板**：20 张卡，含重命名/移动/标签。快照 1,267 字节；解码快照并启动会话平均 176 µs（300 次迭代）。
- **大看板单卡变更**：2,000 张卡。全量快照 122,624 字节，从空副本合并平均 42,833 µs（60 次）；改一张卡的标题并加标签后快照 122,653 字节（+29），已持有基线的副本再合并平均 43,083 µs（60 次）。单卡变更的合并成本与全量合并基本相同——全量状态每次都要重并 2,000 张卡。
- **长期离线追赶**：500 张共享卡；A、B 各离线执行 1,000 次操作后交换全量快照，两次接收共 45 ms；最终快照 40,549 字节，两侧视图各 500 张卡、快照逐字节相同，`baseline` 标签保留。

内部断言：小看板必须 20 张；大看板变更后必须能查到 `Changed once` 标题与 `single-change` 标签；离线场景必须两侧 500 张、快照相等且 `baseline` 标签存在。任一条失败时命令以 `error scenario=…` 退出 1。

## 结论与下一步

C01 的基线给出了 C02 的直接对照：当前“单卡变更合并”没有比全量合并便宜（43.08 ms vs 42.83 ms），快照也只从 122,624 增到 122,653 字节；全量状态在变更后仍需整体重并。C02 应实现同文档进度交换与缺失变更传输，并用同一三种负载比较最终状态与字节/耗时；历史缺失时回退全量快照。
