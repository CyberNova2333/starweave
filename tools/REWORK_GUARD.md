# 反复修改同一处时，先核对需求

这项提醒只用于本仓库的开发协作。它不进入 Godot 插件、Git 提交钩子或 CI 的通过条件。收到提醒后，按 [协作约定](../AGENTS.md#反复修改时先核对需求)处理。任何级别都不会拒绝工具调用、改写结果、回滚或替你通过验收。

例如，切房时再次请求切房，原约定允许返回忙碌。若一条新测试要求第二次请求必须立即接管，先问游戏是否确实需要这样做。Godot 已经提供场景树、信号和节点生命周期。新增一套管理机制前，应当说清玩家或游戏作者会遇到什么问题。

## 什么时候提醒

从一条真实用户消息到下一条算一个周期。每个工作区、客户端、会话分别统计。同一份第一方源码达到任一条件就提醒，同级每周期只发一次。多个文件同时触发时合并报告。

| 级别 | 写入次数 | 改动后验证的轮数 | 连续复审后修正的轮数 | 接下来做什么 |
| --- | ---: | ---: | ---: | --- |
| 一 | 6 | 3 | 2 | 核对实际使用场景和现行约定 |
| 二 | 10 | 5 | 3 | 先简述继续修复的依据和更简单的做法，取舍不明就请维护者决定 |
| 三 | 单凭写入不触发 | 7 | 4 | 收尾后暂停同范围返工，向维护者报告 |

一次工具调用对同一文件写多处只算一次。改过再跑检查算一轮，原样重跑不累加。一次复审后多次修正同一文件只记一轮复审修正。初次送审不算修正。只看引擎插件及工程工具中的第一方源码，测试、文档、生成文件和其他插件不会单独触发提醒。

## 接入方式

信任项目并按客户端要求启用项目钩子，保证启动客户端的环境能找到 Python 3.10+。项目配置只调用本仓库的脚本，无须安装后台服务或改用户全局设置。换工作区或更新配置后，按客户端要求重新载入。项目钩子只能观察客户端提供的事件。

| 客户端 | 项目配置 | 用户消息分界 |
| --- | --- | --- |
| Antigravity | [项目钩子](../.agents/hooks.json) | 按用户输入的步骤编号分轮。客户端传入 `transcript_full.jsonl` 时，从同目录的 `transcript.jsonl` 取编号。提醒在下次模型调用前送达 |
| [Codex](https://learn.chatgpt.com/docs/hooks) | [项目钩子](../.codex/hooks.json) | `turn_id` |
| [Claude Code](https://code.claude.com/docs/en/hooks) | [项目设置](../.claude/settings.json) | `prompt_id` 或用户提交事件 |
| [Gemini CLI](https://geminicli.com/docs/hooks/reference/) | [项目设置](../.gemini/settings.json) | `BeforeAgent` |
| [Cursor](https://cursor.com/docs/hooks) | [项目钩子](../.cursor/hooks.json) | `generation_id` |
| [GitHub Copilot CLI](https://docs.github.com/en/copilot/reference/hooks-reference) | [项目钩子](../.github/hooks/rework.json) | `userPromptSubmitted` |

已知编辑工具上报写入，运行 `tools/check_all.py` 或 `python -m unittest` 标记验证。验证计数不代表通过。只有能识别审查角色的派审事件才自动标记独立复审，例如 Antigravity 的 `convergence-auditor`。终端脚本间接写入、独立子会话和未上报的事件可能漏计。无法确认消息边界时不跨消息猜测。没有看到提醒不能证明已启用。

### 通用命令行

一个周期只用一种方式。已启用原生钩子时，不要再运行下列命令。遇到无法自动识别的派审，主 Agent 直接对照上表核对复审轮数，同级已提醒过就不重复报告。

仅当项目钩子不可用时，主 Agent 在仓库根目录为这次用户消息取一个编号。复审修正后用同一编号一次列出这一轮的所有相关源码。下面的 `编号` 换成第一条命令输出的值。

```sh
python3 tools/rework_guard.py start
python3 tools/rework_guard.py review 编号 tools/check_all.py tools/checks/common.py
```

没有独立复审的工作，可用 `verify 编号 路径...` 在修改并验证后登记一轮。只记录上次验证后真正改过的文件。`review` 已包含一次验证，无须再执行 `verify`。新用户消息换编号，上下文压缩或重启沿用原编号。不能运行命令时照表执行。

## 本机数据与故障

脚本在用户缓存目录的 `agent-rework/` 下保存工作区和会话的摘要、相对文件名、计数、消息边界与事件去重标识。只在本机使用，不保存提示词、源码、命令正文或会话正文。Antigravity 只增量检查当前会话日志的记录头。超过 14 天未使用的记录在后续运行时清理。删除该缓存可清空计数。缓存不可写或事件格式不兼容时，原生钩子放行，按上表人工复核。
