# 参赛候选（B05）

状态日期：2026-12-09。发布版本定为 `0.1.0`；发布准备已完成，**实际发布、录像与外部试用仍以 §1 状态表为准**。

## 1. 本地完成与实际公开状态

| 项目 | 本地状态 | 实际公开状态 | 证据 |
|---|---|---|---|
| 候选源码包 | 已完成：`bash tools/make_candidate.sh` 生成 `dist/moonbit-crdt-0.1.0-candidate.tar.gz` + `.sha256` | 未上传 | 最近运行 SHA-256 `b5e807ea…`（重新打包会变，以同目录 `.sha256` 为准） |
| 空目录安装 | 已完成：`bash tools/candidate_install_smoke.sh` | 不适用（本地） | 解压、校验、独立消费者输出 `todo	A@1	Candidate v2	trial` 与 `snapshots equal: true`；包内 `cmd/trace` 重放固定样例 |
| 中文快速入门 | 已完成：[QUICKSTART.md](QUICKSTART.md) | 随仓库公开 | 命令均在本机执行过 |
| 双端演示入口 | 已完成：CLI（`cmd/main`、`cmd/board`、`cmd/trace`）与浏览器（`web/`） | 随仓库公开 | 见 §3；浏览器验收脚本见 §5 |
| 三分钟录像 | 脚本与旁白已完成（[DEMO_SCRIPT.md](DEMO_SCRIPT.md)） | **未录制**：需要负责人实际录屏并观看 | 录制后把文件/链接填到此处 |
| 限制说明 | 已完成：§4 | 随仓库公开 | — |
| 外部试用 | 材料已完成（[TRIAL.md](TRIAL.md)） | **未开始**：需要负责人邀请两位开发者（B06） | 反馈到达后在此记录 |
| registry 发布 / 赛事提交 | 0.1.0 发布准备完成：元数据、安装文档与首版说明已就绪 | **未发布、未提交**：等待推送与发布操作 | `moon package --list` 不再警告缺少 `repository`；dry-run 待登录后执行 |

## 2. 候选包安装（空目录）

```sh
bash tools/make_candidate.sh
# dist/moonbit-crdt-0.1.0-candidate.tar.gz (+ .sha256)

# 一键验证：空目录解压 + 校验 + 独立消费者 + 包内 CLI
bash tools/candidate_install_smoke.sh
```

候选包是源码归档，不是 registry 包。外部项目在 `moon.work` 中把解压目录和消费者模块并列为成员，`moon.mod` 写 `"kkkkikun/moonbit-crdt@0.1.0"`；workspace 会从本地目录解析，而不是 mooncakes.io。registry 发布后可直接 `moon add kkkkikun/moonbit-crdt`（尚未发生）。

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

浏览器页面包含 Add / Rename / Move、`transport online` 开关、Sync now，以及底部的轨迹下载与预期视图。IndexedDB 单事务保存文档与时钟；断线、重启、重复/迟到消息的收敛由 `tools/web_smoke.cjs` 自动验收。

## 4. 限制

- 包未发布到 registry；外部接入需要 workspace（或等发布）。
- 浏览器传输只在同一浏览器进程内通过 BroadcastChannel 交换全量快照；浏览器尚未接入库的增量同步（库已提供，见 QUICKSTART §8），跨设备传输未实现。
- 列内顺序固定按 `(列名, 卡片 ID)`；没有拖拽精确排序。
- 快照为全量状态；长期离线历史增长尚未压缩（D 阶段评估）。
- 轨迹下载是演示内置的双副本场景，不是任意点击序列的自动录制。
- 浏览器自动化使用本机 Chrome headless + WSL 静态服务；CI 不运行浏览器。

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
NODE_PATH=<playwright-core> node tools/web_smoke.cjs http://localhost:8765 "<chrome>"
```

最近实测：61/61 测试；同步故障注入 2/2 缺陷被对应测试捕获；200 例轨迹差分 0 不一致；候选包安装烟测通过；浏览器烟测输出 `[ok] web smoke`、`[ok] transport smoke`、`[ok] trace smoke`；C02 增量同步单卡回复 338 B/应用 66 µs（`docs/BASELINE.md`）；D01 本地升级矩阵通过（`docs/UPGRADE.md`）。录屏与外部试用尚未发生，不能记作已完成。
