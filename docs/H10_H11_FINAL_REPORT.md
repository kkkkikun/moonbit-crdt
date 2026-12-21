# H10–H11 最终验收报告（2026-12-21）

## 范围与状态

本轮只执行 **H10（基于固定 Git 提交的可复现候选打包）** 与 **H11（0.2.0 最终发布集成方案准备）**，未启动 G04、G05 或任何新增产品功能。**所有涉及远程/正式的操作均未执行**：未推送、未合并 PR、未发布 Mooncakes、未部署、未创建 `v0.2.0` 标签、未创建 GitHub Release、未修改既有 `v0.1.0` 标签、未联系外部人员。

- **H10：实现与本地验收完成**（上游提交 `7e88e93`；H10 文档/证据 `a8aadd4`；下游 H10 候选验证证据 `3a94446`）。
- **H11：本地可准备的发布集成方案完成**（本报告与 `docs/RELEASE_0.2.0_CHECKLIST.md`、`docs/RELEASE_NOTES_0.2.0.md`、`docs/H11_RELEASE_BASELINE.log` 所在提交）；正式发布与整合仍待负责人授权后按清单执行。

## H10 实现与证据

上游 `tools/make_candidate.sh` 从 `git ls-files --cached --others --exclude-standard` 改为要求显式 `--commit <commit-sha|HEAD>`（省略时退出码 2 并报错），仅通过 `git ls-tree -r -z --full-tree` 与 `git cat-file --batch` 读取该提交的跟踪 blob，因此未提交工作区修改、未跟踪文件与构建产物都不会进入归档。

固定归档契约：

- 成员路径按排序后的提交文件列表写入 `moonbit-crdt-0.2.0-candidate/<path>`；
- tar 元数据固定 mtime `315532800`（1980-01-01T00:00:00Z）、uid/gid `0`、空用户名/组名、文件模式取自 Git 树（`0644`/`0755`）；
- gzip 头 mtime 固定为 0、无文件名、压缩级 9；
- 输出 `dist/moonbit-crdt-0.2.0-candidate.tar.gz`、`.tar.gz.sha256` 与 `.manifest.txt`（逐文件 SHA-256）；
- stderr 打印版本号、commit SHA、归档路径、压缩包 SHA-256、清单路径、文件数与复现命令；stdout 保持归档绝对路径供现有调用方使用。

新增负向回归 `tools/candidate_repro_test.sh`：在两个临时克隆中构建同一提交，其中一个克隆加入未跟踪文件 `review-untracked.txt` 并修改已跟踪 `README.md`；断言两者均未进入归档、归档内 README 与提交对象一致、两个干净目录生成的归档字节一致且 SHA-256 相同、清单与 tar/提交树元数据完全匹配。CI 增加 `fetch-depth: 0` 与该负向回归步骤；`candidate_install_smoke.sh` 保留并接受 `CANDIDATE_COMMIT`/位置参数，继续覆盖空目录解压、校验、独立消费者与包内 `cmd/trace`。

H10 实测（固定提交 `7e88e930b78f6871428be0b50f32dad2a8755eed`，版本 `0.2.0`）：

- 归档 SHA-256 `b5ac6d03862d95a1a06ec2653f8f4ef69c027595a4125efa0050bb9514895658`，文件数 **311**；
- tar mtime 集合 `[315532800]`、uid/gid `[(0, 0)]`、uname/gname `[('', '')]`、模式 `['0o644', '0o755']`、`tar_sorted: True`、`gzip_mtime: 0`、`has_review_untracked: False`；
- 省略 `--commit` 退出码 **2**；`candidate_install_smoke.sh` 输出两副本 `todo	A@1	Candidate v2	trial` 与 `snapshots equal: true`，并回放包内 `cmd/trace`；
- 下游自有 `moonbit-rounds` 用该候选包完成 `candidate_upgrade_check.sh` 复验：固定 0.1.0 样本校验通过、`moon tree` 解析本地候选 `0.2.0`、下游 7/7 + 上游 101/101、JS 构建哈希 `38f63b01f76c75968ad8b190c25d6d7efbeaa88c8fa9d887cb5ade26a645320b`，脚本首尾明确标注候选验证而非正式升级（日志 `moonbit-rounds/docs/evidence/h10_candidate_migration.log`；下游 `moon.mod` 保持公开 `@0.1.0`，R04 不勾选）。

原始输出见上游 [`docs/H10_REPRODUCIBLE_CANDIDATE.log`](H10_REPRODUCIBLE_CANDIDATE.log)；文档已同步更新 `README.md`、`docs/CANDIDATE.md`、`docs/QUICKSTART.md`、`docs/TRIAL.md`、`docs/TASKS.md`。

## H11 最终发布集成方案

重新读取的实际 Git/PR 关系（只读原始输出 [`docs/H11_RELEASE_BASELINE.log`](H11_RELEASE_BASELINE.log)）：

- 上游 `origin/main` = `0051b88`；PR #44（OPEN、非 draft、MERGEABLE）head `release/0.2.0@8be999b` 领先 `origin/main` 6 个提交；PR #45（OPEN、draft、MERGEABLE）head `origin/feat/f04-growth@9457698` 直接后继于 `8be999b`、多 8 个 F04 提交；本地 `feat/f04-growth@a8aadd4` 领先 `origin/feat/f04-growth` 16 个提交（H10 实现与证据在内），合计领先 `origin/main` 30 个提交；三段祖先关系均为 YES。
- 下游 `origin/main` = `0a3e4be`；本地 `main@3a94446` 领先 17 个提交（R01–R04、H01–H10）；`moon.mod` 仍依赖公开 `0.1.0`。
- 安全整合顺序已明确：**PR #44 → PR #45（先 ready）→ 以本地最终 tip 推送新分支创建最终 PR**，保留全部 F00–F03、F04、G01–G03、G06、H04–H11 与证据提交；不重写远端历史、不强制推送、不改 `v0.1.0` 标签；每一步核对祖先关系、差异与 `moon check`/`moon test` 101/101。

已准备材料（均只准备、未执行远程动作）：

- [`docs/RELEASE_0.2.0_CHECKLIST.md`](RELEASE_0.2.0_CHECKLIST.md)：Git/PR 事实与成果清单、发布前检查清单、合并步骤、最终提交候选包构建与复验、Mooncakes `moon login`/`moon publish --dry-run`/`moon publish` 命令、空目录 registry 正式安装验证、发布后快照归档与文档更新、GitHub Release 标签/附件清单与上传后校验、下游正式 0.2.0 升级复验步骤、R04 勾选条件与等待授权的外部操作清单。
- [`docs/RELEASE_NOTES_0.2.0.md`](RELEASE_NOTES_0.2.0.md)：0.2.0 发布说明准备稿（明确未发布状态、安装命令、亮点、验证摘要、已知限制与归档复现方式）。
- `docs/CANDIDATE.md` 已补充 H10/H11 说明与最终方案链接。

## 本轮本地复核结果

- 上游：`moon check` 通过；`moon test` **101/101**（43 unit + 10 property + 48 regression，`Total tests: 101, passed: 101, failed: 0.`）；`python3 tools/check_consistency.py` 通过（测试数锚点 101 与 README 一致）；`python3 tools/consistency_selftest.py` 全部符合预期；`python3 tools/provenance.py --selftest` 通过（63 files，指纹 `d67e3e1c06221d6ae5533fee998bf5691528e55d32ad40360b56f86666ea2074`）；H10 可复现负向回归与空目录安装烟测通过（见上）；H11 本地复核原始输出 `docs/H11_LOCAL_CHECKS.log`。
- 下游：`moon check` 通过；`moon test` **7/7**（含固定 0.1.0 样本迁移）；固定 `0.1.0` 样本 `sha256sum -c SHA256SUMS` 两项 `OK`；H10 候选迁移复验日志已归档；H11 基线复核输出 `moonbit-rounds/docs/evidence/h11_baseline_checks.log`；依然严格区分候选与正式，R04 不勾选。

## 提交与交接

- 上游 H10 实现：`7e88e93` `fix(candidate): 基于固定提交生成可复现候选包`（Task: H10）。
- 上游 H10 文档/证据：`a8aadd4` `docs(candidate): 记录 H10 固定提交可复现打包证据与用法`（Task: H10）。
- 下游 H10 证据：`3a94446` `test(upgrade): 用 H10 固定提交候选包复验跨版本迁移`（Task: H10）。
- 上游 H11 文档/报告与下游 H11 文档分别以独立提交记录，提交末尾带 `Task: H11`。
- 交回高级规划者验收 H10–H11。下一步全部依赖负责人授权：按 `docs/RELEASE_0.2.0_CHECKLIST.md` 依次进行 PR 合并与推送、在最终发布提交重建/复验候选包、下游远程 CI、`moon publish`、registry 正式安装验证、发布后快照归档、`v0.2.0` GitHub Release、下游正式 0.2.0 升级与 R04 评估；B06 邀请与 G04/G05 仍待确认。任何候选验证结果都不会被表述为正式升级完成。
