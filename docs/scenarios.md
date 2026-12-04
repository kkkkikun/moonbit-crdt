# v0.2 验收故事与轨迹表

本文件是任务 A01 的交付物，也是 A03/A04/A06 集成测试的预期来源。每个故事都用固定身份和逻辑时钟写成，任何人可以按行手算结果；没有“最终一致即可”这类空白期望。

## 约定

- 文档标识 `doc = board-1`。初始状态由副本 A 创建，A 的写入身份为 `A`，逻辑时钟从 0 开始，每次写入先加一。
- 时间戳为 `(wall, counter, node)`，比较顺序是 wall、counter、node（node 用普通字典序，不用 MoonBit 的数字感知比较）。写入时 counter 固定为 0，wall 取本次逻辑时钟。
- 卡片 ID 为 `<node>@<wall>`，在创建时分配；同一副本重启后时钟从本机记录恢复，因此不会复用 ID。
- 标签用 OR-Set，元素直接存标签名，dot 为 `<node>#<seq>`。
- “视图”指按列名、卡片 ID 排序后的可读行：`列 | 卡片ID | 标题 | 标签`。视图不显示已删除卡片。
- 快照交换都指交换完整文档快照（全量状态合并），不是消息流。

## 故事一：两人改不同字段（A 改标题、B 移列）

初始：A 在 t=1 创建 `A@1`，标题 `Roadmap`，列 `backlog`。B 导入该快照，逻辑时钟同为 1。

| 步骤 | 副本 A 输入 | 副本 B 输入 | 传输 | A 视图 | B 视图 |
|---|---|---|---|---|---|
| 0 | 创建卡片，t=1 | — | A→B 快照 | `backlog \| A@1 \| Roadmap \|` | `backlog \| A@1 \| Roadmap \|` |
| 1 | 改名，t=2，戳 (2,0,A)，值 `Roadmap Q1` | — | — | `backlog \| A@1 \| Roadmap Q1 \|` | `backlog \| A@1 \| Roadmap \|` |
| 2 | — | 移列，t=2，戳 (2,0,B)，值 `doing` | — | 同步骤 1 | `doing \| A@1 \| Roadmap \|` |
| 3 | 接收 B 快照 | 接收 A 快照 | 双向 | `doing \| A@1 \| Roadmap Q1 \|` | `doing \| A@1 \| Roadmap Q1 \|` |
| 4 | 重复接收 B 快照 | 重复接收 A 快照 | 重复投递 | 与步骤 3 相同 | 与步骤 3 相同 |
| 5 | 先接 B 快照再重放 A 自己的快照 | 先接 A 快照再重放 B 自己的快照 | 顺序颠倒 | 与步骤 3 相同 | 与步骤 3 相同 |

预期：标题寄存器保留 A 的写入，列寄存器保留 B 的写入；两个字段来自不同寄存器，互不覆盖。步骤 4、5 验证幂等和顺序无关。

## 故事二：两人抢改同一标题

初始同故事一（`A@1`，标题 `Roadmap`，时钟 1）。两个子案例分别固定时钟：

| 案例 | A 写入 | B 写入 | 预期赢家 | 理由 |
|---|---|---|---|---|
| 2a 后写赢 | t=2：`Alpha`，戳 (2,0,A) | t=5：`Beta`，戳 (5,0,B) | `Beta` | wall 5 > 2，先比 wall |
| 2b 同时刻按身份 | t=2：`Alpha`，戳 (2,0,A) | t=2：`Beta`，戳 (2,0,B) | `Beta` | wall、counter 相同，node `B` 的字典序大于 `A` |

| 步骤 | 副本 A 输入 | 副本 B 输入 | 传输 | A 视图标题 | B 视图标题 |
|---|---|---|---|---|---|
| 0 | 初始快照时钟 1 | 导入初始快照 | A→B | Roadmap | Roadmap |
| 1a | 改名 `Alpha`，t=2 | 追加 3 次标签编辑推进到 t=5，改名 `Beta` | — | Alpha | Beta |
| 2a | 接收 B 快照 | 接收 A 快照 | 双向 | Beta | Beta |
| 1b | 改名 `Alpha`，t=2 | 改名 `Beta`，t=2 | — | Alpha | Beta |
| 2b | 接收 B 快照 | 接收 A 快照 | 双向 | Beta | Beta |

预期：每个子案例两端都显示同一赢家；寄存器内部保存赢家的完整时间戳 `(wall,counter,node)`，而不是到达顺序。2b 的赢家由 node 决定，与谁先合并无关。

## 故事三：删除卡片遇到迟到编辑

初始同故事一（`A@1`，标题 `Roadmap`，列 `backlog`）。A 删除卡片；B 在不知道删除的情况下继续编辑旧快照。

| 步骤 | 副本 A 输入 | 副本 B 输入 | 传输 | A 视图 | B 视图 |
|---|---|---|---|---|---|
| 0 | 初始 | 导入初始快照 | A→B | `backlog \| A@1 \| Roadmap \|` | `backlog \| A@1 \| Roadmap \|` |
| 1 | 删除 `A@1`，t=2 | 改名 `A@1` 为 `Roadmap Q1`，t=2 | — | 空 | `backlog \| A@1 \| Roadmap Q1 \|` |
| 2 | 接收 B 快照 | — | B→A | 空 | 同步骤 1 |
| 3 | — | 接收 A 快照 | A→B | 空 | 空 |
| 4 | — | 用同名 `Roadmap` 新建卡片，t=3，得到 `B@3` | — | 空 | `backlog \| B@3 \| Roadmap \|` |
| 5 | 接收 B 快照 | 接收 A 快照 | 双向 | `backlog \| B@3 \| Roadmap \|` | `backlog \| B@3 \| Roadmap \|` |

预期：`A@1` 的删除是永久墓碑，步骤 1 的迟到标题写入即使后来合并进来也不能让 `A@1` 重新可见；同名新卡片使用新 ID `B@3`，因此可以正常显示。标签同理：删除卡片后，任何仍携带旧标签 dot 的快照都不能让旧卡片复活。

## 故事四：断网保存、关闭、重开、再同步

初始同故事一。A 在离线状态下编辑并保存本机记录（含写入身份和时钟），进程重启后继续；B 同时在离线状态下编辑。

| 步骤 | 副本 A 输入 | 副本 B 输入 | 传输 | A 视图 | B 视图 |
|---|---|---|---|---|---|
| 0 | 初始快照，A 时钟 1 | 导入初始快照，B 时钟 1 | A→B | `backlog \| A@1 \| Roadmap \|` | `backlog \| A@1 \| Roadmap \|` |
| 1 | 改名 `Roadmap v1`，t=2；保存本机记录；结束进程 | 移列 `doing`，t=2 | — | （已关闭） | `doing \| A@1 \| Roadmap \|` |
| 2 | 从本机记录恢复；加标签 `urgent`，t=3；改名 `Roadmap v2`，t=4 | — | — | `backlog \| A@1 \| Roadmap v2 \| urgent` | 同步骤 1 |
| 3 | 接收 B 快照 | 接收 A 快照 | 双向 | `doing \| A@1 \| Roadmap v2 \| urgent` | `doing \| A@1 \| Roadmap v2 \| urgent` |
| 4 | 保存；再次重启；移列 `done`，t=5 | — | — | `done \| A@1 \| Roadmap v2 \| urgent` | 同步骤 3 |
| 5 | 接收 B 快照 | 接收 A 快照 | 双向 | `done \| A@1 \| Roadmap v2 \| urgent` | `done \| A@1 \| Roadmap v2 \| urgent` |

预期：

1. 步骤 2 第一次写入的 wall 是 3，严格大于重启前的 2；卡片 ID 空间没有复用（若此刻新建卡片会得到 `A@5`，不会与 `A@1` 冲突）。
2. 步骤 3 中 A 的标题、标签和 B 的列同时保留。
3. 步骤 4 再次重启后写入 wall 为 5，仍然严格递增；步骤 5 两端保存全部四项用户数据。
4. 全程只用本机记录恢复原身份；如果把可交换快照导入新设备，新设备必须使用自己的身份（见故事三步骤 4 的 `B@3`）。

## 基线记录（A01）

在仓库根目录、WSL Ubuntu 22.04 中执行，工具链 `moon 0.1.20261126 (ccd306a)`：

| 命令 | 结果 |
|---|---|
| `moon check` | `Finished. moon: ran 9 tasks, now up to date` |
| `moon test` | `Total tests: 37, passed: 37, failed: 0.` |
| `moon run cmd/main` | 四段演示均输出预期结果（OR-Set 两处 `contains = false`，LWW 赢家 `dark`） |
| `python3 tools/fuzz_diff.py --cases 300 --seed 20261124 --max-ops 12 --moon-cmd "moon run cmd/replay --"` | `[summary] 1200 cases compared, 0 mismatch(es)` |

这些数字只对应上述工具链和当前提交；后续任务改动后需要重新执行。
