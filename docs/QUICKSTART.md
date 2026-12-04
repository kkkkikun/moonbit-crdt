# v0.2 快速入门（离线看板）

本文件对应任务 A07/A08。命令在仓库根目录、配好 MoonBit 的 Linux/WSL 环境执行；记录用的工具链是 `moon 0.1.20261126 (ccd306a 2026-11-26)`。

## 1. 运行现有库和演示

```sh
moon version --all
moon check
moon test
moon run cmd/main    # 四个原语
moon run cmd/board   # 离线看板：编辑 -> 保存 -> 重启 -> 交换 -> 再编辑
```

`moon test` 应输出 `Total tests: 49, passed: 49, failed: 0.`。四个验收故事对应以下测试，测试名可以在 `board_test.mbt` 中直接搜索：

| 故事 | 测试名 | 要看到的具体数据 |
|---|---|---|
| 改不同字段 | `A03 story 1: concurrent title and column edits are both preserved` | 标题 `Roadmap Q1` 与列 `doing` 同时存在 |
| 抢改标题（后写赢） | `A03 story 2a: a later timestamp wins the same title` | 两端标题都是 `Beta` |
| 抢改标题（同时刻按身份） | `A03 story 2b: an equal wall time is broken by the writer id` | 两端标题都是 `Beta` |
| 删除遇到迟到编辑 | `A04: a deleted card is not resurrected by late edits or old snapshots` | 旧卡 `A@1` 不可见，同名新卡 `B@3` 可见 |
| 断网保存并重开 | `A06: a restart resumes the clock and never reuses operation times` | 重启后新卡 ID 是 `A@3`，不是 `A@1`/`A@2` |

`moon run cmd/board` 的预期末尾（实际运行于 2026-12-04）：

```text
[sync] exchange full snapshots
  A: doing	A@1	Roadmap v2	urgent
todo	A@4	Second
  B: doing	A@1	Roadmap v2	urgent
todo	A@4	Second
  snapshots equal: true
```

（空标签行的末尾还有一个制表符，上面的代码块为通过空白检查已省略；视图本身仍会用制表符标出空标签列。）

## 2. 从空目录接入（独立消费项目）

当前包**尚未发布到 MoonBit registry**，所以 `import` 不能直接从 mooncakes.io 解析。可复现的本地方式是：把本仓库和一个空消费模块放进同一个 workspace，workspace 会用本地源码代替 registry。

最快的一键检查（会自行创建临时目录，不修改本仓库）：

```sh
bash tools/consumer_smoke.sh
```

它等价于以下手工步骤：

```sh
WORK=$(mktemp -d)
cp -a . "$WORK/lib"
rm -rf "$WORK/lib/.git" "$WORK/lib/_build"
mkdir -p "$WORK/consumer"
```

`$WORK/consumer/moon.mod`：

```toml
name = "yourname/consumer"

version = "0.1.0"

license = "Apache-2.0"

import {
  "kkkkikun/moonbit-crdt@0.1.0",
}
```

`$WORK/consumer/moon.pkg`：

```text
import {
  "kkkkikun/moonbit-crdt",
}

pkgtype(kind: "executable")
```

`$WORK/consumer/main.mbt`：

```moonbit
fn main {
  let session = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("consumer-demo"),
    @moonbit-crdt.ReplicaIdentity::new("C", 0L),
  )
  let id = session.create_card("Consumer card", "todo")
  let record = match @moonbit-crdt.decode_local(session.save_local()).record() {
    Some(r) => r
    None => return
  }
  let restored = @moonbit-crdt.Session::restore(record)
  let _ = restored.rename_card(id, "Consumer card v2")
  println(restored.view().render())
}
```

`$WORK/moon.work`：

```toml
members = [
  "./lib",
  "./consumer",
]
```

运行：

```sh
moon -C "$WORK/consumer" run .
```

预期输出：

```text
todo	C@1	Consumer card v2
```

（同样省略了空标签列末尾的制表符。）

注意：`@version` 在 workspace 内被忽略，依赖从本地源码解析；这是 MoonBit 对未发布模块的推荐做法。发布到 registry 后，外部项目可以直接 `moon add kkkkikun/moonbit-crdt`，无需 workspace。

## 3. 格式与兼容性

- 可交换快照和本机恢复记录都是 v1，样例在 `samples/snapshot_v1.txt`。`board_test.mbt` 同时验证“样例能解码”和“编码器逐字节复现样例”。
- 本机恢复记录包含 writer 身份和时钟，**不要**把它复制到新设备当作共享快照；新设备应导入可交换快照并用自己的 `ReplicaIdentity`。
- 未知版本、截断输入和错误文档都会返回错误，且不会修改本地文档（见 `A05: unknown version, truncation and wrong document are errors`）。

## 4. 已知限制（v0.2）

- 列内顺序按 `(列名, 卡片 ID)` 稳定排序，尚未提供拖拽精确排序。
- 快照是全量状态，没有增量同步；这是 v0.3 之后的计划。
- 没有浏览器宿主和 IndexedDB；本版本只验证核心引擎、重启恢复和快照交换。
- 外部接入依赖 workspace 或发布；registry 发布和真人试用尚未发生。
