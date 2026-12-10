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
| 1:55–2:30 | 终端 | `moon test`；`python3 tools/check_consistency.py`；`bash tools/candidate_install_smoke.sh` | 61 个测试通过；门禁输出 `(README agrees)`；空目录安装消费者输出 `snapshots equal: true`。 | 说明验证链：单元/属性/回归、差分、门禁、空目录安装；数字来自真实运行。 |
| 2:30–3:00 | 限制页 | — | 限制清单 | 0.1.0 已发布到 registry；浏览器宿主已接入库的增量同步；跨设备经 relay 同步已实现并验收（浏览器 + CLI 两个副本，断线期间各编辑一卡，重连后收敛；`tools/cross_device_smoke.cjs` 输出 `[ok] cross-device smoke`，2026-12-11 实测），但尚未经真人试用；列内无拖拽排序；邀请两位开发者试用。 |

## 录制后检查

- [ ] 视频长度 ≤ 3 分钟，命令输出未被剪辑成不同次运行。
- [ ] 出现 `snapshots equal: true`、浏览器两端收敛、三方轨迹一致三类画面。
- [ ] 限制与“已发布/未试用”状态口播清楚，没有宣称未发生的结果。
- [ ] 文件放到 `docs/media/`（建议）或给出可访问链接，并更新 `CANDIDATE.md`。
