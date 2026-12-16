# 同任务生态对照：mizchi/converge（F03，2026-12-13）

本页记录一次**同任务、可复现**的生态对照，不是性能排名，也不是第三方采用证据。
两套最小消费者做同一件事：两个副本离线并发编辑同一张卡片的标题与列，
重连后两字段都保留；保存后重建文档、继续编辑并再次收敛。差异处如实标注。

## 环境

| 项目 | 值 |
|---|---|
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)`，WSL Ubuntu 22.04 |
| 本项目 | 本地候选 `kkkkikun/moonbit-crdt@0.2.0`（未发布） |
| 对照项目 | `mizchi/converge@0.3.1`，2026-12-02 发布，mooncakes.io（审计时 221 次下载） |
| 运行方式 | 纯 MoonBit 可执行程序；无浏览器、无服务端、无网络传输（首次构建会从 registry 取 converge） |

## 复现

```sh
bash tools/ecosystem_compare.sh
```

脚本在临时 workspace 中建立两个独立模块（本项目从本地成员导入，converge 从
registry 导入），分别编译运行并断言两边报告的具体字段。源码：

- 本项目消费者：`ecosystem/moonbit_crdt_main.mbt.in`
- converge 消费者：`ecosystem/converge_main.mbt.in`

脚本会用 `moon version` 打印本次工具链，可在任何装好 MoonBit 的 Linux/WSL
环境重跑；converge 首次构建需要能访问 mooncakes.io。

## 实测输出（2026-12-13）

```text
== environment ==
moon 0.1.20261126 (ccd306a 2026-11-26)
lib moon.mod version: version = "0.2.0"
converge version: mizchi/converge@0.3.1

== moonbit-crdt consumer (moon -C our run .) ==
merged title=Draft v2 column=doing
restored_peer=A clock_before=2 continued_title=Draft v3
[ok] moonbit-crdt consumer: offline rename + offline move kept both fields; restart resumed identity A and both fields; reconnect converged

== converge consumer (moon -C theirs run .) ==
merged title=Draft v2 column=doing
restored_peer=A2 restored_title=Draft v2 continued_title=Draft v3
[ok] converge consumer: offline rename + offline move kept both fields; event runs restored into a new peer; reconnect converged

[ok] ecosystem compare: both consumers kept title+column across concurrent offline edits; both continued after save+restore and reconnect
```

## 同任务对照

| 步骤 | moonbit-crdt 消费者 | converge 消费者 | 结果 |
|---|---|---|---|
| 初始建卡 | `Session::create_card`，稳定 ID `A@1` | `CrdtDoc::insert`，行 `card-1` | 两者都得到 `Draft/todo` |
| 首次同步 | `sync_pair`（增量或全量） | `get_pending` + `merge_remote`，应用 `InsertRow` | 两边一致 |
| 离线并发编辑 | A 改名、B 移列，字段 LWW | A 改名、B 移列，per-column LWW | 两字段都保留：`Draft v2/doing` |
| 重连 | `sync_pair` 双向 | 双向 `get_pending`/`merge_remote` | 两边一致 |
| 保存 | 本机记录 + 进度 + 变更日志（`save_local`/`export_history`） | 事件运行时（`get_pending` 全集）由应用保存 | 两种模型都把“持久化单元”交给宿主 |
| 恢复 | `Session::restore` + `import_history`，**同一 writer `A`**、时钟 2 | `CrdtDoc::new(peer_id="A2")` 后重放事件，**新 peer** | 字段都恢复为 `Draft v2/doing` |
| 恢复后继续编辑 | `A@3` 改名 `Draft v3` | `A2` 的第一个本地事件 | 再次收敛为 `Draft v3/doing` |

## 语义差异（不是缺陷判定）

1. **状态型 vs 事件型**。本项目交换可交换快照与按 writer 进度的增量；converge
   交换 EG-Walker 事件运行时（`EventRun`，含因果 deps 与 Lamport 时钟）。
   两者都按列 LWW，但“历史”在 converge 中是持久的因果图，在本项目中是可变
   长度的变更日志与可回收墓碑。
2. **视图与持久化边界**。本项目提供 `BoardView` 与快照/本机记录格式；
   converge 只返回 `MergeOp`，应用必须自己维护物化视图并持久化事件。
   因此上表的“保存/恢复”对本项目是库 API，对 converge 是应用代码。
3. **恢复身份**。本项目公开 API 支持同设备恢复 writer 与时钟；converge 的
   `CrdtDoc::new` 总是从零开始，同 peer 的计数器续写没有公开接口，公开示例与
   部署（Durable Object / Deno KV）把事件持久化在服务端。本对照因此用新 peer
   `A2` 恢复 converge 一侧，并明确记录这一差异。
4. **传输**。两者都未在本对照中使用网络；本项目另有 relay 与浏览器参考宿主，
   converge 另有 HTTP/WebSocket 与 Wasm 组件导出，但未在本页验证。

## 未验证与限制

- 仅覆盖“离线编辑、保存、恢复、重连”这一子集；富文本、拖拽排序、在线状态、
  服务端部署、converge 的 Ephemeral 层均未纳入。
- converge 一侧的“保存”是应用持有的 `Array[EventRun]`，本消费者在同一进程内
  重建文档；跨进程序列化格式属于宿主的责任，未在此定义。
- 结果为作者自测、可复现，但**不是第三方用户反馈**，也不构成对 converge 的
  性能或质量评价；两边语义不同，本页不做跨语义性能排名。
- 网络行为、Durable Object / Deno 部署与 converge 0.3.1 之外的版本不在本次
  证据范围。

## 链接

- converge 仓库：<https://github.com/mizchi/converge>
- 本仓库生态审计：[ECOSYSTEM.md](ECOSYSTEM.md)
- 运行脚本：`tools/ecosystem_compare.sh`
