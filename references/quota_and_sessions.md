# 省额度 / 长报告交付 / 会话管理实战指南

> 适用场景：cc-connect + 个人微信（ilink）+ Claude Code 长期运行。
> 本文件是 2026-12-08 实机验证后的经验总结，属于安装完成后的**运行期最佳实践**。
> 前置阅读：`troubleshooting.md`（安装期故障）、`config_template.toml`。

---

## 1. 先理解 ilink 额度机制（最重要）

个人微信 ilink 桥接有一个**出站额度**限制，保证机器人长期可用必须先搞清它怎么扣：

| 方向 | 说明 | 是否消耗额度 |
|---|---|---|
| 用户 → 机器人（上行） | 你在微信发消息、查资料请求 | **不消耗** |
| 机器人 → 用户（下行） | 机器人回复的文字消息 | **消耗**，按条数 + 字数计 |
| 本地/公网计算 | Claude Code 查资料、写文件、跑脚本、发 GitHub Pages | **完全不消耗** |

关键结论：

- **额度限制在微信服务器端，客户端无法绕开**。自建机器人、换 token、改配置都不能解除。
- **长报告直接发微信是最大浪费**：一篇 1300 字报告若被切成 10+ 条推送，单轮就能吃掉大量额度，还会触发"对方正在输入"卡住。
- 额度耗尽的表现：发送失败 `ret=-2 prepare failed`、长时间"对方正在输入"、消息发不出去。
- 额度耗尽**不影响你正常用微信收发消息**，只影响机器人主动推送。
- 恢复办法：重新扫码重置 ilink（`weixin new --project <name> --qr-image ... --timeout 300`）。扫码后**必须由用户在微信先发一条消息**关联 `context_token`，机器人才能回复。
- 二维码有效期约 5 分钟，必须当场扫；隔夜再扫会报"网络错误"，需重新生成。
- 密集连发会触发短时熔断（惩罚期约 1 小时），所以限速配置必须开。

---

## 2. 三层省额度体系

### 第 1 层：cc-connect 配置（config.toml）

```toml
# 出站限速：官方建议，避免短时连发触发 ret=-2 惩罚
[outgoing_rate_limit.platforms.weixin]
max_per_second = 0.5
burst = 1

# 隐藏思考/工具进度/页脚，减少消息条数
[display]
mode = "compact"
thinking_messages = false
tool_messages = false
reply_footer = false
show_context_indicator = false
```

### 第 2 层：项目 CLAUDE.md（回复规范）

在项目 `work_dir` 的 `CLAUDE.md` 里加"微信渠道回复规范"，让 agent 自觉按渠道输出。

**判定必须按「请求类型」，不能按字数。** 这是踩过坑的结论：

- 早期写法是"短回复 ≤800 字直发 / 长回复 >800 字走链接"。结果模型把一份企业尽调**压缩成 622 字**直接发微信，自我判定为"短回复"，绕过了写文件＋发布链接，用户拿不到全量报告。
- 正确写法：明确列出**一律走链接**的请求类型（查公司/企业/机构基本情况、股权、财务、风险、尽调、调研、研究报告、政策早报、项目监控、行业梳理、索要"完整报告/详细版/展开/拉数据/做张表"、任何需联网检索多条资料的问题），并加一条硬约束：

  > ⚠️ **禁止把完整报告压缩成一段短文字直接发微信来规避本规则**。判断依据是「这类请求本该产出一份报告」，不是「我能不能把它写短」。压到 600 字也算违规。

- 只有真正的**闲聊、简单事实问答、指令确认、状态查询**才允许直接微信回复（≤800 字，先给结论，最多 3 个要点，不拆条）。
- **通用**：不输出思考过程、工具进度、token 页脚；只发一次最终回复，不拆成多条连续发送。
- 完整报告要存到 `reports/` 目录，且**不得省略数据、表格、来源**——用户要的就是链接里那份全量内容。

### 第 3 层：长报告交付链路（本方案核心）

```
完整报告（不省略研究内容）
   ↓ 保存为本地 Markdown
python scripts/publish_report.py <报告.md路径>
   ↓ GitHub Contents API PUT → reports/<slug>.html
公网链接 https://<user>.github.io/<repo>/reports/<...>.html
   ↓
微信只发 1 条 ≤200 字摘要：日期 + 3 条核心结论 + 合规筛查 + 完整报告：<URL>
```

摘要里**不要**写"点此链接"之类暗示可点击的措辞——微信里链接是纯文本，用户需复制后在浏览器打开。

实现脚本见 `scripts/publish_report.py`（模板），要点：

- Token 从环境变量 `GITHUB_TOKEN` 或同目录 `.github_token` 读取，`.github_token` 必须加进 `.gitignore`。
- **中文文件名必须 `urllib.parse.quote` 编码**，否则 GitHub API 会 404；返回的公网链接同样要编码。
- GitHub Pages 构建有约 1 分钟延迟，刚提交时 404 属正常，等一下再验证 HTTP 200。
- 发布失败时**不要让 agent 报错给用户**，降级写"详细版：本地文件 <文件名>"，保证微信消息正常发出。

实测收益：单轮微信下行从 1300+ 字 / 10+ 条 → 约 200 字 / 1 条，报告内容完整度不打折。

---

## 3. 定时任务（cron）专属规范

定时任务最容易把额度吃光，必须单独约束。给 `jobs.json` 每个任务的 prompt 加上：

1. 完整报告按原格式生成并保存为本地 Markdown（不省略研究内容）。
2. 保存后运行 `python scripts/publish_report.py <报告.md路径>` 发布到 GitHub Pages 获取公网链接。
3. **最终发往微信的消息只能有一条、≤200 字**：日期 + 3 条核心结论 + 合规筛查 + 一个公网链接。
4. 不要通过微信发送完整报告、长文、多条拆分消息或附件；不发"开始/进度"消息。

其他经验：

- 定时任务建议 `session_mode = "new_per_run"`，每次都是全新会话，天然加载最新 `CLAUDE.md`。
- **改 `jobs.json` 必须用 `cc-connect cron edit`**，不要直接编辑文件——服务重启时会把内存里的旧配置写回，直接改会被覆盖。
- `cron` 命令：`list` / `info <id>` / `edit` / `exec <id>` / `del <id>` / `add`。
- **重任务要果断砍掉**：六步法、多轮检索类监控任务历史上常跑 30~60 分钟，偶发卡死无产出（agent 挂在 API 等待）。轻量任务（如政策早报）稳定 3~6 分钟。删掉重任务比硬扛更划算。
- 卡死判定：会话只有 1 条 user 消息、会话文件 mtime 不更新、无新报告、`claude.exe` CPU 几乎不动 → 单独 `taskkill` 那个僵尸 PID，不要重启整个服务。

---

## 4. 会话管理（`/new` 一题一清）

### 机制

- cc-connect 把「一个微信聊天窗口」映射为**一个长期会话**（`weixin:dm:<id>` → `s1`），不会自动判断"是否新话题"，也不会自动清理。
- 官方文档确认：有 `/new [name]` 新建会话、`/list`、`/switch <id>`、`/current`、`/history [n]`；**没有** idle timeout / auto-reset / auto-cleanup / max history / `/clear`。
- 不做自动清理是设计取舍：桥接层不解析消息语义，无法可靠判断话题边界；清掉上下文不可逆，破坏性操作交给用户显式触发。

### 关键坑：改了 CLAUDE.md 不会立即生效

`CLAUDE.md` 只在**新建会话**时加载。重启 cc-connect 服务**不会**刷新已有会话的上下文。

症状：改了规范、也重启了服务，微信里问长报告仍然回 1300+ 字全文、不带链接。

排查：

```bash
cc-connect sessions list          # 看主会话消息数
cc-connect sessions show 1 -n 5   # 看最近消息是否符合新规范
```

若主会话已累积几十条消息，说明它缓存了旧上下文。两种解法：

- **推荐**：微信里发 `/new` → 返回「✅ 新会话已创建」。实测会新建 `s2`、把 `active_session` 切到 s2，并把 s1 的 `history` 置为 `null`（旧上下文自动清空），文件体积明显下降。同时新会话重新加载最新 `CLAUDE.md`。
- **备用（无 /new 时）**：停服务 → 备份 `~/.cc-connect/sessions/` → 清空/重建空目录 → 启服务。注意顺序，**先停服务再动文件**，否则服务内存里的旧会话会写回覆盖。

### 日常建议

- **一题一清**：一家企业尽调 / 一份报告聊完，微信发 `/new` 再开下一题。
- 上下文膨胀（历史上 56 条消息 / 76KB）会导致变慢、"对方正在输入"卡住、token 超限。新建会话后通常只有 2 条消息 / 2KB。
- 会话文件在 `~/.cc-connect/sessions/<project>_*.json`，结构为 `sessions` / `active_session` / `user_sessions` / `counter`；历史字段名是 `history`（不是 `messages`），新会话为 `null`。
- 长报告链接本身就是完整存档，追问时说"看链接第 X 部分，只答要点"，别让 agent 复述全文。

### 额度与会话的关系

长报告走链接后，多轮对话的瓶颈从「ilink 额度」转移为「会话上下文体积」。日常几十轮短问答没问题；深度重话题建议一题一清。

---

## 5. 服务操作注意事项

- 服务名 `cc-connect`，由 NSSM 托管：`C:\Program Files\nssm\nssm.exe`。
- 推荐用 NSSM 管理服务：

```powershell
& "C:\Program Files\nssm\nssm.exe" status cc-connect
& "C:\Program Files\nssm\nssm.exe" restart cc-connect
& "C:\Program Files\nssm\nssm.exe" stop cc-connect
& "C:\Program Files\nssm\nssm.exe" start cc-connect
```

- 部分环境把 `sc.exe` / `wmic.exe` 列入程序黑名单，此时**不要绕过**，直接用 `nssm.exe` 正规管理命令即可。
- 改完 `CLAUDE.md`、切模型、改 config.toml 后要重启服务；但记住**重启服务 ≠ 新建会话**。

---

## 6. 排障速查

| 症状 | 原因 | 处理 |
|---|---|---|
| 微信长时间"对方正在输入"、无产出 | 长回复切多条耗尽额度 / agent 卡死 | 先查会话与进程；额度问题按第 2 层改，僵尸进程单独 taskkill |
| `ret=-2 prepare failed` | 会话窗口过期 / 密集熔断 / 额度耗尽 | 限速 + compact；额度耗尽则重新扫码，扫码后用户先发一条消息 |
| 扫码显示"网络错误" | 二维码约 5 分钟过期 | 重新生成二维码，当场扫 |
| 改了 CLAUDE.md 不生效 | 老会话缓存旧上下文 | 微信发 `/new`；或停服务→备份→清空 sessions→启服务 |
| 查公司/尽调只回了 600 字、无报告无链接 | 规则按「字数」分叉，模型压缩报告规避 | 改为按「请求类型」强制走链接，并显式禁止压缩规避；改完发 `/new` |
| 改 jobs.json 不生效 | 服务重启写回内存旧配置 | 用 `cc-connect cron edit` 修改 |
| 定时任务跑 60 分钟无产出 | 重任务挂在 API 等待 | 砍掉重任务或缩短 timeout，杀僵尸 PID |
| 报告链接刚发布 404 | GitHub Pages 构建延迟约 1 分钟 | 等待后重试，HTTP 200 即正常 |
| 中文报告名发布失败 | GitHub API 路径未 URL 编码 | `urllib.parse.quote` 编码路径与返回链接 |
| 定时任务弹权限请求、凌晨卡住无人批准 | config.toml `mode="default"` 且 settings.json 无 permissions | 两层都开自动批准：`mode="yolo"` + `defaultMode="bypassPermissions"`，加 deny 兜底，重启服务（见第 8 节） |

---

## 7. 验收清单（部署后逐条确认）

- [ ] 推荐用 `scripts/install_wechat_assistant.ps1` 部署；脚本可重复运行，二维码 PNG 自动打开，`cc-connect daemon status` 正常
- [ ] config.toml 已开 `outgoing_rate_limit` 与 `[display] mode = "compact"`
- [ ] 项目 CLAUDE.md 已写"微信渠道回复规范"（**按请求类型判定，非字数**；含禁止压缩规避条款）与"定时任务微信交付规范"
- [ ] `scripts/publish_report.py` 可用，`.github_token` 已 gitignore
- [ ] 实测一条长报告：微信只收到 1 条 ≤200 字摘要 + 公网链接，链接 HTTP 200
- [ ] 定时任务 prompt 用 `cron edit` 写入，且 `session_mode = "new_per_run"`
- [ ] 微信发 `/new` 能返回「✅ 新会话已创建」，`sessions list` 出现新会话
- [ ] 在新会话里问长报告，确认走链接（验证 CLAUDE.md 重新加载）
- [ ] 权限已设为自动批准（config.toml `mode = "yolo"` + settings.json `defaultMode = "bypassPermissions"`），实测 cron 试运行不再弹权限请求、2 分钟内完成

---

## 8. 权限自动批准（定时任务无人值守的关键）

### 问题

定时任务在凌晨/用户不在手机旁触发时，如果 agent 弹权限请求（如 `Get-ChildItem` 列目录、`python` 跑脚本），**没人批准 → 卡到超时**。历史上 8:03 早报曾弹出权限请求，用户 18 分钟后才看到，任务靠运气自己跑完。

### 根因：两层权限都没开自动批准

权限请求由 Claude Code 弹出、经 cc-connect 转发到微信。要无人值守，**两层都要配**：

| 层 | 文件 | 关键项 |
|---|---|---|
| cc-connect | `~/.cc-connect/config.toml` | `[projects.agent.options].mode = "yolo"` |
| Claude Code | `~/.claude/settings.json` | `permissions.defaultMode = "bypassPermissions"` |

只改一层不够：`config.toml` 的 `mode` 是 cc-connect 传给 agent 的权限模式（优先级高），`settings.json` 是 Claude Code 自己的兜底。

### 配置

`config.toml`（对应第 2 节模板）：

```toml
[projects.agent.options]
work_dir = "C:\\Users\\YOUR_USERNAME\\workspaces\\..."
mode = "yolo"   # 自动批准所有工具；"default" 会卡住无人值守任务
```

`~/.claude/settings.json`（在原有 env 等字段基础上加 `permissions`，不要覆盖其他键）：

```json
{
  "permissions": {
    "defaultMode": "bypassPermissions",
    "allow": ["Bash", "Read", "Write", "Edit", "Glob", "Grep", "WebFetch", "WebSearch"],
    "deny": ["Bash(rm -rf *)", "Bash(sudo *)"]
  }
}
```

- cc-connect 的 `yolo` = 官方文档 `/mode yolo`（Auto-approve all tools），也可用微信 `/mode` 查看可用模式。
- Claude Code 权限规则语法：`Tool` 或 `Tool(specifier)`；`Bash` 匹配所有 Bash，`Bash(rm -rf *)` 只拦该模式。评估顺序 deny → ask → allow。
- `bypassPermissions` 会跳过所有权限提示，务必配 `deny` 危险命令兜底。

### 生效与验证

改完两个文件后**重启服务**。

新脚本使用 cc-connect 自带 daemon（Windows Task Scheduler）：

```powershell
cc-connect daemon restart
cc-connect daemon status
```

旧 NSSM 部署用：

```powershell
& "C:\Program Files\nssm\nssm.exe" restart cc-connect
& "C:\Program Files\nssm\nssm.exe" status cc-connect
```

- `config.toml` 是静态配置，重启会重新加载，**不会**像 `jobs.json` 那样被内存旧配置写回（改完 grep 确认 `mode="yolo"` 仍在）。
- 验证：触发一次 `cc-connect cron exec <id>` 试运行，观察 `cron info <id> last_run` 变化 + 会话里是否**没有**权限请求、直接产出摘要。实测 2 分钟完成、零弹窗。

### ⚠️ 适用范围

`yolo` / `bypassPermissions` 是"跳过所有权限提示"，**只适合单用户、私人、常开的机器**（如个人 Windows 服务器）。单位共用机器、多人环境、有安全合规要求的场景不要这么配——改用 `default` + 精细 `allow` 白名单，或 `acceptEdits`。
