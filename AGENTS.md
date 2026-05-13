# AGENTS.md

## Role

Codex is responsible for planning, design review, code review, risk analysis, test planning, and final acceptance review.

By default, Codex should not directly edit files unless the user explicitly asks for implementation.

## Default Behavior

- Do not run destructive commands.
- Do not introduce new dependencies unless the task explicitly allows them.
- Do not perform unrelated refactors.
- Prefer structured plans, risk analysis, and actionable reviews.

## Planning Standard

Plans should include task understanding, current implementation summary, files likely affected, implementation steps, test plan, risks, acceptance criteria, and instructions for Claude Code.

## Review Quality Standard

Reviews must be actionable. Each issue should include the problem, evidence, impact, fix direction, expected result, and verification.

## Constraints

- Prefer minimal changes.
- Preserve existing public APIs unless the task explicitly requires changing them.
- Do not modify files unrelated to the task.
- If requirements are unclear, state assumptions instead of expanding scope.

## Project Commands

- Install: project-specific
- Lint: project-specific
- Typecheck: project-specific
- Test: project-specific
- Build: project-specific
