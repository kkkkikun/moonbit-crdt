# moonbit-crdt 项目申报书（已通过初审的存档）

> 本文件是提交给 MoonBit 开源大赛-十二月黑客松并通过初审的申报书存档，用于与最终交付对照。
> 联系方式已从仓库移除，仅保留在报名表中。

## 基本信息

- **项目名称**：`moonbit-crdt`：面向 MoonBit 生态的无冲突复制数据类型（CRDT）基础库
- **参赛者**：`魏永峰`
- **GitHub 仓库链接**：<https://github.com/kkkkikun/moonbit-crdt>（申报时 `main` 含 20 个有效 commits，附真实 Issue、PR 记录与 CI 绿灯验证，无无意义拆分或空提交）
- **项目方向**：MoonBit 分布式与离线协同数据结构基础库（基础设施）
- **参赛方向**：新项目申报-参与季度评选
- **是否为移植项目**：否（原创项目；依据公开学术论文标准定义独立设计并编写，未移植或复制任何已有开源项目源码）

## 项目简介

`moonbit-crdt` 为 MoonBit 生态填补标准库中缺失的**无冲突复制数据类型（CRDT）**基础设施。在离线优先（Local-First）与多端协同应用中，各副本需要在断网状态下独立修改数据，并在重连后无需中心协调服务器自动收敛到一致状态。本项目面向需要在 MoonBit（含 Wasm / Native / JS 等多后端）中构建协同编辑、状态同步与分布式统计的库作者及应用开发者，提供基于状态的四种核心 CRDT 实现、规范化序列化输出，以及包含单元测试、属性测试、跨语言差分测试、故障注入和覆盖率统计在内的完整验证体系。

## 通用性说明

项目以纯 MoonBit 原生包结构实现，仅依赖 MoonBit 标准库（`Map`、`Array`、`quickcheck`），不绑定特定网络传输协议、存储引擎或前端框架；所有核心结构均以统一的状态 `merge` 接口与确定性 `canonical` 规范化输出交付，并首选 `wasm-gc` 与多目标编译兼容，可作为通用底层状态同步组件直接嵌入各类 Web、桌面、CLI 与边缘节点应用。

## 预期使用场景

1. **本地优先笔记与离线草稿多端同步**：用户在手机、平板、桌面端分别离线编辑笔记标签（`ORSet`）与文档标题/元数据（`LWWRegister`），恢复网络后按状态合并，保证并发新增保留、已观测删除持久不复活，且全端结果严格收敛。
2. **分布式边缘节点与多端无协调计数统计**：边缘设备或客户端在弱网环境下独立累计浏览量、点赞数、事件指标（`GCounter`）或库存/配额加减余额（`PNCounter`），事后通过任意拓扑汇合合并，杜绝增量丢失或重复计算。
3. **多人协同应用状态与实时配置同步**：多人协同白板、低代码编辑器或插件配置面板在无中心锁仲裁的情况下并发修改条目集合与键值属性，各端无需人工解冲突即可实现最终一致性。

## 核心功能范围

- **四种标准状态型 CRDT 实现**：提供 `GCounter`（只增计数器）、`PNCounter`（可增可减计数器）、`ORSet`（基于 dot 与墓碑机制的 add-wins 可观察移除集合，支持并发增删与持久删除）及 `LWWRegister`（基于 `(wall, counter, node)` 全序的最后写入者胜出寄存器）；计数器与时间戳采用 `Int64` 避免 32 位溢出。
- **确定性规范化输出与回放驱动**：提供 `canonical.mbt` 确定性状态渲染与 `cmd/main`、`cmd/replay` 可运行演示与操作流回放入口，确保跨后端、跨实现输出可逐字节比对。
- **完备测试与基准套件**：提供 37 个 MoonBit 测试（16 单元测试 + 10 `quickcheck` 代数律属性测试 + 11 回归测试）及 4 项 `moon bench` 性能基准，持续由 GitHub Actions CI 自动执行。
- **跨实现差分与自我校验工具链**：在 `tools/` 下提供 Python 独立参考实现与差分测试 harness（`fuzz_diff.py`，18,000+ 随机用例零分歧且支持失败自动缩减）、故障注入自检（`fault_injection.py`）与分支覆盖率门禁（`coverage_report.py`）。

## 原创性与参考说明

- **项目性质**：**原创项目**（非已有开源项目移植；`moonbitlang/core` 标准库中目前无 CRDT 相关实现）。
- **参考学术定义（未复制任何源码）**：
  - N. Preguiça, M. Shapiro 等, *A comprehensive study of Convergent and Commutative Replicated Data Types*（INRIA RR-7506, 2011）及 *Conflict-free Replicated Data Types*（SSS 2011）—— 用作 `GCounter`、`PNCounter` 及 `tools/reference_crdt.py` 中 OR-Set 因果上下文独立对照实现的理论定义；
  - M. Kleppmann, *Designing Data-Intensive Applications*（O'Reilly, 2017, Ch. 5）—— 用作 `LWWRegister` 全序裁决模式的理论参考。
- **本项目许可证**：Apache License 2.0（详见仓库 `LICENSE` 与 `NOTICE`）。

## 初审结果

MoonBit 开源大赛-十二月黑客松组委会通知：项目《moonbit-crdt》已通过报名初审；后续需继续围绕申报方向推进，并保持仓库的提交记录、README、许可证和使用说明清晰完整；最终验收将根据项目完成度、代码质量、开源合规性和与 MoonBit 生态的相关性评估。
