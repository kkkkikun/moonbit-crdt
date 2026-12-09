# 贡献与开发流程

本仓库以**可验证的小步**推进：每个任务对应 Issue，每个 Issue 拆成若干 PR，每个 PR 带测试与证据。

## 流程

1. 从 [docs/ROADMAP.md](docs/ROADMAP.md) 第六节或 milestone 中认领一个 Issue。
2. 建分支，按 [AGENTS.md](AGENTS.md) 的提交规范提交；提交消息末尾写 `Task: <编号>`。
3. 开 PR，填写模板：变更、用户可见结果、验证、兼容性影响、关联 Issue。
4. CI 必须全绿（check / build / test / bench / 差分 / 故障注入）。
5. 合并后更新 `docs/TASKS.md` 的勾选与验收记录，必要时更新 `CHANGELOG.md` 与 `docs/DEVLOG.md`。

## 质量要求

- 测试必须同时断言**具体用户数据**与**最终收敛**；只比较收敛会漏掉“两端一起丢编辑”。
- 改动同步、快照或历史语义时，必须补一条能捕获该缺陷的测试（参考 `tools/sync_fault_injection.py`）。
- 测量输入变化时重生成证据：`bash tools/regenerate_evidence.sh`，并同步 README 基准数。
- 协议或格式变更先开 RFC Issue，写清兼容性影响。

## 发布

- 每月一个可运行版本；发布前在 `CHANGELOG.md` 写清新增、验证与已知限制。
- registry 发布后归档该版本的快照样本到 `samples/releases/<version>/`，并在 `upgrade_test.mbt` 中覆盖。

## 行为准则

- 不为提交数量拆分提交；每个提交必须对应可验证的行为变化。
- AI 可用于生成代码、测试与文档，但提交者必须理解并能解释目标、路径与质量边界。
