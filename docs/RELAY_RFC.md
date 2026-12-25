# relay 协议与房间模型（RFC，S2-1）

状态：草案 v1（2026-12-10，Issue #10）。实现前先定协议，避免返工。实现对应 Issue #11–#13。

## 1. 目标与非目标

**目标**：让两个设备（浏览器页面、CLI）通过一个只转发、不合并业务状态的 relay 完成增量同步。

**非目标**（明确不做）：

- relay **不解析、不合并、不持久化业务状态**：它只读信封的路由字段（房间、目标、发送者），`body` 对 relay 是不透明字节。
- relay 不提供账户体系；鉴权是部署级共享令牌（见 §4）。
- 不引入中心化合并：合并仍由各副本的 `Session` 完成，relay 只投递。
- 不保证跨帧顺序、不提供至少一次投递：副本本就容忍重复与乱序（C02 已测），relay 保持无状态。

## 2. 房间模型

- **房间标识**：客户端自选的任意非空字符串（不含空格与换行），relay 视为不透明。约定 `room = 看板文档 ID`（即 `moonboard-sync-*` 协议里的 `doc` 值），浏览器与 CLI 适配器都按此构造。
- **隔离**：不同房间的消息互不可见。同房间成员互相转发。
- **成员身份**：peer id = 副本的 **writer id**（`A`、`web-a@…` 等，已是稳定且每副本唯一的标识）。同一 `(room, peer)` 同时只允许一条连接：新连接 `join` 成功后，旧连接收到 `error replaced` 并被关闭。这保证 `to <peer>` 恰好命中当前在线副本。
- **冲突提示**：两个互不相识的部署若用同一 doc ID 会落入同一房间；约定上文档 ID 应带命名空间（如 `my-app/board-1`），relay 也可按部署配置独立端口/令牌隔离。同步协议本身的 `doc` 校验（`error wrong-document`）会把错房消息挡在合并之外。
- **无在场列表**：新成员通过广播自己的 `sync-request` 让其他人回答，不需要 relay 维护成员表（见 §6；在场列表留作以后非破坏性扩展）。

## 3. 信封（消息类型）

relay 帧沿用仓库现有的行式、带版本头的风格。一条帧 = 一个版本头 + 若干字段行 + `end`：

```
moonbit-crdt-relay-v1
<field lines>
end
```

**客户端 → relay**：

```
moonbit-crdt-relay-v1
join <room> <peer> <auth>
end

moonbit-crdt-relay-v1
send <to-peer>            # 定向投递；缺省 = 广播给同房间其他成员
body <escaped payload>
end

moonbit-crdt-relay-v1
bye
end
```

**relay → 客户端**：

```
moonbit-crdt-relay-v1
ok
end

moonbit-crdt-relay-v1
error <reason>            # unauthorized / bad-version / too-large / replaced / rate-limited / bad-frame
end

moonbit-crdt-relay-v1
from <peer>
body <escaped payload>
end
```

规则：

- `<escaped payload>` 是单行转义文本（复用核心 `escape_field` / `unescape_field` 的转义约定）。`body` 对 relay 不透明：relay 只做长度检查（默认上限 1 MiB，可配置），**不解转义、不解析**。
- `from` 由 relay 填充为发送方 peer id，客户端不声明（防止冒充）。
- relay 只解析版本头与 `join` / `send` / `bye` / `end` 行；未知版本头 → `error bad-version` 并关闭；未知字段行 → `error bad-frame`。
- 广播帧（无 `to`）投递给同房间**其他**成员，不回声给发送者。
- relay 投递给同一成员的各帧按到达顺序排队、逐帧完整写出（H12）。多个成员同时应答同一个请求者是正常流量（每人一封应答加一次定向 pull），接收方读到的仍是一条条完整的帧，relay 进程不因并发写入而退出。

## 4. 鉴权

- **部署级共享令牌**：relay 启动参数或环境变量 `RELAY_TOKEN`；`join` 第四字段携带。比对用常数时间比较，缺失或不匹配 → `error unauthorized` 并关闭。
- `peer` 由 `join` 声明并绑定到该连接（§2 的替换语义）；绑定后该连接发出的帧都以它为 `from`。
- 令牌为空（未配置）时允许任何房间加入——仅限本机开发/演示；公开部署必须配置令牌。
- relay 本身不终止 TLS：生产部署放在反向代理（wss）之后；relay 只处理明文 ws。
- **资源上限**（relay 侧强制）：单帧 ≤ 1 MiB；单连接 ≤ 20 帧/秒；单房间 ≤ 64 条连接。超限 → `error too-large` / `error rate-limited`。
- relay 默认只记录连接/断开/错误事件，**不记录 `body` 内容**。

## 5. 重连策略

- **心跳**：relay 每 30 秒发一次 ws ping，连续 2 次无 pong（60 秒）判定死连接并关闭；客户端同样可用 ping 探活。
- **客户端重连**：断开后按指数退避 + 抖动重连（1 s 起，×2，上限 30 s），成功后重新 `join` 并广播自己的 `sync-request`。无需任何重放状态：断线期间的本地写入已进变更日志（S1-4 持久化），重连后增量交换补上。
- **替换语义**：同 peer id 新连接顶替旧连接（§2）；被顶替方收到 `error replaced` 后停止重连，避免两连接互相顶替的死循环。
- relay 重启不丢业务数据：relay 无持久化，客户端各自保有文档、进度与变更日志，重连后自然收敛。

## 6. 与现有同步协议的复用

relay 不发明新的同步语义，只承载现有的 `moonboard-sync-request-v1` / `moonboard-sync-reply-v1` 文本：

- **发现**：副本加入房间后广播 `send`（无 `to`）+ `body = 自己的 sync-request`；房间内每个成员收到后各自 `answer_sync`，把回复用 `send <请求者>` 定向发回。回复只对原请求者有效（协议按请求者的 `have` 裁剪），`to` 寻址正好执行这条规则。
- **后续增量**：本地每次写入或 `Sync now` 再广播一次请求；对端回复 `fallback 0` 的单卡变更或 `fallback 1` 的全量快照，都作为不透明 `body` 透传。重复、乱序、断档回退的语义完全由端点处理，relay 不参与。
- **浏览器适配器**：现有 `web/host.js` 的三种消息（`sync-request` / `sync-reply` / `sync-reply+request` 成对交换）映射到 relay 帧：`sync-request` → 广播帧；`sync-reply` → `send <to>` 帧。同一机器仍可用 BroadcastChannel；relay 与 BroadcastChannel 并存，未知消息类型忽略（现有约定）。
- **CLI 适配器**：`cmd/relay` 之外的客户端命令（S2-3）用同一 `Session` API 与同一信封，与浏览器可互操作。

## 7. 兼容性影响（必须写清）

- **核心库零改动**：`sync.mbt`、`board.mbt`、快照与恢复格式、`Session` API 全部不变；同步线格式不变。
- **现有浏览器路径不变**：BroadcastChannel 传输保持可用，S1 验收的四段烟测不因 relay 引入而改。
- **新增版本化信封** `moonbit-crdt-relay-v1`：旧客户端不认识它（连 relay 才会见到），不影响既有部署；relay 对未知版本头报 `error bad-version`。
- **新增可执行文件** `cmd/relay`（S2-2）：不属于库包，不进入 registry 0.1.0 的包内容；包版本不变。
- **发布物**：relay 作为仓库内独立二进制/命令交付，附带运行文档；后续 0.2.0 发布时在 CHANGELOG 记录。
- **安全边界**：relay 可被任何持有令牌的客户端使用；令牌泄露影响面限于房间内的消息投递，业务合并仍在端侧验证（`doc`、`writer`、版本头）。

## 8. 取舍与被否决方案

| 方案 | 结论 | 理由 |
|---|---|---|
| relay 合并快照，只转发合并结果 | 否决 | 引入业务解析与信任负担，违反“只转发不合并”；合并逻辑应只存在于端侧 `Session`，一处实现一处测试。 |
| relay 持久化最后快照，新成员先拉快照 | 否决 | 需要持久化与业务解析；端侧已有断档回退（`fallback 1` 全量快照），重复造轮子。 |
| HTTP 长轮询作为备选传输 | 否决 | 增加第二套传输与降级逻辑；目标环境（现代浏览器、CLI）都支持 WebSocket，保持单一传输。 |
| relay 给帧编号、确认并保证有序/至少一次 | 否决 | 端侧 CRDT 已容忍重复与乱序（C02 测试断言）；确认机制会给无状态 relay 增加状态与复杂度，收益为零。 |
| relay 分配成员 ID | 否决 | writer id 已是稳定、每副本唯一的标识，直接复用让 `to` 寻址与回复语义一致。 |
| relay 维护在场列表并广播 join/leave | 推迟 | 广播请求已能完成发现；在场信息作为以后非破坏性扩展（新的可选字段行），不影响本版信封。 |

## 9. 验收映射（Issue #10）

- 房间标识：§2（room = doc id，隔离、成员替换、冲突提示）。
- 消息类型：§3（join / send / ok / error / from+body，行式带版本头）。
- 鉴权与重连策略：§4（部署级令牌、上限、日志策略）、§5（心跳、退避、替换语义、无持久化）。
- relay 不解析也不持久化业务状态：§1 非目标、§3 的 `body` 规则、§6 的透传说明。
- 与 `moonboard-sync-request-v1` / `reply-v1` 的复用方式：§6。
- 兼容性影响：§7。
- 取舍与被否决方案：§8。
