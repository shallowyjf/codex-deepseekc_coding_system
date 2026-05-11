param(
  [ValidateSet("Plan", "Implement", "Checks", "Review", "Fix", "FinalReview", "Full", "FullWithFix")]
  [string]$Stage = "Full",

  [string]$WorkflowFile = ".ai/workflows/codex-claude.json",

  [string]$TaskFile = ""
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Ensure-Dir {
  param([string]$Path)

  if (!(Test-Path $Path)) {
    New-Item -ItemType Directory -Path $Path | Out-Null
  }
}

function Read-Text {
  param([string]$Path)

  if (!(Test-Path $Path)) {
    throw "File not found: $Path"
  }

  return Get-Content $Path -Raw -Encoding UTF8
}

function Write-Section {
  param([string]$Title)

  Write-Host ""
  Write-Host "============================================================"
  Write-Host $Title
  Write-Host "============================================================"
}

function Invoke-WithInput {
  param(
    [string]$InputText,
    [string]$Command,
    [string[]]$Arguments,
    [string]$OutputFile
  )

  $InputText |
    & $Command @Arguments 2>&1 |
    Tee-Object -FilePath $OutputFile

  if ($LASTEXITCODE -ne 0) {
    throw "$Command failed with exit code $LASTEXITCODE"
  }
}

function Invoke-Codex {
  param(
    [string]$InputText,
    [string]$Prompt,
    [string]$OutputFile,
    [string]$Sandbox
  )

  Invoke-WithInput `
    -InputText $InputText `
    -Command "codex" `
    -Arguments @("exec", "--ephemeral", "--sandbox", $Sandbox, $Prompt) `
    -OutputFile $OutputFile
}

function Invoke-Claude {
  param(
    [string]$InputText,
    [string]$OutputFile
  )

  Invoke-WithInput `
    -InputText $InputText `
    -Command "claude" `
    -Arguments @("-p", "--output-format", "text") `
    -OutputFile $OutputFile
}

function Run-Checks {
  param(
    [array]$Commands
  )

  Write-Section "Running local checks"

  foreach ($cmd in $Commands) {
    Write-Host ""
    Write-Host ">>> $cmd"
    cmd /c $cmd

    if ($LASTEXITCODE -ne 0) {
      throw "Check failed: $cmd"
    }
  }
}

function Get-GitDiff {
  param([string]$BaseBranch)

  return git diff "$BaseBranch...HEAD"
}

if (!(Test-Path $WorkflowFile)) {
  throw "Workflow file not found: $WorkflowFile"
}

$config = Get-Content $WorkflowFile -Raw -Encoding UTF8 | ConvertFrom-Json

$baseBranch = $config.baseBranch
$paths = $config.paths
$policy = $config.policy

if ($TaskFile -ne "") {
  $taskPath = $TaskFile
} else {
  $taskPath = $paths.task
}

Ensure-Dir $paths.logsDir

$planPromptPath = Join-Path $paths.promptsDir "01-codex-plan.md"
$implPromptPath = Join-Path $paths.promptsDir "02-claude-implement.md"
$reviewPromptPath = Join-Path $paths.promptsDir "03-codex-review.md"
$fixPromptPath = Join-Path $paths.promptsDir "04-claude-fix-review.md"
$finalReviewPromptPath = Join-Path $paths.promptsDir "05-codex-final-review.md"

$codexPlanLog = Join-Path $paths.logsDir "codex-plan.log"
$claudeImplementLog = Join-Path $paths.logsDir "claude-implement.log"
$codexReviewLog = Join-Path $paths.logsDir "codex-review.log"
$claudeFixLog = Join-Path $paths.logsDir "claude-fix.log"
$codexFinalReviewLog = Join-Path $paths.logsDir "codex-final-review.log"

function Run-Plan {
  Write-Section "Stage: Codex Plan"

  $task = Read-Text $taskPath
  $prompt = Read-Text $planPromptPath

  $input = @"
# User Task

$task

# Planning Prompt

$prompt
"@

  Invoke-Codex `
    -InputText $input `
    -Prompt "请根据输入任务和规划要求输出实现计划。只做规划，不要修改文件。" `
    -OutputFile $paths.plan `
    -Sandbox $policy.codexSandbox

  Copy-Item $paths.plan $codexPlanLog -Force
}

function Run-Implement {
  Write-Section "Stage: Claude Implement"

  $task = Read-Text $taskPath
  $plan = Read-Text $paths.plan
  $prompt = Read-Text $implPromptPath

  $input = @"
# User Task

$task

# Implementation Prompt

$prompt

# Codex Plan

$plan
"@

  Invoke-Claude `
    -InputText $input `
    -OutputFile $claudeImplementLog
}

function Run-Review {
  Write-Section "Stage: Codex Review"

  $task = Read-Text $taskPath
  $plan = Read-Text $paths.plan
  $prompt = Read-Text $reviewPromptPath
  $diff = Get-GitDiff $baseBranch

  $input = @"
# User Task

$task

# Codex Plan

$plan

# Current Git Diff

$diff

# Review Prompt

$prompt
"@

  Invoke-Codex `
    -InputText $input `
    -Prompt "请基于输入内容进行严格 code review。只审查，不要修改文件。" `
    -OutputFile $paths.review `
    -Sandbox $policy.codexSandbox

  Copy-Item $paths.review $codexReviewLog -Force
}

function Run-Fix {
  Write-Section "Stage: Claude Fix Blocking Issues"

  $task = Read-Text $taskPath
  $plan = Read-Text $paths.plan
  $review = Read-Text $paths.review
  $prompt = Read-Text $fixPromptPath

  $input = @"
# User Task

$task

# Codex Plan

$plan

# Review

$review

# Fix Prompt

$prompt
"@

  Invoke-Claude `
    -InputText $input `
    -OutputFile $claudeFixLog
}

function Run-FinalReview {
  Write-Section "Stage: Codex Final Review"

  $task = Read-Text $taskPath
  $plan = Read-Text $paths.plan
  $review = Read-Text $paths.review
  $prompt = Read-Text $finalReviewPromptPath
  $diff = Get-GitDiff $baseBranch

  $input = @"
# User Task

$task

# Codex Plan

$plan

# Previous Review

$review

# Current Git Diff

$diff

# Final Review Prompt

$prompt
"@

  Invoke-Codex `
    -InputText $input `
    -Prompt "请做最终验收 review。只审查，不要修改文件。" `
    -OutputFile $paths.finalReview `
    -Sandbox $policy.codexSandbox

  Copy-Item $paths.finalReview $codexFinalReviewLog -Force
}

Write-Section "AI Workflow Started"
Write-Host "Workflow: $($config.name)"
Write-Host "Stage: $Stage"
Write-Host "Task: $taskPath"
Write-Host "Base branch: $baseBranch"

Write-Section "Git Status"
git status --short

switch ($Stage) {
  "Plan" {
    Run-Plan
  }

  "Implement" {
    Run-Implement
  }

  "Checks" {
    Run-Checks $config.commands.checks
  }

  "Review" {
    Run-Review
  }

  "Fix" {
    Run-Fix
    Run-Checks $config.commands.checks
  }

  "FinalReview" {
    Run-FinalReview
  }

  "Full" {
    Run-Plan
    Run-Implement
    Run-Checks $config.commands.checks
    Run-Review
  }

  "FullWithFix" {
    Run-Plan
    Run-Implement
    Run-Checks $config.commands.checks
    Run-Review
    Run-Fix
    Run-Checks $config.commands.checks
    Run-FinalReview
  }
}

Write-Section "AI Workflow Finished"
Write-Host "Plan:         $($paths.plan)"
Write-Host "Review:       $($paths.review)"
Write-Host "Final Review: $($paths.finalReview)"
Write-Host ""
Write-Host "Next suggested command:"
Write-Host "git diff"