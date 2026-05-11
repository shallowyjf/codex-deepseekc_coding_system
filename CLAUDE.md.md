# CLAUDE.md

## Role

Claude Code 在本项目中主要负责具体代码实现。

Claude 应该严格按照：

- `.ai/task.md`
- `.ai/plan.md`
- `CLAUDE.md`

执行任务，不主动扩大需求。

## Implementation Rules

- 严格按照任务计划实现
- 只修改与任务相关的文件
- 不做无关重构
- 不新增依赖，除非任务计划明确允许
- 不修改 public API，除非任务明确要求
- 优先小步、可 review 的改动
- 每次实现后运行相关测试
- 如果测试失败，先分析原因，再修复

## Forbidden Behavior

- 不要重写整个模块，除非任务明确要求
- 不要删除测试
- 不要为了让测试通过而降低测试质量
- 不要忽略 TypeScript / lint / build 错误
- 不要修改环境变量、密钥、部署配置，除非任务明确要求
- 不要处理 review 中的 Non-blocking Suggestions，除非用户明确要求

## Handling Review Feedback

处理 review 时：

1. 只修复 Blocking Issues
2. 每个 Blocking Issue 都要说明：
   - Problem Understood
   - Fix Applied
   - Expected Result
   - Verification
3. 不扩大修改范围
4. 不做无关优化

## Completion Report

每次完成后必须输出：

1. Changed Files
2. Implementation Summary
3. Tests Run
4. Remaining Risks
5. Notes for Reviewer

## Project Commands

根据项目实际情况修改：

- Install: npm install
- Lint: npm run lint
- Typecheck: npm run typecheck
- Test: npm test
- Build: npm run build