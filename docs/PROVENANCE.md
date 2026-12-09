# 来源、参考与许可证

## 项目性质

`moonbit-crdt` 为**原创项目**：未移植、未复制任何第三方开源项目的源码，也未使用闭源、私有或商业代码。仓库中的 MoonBit 实现、Python 参考实现、测试、工具与文档均由本项目编写。

## 理论参考（仅参考定义，未复制源码）

| 参考 | 用途 | 参考范围 |
|---|---|---|
| N. Preguiça, M. Shapiro 等，*A comprehensive study of Convergent and Commutative Replicated Data Types*（INRIA RR-7506, 2011）；*Conflict-free Replicated Data Types*（SSS 2011） | `GCounter`、`PNCounter`、`ORSet` 的状态与合并语义定义 | 语义与术语；实现为本项目独立编写 |
| M. Kleppmann，*Designing Data-Intensive Applications*（O'Reilly, 2017, Ch. 5） | `LWWRegister` 的 `(wall, counter, node)` 全序裁决 | 裁决规则；实现为本项目独立编写 |

`tools/reference_crdt.py` 与 `tools/reference_board.py` 是本项目为差分测试独立编写的第二实现，不是任何第三方项目的移植。

## 第三方依赖与许可证

| 依赖 | 用途 | 许可证 | 核实方式 |
|---|---|---|---|
| `moonbitlang/core` | MoonBit 标准库；`quickcheck` / `bench` 仅用于测试与基准 | Apache-2.0 | `moon view moonbitlang/core` |
| `playwright-core` | 仅开发期浏览器烟测 `tools/web_smoke.cjs`；不进入发布包 | Apache-2.0 | `npm view playwright-core license` |
| Python 3 标准库 | `tools/*.py` 差分、故障注入、覆盖率与证据脚本 | PSF License | 系统自带 |
| `actions/checkout@v4` | GitHub Actions 检出代码 | MIT | GitHub Actions 市场 |

发布包 `moonbit-crdt-0.1.0` 不包含上述开发期工具的代码。

## 仓库内生成物的来源

- `samples/snapshot_v1.txt`、`samples/local_v1.txt`：本仓库代码生成的固定 v1 样例，由测试逐字节复现。
- `samples/releases/0.1.0/`：由通过 `moon add kkkkikun/moonbit-crdt@0.1.0` 从 registry 安装的消费者项目生成，生成过程见同目录 `README.md`。
- `evidence/`：由 `tools/regenerate_evidence.sh` 在本仓库代码上实际运行生成。
- `web/app.js`：由 `tools/build_web.sh` 编译 `cmd/web` 生成，不进入源码归档。

## 本项目许可证

Apache License 2.0，见仓库根目录 `LICENSE` 与 `NOTICE`。
