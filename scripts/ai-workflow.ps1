param(
  [ValidateSet("Plan", "Implement", "Checks", "Review", "Fix", "FinalReview", "Full", "FullWithFix")]
  [string]$Stage = "Full",

  [string]$WorkflowFile = ".ai/workflows/codex-claude.json",

  [string]$TaskFile = "",

  [string]$ClaudeCommand = "claude",

  [string]$CodexCommand = "codex"
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).ProviderPath
Set-Location $ProjectRoot

function Resolve-ProjectPath {
  param([string]$Path)

  if ([System.IO.Path]::IsPathRooted($Path)) {
    return $Path
  }

  return Join-Path $ProjectRoot $Path
}

function Ensure-Dir {
  param([string]$Path)

  if (!(Test-Path -LiteralPath $Path)) {
    New-Item -ItemType Directory -Path $Path | Out-Null
  }
}

function Ensure-ParentDir {
  param([string]$Path)

  $parent = Split-Path -Parent $Path
  if ($parent -ne "") {
    Ensure-Dir $parent
  }
}

function Read-Text {
  param([string]$Path)

  $resolvedPath = Resolve-ProjectPath $Path
  if (!(Test-Path -LiteralPath $resolvedPath)) {
    throw "File not found: $Path"
  }

  return Get-Content -LiteralPath $resolvedPath -Raw -Encoding UTF8
}

function Write-Section {
  param([string]$Title)

  Write-Host ""
  Write-Host "============================================================"
  Write-Host $Title
  Write-Host "============================================================"
}

function Get-ConfigInt {
  param(
    [object]$Object,
    [string]$Name,
    [int]$DefaultValue,
    [int]$MinimumValue = 1
  )

  if ($null -eq $Object) {
    return $DefaultValue
  }

  $property = $Object.PSObject.Properties[$Name]
  if ($null -eq $property -or $null -eq $property.Value) {
    return $DefaultValue
  }

  $value = [int]$property.Value
  if ($value -lt $MinimumValue) {
    return $MinimumValue
  }

  return $value
}

function Quote-CommandLineArgument {
  param([string]$Value)

  if ($null -eq $Value) {
    return '""'
  }

  if ($Value -notmatch '[\s"]') {
    return $Value
  }

  return '"' + ($Value -replace '"', '\"') + '"'
}

function Join-CommandLineArguments {
  param([string[]]$Arguments)

  return (($Arguments | ForEach-Object { Quote-CommandLineArgument $_ }) -join " ")
}

function Stop-ProcessTree {
  param([int]$ProcessId)

  $ids = New-Object System.Collections.Generic.List[int]

  function Add-ChildProcessIds {
    param([int]$ParentProcessId)

    $children = @()
    try {
      $children = Get-CimInstance Win32_Process -Filter "ParentProcessId=$ParentProcessId" -ErrorAction Stop
    } catch {
      $children = Get-WmiObject Win32_Process -Filter "ParentProcessId=$ParentProcessId" -ErrorAction SilentlyContinue
    }

    foreach ($child in $children) {
      Add-ChildProcessIds -ParentProcessId ([int]$child.ProcessId)
      $ids.Add([int]$child.ProcessId)
    }
  }

  Add-ChildProcessIds -ParentProcessId $ProcessId
  $ids.Add($ProcessId)

  foreach ($id in $ids) {
    try {
      Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
    } catch {
      Write-Verbose "Failed to stop process ${id}: $_"
    }
  }
}

function Invoke-WithInput {
  param(
    [string]$InputText,
    [string]$Command,
    [string[]]$Arguments,
    [string]$OutputFile
  )

  Ensure-ParentDir $OutputFile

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
    -Command $CodexCommand `
    -Arguments @("exec", "--ephemeral", "--sandbox", $Sandbox, $Prompt) `
    -OutputFile $OutputFile
}

function New-ClaudeRunner {
  param([string]$LogsDir)

  $runnerPath = Join-Path $LogsDir "claude-runner.ps1"
  $runner = @'
param(
  [string]$InputFile,
  [string]$OutputFile,
  [string]$Command
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Get-Content -LiteralPath $InputFile -Raw -Encoding UTF8 |
  & $Command -p --output-format text 2>&1 |
  Tee-Object -FilePath $OutputFile

exit $LASTEXITCODE
'@

  Set-Content -LiteralPath $runnerPath -Value $runner -Encoding UTF8
  return $runnerPath
}

function Add-LogFileToCombinedLog {
  param(
    [string]$CombinedLog,
    [string]$AttemptLog,
    [int]$Attempt,
    [string]$Status
  )

  Add-Content -LiteralPath $CombinedLog -Encoding UTF8 -Value ""
  Add-Content -LiteralPath $CombinedLog -Encoding UTF8 -Value "## Attempt $Attempt - $Status"
  Add-Content -LiteralPath $CombinedLog -Encoding UTF8 -Value ""

  if (Test-Path -LiteralPath $AttemptLog) {
    Get-Content -LiteralPath $AttemptLog -Encoding UTF8 | Add-Content -LiteralPath $CombinedLog -Encoding UTF8
  } else {
    Add-Content -LiteralPath $CombinedLog -Encoding UTF8 -Value "(attempt produced no log output)"
  }
}

function Invoke-Claude {
  param(
    [string]$InputText,
    [string]$OutputFile,
    [object]$ClaudeConfig,
    [string]$LogsDir
  )

  $checkIntervalSeconds = Get-ConfigInt -Object $ClaudeConfig -Name "checkIntervalSeconds" -DefaultValue 30
  $idleTimeoutSeconds = Get-ConfigInt -Object $ClaudeConfig -Name "idleTimeoutSeconds" -DefaultValue 900
  $totalTimeoutSeconds = Get-ConfigInt -Object $ClaudeConfig -Name "totalTimeoutSeconds" -DefaultValue 7200
  $maxAttempts = Get-ConfigInt -Object $ClaudeConfig -Name "maxAttempts" -DefaultValue 3

  $resolvedOutputFile = Resolve-ProjectPath $OutputFile
  $resolvedLogsDir = Resolve-ProjectPath $LogsDir
  Ensure-Dir $resolvedLogsDir
  Ensure-ParentDir $resolvedOutputFile

  $runnerPath = New-ClaudeRunner -LogsDir $resolvedLogsDir
  $baseName = [System.IO.Path]::GetFileNameWithoutExtension($resolvedOutputFile)
  $inputFile = Join-Path $resolvedLogsDir "$baseName.input.tmp"

  Set-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value "# Claude watchdog log"
  Add-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value ""
  Add-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value "- Command: $ClaudeCommand -p --output-format text"
  Add-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value "- Max attempts: $maxAttempts"
  Add-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value "- Idle timeout seconds: $idleTimeoutSeconds"
  Add-Content -LiteralPath $resolvedOutputFile -Encoding UTF8 -Value "- Total timeout seconds: $totalTimeoutSeconds"

  for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
    $attemptInput = $InputText
    if ($attempt -gt 1) {
      $attemptInput = @"
$InputText

# Recovery Notice

The previous Claude Code run timed out. Inspect the current working tree, keep any useful partial changes, and continue the same stage without expanding scope.
"@
    }

    Set-Content -LiteralPath $inputFile -Value $attemptInput -Encoding UTF8

    $attemptLog = Join-Path $resolvedLogsDir ("{0}.attempt-{1}.log" -f $baseName, $attempt)
    if (Test-Path -LiteralPath $attemptLog) {
      Remove-Item -LiteralPath $attemptLog -Force
    }

    Write-Host ""
    Write-Host ">>> Claude attempt $attempt of $maxAttempts"

    $arguments = Join-CommandLineArguments @(
      "-NoProfile",
      "-ExecutionPolicy",
      "Bypass",
      "-File",
      $runnerPath,
      "-InputFile",
      $inputFile,
      "-OutputFile",
      $attemptLog,
      "-Command",
      $ClaudeCommand
    )

    $process = Start-Process -FilePath "powershell" -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $attemptStartedAt = Get-Date
    $lastOutputAt = $attemptStartedAt
    $timedOut = $false
    $timeoutReason = ""

    while (-not $process.HasExited) {
      Start-Sleep -Seconds $checkIntervalSeconds

      if (Test-Path -LiteralPath $attemptLog) {
        $attemptFile = Get-Item -LiteralPath $attemptLog
        if ($attemptFile.LastWriteTime -gt $lastOutputAt) {
          $lastOutputAt = $attemptFile.LastWriteTime
        }
      }

      $now = Get-Date
      $idleSeconds = ($now - $lastOutputAt).TotalSeconds
      $totalSeconds = ($now - $attemptStartedAt).TotalSeconds

      if ($idleSeconds -ge $idleTimeoutSeconds) {
        $timedOut = $true
        $timeoutReason = "No output for $([int]$idleSeconds) seconds."
        break
      }

      if ($totalSeconds -ge $totalTimeoutSeconds) {
        $timedOut = $true
        $timeoutReason = "Attempt exceeded $([int]$totalSeconds) seconds."
        break
      }
    }

    if ($timedOut) {
      Write-Host "Claude attempt $attempt timed out: $timeoutReason"
      Stop-ProcessTree -ProcessId $process.Id
      try {
        Wait-Process -Id $process.Id -Timeout 5 -ErrorAction SilentlyContinue
      } catch {
        Write-Verbose "Timed out waiting for Claude runner to exit: $_"
      }
      Add-Content -LiteralPath $attemptLog -Encoding UTF8 -Value ""
      Add-Content -LiteralPath $attemptLog -Encoding UTF8 -Value "[watchdog] Timed out: $timeoutReason"
      Add-LogFileToCombinedLog -CombinedLog $resolvedOutputFile -AttemptLog $attemptLog -Attempt $attempt -Status "timed out"

      if ($attempt -lt $maxAttempts) {
        Write-Host "Restarting Claude for the same stage."
        continue
      }

      throw "Claude timed out after $maxAttempts attempt(s). See $OutputFile"
    }

    $process.Refresh()
    $exitCode = $process.ExitCode
    Add-LogFileToCombinedLog -CombinedLog $resolvedOutputFile -AttemptLog $attemptLog -Attempt $attempt -Status "exit code $exitCode"

    if ($exitCode -eq 0) {
      return
    }

    throw "$ClaudeCommand failed with exit code $exitCode. See $OutputFile"
  }
}

function Run-Checks {
  param([array]$Commands)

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

  cmd /c "git rev-parse --is-inside-work-tree >NUL 2>NUL"
  if ($LASTEXITCODE -ne 0) {
    return ""
  }

  cmd /c "git rev-parse --verify `"$BaseBranch`" >NUL 2>NUL"
  if ($LASTEXITCODE -eq 0) {
    return git diff "$BaseBranch...HEAD"
  }

  return git diff
}

$resolvedWorkflowFile = Resolve-ProjectPath $WorkflowFile
if (!(Test-Path -LiteralPath $resolvedWorkflowFile)) {
  throw "Workflow file not found: $WorkflowFile"
}

$config = Get-Content -LiteralPath $resolvedWorkflowFile -Raw -Encoding UTF8 | ConvertFrom-Json

$baseBranch = $config.baseBranch
$paths = $config.paths
$policy = $config.policy
$claude = $config.claude

if ($TaskFile -ne "") {
  $taskPath = $TaskFile
} else {
  $taskPath = $paths.task
}

Ensure-Dir (Resolve-ProjectPath $paths.logsDir)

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
    -Prompt "Produce an implementation plan from the supplied task and planning prompt. Plan only; do not edit files." `
    -OutputFile $paths.plan `
    -Sandbox $policy.codexSandbox

  Copy-Item -LiteralPath (Resolve-ProjectPath $paths.plan) -Destination (Resolve-ProjectPath $codexPlanLog) -Force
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
    -OutputFile $claudeImplementLog `
    -ClaudeConfig $claude `
    -LogsDir $paths.logsDir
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
    -Prompt "Perform a strict code review from the supplied task, plan, diff, and review prompt. Review only; do not edit files." `
    -OutputFile $paths.review `
    -Sandbox $policy.codexSandbox

  Copy-Item -LiteralPath (Resolve-ProjectPath $paths.review) -Destination (Resolve-ProjectPath $codexReviewLog) -Force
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
    -OutputFile $claudeFixLog `
    -ClaudeConfig $claude `
    -LogsDir $paths.logsDir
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
    -Prompt "Perform the final acceptance review from the supplied task, plan, previous review, diff, and final review prompt. Review only; do not edit files." `
    -OutputFile $paths.finalReview `
    -Sandbox $policy.codexSandbox

  Copy-Item -LiteralPath (Resolve-ProjectPath $paths.finalReview) -Destination (Resolve-ProjectPath $codexFinalReviewLog) -Force
}

Write-Section "AI Workflow Started"
Write-Host "Workflow: $($config.name)"
Write-Host "Stage: $Stage"
Write-Host "Task: $taskPath"
Write-Host "Base branch: $baseBranch"

Write-Section "Git Status"
cmd /c "git rev-parse --is-inside-work-tree >NUL 2>NUL"
if ($LASTEXITCODE -eq 0) {
  git status --short
} else {
  Write-Host "Not a git repository."
}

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
