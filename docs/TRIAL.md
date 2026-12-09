# 外部试用脚本与邀请草稿（B05/B06）

状态：材料已完成，**尚未邀请、尚未获得反馈**。负责人确认后按本文件执行；反馈到达后由实施者修复首个接入障碍并复测。

## 1. 邀请对象与目标

- 对象：两位开发者（其中至少一位此前未接触本项目）。
- 目标：一位能在**不向实施者提问**的情况下独立跑通 §3；记录实际耗时与第一个卡点。
- 时间预算：第一次 20–30 分钟；复测 10 分钟。
- 数据：只收集命令、报错、操作系统与耗时；不收集仓库之外的隐私数据。

## 2. 交付材料

- 候选包：`bash tools/make_candidate.sh` 生成的 `dist/moonbit-crdt-0.1.0-candidate.tar.gz` 与 `.sha256`。
- 阅读顺序：`docs/QUICKSTART.md` → `docs/CANDIDATE.md` §2–§4 → `docs/DEMO_SCRIPT.md`。
- 验收脚本：`tools/candidate_install_smoke.sh`（可独立运行）；浏览器部分用 `tools/web_smoke.cjs`（需要本机 Chrome + playwright-core）。
- 反馈表：§5 的五个问题，用任意文本回复即可。

## 3. 试用步骤（照抄执行）

环境：Linux 或 WSL2，MoonBit 工具链（`moon` 在 PATH），Python 3，Git。

```sh
# 1) 从一个空目录开始
mkdir trial && cd trial
cp /path/to/moonbit-crdt-0.1.0-candidate.tar.gz .
sha256sum -c moonbit-crdt-0.1.0-candidate.tar.gz.sha256
tar -xzf moonbit-crdt-0.1.0-candidate.tar.gz
cd moonbit-crdt-0.1.0-candidate

# 2) 安装/构建与测试
moon check
moon test

# 3) 命令行双端演示
moon run cmd/board
moon run cmd/trace

# 4) 空目录消费者（registry 安装）
#    按 docs/QUICKSTART.md §2：
#    moon add kkkkikun/moonbit-crdt@0.1.0
#    预期视图：todo	C@1	Consumer card v2
#    registry 不可达时，再用同一节的 workspace 方式。

# 5) 浏览器（可选，需要本机 Chrome）
bash tools/build_web.sh
python3 -m http.server 8765 --directory web
# 打开 http://localhost:8765/?writer=trial-a&sync=1
# 另开 http://localhost:8765/?writer=trial-b&sync=1
# 各点一次 Add，确认两端都出现两张卡；取消 transport online 后再各加一张，
# 重新勾选后两端收敛；刷新页面，writer 与卡片仍在。
```

通过标准：§3 的 2–3 步成功；第 4 步输出预期视图；第 5 步两端收敛且刷新保留。遇到失败时记录**原命令、完整报错、操作系统、`moon version --all`**。

## 4. 复测

实施者根据反馈修复后，从 §3 第 1 步重新开始（旧的 `_build` 与临时目录不要复用），记录第二次耗时与是否仍出现同一卡点。

## 5. 反馈问题

1. 哪一步最慢或最困惑？实际耗时多少？
2. 是否出现文档与命令不一致（给出原文与终端输出）？
3. 空目录消费者是否一次成功？失败在哪一行？
4. 浏览器两端是否收敛？刷新后编辑是否保留？
5. 你希望下一版优先补什么（跨设备传输、增量同步、发布到 registry、其他）？

## 5.1 常见卡点与已实测处理

- `moon: command not found`：按 QUICKSTART §1 安装，并把 `$HOME/.moon/bin` 加入 `PATH`；记录 `moon version --all`（本轮基线为 `0.1.20261126`）。
- `moon add kkkkikun/moonbit-crdt@0.1.0` 失败：先确认 registry 可达与包名拼写；仍失败时按 QUICKSTART §2 用 `moon.work` 把解压目录与消费者模块并列，`@version` 在 workspace 内会被忽略。
- 端口 8765 被占用：换端口，例如 `python3 -m http.server 8766 --directory web`，并同步修改浏览器地址；浏览器自动化是可选项，手工双端操作即可。
- 在 WSL 内启动 Windows Chrome 做 Playwright 自动化会报远程调试管道错误：改为在 Windows 侧运行 Node/Chrome，访问 WSL 的静态服务；试用本身不需要这一步。
- 重复解压后出现旧 `_build` 或临时目录混用：删掉旧目录，从空的解压目录重新开始。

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

## 7. 记录（待填）

| 项目 | 状态 | 日期/备注 |
|---|---|---|
| 负责人确认邀请对象 | 未开始 | |
| 开发者 1 独立跑通 | 未开始 | |
| 开发者 2 独立跑通 | 未开始 | |
| 首个接入障碍与修复 | 未开始 | |
| 复测耗时 | 未开始 | |
