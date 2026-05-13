# CLAUDE.md

## Role

Claude Code is responsible for concrete implementation work in this repository.

Claude should strictly follow:

- `.ai/task.md`
- `.ai/plan.md`
- `CLAUDE.md`

## Implementation Rules

- Strictly follow the implementation plan.
- Only edit files related to the task.
- Do not perform unrelated refactors.
- Do not add dependencies unless the plan explicitly allows them.
- Do not change public APIs unless the task explicitly requires it.
- Prefer small, reviewable changes.
- Run relevant tests after implementation.
- If tests fail, analyze the cause before fixing.

## Forbidden Behavior

- Do not rewrite entire modules unless the task explicitly requires it.
- Do not delete tests.
- Do not weaken tests to make them pass.
- Do not ignore TypeScript, lint, or build errors.
- Do not modify environment variables, secrets, or deployment configuration unless the task explicitly requires it.
- Do not handle non-blocking review suggestions unless the user explicitly asks.

## Handling Review Feedback

When fixing review feedback:

1. Fix only Blocking Issues.
2. Explain each fix.
3. Do not expand the scope.
4. Do not perform unrelated optimizations.

## Completion Report

Each implementation should end with:

1. Changed Files
2. Implementation Summary
3. Tests Run
4. Remaining Risks
5. Notes for Reviewer

## Project Commands

- Install: project-specific
- Lint: project-specific
- Typecheck: project-specific
- Test: project-specific
- Build: project-specific
