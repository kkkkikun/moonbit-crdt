# 0.2.0 最终发布集成方案与检查清单（H11）

状态日期：2026-12-21。**本文件只准备最终发布方案与命令，未执行任何推送、PR 合并、Mooncakes 发布、GitHub Release、正式标签创建、部署或外部联系。** 所有远程与发布步骤必须获得负责人明确授权后逐项执行，并保留真实输出。

## 1. 当前 Git 与 PR 事实

只读核查原始输出见 [`docs/H11_RELEASE_BASELINE.log`](H11_RELEASE_BASELINE.log)（核查时上游本地 HEAD `a8aadd4`，下游本地 HEAD `3a94446`）。

| 对象 | 当前指向 | 与上一对象关系 | 说明 |
|---|---|---|---|
| 上游 `origin/main` | `0051b88` | 基线 | 已包含 PR #43；`origin/HEAD -> origin/main` |
| 上游 PR #44 head（`release/0.2.0` / `origin/release/0.2.0`） | `8be999b` | 领先 `origin/main` 6 个提交 | PR #44 **OPEN，非 draft，MERGEABLE**；F00–F03 与 0.2.0 发布文档 |
| 上游 PR #45 head（`origin/feat/f04-growth`） | `9457698` | 直接后继于 `8be999b`，多 8 个提交 | PR #45 **OPEN，draft，MERGEABLE**；F04 历史增长基准、裁剪水位修复与等价性能改动 |
| 上游本地 `feat/f04-growth` | `a8aadd4` | 领先 `origin/feat/f04-growth` 16 个提交 | 在 `9457698` 后追加 F04 之后的 G01–G03、G06、H04–H10 与发布证据；最终 H11 文档提交在此基础上追加 |
| 下游 `origin/main` | `0a3e4be` | 基线 | 下游独立私有仓库 |
| 下游本地 `main` | `3a94446` | 领先 `origin/main` 17 个提交 | R01–R04 实现/证据与 H01–H10；最终 H11 文档提交在此基础上追加 |

祖先关系已实测全部为 YES：

- `origin/main`（`0051b88`）是 `origin/release/0.2.0`（`8be999b`）的祖先；
- `origin/release/0.2.0` 是 `origin/feat/f04-growth`（`9457698`）的祖先；
- `origin/feat/f04-growth` 是本地 `feat/f04-growth` 的祖先。

必须保留的成果清单：

- **PR #44 的 6 个提交**：`acfbd11` 路线重排、`704de30` 宿主认证屏障、`4a4695a` 恢复轨迹、`e4525c9` 生态对照、`d205962` 0.2.0 安装/变更日志、`8be999b` Board 公开字段类型变更记录。
- **PR #45 的 8 个 F04 提交**：`4a93790` 编码/应答优化、`a6bc778` 裁剪水位断档修复、`71d74a2` 增长基准/`trim_history`/墓碑计数、`c820ef0` 9 格矩阵、`a266693` F04 文档、`46ca093` 公开试用材料、`090d868` 解码器原型依据、`9457698` P1 重跑结果。
- **上游本地在 `origin/feat/f04-growth` 后的提交**：`60e9d86`、`f47ac52`、`a1e16e5`、`bee448b`、`6c7d471`、`0bf0827`、`9434dab`、`733e517`、`2446a96`、`35c7ddb`、`7937945`、`d2a9648`、`0fe2f86`、`4e97687`、`7e88e93`（H10 实现）、`a8aadd4`（H10 证据），以及本批 H11 文档提交。
- **下游本地 `origin/main` 后的提交**：R01–R04 与 H01–H09、`3a94446`（H10 候选迁移证据），以及本批 H11 文档提交；当前 `moon.mod` 仍为公开 `kkkkikun/moonbit-crdt@0.1.0`。

**原则**：不重写远端历史，不强制推送，不修改既有公开标签 `v0.1.0` 或 `v0.1.0` pre-release；上游按 **PR #44 → PR #45 → 新 PR（本地最终上游 tip）** 顺序合入 `main`，优先使用 merge commit 保留全部提交；每一步前后核对祖先关系与树差异。下游推送/合并在授权后以 fast-forward 或新 PR 方式执行，并等待远程 CI 全绿。任何比较/合并/发布前先记录 `git ls-remote origin` 与本地 `git status --porcelain`，若远端漂移先停止并核对。

## 2. 发布前检查清单

本地已完成项（2026-12-21）：

- [x] `moon.mod` 版本 `0.2.0` 与发布文档一致；`CHANGELOG.md`、`docs/CANDIDATE.md`、`docs/UPGRADE.md` 保持 0.1.0 已发布 / 0.2.0 未发布候选的区分。
- [x] 上游 `moon check` 通过、`moon test` 101/101（43 unit + 10 property + 48 regression）；一致性门禁与负向自测、provenance selftest 通过。
- [x] 固定提交可复现打包负向回归与空目录安装烟测通过（H10，`docs/H10_REPRODUCIBLE_CANDIDATE.log`）：固定提交 `7e88e93` 为 311 文件、SHA-256 `b5ac6d03862d95a1a06ec2653f8f4ef69c027595a4125efa0050bb9514895658`，`review-untracked.txt` 与脏工作区修改未入包，两个干净克隆字节一致。
- [x] 下游基线 `moon check` 0 warnings/errors、`moon test` 7/7（含固定 0.1.0 样本迁移）；H10 候选包下游复验 7/7 + 上游 101/101（日志 `moonbit-rounds/docs/evidence/h10_candidate_migration.log`，仅候选验证）。
- [x] 整合顺序、PR #44/#45 元数据与全部本地提交已核对（`docs/H11_RELEASE_BASELINE.log`）。

待负责人授权并执行的外部项：

- [ ] 上游推送本地 `feat/f04-growth` 到新远端分支（或授权范围内更新 PR 分支；不 force push），创建并合并最终 PR。
- [ ] 合并 PR #44（先 `gh pr ready 45` 与确认 #45 基线/差异）、合并 PR #45、合并最终 PR；每次核对 `git merge-base --is-ancestor`、`git log`、`git diff` 与干净检出 `moon check`/`moon test` 101/101。
- [ ] 在最终发布提交 `<RELEASE_SHA>` 上重建候选包并复验：`bash tools/candidate_repro_test.sh "$RELEASE_SHA"`、`bash tools/make_candidate.sh --commit "$RELEASE_SHA" --output-dir dist`、`CANDIDATE_COMMIT="$RELEASE_SHA" bash tools/candidate_install_smoke.sh`；记录新 SHA-256、清单与文件数。
- [ ] 下游推送/PR（不 force push），等待远程 GitHub Actions 全绿（含 Node 22、浏览器 5 场景、7 测试数与样本哈希断言）。
- [ ] `moon publish --dry-run` 与 `moon publish` 真正发布 `0.2.0`，记录服务器返回与日志。
- [ ] registry 空目录正式安装验证（仅用 Mooncakes 公开版本，不引用本地路径/候选包）。
- [ ] 归档发布后 0.2.0 快照样本、更新 `upgrade_test` 与文档安装状态，并提交/CI 通过。
- [ ] 创建 `v0.2.0` 正式标签与 GitHub Release，上传并校验附件 SHA-256、清单、发布说明。
- [ ] 下游把 `moon.mod` 从公开 `0.1.0` 升级到公开 `0.2.0`，完成正式升级复验与远程 CI 全绿后再评估勾选 R04。
- [ ] 上游/下游文档改用真实发布日期与结果；保留所有失败记录与原始日志，不删除旧证据。

## 3. 上游整合步骤（只准备，不执行）

```sh
export PATH="$HOME/.moon/bin:$PATH"
cd /home/kikun/Competition/moonbit-crdt

# 3.1 只读基线记录与保护
git status --porcelain
git ls-remote origin > /tmp/h11_ls_remote_before.txt
git branch backup/h11-premerge-local HEAD

# 3.2 核对三段祖先关系与待合入差异
git merge-base --is-ancestor origin/main origin/release/0.2.0
git merge-base --is-ancestor origin/release/0.2.0 origin/feat/f04-growth
git merge-base --is-ancestor origin/feat/f04-growth feat/f04-growth
git log --oneline origin/main..origin/release/0.2.0
git log --oneline origin/release/0.2.0..origin/feat/f04-growth
git log --oneline origin/feat/f04-growth..feat/f04-growth

# 3.3 合并 PR #44（F00–F03 与 0.2.0 发布文档）
gh pr view 44 --json state,isDraft,mergeable,baseRefName,headRefName,headRefOid
gh pr merge 44 --merge

# 3.4 确认 PR #45 仅剩 F04 差异并合并（draft 需先标记 ready）
gh pr ready 45
gh pr view 45 --json state,isDraft,mergeable,baseRefName,headRefName,headRefOid
gh pr merge 45 --merge

# 3.5 以本地最终 tip 推送新分支并创建合并到 main 的最终 PR
#     远端原有分支与公开标签均不改写；不要 force push。
git push -u origin HEAD:refs/heads/release/0.2.0-final
gh pr create --base main --head release/0.2.0-final \
  --title "release(0.2.0): G01–G03 与最终发布加固" \
  --body-file docs/H10_H11_FINAL_REPORT.md
gh pr checks --watch
gh pr merge --merge

# 3.6 合并后核对：三段成果均在 main，工作树干净，全套门禁通过
git fetch origin --prune
git switch main
git pull --ff-only origin main
git merge-base --is-ancestor 8be999b origin/main
git merge-base --is-ancestor 9457698 origin/main
git merge-base --is-ancestor a8aadd4 origin/main
git log --oneline --decorate -20 origin/main
git status --porcelain
moon check
moon test
python3 tools/check_consistency.py
git tag --list 'v0.1.0' --format='%(refname:short) %(objectname)'  # 必须保持原值不变
```

合并每一步后都在干净检出复核；若出现冲突，优先保留双方内容并显式检查差异，不丢弃任何 F04/G01–G03/发布文档成果，不修改 `v0.1.0` 标签。

## 4. 最终候选包构建与复验步骤（发布提交确定后执行）

```sh
export PATH="$HOME/.moon/bin:$PATH"
cd /home/kikun/Competition/moonbit-crdt

RELEASE_SHA="$(git rev-parse origin/main)"
git status --porcelain
bash tools/candidate_repro_test.sh "$RELEASE_SHA"
bash tools/make_candidate.sh --commit "$RELEASE_SHA" --output-dir dist
CANDIDATE_COMMIT="$RELEASE_SHA" bash tools/candidate_install_smoke.sh
(cd dist && sha256sum -c moonbit-crdt-0.2.0-candidate.tar.gz.sha256)

# 在全新目录按 CI 等价流程复核
CLEAN="$(mktemp -d /tmp/moonbit-crdt-release.XXXXXX)"
git clone --no-hardlinks . "$CLEAN/checkout"
git -C "$CLEAN/checkout" checkout --quiet "$RELEASE_SHA"
# 在 $CLEAN/checkout 运行 moon check、moon test（101/101）、一致性/负向自测、
# 故障注入、差分与浏览器 smoke 等 .github/workflows/ci.yml 步骤。
```

必须记录：版本 `0.2.0`、release commit SHA、归档 SHA-256、`.manifest.txt` 文件数/哈希、复现命令与 `candidate_repro_test.sh` 负向断言结果；最终发布归档必须基于 release commit 生成，而不是基于 H10 实现提交 `7e88e93` 的旧归档（旧归档只作为 H10 证据保留）。

## 5. 发布前检查、Mooncakes 发布命令与正式安装验证（只准备，不执行）

```sh
export PATH="$HOME/.moon/bin:$PATH"
cd /home/kikun/Competition/moonbit-crdt

# 5.1 发布前本地门禁（均须在最终提交上通过）
moon version --all
moon check
moon test                             # 101/101
python3 tools/check_consistency.py
python3 tools/consistency_selftest.py
python3 tools/provenance.py --selftest
git status --porcelain                # 必须为空

# 5.2 打包干跑（不创建版本；预期服务器 202）
moon publish --dry-run 2>&1 | tee docs/H11_PUBLISH_DRYRUN.log

# 5.3 正式发布（仅负责人授权后执行；token/登录信息不得写入仓库或日志）
moon login                            # 如当前环境尚未登录
moon publish 2>&1 | tee docs/H11_PUBLISH.log

# 5.4 在全新空目录用 registry 公开 0.2.0 做正式安装验证
VERIFY="$(mktemp -d /tmp/moonbit-crdt-registry-0.2.0.XXXXXX)"
cd "$VERIFY"
cat > moon.mod <<'EOF'
name = "kkkkikun/registry-consumer"

version = "0.1.0"

license = "Apache-2.0"
EOF
moon add kkkkikun/moonbit-crdt@0.2.0   # 仅从 Mooncakes registry 解析并更新 moon.mod
grep -n 'kkkkikun/moonbit-crdt@0.2.0' moon.mod
cat > moon.pkg <<'EOF'
import {
  "kkkkikun/moonbit-crdt",
}

pkgtype(kind: "executable")
EOF
cat > main.mbt <<'EOF'
///|
fn main {
  let a = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("registry-demo"),
    @moonbit-crdt.ReplicaIdentity::new("A", 0L),
  )
  let b = @moonbit-crdt.Session::start(
    @moonbit-crdt.Board::new("registry-demo"),
    @moonbit-crdt.ReplicaIdentity::new("B", 0L),
  )
  let id = a.create_card("Registry", "todo")
  let _ = b.receive_snapshot(a.export_snapshot())
  let _ = a.rename_card(id, "Registry v2")
  let _ = b.add_tag(id, "formal")
  let _ = a.receive_snapshot(b.export_snapshot())
  let _ = b.receive_snapshot(a.export_snapshot())
  println(a.view().render())
  println(b.view().render())
  println("snapshots equal: " + (a.export_snapshot() == b.export_snapshot()).to_string())
}
EOF
moon tree                              # 必须解析到 registry kkkkikun/moonbit-crdt@0.2.0，非本地候选
moon run . 2>&1 | tee "$VERIFY/registry_run.log"
# 预期：
# todo	A@1	Registry v2	formal
# todo	A@1	Registry v2	formal
# snapshots equal: true
```

发布后还需在授权下提交上游发布收尾改动（单独 PR，等待 CI 全绿）：

1. 用真实公开 0.2.0 生成并归档 `samples/releases/0.2.0/` 快照/记录及说明，将断言接入现有 `upgrade_test`（保持测试数锚点 101/101 不变）；保存生成命令与日志。
2. 将 `CHANGELOG.md` 的 0.2.0 状态与日期、`README.md` / `docs/QUICKSTART.md` / `docs/TRIAL.md` 的安装命令从“当前已发布 0.1.0、0.2.0 待发布”更新为已发布 `0.2.0`；`docs/UPGRADE.md` 更新真实发布与快照样本结果；保留 0.1.0 处理/兼容记录。
3. 重新运行干净检出全套 CI，记录发布版本 registry 安装日志、CI 结果与新指纹（如代码证据变化则按门禁重新生成）。

## 6. GitHub Release 附件清单（只准备，不执行）

- 正式标签：在最终发布提交 `<RELEASE_SHA>` 上创建附注标签 `v0.2.0`；不得修改或重建既有公开标签 `v0.1.0`。
- Release 标题：`v0.2.0 — 离线恢复、跨设备同步与历史压缩`
- Release 说明：使用 [`docs/RELEASE_NOTES_0.2.0.md`](RELEASE_NOTES_0.2.0.md)（执行前从占位处填入真实日期与最终提交/哈希）。
- 必须上传的附件（与最终发布提交构建一致）：
  1. `dist/moonbit-crdt-0.2.0-candidate.tar.gz`（固定提交源码归档）
  2. `dist/moonbit-crdt-0.2.0-candidate.tar.gz.sha256`（归档 SHA-256 校验和）
  3. `dist/moonbit-crdt-0.2.0-candidate.manifest.txt`（逐文件 SHA-256 清单）
- 可选附件：`docs/RELEASE_NOTES_0.2.0.md`（若 Release 正文已完整引用可省略）。
- GitHub 自动生成的 Source code 压缩包不是可复现打包契约；对外校验以显式 tar.gz + `.sha256` + `.manifest.txt` 为准。

```sh
# 仅负责人授权后执行；先确认 v0.1.0 未改动
git tag -a v0.2.0 -m "moonbit-crdt 0.2.0" "$RELEASE_SHA"
git push origin v0.2.0
gh release create v0.2.0 \
  dist/moonbit-crdt-0.2.0-candidate.tar.gz \
  dist/moonbit-crdt-0.2.0-candidate.tar.gz.sha256 \
  dist/moonbit-crdt-0.2.0-candidate.manifest.txt \
  --title "v0.2.0 — 离线恢复、跨设备同步与历史压缩" \
  --notes-file docs/RELEASE_NOTES_0.2.0.md

# 上传后下载校验（在空目录）
gh release download v0.2.0 --pattern 'moonbit-crdt-0.2.0-candidate*'
sha256sum -c moonbit-crdt-0.2.0-candidate.tar.gz.sha256
```

## 7. 下游正式升级复验步骤（上游真正发布后执行；当前只准备）

候选验证与正式升级严格分开；在下游获得授权完成公开 0.2.0 升级复验前，`moon.mod` 保持 `kkkkikun/moonbit-crdt@0.1.0`，R04 保持未勾选。正式步骤：

```sh
export PATH="$HOME/.moon/bin:$PATH"
cd /home/kikun/Competition/moonbit-rounds

# 7.1 确认上游公开 0.2.0 已可由 registry 安装（见 §5.4），并创建独立升级分支/提交
git switch -c release/formal-0.2.0
# 将 moon.mod 的 import 从 kkkkikun/moonbit-crdt@0.1.0 改为 @0.2.0（仅公开包，不走本地路径）
moon tree                              # 必须解析到 Mooncakes 公开 0.2.0，不是 workspace 候选
moon check                             # 0 warnings / 0 errors
moon test                              # 7/7，含 upgrade_migration_test.mbt 固定 0.1.0 样本迁移
(cd samples/upgrade/0.1.0 && sha256sum -c SHA256SUMS)
bash tools/build_web.sh                # 记录 web/rounds_core.js SHA-256
bash tools/make_samples.sh             # 记录 samples/*.rounds SHA-256
node tools/browser_test.cjs --screenshots docs/screenshots \
  # 必须通过 [r02]/[r03]/[h01]/[h02]/[h06] 共 5 个场景
```

通过后再执行（均需授权并保留输出）：

1. 记录正式升级日志到 `docs/evidence/`（例如 `h11_formal_upgrade_build.log`、`h11_formal_upgrade_browser.log`），更新 `docs/UPGRADE.md` 的 FORMAL 表与状态、`PLAN.md`、`docs/ACCEPTANCE.md`、`README.md` 中“0.2.0 未发布/升级待办”表述；如实写发布日期、版本解析来源、测试 7/7、构建/样本哈希和浏览器 5 场景结果。
2. 只有以下条件全部满足时才可勾选 R04：远程 GitHub Actions 在推送后全绿、仓库依赖为公开 0.2.0、下游 7/7 与固定 0.1.0 样本迁移通过、构建/样本/浏览器 5 场景通过、日志已归档。任一项失败则保留失败轨迹与未勾选状态。
3. 推送/PR 合并下游后等待远程 CI 全绿；如需要，随后再补一次发布后 0.2.0 生成样本的长期测试（保持 CI 测试计数断言一致）。

## 8. 外部操作等待清单

以下动作本轮**均未执行**：上游推送、PR #44/#45/最终 PR 合并、下游推送/PR、`moon publish --dry-run`/`moon publish`、registry 正式安装验证、`v0.2.0` 标签、GitHub Release、发布后快照归档、下游正式 0.2.0 升级、R04 勾选、B06 邀请或任何外部联系。G04/G05 按规划者要求暂缓，本轮未启动。
