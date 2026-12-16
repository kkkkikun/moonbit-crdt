# 三分钟演示脚本（B05）

状态：脚本与旁白已完成。负责人已将录像降级为**可选展示材料**（赛事章程与初审通知均未要求视频）；需要时录制并把文件路径或链接补到 `CANDIDATE.md`。

## 录制前

- 分辨率 1280×720 或更高，终端字号保证命令与输出可读。
- 使用干净的候选包目录（`bash tools/candidate_install_smoke.sh` 的临时目录，或解压 `dist/moonbit-crdt-0.1.0-candidate.tar.gz`）。
- 不展示 registry token、个人路径、浏览器书签；终端提示符可简化为 `$`。
- 先跑一遍全部命令，确认输出与下面的“预期画面”一致，再开始录。

## 分镜与旁白

| 时间 | 画面 | 命令 / 操作 | 预期画面 | 旁白要点 |
|---|---|---|---|---|
| 0:00–0:20 | 标题页 | — | `moonbit-crdt：离线优先的协作看板` | 两句话：CRDT 合并、重启与断线后仍保住编辑；今天演示 CLI 与浏览器两端。 |
| 0:20–0:55 | 终端 | `moon run cmd/board` | 两个副本先离线编辑，再交换全量快照；两次 `snapshots equal: true`；重启后卡片 ID 不重复（`A@1`、`A@4` 等）。 | 讲清“离线编辑、重启、交换”三步，指出同一份 `Session` 代码也被浏览器使用。 |
| 0:55–1:25 | 浏览器两个窗口 | `bash tools/build_web.sh`；`python3 -m http.server 8765 --directory web`；打开 `?writer=demo-a&sync=1` 与 `?writer=demo-b&sync=1` | 两端各自 Add 后互相同步；取消 `transport online`，各加一张（另一侧不变）；重新勾选或刷新后收敛；刷新后 writer 与卡片保留。 | 强调 IndexedDB 单事务保存文档+时钟+进度+变更日志；断线期间编辑不丢，重连用增量握手收敛，重启后仍走增量。 |
| 1:25–1:55 | 浏览器 + 终端 | 点击 `Download operations & delivery trace`；把下载文件交给 CLI；`python3 tools/reference_board.py --trace <文件>` | 页面预期视图、`moon run cmd/trace -- "$(cat <文件>)"`、Python 输出逐字节相同。 | 同一轨迹三方一致：浏览器、MoonBit CLI、独立 Python 模型；失败会打印种子与最小案例。 |
| 1:55–2:25 | 浏览器 + 终端 | 点击 `Download recovery trace`；`moon run cmd/trace -- "$(cat samples/trace_recovery_v2.txt)"`；把其中一条 `expect-card` 的标题改错后重跑 | 下载文件与固定样本一致；回放打印 `trace moonboard-trace-v2`、`certify A A:3 B:2`、`sync R A fallback=1 reason=regression dropped=1 barrier=A:3 B:2`，最终字段 `done B@2 Y2`；改错后输出 `error … expect-card-mismatch` 且命令退出 1。 | 恢复的每一项都可解释：版本、认证水位、回退原因、丢弃计数、最终字段；第三方改一个预期值就会失败。 |
| 2:25–2:50 | 终端 | `moon test`；`python3 tools/check_consistency.py`；`moon run cmd/certify` | 86 个测试通过；门禁输出 `(README agrees)`；认证演示四段 `[ok]`（完整认证/过期汇报/未知能力/旧备份恢复）。 | 说明验证链：单元/属性/回归、差分、门禁、认证与恢复轨迹；数字来自真实运行。 |
| 2:50–3:00 | 限制页 | — | 限制清单 | 0.2.0 为本地候选（0.1.0 已发布）；浏览器与 SDK 尚未接线认证 API；恢复设备必须保存记录+进度+变更日志才能保住丢弃计数；列内无拖拽排序；外部试用尚未发生。 |

## 计时（F02，2026-12-13 实测）

- 恢复轨迹回放（warm，含 `moon run` 启动）：64 ms；同一台机器上 v1 轨迹的 Python 参考模型 40 ms。
- 浏览器烟测恢复段（下载 + 预览 + 固定样本比对）在 `tools/web_smoke.cjs` 中一次运行通过，输出 `[ok] recovery smoke: …`。
- 演示时录像按上表 3 分钟内完成；回放命令本身不构成可见等待。

## 录制后检查

- [ ] 视频长度 ≤ 3 分钟，命令输出未被剪辑成不同次运行。
- [ ] 出现 `snapshots equal: true`、浏览器两端收敛、三方轨迹一致、恢复轨迹 `reason=regression dropped=1` 四类画面。
- [ ] 改错一个 `expect-card` 时命令确实退出 1（失败路径也要录或至少现场演示）。
- [ ] 限制与“已发布/未试用”状态口播清楚，没有宣称未发生的结果。
- [ ] 文件放到 `docs/media/`（建议）或给出可访问链接，并更新 `CANDIDATE.md`。
