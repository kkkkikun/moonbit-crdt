# 参赛候选（B05）

状态日期：2026-12-21。`0.1.0` 已发布到 MoonBit registry 与 GitHub pre-release；`0.2.0` 候选已包含 G01–G03（v2 删除元数据、解码器优化、v2 独立参考模型）并完成发布前本地校验，**尚未发布**，发布动作待负责人确认。参赛方向为**新项目申报-参与季度评选**（已通过报名初审）；三分钟录像已由负责人降级为可选展示材料。

## 1. 本地完成与实际公开状态

| 项目 | 本地状态 | 实际公开状态 | 证据 |
|---|---|---|---|
| 候选源码包 | 已完成：`bash tools/make_candidate.sh` 生成 `dist/moonbit-crdt-0.2.0-candidate.tar.gz` + `.sha256` | 未上传 | H08 按 tracked tree 重建并核对包内文件与 HEAD 一致；最终 SHA-256 以 `dist/moonbit-crdt-0.2.0-candidate.tar.gz.sha256` 与 `docs/H08_RELEASE_BASELINE.log` 为准（包内不内嵌最终哈希；H05 旧基线 `9da5c51d…` 保留在 `docs/H05_CANDIDATE_SMOKE.log`） |
| 空目录安装 | 已完成：`bash tools/candidate_install_smoke.sh` | 不适用（本地） | 0.2.0 候选包（含 G01–G03）：解压、校验、独立消费者与包内 `cmd/trace` 均通过（H08 重建后复核） |
| 中文快速入门 | 已完成：[QUICKSTART.md](QUICKSTART.md) | 随仓库公开 | 命令均在本机执行过 |
| 双端演示入口 | 已完成：CLI（`cmd/main`、`cmd/board`、`cmd/trace`、`cmd/sync`）与浏览器（`web/`，含 `?relay=` 跨设备） | 随仓库公开 | 见 §3；浏览器验收脚本见 §5 |
| 三分钟录像 | 脚本与旁白已完成（[DEMO_SCRIPT.md](DEMO_SCRIPT.md)） | **已降级为可选展示材料**（负责人决定，非验收要求） | 需要时按脚本录制 |
| 限制说明 | 已完成：§4 | 随仓库公开 | — |
| 外部试用 | 材料已完成（[TRIAL.md](TRIAL.md)，含 §6.1 公开征集草稿与试用报告 issue 模板） | **未开始**：负责人直接邀请，或按 TRIAL §6.1 公开征集（B06） | 反馈到达后在此记录 |
| registry 发布 | 0.2.0 候选就绪（`moon.mod` = 0.2.0） | **0.1.0 已发布**（2026-12-09）；0.2.0 待发布 | https://mooncakes.io/docs/kkkkikun/moonbit-crdt；0.1.0 消费者 `moon add` 实测运行输出 `3` |
| GitHub Release | 0.2.0 候选包已打包 | **v0.1.0 pre-release 已公开**；v0.2.0 待发布 | 0.1.0 附件 SHA-256 `f11ba1c4…`；https://github.com/kkkkikun/moonbit-crdt/releases/tag/v0.1.0 |
| 赛事报名 | 已提交申报书 | **已通过报名初审**（新项目申报-参与季度评选） | [PROPOSAL.md](PROPOSAL.md)；组委会初审通过邮件 |

## 2. 候选包安装（空目录）

```sh
bash tools/make_candidate.sh
# dist/moonbit-crdt-0.2.0-candidate.tar.gz (+ .sha256)

# 一键验证：空目录解压 + 校验 + 独立消费者 + 包内 CLI
bash tools/candidate_install_smoke.sh
```

候选包是源码归档，用于离线或固定源码验证；常规外部项目现在可以直接从 registry 安装（当前已发布版本 0.1.0）：

```sh
moon add kkkkikun/moonbit-crdt@0.1.0
```

registry 不可达时，再在 `moon.work` 中把解压目录和消费者模块并列为成员；workspace 会从本地目录解析。0.1.0 的 registry 空目录安装已实测（消费者运行输出 `3`）；0.2.0 发布后同一条命令改用 `@0.2.0`。

## 3. 双端演示入口

CLI：

```sh
moon run cmd/main     # 四个原语
moon run cmd/board    # 离线看板：编辑、保存、重启、交换快照
moon run cmd/trace    # 下载格式的轨迹重放（B04）
```

浏览器：

```sh
bash tools/build_web.sh
python3 -m http.server 8765 --directory web
# http://localhost:8765/?writer=demo-a
# 两端同步：再加 ?sync=1，两个隔离配置分别用 demo-a / demo-b
```

浏览器页面包含 Add / Rename / Move、`transport online` 开关、Sync now，以及底部的轨迹下载与预期视图。IndexedDB 单事务保存文档、per-writer 进度与保留变更日志（重启后同步继续增量，不退回全量）；断线、重启、重复/迟到消息的收敛与增量路径由 `tools/web_smoke.cjs` 自动验收。

## 4. 限制

- 0.1.0 已发布到 registry，0.2.0 候选就绪待发布；registry 不可达时仍可用 workspace。
- 浏览器传输在同一浏览器进程内通过 BroadcastChannel 交换增量同步消息（已接入库的增量同步并把变更日志与记录同事务持久化，见 QUICKSTART §8）；跨设备传输经 relay 已实现并验收（浏览器 `?relay=ws://…` 或 CLI + 浏览器两个副本断线期间各编辑一卡、重连后收敛，见 QUICKSTART §9–§10 与 `tools/cross_device_smoke.cjs`），尚未经真人试用。
- 列内顺序固定按 `(列名, 卡片 ID)`；没有拖拽精确排序。
- 历史压缩是宿主职责（S3）：只有认证屏障覆盖的墓碑与自有历史会被回收，屏障未满足时 `Session::compact` 整体拒绝；旧式 v1 墓碑永不回收（`docs/HISTORY_COMPACTION_RFC.md`）。
- 轨迹下载是演示内置的双副本场景，不是任意点击序列的自动录制。
- 浏览器自动化在 CI（ubuntu-latest + headless google-chrome + `playwright-core`）及本机 Windows Chrome + WSL 静态服务下运行 `tools/web_smoke.cjs`。

## 5. 候选自检清单（本地已运行）

```sh
moon check && moon test
python3 tools/check_consistency.py
python3 tools/consistency_selftest.py
python3 tools/provenance.py --selftest
moon run cmd/main && moon run cmd/board && moon run cmd/trace
python3 tools/fuzz_diff.py --cases 300 --seed 20261124 --moon-cmd "moon run cmd/replay --"
python3 tools/trace_diff.py --cases 200 --seed 20261124 --moon-cmd "moon run cmd/trace --"
bash tools/consumer_smoke.sh
bash tools/candidate_install_smoke.sh
python3 tools/sync_fault_injection.py
python3 tools/compaction_fault_injection.py
NODE_PATH=<playwright-core> node tools/web_smoke.cjs http://localhost:8765 "<chrome>"
```

最近实测（2026-12-21，当前分支干净副本）：`moon check` 通过、`moon test` 101/101；relay 12/12；SDK 6/6；同步故障注入 3/3、压缩故障注入 2/2、v2 故障注入 3/3 均检出并恢复；1200 例原语差分、30 例轨迹、4 条 v2 固定反例与 12 例 v2 种子差分 0 不一致；1000 步增长烟测通过；候选包安装烟测通过（0.2.0 候选，H08 重建后复核）；`moon publish --dry-run` 通过（打包校验成功、服务器 202，未创建版本）；`registry` 当前仍只可安装 `0.1.0`（`moon add kkkkikun/moonbit-crdt@0.2.0` 返回无此版本）；下游自有产品 `moonbit-rounds` 已完成固定 `0.1.0` 样本与 `0.2.0` 候选迁移验证 7/7，正式发布后的 registry 升级复验仍待办。完整洁净 CI 日志见 `docs/H04_CLEAN_CI.log`、`docs/H09_CLEAN_CI.log`；浏览器 smoke 见 `docs/H09_BROWSER_SMOKE.log`；H08 发布基线核对见 `docs/H08_RELEASE_BASELINE.log`。

## 6. 发布基线（H08，2026-12-21）

- **提交关系**：本地 `main` 为 `5c0da44`，`origin/main` 为 #43 的 `0051b88`（`main` 的直接后继）。PR #44 的 `release/0.2.0`（`8be999b`）以 `origin/main` 为基线、包含 #43 与 6 个 F00–F03/发布文档提交；PR #45 的 `origin/feat/f04-growth`（`9457698`）是 `8be999b` 的直接后继、多出 8 个 F04 提交。本地 `feat/f04-growth`（`d2a9648`）在 `9457698` 后又包含 12 个提交（G01–G03、证据与 H04/H05），合计领先 `release/0.2.0` 20 个提交，尚不在远端 PR 中。
- **安全合并顺序**：先合并 PR #44（F00–F03 与 0.2.0 发布文档），再合并 PR #45（F04，仅剩 F04 差异），最后以新 PR 合入本地 `feat/f04-growth` 的 G01–G03 与发布基线提交；既有公开标签 `v0.1.0` 与远端历史不改写、不强制推送；本批未执行任何合并、推送或发布。
- **一致性**：`moon.mod` 版本保持 `0.2.0`（候选源码）；候选包由 `tools/make_candidate.sh` 按受版本控制的完整树重建（含 LICENSE/NOTICE、sdk、ecosystem 等），`README`/`QUICKSTART`/`TRIAL` 如实区分已发布 `0.1.0` 与未发布 `0.2.0` 候选；`CHANGELOG`、`docs/UPGRADE.md` 与本文件的测试数统一为 101/101，下游迁移数统一为 7/7。
