# 开发日志

按时间记录“做了什么、验证了什么、下一步是什么”。验收细节仍在 `docs/TASKS.md`。

## 2026-12-09

- **发布 `0.1.0`**：mooncakes.io registry + GitHub pre-release；空目录消费者 `moon add` 实测运行输出 `3`。
- **D01 完成**：用 registry 安装的 0.1.0 生成真实快照，归档到 `samples/releases/0.1.0/`，接入 `upgrade_test.mbt`（61/61）。
- **合规材料**：`docs/PROPOSAL.md`（已通过初审的申报书存档）、`docs/PROPOSAL_ALIGNMENT.md`、`docs/PROVENANCE.md`、`docs/ECOSYSTEM.md`；CI 增加 wasm-gc / JS / native 构建与检查；`.mailmap` 统一提交身份。
- **方向确认**：参赛方向为“新项目申报-参与季度评选”；三分钟录像降级为可选展示材料。
- **主线确定**：不做“又一个 CRDT 库”，改为“长期离线仍可靠的同步引擎 + 跨设备传输 + 参考应用”。本赛季度四个 Sprint 见 `docs/ROADMAP.md` 第六节。
- **路线落地**：GitHub milestone `0.2.0` / `0.3.0` / `1.0`，Issues #5–#22 覆盖 S1–S4，每个 Issue 内含可观察验收与建议 PR 拆分；新增 `CONTRIBUTING.md` 与 Issue/PR 模板。

## 下一步

- S1：浏览器接入库的增量同步。
- 外部输入：两位开发者试用（B06）、规划者确认年度优化范围。
