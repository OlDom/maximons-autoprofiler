# Maximons gateway deploy 0.1.2
# Shows the exact plan first and asks for YES before installing anything.
# Installs only missing core pieces: Ollama (winget Ollama.Ollama) and,
# only when no real Python answers, Python (winget Python.Python.3.12).
# Downloads only the selected missing public preset model. Starts Ollama
# locally when its API is silent, verifies 127.0.0.1:11434 and runs one
# small local generation test with a token limit.
# Every external command passes Safe Shell Guard (safe_shell_guard.ps1,
# allowlist: exact winget ids, exact public preset models, no chaining,
# redirects or destructive verbs) before it runs; blocks are journaled
# to safe_guard_journal.jsonl and stop the deploy. Without the guard
# file next to it, deploy refuses to run external commands at all.
# No cloud, no keys read or asked, LiteLLM is noted only, never installed.
# Writes gateway_deploy.md and gateway_deploy.json next to this file.
# Idempotent: a second run skips everything already present.
# Windows PowerShell 5.1 compatible.

param([switch]$PlanOnly)

$ErrorActionPreference = 'Continue'
$script:Actions = New-Object System.Collections.ArrayList
$script:InstalledByDeploy = New-Object System.Collections.ArrayList
$script:AlreadyPresent = New-Object System.Collections.ArrayList
$script:Warnings = New-Object System.Collections.ArrayList
$script:Rollback = New-Object System.Collections.ArrayList
$script:Failure = ''
$script:Generation = $null
$script:WeightsManifest = $null
$script:ServePid = $null
$script:GuardChecked = 0
$here = $PSScriptRoot
if (-not $here) { $here = (Get-Location).Path }
$guardPath = Join-Path $here 'safe_shell_guard.ps1'
if (-not (Test-Path $guardPath)) {
  throw ('safe_shell_guard.ps1 was not found next to deploy_gateway.ps1; ' +
    'refusing to run external commands unguarded. Unzip the whole archive first.')
}
. $guardPath
function Invoke-GuardCheck([string]$CommandLine) {
  $script:GuardChecked++
  Assert-SafeShellCommand -CommandLine $CommandLine -BaseDir $here `
    -JournalPath (Join-Path $here 'safe_guard_journal.jsonl') | Out-Null
}

function Protect-Path([string]$Text) {
  if ([string]::IsNullOrEmpty($Text)) { return $Text }
  $result = $Text
  if ($env:USERPROFILE) {
    $result = [regex]::Replace($result, [regex]::Escape($env:USERPROFILE), '%USERPROFILE%',
      [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  }
  $result = [regex]::Replace($result, '(?i)[A-Z]:\\Users\\[^\\/\s\)]+', '%USERPROFILE%')
  $result = [regex]::Replace($result, '(?i)[A-Z]:/Users/[^/\s\)]+', '%USERPROFILE%')
  return $result
}
function Add-Action([string]$Id, [string]$Status, [string]$Detail) {
  [void]$script:Actions.Add([ordered]@{ id = $Id; status = $Status; detail = (Protect-Path $Detail) })
  Write-Host ('  [' + $Status + '] ' + $Id + ': ' + (Protect-Path $Detail))
}
function Invoke-Tool([string]$Exe, [string]$Arguments, [int]$TimeoutSec) {
  Invoke-GuardCheck ('"' + $Exe + '" ' + $Arguments)
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
      try { $proc.Kill() } catch {}
      return [ordered]@{ ok = $false; timed_out = $true; text = 'timeout'; full = '' }
    }
    $text = ($outTask.Result + "`n" + $errTask.Result).Trim()
    $lines = @($text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $first = ''; if ($lines.Count -gt 0) { $first = $lines[0].Trim() }
    return [ordered]@{ ok = ($proc.ExitCode -eq 0); timed_out = $false; text = $first; full = $text }
  } catch {
    return [ordered]@{ ok = $false; timed_out = $false; text = $_.Exception.Message; full = '' }
  }
}
function Refresh-Path {
  $machine = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user = [System.Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}
function Find-RealPython {
  $candidates = @()
  $py = Get-Command py -ErrorAction SilentlyContinue
  if ($py) { $candidates += $py.Source }
  $python = Get-Command python -ErrorAction SilentlyContinue
  if ($python -and $python.Source -notmatch 'WindowsApps') { $candidates += $python.Source }
  if ($env:LOCALAPPDATA) {
    $known = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'
    if (Test-Path $known) { $candidates += $known }
  }
  foreach ($exe in ($candidates | Select-Object -Unique)) {
    $r = Invoke-Tool $exe '--version' 8
    if ($r.full -match 'Python\s+(\d+\.\d+\.\d+)') {
      return [ordered]@{ exe = $exe; version = $Matches[1] }
    }
  }
  return $null
}
function Find-Ollama {
  $cmd = Get-Command ollama -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  if ($env:LOCALAPPDATA) {
    $known = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'
    if (Test-Path $known) { return $known }
  }
  return $null
}
function Get-OllamaApiVersion {
  try {
    $resp = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/version' -TimeoutSec 3 -ErrorAction Stop
    return [string]$resp.version
  } catch { return '' }
}
function Get-ModelNames {
  try {
    $tags = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/tags' -TimeoutSec 5 -ErrorAction Stop
    return @($tags.models | ForEach-Object { [string]$_.name })
  } catch { return $null }
}
function Select-Model {
  # Only the two public presets may ever be pulled. A graph may name its
  # primary directly, or carry hardware from which the site rule is reused:
  # RAM 15 GB class with AVX2 selects qwen2.5:7b, otherwise the minimal
  # sufficient qwen2.5-coder:3b. Any other model name in a graph is ignored.
  $allowed = @('qwen2.5-coder:3b', 'qwen2.5:7b')
  $graphPath = Join-Path $here 'maximon_graph.json'
  if (Test-Path $graphPath) {
    try {
      $raw = Get-Content -Path $graphPath -Raw -Encoding UTF8
      $graph = $raw | ConvertFrom-Json
      $named = @()
      if ($graph.pick -and $graph.pick.model) { $named += [string]$graph.pick.model }
      if ($graph.primary -and $graph.primary.model) { $named += [string]$graph.primary.model }
      if ($graph.primary_model) { $named += [string]$graph.primary_model }
      if ($graph.models) {
        foreach ($m in @($graph.models)) {
          if ($m.example_model) { $named += [string]$m.example_model }
          if ($m.model) { $named += [string]$m.model }
        }
      }
      foreach ($name in $named) {
        $clean = $name -replace ':latest$', ''
        if ($allowed -contains $clean) {
          return [ordered]@{ model = $clean; source = 'primary named in maximon_graph.json' }
        }
      }
      if ($graph.hardware -and [double]$graph.hardware.ram_gb -ge 15 -and $graph.hardware.avx2) {
        return [ordered]@{ model = 'qwen2.5:7b'; source = 'maximon_graph.json hardware: 15 GB class RAM with AVX2, site primary rule' }
      }
      return [ordered]@{ model = 'qwen2.5-coder:3b'; source = 'maximon_graph.json present, minimal sufficient preset' }
    } catch {
      [void]$script:Warnings.Add('maximon_graph.json could not be read; minimal sufficient preset selected instead.')
    }
  }
  return [ordered]@{ model = 'qwen2.5-coder:3b'; source = 'no maximon_graph.json next to deploy; minimal sufficient preset' }
}


function Get-WeightsManifest([string]$ModelName, $Python) {
  # Weights audit: pin the exact local artifact (size, SHA256, GGUF
  # tensor count and per-tensor byte statistics via
  # weights_manifest.py when Python answers). The manifest goes to
  # the local overlay and this report, never to the public catalog.
  # The autonomy test preflight recomputes the hash so proven_by is
  # tied to the deployed artifact, not just to a model tag.
  try {
    $parts = $ModelName -split ':'
    $manifestPath = Join-Path $env:USERPROFILE ('.ollama\models\manifests\registry.ollama.ai\library\' + $parts[0] + '\' + $parts[1])
    if (-not (Test-Path $manifestPath)) { return [ordered]@{ model = $ModelName; error = 'ollama manifest not found; weights not pinned' } }
    $mf = Get-Content -Path $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $layer = $mf.layers | Sort-Object { [int64]$_.size } -Descending | Select-Object -First 1
    $digest = ([string]$layer.digest) -replace '^sha256:', ''
    $blob = Join-Path $env:USERPROFILE ('.ollama\models\blobs\sha256-' + $digest)
    if (-not (Test-Path $blob)) { return [ordered]@{ model = $ModelName; error = 'ollama blob not found; weights not pinned' } }
    $scriptPy = Join-Path $here 'weights_manifest.py'
    if ($Python -and (Test-Path $scriptPy)) {
      $r = Invoke-Tool $Python.exe ('"' + $scriptPy + '" "' + $blob + '" --model ' + $ModelName) 600
      if ($r.ok -and $r.full) {
        $wm = $r.full | ConvertFrom-Json
        $wm | Add-Member -NotePropertyName blob_path -NotePropertyValue $blob -Force
        return $wm
      }
    }
    $hash = (Get-FileHash -Path $blob -Algorithm SHA256).Hash.ToLowerInvariant()
    return [ordered]@{ schema = 'maximons.weights_manifest.v1'; model = $ModelName;
      file_size_bytes = (Get-Item $blob).Length; sha256 = $hash; tensor_count = $null;
      parse_error = 'weights_manifest.py not run; hash and size only'; blob_path = $blob }
  } catch {
    return [ordered]@{ model = $ModelName; error = (Protect-Path $_.Exception.Message) }
  }
}

# --- Detect current state, change nothing yet --------------------------------
Write-Host 'Maximons gateway deploy: plan first, nothing installs before your YES.'
Write-Host ''
$wingetCmd = Get-Command winget -ErrorAction SilentlyContinue
$pythonBefore = Find-RealPython
$ollamaBefore = Find-Ollama
$apiBefore = Get-OllamaApiVersion
$selection = Select-Model
$model = $selection.model
$modelsBefore = $null
$modelPresent = $null
if ($apiBefore -ne '') {
  $modelsBefore = Get-ModelNames
  if ($null -ne $modelsBefore) {
    $modelPresent = ($modelsBefore -contains $model) -or ($modelsBefore -contains ($model + ':latest'))
  }
}
$litellmCmd = Get-Command litellm -ErrorAction SilentlyContinue
$ramFreeGb = $null; $diskFreeGb = $null
try {
  $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
  $ramFreeGb = [math]::Round(($os.FreePhysicalMemory * 1KB) / 1GB, 2)
} catch {}
try {
  $drive = Get-PSDrive -Name $env:SystemDrive.TrimEnd(':') -ErrorAction Stop
  $diskFreeGb = [math]::Round($drive.Free / 1GB, 2)
} catch {}
if ($null -ne $ramFreeGb -and $ramFreeGb -lt 4) {
  [void]$script:Warnings.Add('Only ' + $ramFreeGb + ' GB RAM free. Close the browser and heavy apps before the generation test; heuristic warning, not a proven gate.')
}
if ($null -ne $diskFreeGb -and $diskFreeGb -lt 10) {
  [void]$script:Warnings.Add('Only ' + $diskFreeGb + ' GB free on the system drive; a model download may not fit.')
}

$plan = New-Object System.Collections.ArrayList
if ($pythonBefore) {
  [void]$script:AlreadyPresent.Add('Python ' + $pythonBefore.version)
  [void]$plan.Add('Python ' + $pythonBefore.version + ' already present: skip install.')
} else {
  [void]$plan.Add('Install Python: winget install -e --id Python.Python.3.12 --source winget')
}
if ($ollamaBefore) {
  [void]$script:AlreadyPresent.Add('Ollama CLI')
  [void]$plan.Add('Ollama already present: skip install.')
} else {
  [void]$plan.Add('Install Ollama: winget install -e --id Ollama.Ollama --source winget')
}
if ($apiBefore -ne '') {
  [void]$script:AlreadyPresent.Add('Ollama local API ' + $apiBefore)
  [void]$plan.Add('Ollama local API already answers at 127.0.0.1:11434: do not start another server.')
} else {
  [void]$plan.Add('Start Ollama locally (ollama serve, hidden window) and wait for 127.0.0.1:11434.')
}
if ($modelPresent -eq $true) {
  [void]$script:AlreadyPresent.Add('Model ' + $model)
  [void]$plan.Add('Model ' + $model + ' already downloaded: skip pull.')
} elseif ($modelPresent -eq $false) {
  [void]$plan.Add('Download missing public preset model: ollama pull ' + $model)
} else {
  [void]$plan.Add('After the API answers, check models and download ' + $model + ' only if it is missing: ollama pull ' + $model)
}
[void]$plan.Add('Run one small local generation test on ' + $model + ' (num_predict 8, temperature 0, 127.0.0.1 only).')
if ($litellmCmd) {
  [void]$script:AlreadyPresent.Add('LiteLLM (noted only)')
  [void]$plan.Add('LiteLLM found: note it only. No LiteLLM install, no keys, no cloud.')
} else {
  [void]$plan.Add('LiteLLM not found: leave it absent. No keys, no cloud.')
}
[void]$plan.Add('Audit the local weights file (size, SHA256, GGUF tensor count and per-tensor byte statistics) into maximon_overlay.json and this report. Local only, never published.')
[void]$plan.Add('Every external command is checked by Safe Shell Guard (safe_shell_guard.ps1) before it runs; a blocked command is journaled to safe_guard_journal.jsonl and stops the deploy.')
[void]$plan.Add('Write gateway_deploy.md and gateway_deploy.json next to this file.')

Write-Host 'Plan:'
foreach ($line in $plan) { Write-Host ('  - ' + $line) }
Write-Host ('  Model choice: ' + $model + ' (' + $selection.source + ')')
foreach ($w in $script:Warnings) { Write-Host ('  Warning: ' + $w) }
Write-Host ''

$needsWinget = (-not $pythonBefore) -or (-not $ollamaBefore)
if ($needsWinget -and -not $wingetCmd) {
  $script:Failure = 'winget is not available, so the missing pieces cannot be installed by this file. Install App Installer from Microsoft Store, reopen this folder and run deploy_gateway.bat again. Nothing was installed.'
}

$confirmed = $false
if (-not $script:Failure -and -not $PlanOnly) {
  $answer = Read-Host 'Type YES to run this plan, anything else stops with nothing installed'
  $confirmed = ($answer -ceq 'YES')
  if (-not $confirmed) {
    $script:Failure = 'Stopped at confirmation. Nothing was installed or downloaded.'
  }
}

if ($confirmed) {
  try {
    # --- Python, only when no real Python answers ---------------------------
    if (-not $pythonBefore) {
      Write-Host 'Installing Python via winget...'
      Invoke-GuardCheck 'winget install -e --id Python.Python.3.12 --source winget'
      & winget install -e --id Python.Python.3.12 --source winget
      if ($LASTEXITCODE -ne 0) { throw 'winget Python install failed with exit code ' + $LASTEXITCODE }
      Refresh-Path
      $pythonAfter = Find-RealPython
      if (-not $pythonAfter) { throw 'Python install finished but no real Python answers yet. Close this window, run deploy_gateway.bat again; the second run is idempotent.' }
      [void]$script:InstalledByDeploy.Add('Python ' + $pythonAfter.version + ' (winget Python.Python.3.12)')
      [void]$script:Rollback.Add('winget uninstall -e --id Python.Python.3.12')
      Add-Action 'python' 'installed' ('Python ' + $pythonAfter.version)
    } else {
      Add-Action 'python' 'already_present' ('Python ' + $pythonBefore.version + '; install skipped')
    }

    # --- Ollama, only when missing ------------------------------------------
    $ollamaExe = $ollamaBefore
    if (-not $ollamaExe) {
      Write-Host 'Installing Ollama via winget...'
      Invoke-GuardCheck 'winget install -e --id Ollama.Ollama --source winget'
      & winget install -e --id Ollama.Ollama --source winget
      if ($LASTEXITCODE -ne 0) { throw 'winget Ollama install failed with exit code ' + $LASTEXITCODE }
      Refresh-Path
      $ollamaExe = Find-Ollama
      if (-not $ollamaExe) { throw 'Ollama install finished but ollama.exe was not found. Run deploy_gateway.bat again; the second run is idempotent.' }
      [void]$script:InstalledByDeploy.Add('Ollama (winget Ollama.Ollama)')
      [void]$script:Rollback.Add('winget uninstall -e --id Ollama.Ollama')
      Add-Action 'ollama' 'installed' 'Ollama installed via winget'
    } else {
      Add-Action 'ollama' 'already_present' 'Ollama CLI present; install skipped'
    }

    # --- Local API ------------------------------------------------------------
    $apiVersion = Get-OllamaApiVersion
    if ($apiVersion -eq '') {
      Write-Host 'Starting Ollama locally...'
      Invoke-GuardCheck ('"' + $ollamaExe + '" serve')
      $proc = Start-Process -FilePath $ollamaExe -ArgumentList 'serve' -WindowStyle Hidden -PassThru
      $script:ServePid = $proc.Id
      for ($i = 0; $i -lt 30 -and $apiVersion -eq ''; $i++) {
        Start-Sleep -Seconds 1
        $apiVersion = Get-OllamaApiVersion
      }
      if ($apiVersion -eq '') { throw 'Ollama was started but 127.0.0.1:11434 did not answer within 30 seconds.' }
      [void]$script:Rollback.Add('Stop the Ollama server this deploy started: Stop-Process -Id ' + $script:ServePid)
      Add-Action 'ollama_api' 'started' ('local API answers, version ' + $apiVersion + '; server started by this deploy, PID ' + $script:ServePid)
    } else {
      Add-Action 'ollama_api' 'already_present' ('local API answers, version ' + $apiVersion)
    }

    # --- Model, only the selected missing public preset -----------------------
    $models = Get-ModelNames
    if ($null -eq $models) { throw 'Ollama API answers but the model list could not be read.' }
    if (($models -contains $model) -or ($models -contains ($model + ':latest'))) {
      Add-Action 'model' 'already_present' ($model + ' already downloaded; pull skipped')
    } else {
      Write-Host ('Downloading ' + $model + ' ...')
      Invoke-GuardCheck ('"' + $ollamaExe + '" pull ' + $model)
      & $ollamaExe pull $model
      if ($LASTEXITCODE -ne 0) { throw 'ollama pull ' + $model + ' failed with exit code ' + $LASTEXITCODE }
      [void]$script:InstalledByDeploy.Add('Model ' + $model + ' (ollama pull)')
      [void]$script:Rollback.Add('ollama rm ' + $model)
      Add-Action 'model' 'installed' ($model + ' downloaded')
    }

    # --- One small local generation test ---------------------------------------
    Write-Host 'Running one small local generation test...'
    $body = @{
      model = $model
      prompt = 'Reply with the single word OK.'
      stream = $false
      options = @{ num_predict = 8; temperature = 0 }
    } | ConvertTo-Json -Depth 4
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $gen = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/generate' -Method Post `
      -ContentType 'application/json' -Body $body -TimeoutSec 180 -ErrorAction Stop
    $sw.Stop()
    $reply = ([string]$gen.response).Trim()
    if ($reply.Length -gt 120) { $reply = $reply.Substring(0, 120) }
    $script:Generation = [ordered]@{
      model = $model; ok = ($reply -ne ''); reply = (Protect-Path $reply)
      eval_count = $gen.eval_count; elapsed_ms = [int]$sw.ElapsedMilliseconds
      num_predict_limit = 8; endpoint = 'http://127.0.0.1:11434/api/generate'
    }
    if ($reply -eq '') { throw 'Generation test returned an empty reply.' }
    $script:WeightsManifest = Get-WeightsManifest $model (Find-RealPython)
    Add-Action 'weights_audit' 'done' ('weights manifest sha256 ' + $script:WeightsManifest.sha256 + ', tensors ' + $script:WeightsManifest.tensor_count)
    Add-Action 'generation_test' 'passed' ('local reply received in ' + $sw.ElapsedMilliseconds + ' ms, token limit 8')
  } catch {
    $script:Failure = Protect-Path $_.Exception.Message
  }
}

if ($litellmCmd) {
  Add-Action 'litellm' 'noted_only' 'LiteLLM found; not installed, not configured, no keys read'
} else {
  Add-Action 'litellm' 'absent_optional' 'LiteLLM not found; left absent, no keys, no cloud'
}

$verdict = 'deployed'
if ($PlanOnly) { $verdict = 'plan_only' }
elseif ($script:Failure) { $verdict = 'not_deployed' }
elseif (-not $script:Generation -or -not $script:Generation.ok) { $verdict = 'not_deployed'; $script:Failure = 'Generation test did not pass.' }

if ($script:WeightsManifest) {
  $catalogPin = $null
  $catalogPath = Join-Path $here 'catalog.json'
  if (Test-Path $catalogPath) {
    try {
      $cat = Get-Content -Path $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
      $catalogPin = [ordered]@{ catalog_version = $cat.catalog_version;
        catalog_sha256 = (Get-FileHash -Path $catalogPath -Algorithm SHA256).Hash.ToLowerInvariant() }
    } catch {}
  }
  $overlay = [ordered]@{ schema = 'maximons.overlay.v1'; catalog = $catalogPin;
    models = [ordered]@{ $model = [ordered]@{ installed = $true; exclude = $false;
      weights_manifest = $script:WeightsManifest } };
    note = 'Local machine overlay. Never publish: local measurements and paths live here, not in the public catalog. The autonomy test reads it in preflight and never writes it.' }
  $overlay | ConvertTo-Json -Depth 9 | Set-Content -Path (Join-Path $here 'maximon_overlay.json') -Encoding UTF8
}

$report = [ordered]@{
  schema = 'maximons.gateway_deploy/1'
  generated_at = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
  verdict = $verdict
  failure = $script:Failure
  plan = @($plan)
  model = $model
  model_source = $selection.source
  already_present = @($script:AlreadyPresent)
  installed_by_deploy = @($script:InstalledByDeploy)
  actions = @($script:Actions)
  generation_test = $script:Generation
  weights_manifest = $script:WeightsManifest
  overlay_file = $(if ($script:WeightsManifest) { 'maximon_overlay.json' } else { $null })
  ollama_serve_pid_started_by_deploy = $script:ServePid
  safe_guard = [ordered]@{
    commands_checked = $script:GuardChecked
    journal_file = 'safe_guard_journal.jsonl'
    note = 'Every external command passed the Safe Shell Guard allowlist before running; blocked commands are journaled there and stop the deploy. Rollback lines are text only and were never executed.'
  }
  rollback_text_only = @($script:Rollback)
  warnings = @($script:Warnings)
  hardware = [ordered]@{ ram_free_gb = $ramFreeGb; disk_free_gb = $diskFreeGb }
  notes = @(
    'Confirmation was required before any install or download.',
    'Every external command passed Safe Shell Guard before running; blocks are journaled to safe_guard_journal.jsonl.',
    'Only missing core pieces are installed; a second run skips what is present.',
    'No cloud was connected and no keys were read or asked. LiteLLM was noted only.',
    'A passed generation test proves the local gateway answers; it is not proof of quality or autonomy. That needs the Autonomy Test and proven_by.'
  )
}
$jsonPath = Join-Path $here 'gateway_deploy.json'
$mdPath = Join-Path $here 'gateway_deploy.md'
$report | ConvertTo-Json -Depth 7 | Set-Content -Path $jsonPath -Encoding UTF8

$md = New-Object System.Collections.ArrayList
[void]$md.Add('# Maximons gateway deploy')
[void]$md.Add('')
[void]$md.Add('Verdict: **' + $verdict + '**.')
if ($script:Failure) { [void]$md.Add(''); [void]$md.Add($script:Failure) }
[void]$md.Add('')
[void]$md.Add('Model: `' + $model + '` (' + $selection.source + ').')
[void]$md.Add('')
[void]$md.Add('## Plan shown before confirmation')
[void]$md.Add('')
foreach ($line in $plan) { [void]$md.Add('- ' + $line) }
[void]$md.Add('')
[void]$md.Add('## Already present, skipped')
[void]$md.Add('')
if ($script:AlreadyPresent.Count -eq 0) { [void]$md.Add('- none') }
foreach ($line in $script:AlreadyPresent) { [void]$md.Add('- ' + $line) }
[void]$md.Add('')
[void]$md.Add('## Installed or downloaded by this deploy')
[void]$md.Add('')
if ($script:InstalledByDeploy.Count -eq 0) { [void]$md.Add('- nothing; everything needed was already present or the run stopped before installing') }
foreach ($line in $script:InstalledByDeploy) { [void]$md.Add('- ' + $line) }
[void]$md.Add('')
[void]$md.Add('## Actions')
[void]$md.Add('')
[void]$md.Add('| Step | Status | Detail |')
[void]$md.Add('|---|---|---|')
foreach ($a in $script:Actions) {
  [void]$md.Add('| ' + $a.id + ' | ' + $a.status + ' | ' + ($a.detail -replace '\|', '/') + ' |')
}
if ($script:WeightsManifest) {
  [void]$md.Add('')
  [void]$md.Add('Weights audit: size ' + $script:WeightsManifest.file_size_bytes + ' bytes, SHA256 ' + $script:WeightsManifest.sha256 + ', GGUF tensors ' + $script:WeightsManifest.tensor_count + '. Manifest in maximon_overlay.json (local only); the autonomy test preflight recomputes this hash.')
}
[void]$md.Add('')
[void]$md.Add('Safe Shell Guard: ' + $script:GuardChecked + ' external command(s) checked against the allowlist before running. Blocked commands would be journaled to safe_guard_journal.jsonl and stop the deploy; rollback lines below are text only, never executed.')
if ($script:Generation) {
  [void]$md.Add('')
  [void]$md.Add('Generation test: local reply in ' + $script:Generation.elapsed_ms + ' ms, token limit 8, endpoint 127.0.0.1 only.')
}
[void]$md.Add('')
[void]$md.Add('## Rollback, text only, run it yourself if you agree')
[void]$md.Add('')
if ($script:Rollback.Count -eq 0) { [void]$md.Add('- nothing to roll back from this run') }
foreach ($line in $script:Rollback) { [void]$md.Add('- `' + $line + '`') }
foreach ($w in $script:Warnings) { [void]$md.Add(''); [void]$md.Add('Warning: ' + $w) }
[void]$md.Add('')
[void]$md.Add('No cloud was connected and no keys were read or asked. LiteLLM was noted only. A passed generation test proves the local gateway answers; it is not proof of quality or autonomy. That needs the Autonomy Test and proven_by on this machine.')
$md -join "`r`n" | Set-Content -Path $mdPath -Encoding UTF8

Write-Host ''
Write-Host ('Verdict: ' + $verdict)
if ($script:Failure) { Write-Host $script:Failure }
Write-Host ('Report: ' + (Protect-Path $mdPath))
Write-Host ('JSON:   ' + (Protect-Path $jsonPath))
if ($verdict -eq 'deployed' -or $verdict -eq 'plan_only') { exit 0 } else { exit 1 }
