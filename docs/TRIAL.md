# 外部试用脚本与邀请草稿（B05/B06）

已在 [GitHub #46](https://github.com/kkkkikun/moonbit-crdt/issues/46) 公开招募两位开发者。首轮按帖中固定源码试跑，尚无真人报告。下方候选包流程用于后续完整试用。

## 1. 邀请对象与目标

- 对象：两位开发者（其中至少一位此前未接触本项目）。
- 目标：一位能在**不向实施者提问**的情况下独立跑通 §3；记录实际耗时与第一个卡点。
- 时间预算：第一次 20–30 分钟；复测 10 分钟。
- 数据：只收集命令、报错、操作系统与耗时；不收集仓库之外的隐私数据。

## 2. 交付材料

- 候选包：`bash tools/make_candidate.sh --commit <commit-sha|HEAD>` 生成的 `dist/moonbit-crdt-0.2.0-candidate.tar.gz`、`.tar.gz.sha256` 与 `.manifest.txt`（基于明确提交、固定元数据可复现）。
- 阅读顺序：`docs/QUICKSTART.md` → `docs/CANDIDATE.md` §2–§4 → `docs/DEMO_SCRIPT.md`。
- 验收脚本：`tools/candidate_install_smoke.sh` 与 `tools/candidate_repro_test.sh`（均可独立运行）；浏览器部分用 `tools/web_smoke.cjs`（需要本机 Chrome + playwright-core）。
- SDK：`bash tools/build_sdk.sh` 后 `node sdk/examples/minimal.mjs`（Node ≥ 18）。
- 跨设备 relay：`node tools/relay_manual_smoke.mjs`（自带 relay 进程，26 项断言）。
- 反馈表：§5 的五个问题，用任意文本回复即可。

## 3. 试用步骤（照抄执行）

环境：Linux 或 WSL2，MoonBit 工具链（`moon` 在 PATH），Python 3，Git。

```sh
# 1) 从一个空目录开始
mkdir trial && cd trial
cp /path/to/moonbit-crdt-0.2.0-candidate.tar.gz .
sha256sum -c moonbit-crdt-0.2.0-candidate.tar.gz.sha256
tar -xzf moonbit-crdt-0.2.0-candidate.tar.gz
cd moonbit-crdt-0.2.0-candidate

# 2) 安装/构建与测试
moon check
moon test

# 3) 命令行双端演示
moon run cmd/board
moon run cmd/trace

# 4) 独立消费者（registry 当前公开版 0.1.0）
#    空目录直接 moon add 会报 not in a Moon project；先 moon new consumer
#    （或照 docs/QUICKSTART.md §2 手写 moon.mod），再：
#    cd consumer && moon add kkkkikun/moonbit-crdt@0.1.0
#    （0.2.0 尚未发布；发布后把版本改为 @0.2.0）
#    然后按 QUICKSTART §2 写 moon.pkg 与 main.mbt，moon run .
#    预期视图：todo	C@1	Consumer card v2
#    registry 不可达时，改用 QUICKSTART §2 的 workspace 方式。

# 5) JS/TS SDK（可选，需要 Node ≥ 18）
#    bash tools/build_sdk.sh
#    node sdk/examples/minimal.mjs
#    预期末尾：[ok] minimal Node example finished，退出码 0

# 6) 跨设备 relay（可选，不依赖浏览器）
#    node tools/relay_manual_smoke.mjs
#    预期末尾：# all assertions held（26 项断言；脚本自带 relay 进程，
#    端口 127.0.0.1:18090，结束自行停止）
#    手工起 relay 的方式（QUICKSTART §9）：
#    RELAY_TOKEN=dev moon run --target native cmd/relay -- --addr 127.0.0.1:18090

# 7) 浏览器（可选，需要本机 Chrome）
bash tools/build_web.sh
python3 -m http.server 8765 --directory web
# 打开 http://localhost:8765/?writer=trial-a&sync=1
# 另开 http://localhost:8765/?writer=trial-b&sync=1
# 各点一次 Add，确认两端都出现两张卡；取消 transport online 后再各加一张，
# 重新勾选后两端收敛；刷新页面，writer 与卡片仍在。
```

通过标准：§3 的 2–3 步成功；第 4 步输出预期视图；第 7 步两端收敛且刷新保留。第 5/6 步可选，失败不阻塞通过，但请记录。遇到失败时记录**原命令、完整报错、操作系统、`moon version --all`**。

## 4. 复测

实施者根据反馈修复后，从 §3 第 1 步重新开始（旧的 `_build` 与临时目录不要复用），记录第二次耗时与是否仍出现同一卡点。

## 5. 反馈问题

1. 哪一步最慢或最困惑？实际耗时多少？
2. 是否出现文档与命令不一致（给出原文与终端输出）？
3. 空目录消费者是否一次成功？失败在哪一行？
4. 浏览器两端是否收敛？刷新后编辑是否保留？
5. 你希望下一版优先补什么（更多 SDK 语言、浏览器直连 relay、历史压缩调优、列内拖拽排序、其他）？

## 5.1 常见卡点与已实测处理

- `moon: command not found`：按 QUICKSTART §1 安装，并把 `$HOME/.moon/bin` 加入 `PATH`；记录 `moon version --all`（本轮基线为 `0.1.20261126`）。
- `moon add kkkkikun/moonbit-crdt@0.2.0` 失败：0.2.0 尚未正式发布时这是预期现象（registry 当前公开 `0.1.0`，先用 `@0.1.0` 或按 QUICKSTART §2 用候选包/workspace 验证 0.2.0）；发布后先确认 registry 可达与包名拼写，仍失败时按 QUICKSTART §2 用 `moon.work` 把解压目录与消费者模块并列，`@version` 在 workspace 内会被忽略。
- 端口 8765 被占用：换端口，例如 `python3 -m http.server 8766 --directory web`，并同步修改浏览器地址；浏览器自动化是可选项，手工双端操作即可。
- 在 WSL 内启动 Windows Chrome 做 Playwright 自动化会报远程调试管道错误：改为在 Windows 侧运行 Node/Chrome，访问 WSL 的静态服务；试用本身不需要这一步。
- 重复解压后出现旧 `_build` 或临时目录混用：删掉旧目录，从空的解压目录重新开始。
- 空目录直接 `moon add ...`：报 `not in a Moon project`——先 `moon new consumer` 或照 QUICKSTART §2 手写 `moon.mod` 再 add（2026-12-11 实测）。
- `moon add` / `moon view` 偶发 `registry module request failed ... 404`：mooncakes.io 清单服务偶发波动，重试一次通常恢复；仍失败时改用 QUICKSTART §2 的 workspace 方式（本地源码兜底，不依赖 registry）。
- relay 烟测报端口占用（18090）：先停掉占用进程；`node tools/relay_manual_smoke.mjs` 会自己拉起并停止 relay。
- SDK 步骤报 Node 语法错误：需要 Node ≥ 18（ESM）；先用 `node --version` 确认。

## 6. 邀请草稿（供负责人发送）

> 你好，我们在打磨一个 MoonBit 的离线优先协作看板库（CRDT），想请你做一次 20–30 分钟的独立试用。
>
> 内容：从空目录解压候选包，跑测试、命令行双端演示和一个可选的浏览器双端同步；不需要读源码，也不需要安装额外服务。
>
> 环境：Linux 或 WSL2，MoonBit 工具链、Python 3、Git；浏览器步骤需要本机 Chrome。
>
> 我们只记录命令、报错、系统信息和耗时，不会收集其他数据；结果只用于修复接入障碍，不会公开你的个人信息。试用脚本、限制说明和反馈问题都在附件/链接里。
>
> 如果方便，请回复一个可用的时间段；遇到卡住可以直接贴终端输出。

## 6.1 没有现成人选时：公开征集与定向接触（草稿，供负责人发送）

> 注意：以下征集草稿以 `0.2.0` 已正式发布为前提；当前 `0.2.0` 仍是本地候选、未发布，未经负责人授权不得发送或联系外部人员。发布前如要进行试用，只能使用候选包或 registry 当前公开的 `0.1.0`。

负责人不认识 MoonBit 开发者时，把“邀请两位”换成公开征集加定向接触，目标不变：一位不向实施者提问就能跑通 §3 的人。下面的渠道来自 2026-12-16 的检索，发送前请在 MoonBit 官网页脚核对入口。只有真人交回的试用报告才计入 §7；作者自己或 AI 代理跑脚本只算自测，不算外部反馈。

**渠道**

- 月兔开发者论坛（`taolun.moonbitlang.com`），中文帖子。
- 官方 Discord 的中文频道，入口在官网页脚。
- 微信群：通过官方公众号文章回复“进群”。
- 黑客松参赛者之间：报名回执或飞书里如果有参赛者交流渠道，做应用的同学可能正需要离线同步。

**论坛帖子（中文）**

> **求试用｜moonbit-crdt 0.2.0：离线优先的 CRDT 同步库（约 10 分钟）**
>
> 做离线或多设备同步的 MoonBit 项目可以试试：看板引擎支持增量同步、跨设备 relay、历史压缩，以及“旧备份在新版本恢复后哪条编辑被丢弃、为什么”的可解释轨迹。这是 2026 MoonBit 黑客松的参赛项目。
>
> - 安装：`moon add kkkkikun/moonbit-crdt@0.2.0`（0.2.0 发布后；当前 registry 为 0.1.0；目录需已是一个 MoonBit 模块）
> - 步骤：[试用脚本](https://github.com/kkkkikun/moonbit-crdt/blob/main/docs/TRIAL.md)第 3 节，不需要问作者
> - 想知道：你的系统和 `moon version --all`、跑通用了多久、第一个卡在哪；可以直接用[试用报告模板](https://github.com/kkkkikun/moonbit-crdt/issues/new?template=trial-report.md)
>
> 反馈会直接决定接下来先修什么。只收集命令、报错、系统信息和耗时。

**Discord 帖子（英文）**

> **Call for testers: moonbit-crdt 0.2.0, an offline-first CRDT sync library for MoonBit (about 10 minutes)**
>
> If your MoonBit project needs offline or multi-device sync, please try it: incremental sync, a forwarding relay, history compaction, and a replayable trace that explains which edit a restored old backup loses and why. This is a 2026 MoonBit Hackathon entry.
>
> - Install: `moon add kkkkikun/moonbit-crdt@0.2.0` after 0.2.0 is published (0.1.0 is the current registry version; inside an existing MoonBit module)
> - Steps: section 3 of the [trial script](https://github.com/kkkkikun/moonbit-crdt/blob/main/docs/TRIAL.md); no need to ask the author anything
> - We want to know: your OS and `moon version --all`, how long it took, and where you got stuck. There is a [trial report template](https://github.com/kkkkikun/moonbit-crdt/issues/new?template=trial-report.md).
>
> Feedback decides what gets fixed first. We only collect commands, errors, system info and timings.

**给同类库作者的私信**（一次只发一个人，附上真实的对照结果）

> 你好，我是 moonbit-crdt 的作者。我们做离线同步，最近把自己的库和你的 `<库名>` 放在同一个任务下对照过：离线改名加移列、重连、保存后恢复再编辑。记录在这里：<对照页链接>。有两处想请你看看我们理解得对不对：① `<差异点一>`；② `<差异点二>`。如果你愿意花 10 分钟按试用脚本跑一遍我们的库，告诉我们第一个卡点，会很有帮助；不方便也完全没关系。

**自助入口**：仓库的 README 安装段之后有一句“试用后请告诉我们卡在哪”，指向本文件和试用报告 issue 模板；registry 页面显示的就是 README。

## 7. 记录（待填）

| 项目 | 状态 | 日期/备注 |
|---|---|---|
| 0.2.0 候选试用材料更新（registry/SDK/relay 步骤实测） | 已完成 | 2026-12-11，见 §3 第 4–6 步实测记录 |
| 负责人确认邀请对象，或按 §6.1 发出公开征集 | 已发布 | [#46](https://github.com/kkkkikun/moonbit-crdt/issues/46) |
| 收到的试用报告 | 0 份 | 只计真人交回的报告 |
| 开发者 1 独立跑通 | 未开始 | |
| 开发者 2 独立跑通 | 未开始 | |
| 首个接入障碍与修复 | 未开始 | |
| 复测耗时 | 未开始 | |

### 无人报名时的替代验证

公开征集一周仍无回复时，先请开发者只描述一次离线冲突和预期结果，允许只报第一个卡点。将获准使用的场景改写成合成回归用例。需求反馈单列。

无论是否收到报名，G03 后直接按 G06 开发巡记，用公开包从空目录安装、保存、升级、重启和合并。由 CI 在干净环境复现，公开失败输入、命令和限制。若只有一个可用发布版，候选升级单列。自动复现与自有应用不能代替 B06、C03 或 F05。
