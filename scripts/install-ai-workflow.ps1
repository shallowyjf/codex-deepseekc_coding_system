param(
  [Parameter(Mandatory = $true)]
  [string]$TargetPath,

  [switch]$Force,

  [int]$MaxDepth = 3,

  [int]$MaxEntries = 200
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$SourceRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).ProviderPath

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

function Resolve-TargetPath {
  param(
    [string]$Root,
    [string]$RelativePath
  )

  return Join-Path $Root $RelativePath
}

function Copy-TemplateFile {
  param(
    [string]$RelativePath,
    [string]$TargetRoot,
    [switch]$AllowOverwrite
  )

  $source = Join-Path $SourceRoot $RelativePath
  $target = Join-Path $TargetRoot $RelativePath

  if (!(Test-Path -LiteralPath $source)) {
    throw "Template file not found: $RelativePath"
  }

  Ensure-ParentDir $target

  $sourceFull = (Resolve-Path $source).ProviderPath
  $targetFull = $target
  if (Test-Path -LiteralPath $target) {
    $targetFull = (Resolve-Path $target).ProviderPath
  }

  if ($sourceFull -ieq $targetFull) {
    return
  }

  if ((Test-Path -LiteralPath $target) -and -not $AllowOverwrite) {
    return
  }

  Copy-Item -LiteralPath $source -Destination $target -Force
}

function New-WorkflowTask {
  param(
    [string]$Label,
    [string]$Stage,
    [string]$Group
  )

  return [ordered]@{
    label = $Label
    type = "shell"
    command = "powershell"
    args = @(
      "-NoProfile",
      "-ExecutionPolicy",
      "Bypass",
      "-File",
      "scripts/ai-workflow.ps1",
      "-Stage",
      $Stage
    )
    group = $Group
    problemMatcher = @()
  }
}

function Get-WorkflowTasks {
  return @(
    (New-WorkflowTask -Label "AI Workflow: Full" -Stage "Full" -Group "build"),
    (New-WorkflowTask -Label "AI Workflow: Plan Only" -Stage "Plan" -Group "build"),
    (New-WorkflowTask -Label "AI Workflow: Review Only" -Stage "Review" -Group "test"),
    (New-WorkflowTask -Label "AI Workflow: Fix Blocking Issues" -Stage "Fix" -Group "build"),
    (New-WorkflowTask -Label "AI Workflow: Final Review" -Stage "FinalReview" -Group "test"),
    (New-WorkflowTask -Label "AI Workflow: Full With Fix" -Stage "FullWithFix" -Group "build")
  )
}

function Install-VSCodeTasks {
  param([string]$TargetRoot)

  $tasksPath = Join-Path $TargetRoot ".vscode/tasks.json"
  Ensure-ParentDir $tasksPath

  $workflowTasks = Get-WorkflowTasks
  $workflowLabels = @($workflowTasks | ForEach-Object { $_.label })

  if (Test-Path -LiteralPath $tasksPath) {
    try {
      $tasksJson = Get-Content -LiteralPath $tasksPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
      if (-not $Force) {
        throw "Existing .vscode/tasks.json is not valid JSON. Re-run with -Force to replace it."
      }

      $tasksJson = [pscustomobject]@{
        version = "2.0.0"
        tasks = @()
      }
    }

    if ($null -eq $tasksJson.PSObject.Properties["version"]) {
      Add-Member -InputObject $tasksJson -MemberType NoteProperty -Name "version" -Value "2.0.0"
    }

    if ($null -eq $tasksJson.PSObject.Properties["tasks"]) {
      Add-Member -InputObject $tasksJson -MemberType NoteProperty -Name "tasks" -Value @()
    }

    $existingTasks = @($tasksJson.tasks) | Where-Object {
      $workflowLabels -notcontains $_.label
    }

    $tasksJson.tasks = @($existingTasks + $workflowTasks)
  } else {
    $tasksJson = [ordered]@{
      version = "2.0.0"
      tasks = $workflowTasks
    }
  }

  $tasksJson | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $tasksPath -Encoding UTF8
}

function Test-ExcludedPath {
  param(
    [string]$RelativePath,
    [string]$Name,
    [bool]$IsDirectory
  )

  $normalized = $RelativePath -replace "\\", "/"
  $excludedNames = @(".git", "node_modules", "dist", "build", ".next", ".cache", "coverage", "target", "bin", "obj")
  $excludedPrefixes = @(".ai/logs")

  if ($IsDirectory -and ($excludedNames -contains $Name)) {
    return $true
  }

  foreach ($prefix in $excludedPrefixes) {
    if ($normalized -eq $prefix -or $normalized.StartsWith("$prefix/")) {
      return $true
    }
  }

  return $false
}

function Get-RelativeProjectPath {
  param(
    [string]$Root,
    [string]$FullName
  )

  $rootNormalized = $Root.TrimEnd("\", "/")
  return ($FullName.Substring($rootNormalized.Length).TrimStart("\", "/") -replace "\\", "/")
}

function Get-ProjectEntries {
  param(
    [string]$Root,
    [int]$Depth,
    [int]$MaxDepth,
    [int]$MaxEntries,
    [System.Collections.Generic.List[object]]$Entries
  )

  if ($Depth -gt $MaxDepth -or $Entries.Count -ge $MaxEntries) {
    return
  }

  $items = Get-ChildItem -LiteralPath $Root -Force | Sort-Object -Property @{ Expression = { if ($_.PSIsContainer) { 0 } else { 1 } } }, Name

  foreach ($item in $items) {
    if ($Entries.Count -ge $MaxEntries) {
      return
    }

    $relativePath = Get-RelativeProjectPath -Root $script:TargetRoot -FullName $item.FullName
    if (Test-ExcludedPath -RelativePath $relativePath -Name $item.Name -IsDirectory $item.PSIsContainer) {
      continue
    }

    $Entries.Add([pscustomobject]@{
      RelativePath = $relativePath
      Name = $item.Name
      Depth = $Depth
      IsDirectory = $item.PSIsContainer
    })

    if ($item.PSIsContainer) {
      Get-ProjectEntries -Root $item.FullName -Depth ($Depth + 1) -MaxDepth $MaxDepth -MaxEntries $MaxEntries -Entries $Entries
    }
  }
}

function Get-ProjectIndexMarkdown {
  param(
    [string]$TargetRoot,
    [int]$MaxDepth,
    [int]$MaxEntries
  )

  $script:TargetRoot = $TargetRoot
  $entries = New-Object System.Collections.Generic.List[object]
  Get-ProjectEntries -Root $TargetRoot -Depth 1 -MaxDepth $MaxDepth -MaxEntries $MaxEntries -Entries $entries

  $keyFileNames = @(
    "package.json",
    "pnpm-lock.yaml",
    "yarn.lock",
    "package-lock.json",
    "tsconfig.json",
    "vite.config.ts",
    "vite.config.js",
    "next.config.js",
    "next.config.mjs",
    "pyproject.toml",
    "requirements.txt",
    "Cargo.toml",
    "go.mod",
    "pom.xml",
    "build.gradle",
    "README.md",
    ".env.example"
  )

  $sourceDirNames = @("src", "app", "lib", "packages", "apps", "components", "pages", "tests", "test", "__tests__")
  $keyFiles = @($entries | Where-Object { -not $_.IsDirectory -and ($keyFileNames -contains $_.Name) } | Select-Object -First 40)
  $sourceDirs = @($entries | Where-Object { $_.IsDirectory -and ($sourceDirNames -contains $_.Name) } | Select-Object -First 40)

  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add("## Project Index")
  $lines.Add("")
  $lines.Add("Generated by the Codex-Claude workflow installer on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss K').")
  $lines.Add("")
  $lines.Add("### Key Files")

  if ($keyFiles.Count -eq 0) {
    $lines.Add("- No common key files detected.")
  } else {
    foreach ($file in $keyFiles) {
      $lines.Add("- $($file.RelativePath)")
    }
  }

  $lines.Add("")
  $lines.Add("### Main Source And Test Directories")

  if ($sourceDirs.Count -eq 0) {
    $lines.Add("- No common source or test directories detected.")
  } else {
    foreach ($dir in $sourceDirs) {
      $lines.Add("- $($dir.RelativePath)/")
    }
  }

  $lines.Add("")
  $lines.Add("### Directory Snapshot")

  if ($entries.Count -eq 0) {
    $lines.Add("- Project is empty or all entries are excluded.")
  } else {
    foreach ($entry in $entries) {
      $indent = "  " * ($entry.Depth - 1)
      $suffix = ""
      if ($entry.IsDirectory) {
        $suffix = "/"
      }
      $lines.Add("$indent- $($entry.RelativePath)$suffix")
    }
  }

  if ($entries.Count -ge $MaxEntries) {
    $lines.Add("")
    $lines.Add("_Index truncated at $MaxEntries entries._")
  }

  return ($lines -join "`r`n")
}

function Update-ManagedIndexBlock {
  param(
    [string]$Path,
    [string]$TemplatePath,
    [string]$IndexMarkdown
  )

  $startMarker = "<!-- AI-WORKFLOW PROJECT INDEX START -->"
  $endMarker = "<!-- AI-WORKFLOW PROJECT INDEX END -->"
  $block = "$startMarker`r`n$IndexMarkdown`r`n$endMarker"

  Ensure-ParentDir $Path

  if (Test-Path -LiteralPath $Path) {
    $existing = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
  } elseif (Test-Path -LiteralPath $TemplatePath) {
    $existing = Get-Content -LiteralPath $TemplatePath -Raw -Encoding UTF8
  } else {
    $existing = "# $(Split-Path -Leaf $Path)`r`n"
  }

  $pattern = "(?s)\r?\n?<!-- AI-WORKFLOW PROJECT INDEX START -->.*?<!-- AI-WORKFLOW PROJECT INDEX END -->"
  if ([regex]::IsMatch($existing, $pattern)) {
    $updated = [regex]::Replace($existing, $pattern, "`r`n$block")
  } else {
    $updated = $existing.TrimEnd() + "`r`n`r`n$block"
  }

  Set-Content -LiteralPath $Path -Value $updated -Encoding UTF8
}

$resolvedTarget = $TargetPath
if (![System.IO.Path]::IsPathRooted($resolvedTarget)) {
  $resolvedTarget = Join-Path (Get-Location).ProviderPath $resolvedTarget
}

Ensure-Dir $resolvedTarget
$TargetRoot = (Resolve-Path $resolvedTarget).ProviderPath

Ensure-Dir (Join-Path $TargetRoot ".ai")
Ensure-Dir (Join-Path $TargetRoot ".ai/logs")
Ensure-Dir (Join-Path $TargetRoot ".ai/prompts")
Ensure-Dir (Join-Path $TargetRoot ".ai/workflows")
Ensure-Dir (Join-Path $TargetRoot "scripts")
Ensure-Dir (Join-Path $TargetRoot ".vscode")

$templateFiles = @(
  ".ai/task.md",
  ".ai/prompts/01-codex-plan.md",
  ".ai/prompts/02-claude-implement.md",
  ".ai/prompts/03-codex-review.md",
  ".ai/prompts/04-claude-fix-review.md",
  ".ai/prompts/05-codex-final-review.md",
  ".ai/workflows/codex-claude.json",
  "scripts/ai-workflow.ps1",
  "scripts/install-ai-workflow.ps1"
)

foreach ($relativePath in $templateFiles) {
  Copy-TemplateFile -RelativePath $relativePath -TargetRoot $TargetRoot -AllowOverwrite:$Force
}

Install-VSCodeTasks -TargetRoot $TargetRoot

$indexMarkdown = Get-ProjectIndexMarkdown -TargetRoot $TargetRoot -MaxDepth $MaxDepth -MaxEntries $MaxEntries

Update-ManagedIndexBlock `
  -Path (Join-Path $TargetRoot "AGENTS.md") `
  -TemplatePath (Join-Path $SourceRoot "AGENTS.md") `
  -IndexMarkdown $indexMarkdown

Update-ManagedIndexBlock `
  -Path (Join-Path $TargetRoot "CLAUDE.md") `
  -TemplatePath (Join-Path $SourceRoot "CLAUDE.md") `
  -IndexMarkdown $indexMarkdown

Write-Host "AI workflow installed into: $TargetRoot"
Write-Host "Run: .\scripts\ai-workflow.ps1 -Stage Full"
