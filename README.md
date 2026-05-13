# Codex-Claude Local Workflow

这是一个可复制到任意项目中的本地 AI 工作流工具包，用 Codex 负责规划和 review，用 Claude Code 负责实现和修复。它提供一套固定目录、VS Code 任务、PowerShell 运行脚本，以及 Claude 超时后的自动重试机制。

## 目录结构

```text
.ai/
  task.md                         # 当前任务描述
  plan.md                         # Codex 规划输出
  review.md                       # Codex review 输出
  final-review.md                 # Codex 最终 review 输出
  prompts/                        # 各阶段提示词
  workflows/codex-claude.json     # 工作流配置
.vscode/tasks.json                # VS Code 任务入口
scripts/
  ai-workflow.ps1                 # 执行工作流
  install-ai-workflow.ps1         # 安装到其他项目
AGENTS.md                         # Codex 角色与项目索引
CLAUDE.md                         # Claude Code 角色与项目索引
```

运行过程中会自动创建 `.ai/logs/`，其中保存 Codex/Claude 日志和 Claude 每次尝试的独立日志。

## 安装到其他项目

在本工具项目根目录运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-ai-workflow.ps1 -TargetPath D:\path\to\project
```

常用参数：

```powershell
# 覆盖工作流模板和无效的 .vscode/tasks.json
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-ai-workflow.ps1 -TargetPath D:\path\to\project -Force

# 控制写入 AGENTS.md / CLAUDE.md 的项目索引规模
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-ai-workflow.ps1 -TargetPath D:\path\to\project -MaxDepth 3 -MaxEntries 200
```

安装器会：

- 创建 `.ai/`、`.ai/prompts/`、`.ai/workflows/`、`scripts/`、`.vscode/`。
- 复制工作流脚本、提示词和配置。
- 合并 VS Code tasks，不删除目标项目已有任务。
- 追加或更新 `AGENTS.md` / `CLAUDE.md` 中的 `AI-WORKFLOW PROJECT INDEX` 受控区块。
- 保留已有 agent 角色、规则和其他手写内容。

## 使用工作流

先编辑目标项目中的 `.ai/task.md`，写清楚任务、验收标准和约束。

然后在目标项目根目录运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Full
```

常用阶段：

```powershell
# 只让 Codex 生成实现计划
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Plan

# 按已有 .ai/plan.md 调 Claude Code 实现
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Implement

# 只运行本地检查
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Checks

# 让 Codex review 当前 diff
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Review

# 让 Claude Code 只修复 Blocking Issues，并运行检查
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Fix

# 完整流程：Plan -> Implement -> Checks -> Review -> Fix -> Checks -> FinalReview
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage FullWithFix
```

也可以直接从 VS Code 的 Task 面板运行 `AI Workflow: Full`、`AI Workflow: Plan Only` 等任务。

## 配置

主要配置在 `.ai/workflows/codex-claude.json`：

```json
{
  "baseBranch": "main",
  "commands": {
    "checks": [
      "npm run lint --if-present",
      "npm run typecheck --if-present",
      "npm test --if-present",
      "npm run build --if-present"
    ]
  },
  "policy": {
    "codexSandbox": "read-only"
  },
  "claude": {
    "checkIntervalSeconds": 30,
    "idleTimeoutSeconds": 900,
    "totalTimeoutSeconds": 7200,
    "maxAttempts": 3
  }
}
```

Claude watchdog 行为：

- 每 `checkIntervalSeconds` 秒检查一次 Claude 进程。
- 如果 Claude 连续 `idleTimeoutSeconds` 秒没有产生日志输出，会终止当前 Claude 进程树。
- 如果单次运行超过 `totalTimeoutSeconds` 秒，也会终止当前 Claude 进程树。
- 同一阶段最多重试 `maxAttempts` 次。
- 重试时会复用同一输入，并提示 Claude 检查已有改动后继续当前阶段。

## 自定义命令

如果本机命令名不是默认的 `codex` 或 `claude`，可以传入自定义命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Full -CodexCommand codex -ClaudeCommand claude
```

如果任务文件不在默认位置：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ai-workflow.ps1 -Stage Full -TaskFile .ai/my-task.md
```

## 推荐使用顺序

1. 在目标项目运行安装器。
2. 修改 `.ai/task.md`，写清楚任务和验收标准。
3. 运行 `Plan`，检查 `.ai/plan.md` 是否符合预期。
4. 运行 `Implement` 或 `Full`。
5. 根据 `.ai/review.md` 决定是否运行 `Fix`。
6. 最后检查 `git diff`、测试输出和 `.ai/logs/`。

## 注意事项

- 首版只依赖 PowerShell、Git、Codex CLI 和 Claude CLI。
- `.ai/logs/` 是运行时产物，不需要手动创建。
- 安装器不会改写已有 agent 角色，只管理标记区块内的项目索引。
- 如果目标项目没有 Git 仓库，工作流仍可运行；review 阶段不会拿到 git diff。
