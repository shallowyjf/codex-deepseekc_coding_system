# AI Development Workflow

本项目使用一套本地 AI 协作工作流，将 **Codex** 和 **Claude Code** 分工使用：

- **Codex**：负责任务规划、方案设计、代码审查、最终验收
- **Claude Code**：负责具体代码实现、修复 Blocking Issues
- **VS Code**：作为任务入口和人工控制台
- **Git**：作为安全边界、diff 检查和回滚机制

---

## 1. 工作流目标

本项目的 AI 工作流目标是让功能开发过程具备：

- 明确的任务入口
- 可追踪的实现计划
- 受控的代码修改范围
- 标准化的 Code Review
- 明确的修复方向
- 可验证的预期结果
- 可归档的任务记录

核心原则：

> Codex 默认只读，Claude 负责实现，最终提交由人工确认。

---

## 2. 角色分工

### Codex

Codex 在本项目中主要负责：

1. 阅读任务和代码上下文
2. 生成实现计划
3. 分析影响范围
4. 设计测试方案
5. 审查 Claude Code 的实现
6. 输出 Blocking Issues、修改方向和预期结果
7. 做最终验收

默认情况下，Codex 不直接修改业务代码。

---

### Claude Code

Claude Code 在本项目中主要负责：

1. 按照 Codex 的计划实现功能
2. 修改相关代码和测试
3. 运行本地检查
4. 根据 Codex Review 修复 Blocking Issues
5. 输出实现报告和测试结果

Claude 不应主动扩大需求范围。

---

## 3. 项目结构

```text
project-root/
├─ AGENTS.md
├─ CLAUDE.md
├─ README.md
│
├─ .ai/
│  ├─ task.md
│  ├─ plan.md
│  ├─ review.md
│  ├─ final-review.md
│  │
│  ├─ workflows/
│  │  └─ codex-claude.json
│  │
│  ├─ prompts/
│  │  ├─ 01-codex-plan.md
│  │  ├─ 02-claude-implement.md
│  │  ├─ 03-codex-review.md
│  │  ├─ 04-claude-fix-review.md
│  │  └─ 05-codex-final-review.md
│  │
│  ├─ logs/
│  │  ├─ codex-plan.log
│  │  ├─ claude-implement.log
│  │  ├─ codex-review.log
│  │  ├─ claude-fix.log
│  │  └─ codex-final-review.log
│  │
│  └─ archive/
│
├─ scripts/
│  └─ ai-workflow.ps1
│
└─ .vscode/
   └─ tasks.json
