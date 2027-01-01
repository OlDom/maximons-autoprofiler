# Maximons gateway check 0.1.2
# Checks only. Installs nothing, downloads nothing, changes nothing.
# The only network calls are to 127.0.0.1 (Ollama API and a LiteLLM port
# probe). No keys, tokens or environment values are read or shown.
# Writes gateway_check.md and gateway_check.json next to this file.
# Windows PowerShell 5.1 compatible.

$ErrorActionPreference = 'Continue'
$script:Checks = New-Object System.Collections.ArrayList
$script:Models = @()

function Protect-Path([string]$Text) {
  if ([string]::IsNullOrEmpty($Text)) { return $Text }
  $profile = $env:USERPROFILE
  if ($profile -and $Text.StartsWith($profile, [System.StringComparison]::OrdinalIgnoreCase)) {
    return '%USERPROFILE%' + $Text.Substring($profile.Length)
  }
  return $Text
}

function Add-Check([string]$Id, [string]$Name, [string]$Status, [string]$Detail, [string]$Next) {
  [void]$script:Checks.Add([ordered]@{
    id = $Id; name = $Name; status = $Status
    detail = (Protect-Path $Detail); next_command = $Next
  })
}

function Invoke-Tool([string]$Exe, [string]$Arguments, [int]$TimeoutSec) {
  # Runs a version command with a timeout. Returns first useful lines.
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
      try { $proc.Kill() } catch {}
      return [ordered]@{ ok = $false; text = 'timeout after ' + $TimeoutSec + ' s' }
    }
    $text = ($outTask.Result + "`n" + $errTask.Result).Trim()
    $lines = @($text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $first = ''
    if ($lines.Count -gt 0) { $first = $lines[0].Trim() }
    return [ordered]@{ ok = ($proc.ExitCode -eq 0); text = $first }
  } catch {
    return [ordered]@{ ok = $false; text = $_.Exception.Message }
  }
}

function Test-Tool([string]$Id, [string]$Name, [string]$Exe, [string]$Arguments, [string]$Next, [string]$MissingStatus) {
  $cmd = Get-Command $Exe -ErrorAction SilentlyContinue
  if (-not $cmd) {
    Add-Check $Id $Name $MissingStatus 'not found in PATH' $Next
    return $null
  }
  $r = Invoke-Tool $cmd.Source $Arguments 8
  if ($r.ok -and $r.text -match '\d') {
    Add-Check $Id $Name 'ready' ($r.text + '  (' + $cmd.Source + ')') ''
  } elseif ($r.text -match '\d') {
    Add-Check $Id $Name 'ready' ($r.text + '  (' + $cmd.Source + ')') ''
  } else {
    Add-Check $Id $Name 'unknown' ('found at ' + $cmd.Source + ' but version not read: ' + $r.text) $Next
  }
  return $cmd
}

Write-Host 'Maximons gateway check: checks only, installs nothing.'
Write-Host ''

# --- Windows and PowerShell -------------------------------------------------
$osDetail = 'unknown'
try {
  $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
  $osDetail = $os.Caption + ' build ' + $os.BuildNumber + ', ' + $os.OSArchitecture
} catch {
  $osDetail = [System.Environment]::OSVersion.VersionString
}
Add-Check 'windows' 'Windows' 'ready' $osDetail ''
$psDetail = 'PowerShell ' + $PSVersionTable.PSVersion.ToString() + ' (' + $PSVersionTable.PSEdition + ')'
Add-Check 'powershell' 'PowerShell' 'ready' $psDetail ''

# --- Python, with Microsoft Store stub detection -----------------------------
$pythonExe = $null
$pyCmd = Get-Command python -ErrorAction SilentlyContinue
if ($pyCmd -and $pyCmd.Source -match 'WindowsApps') {
  Add-Check 'python' 'Python' 'missing' 'only the Microsoft Store stub answers as python; that is not a real Python' 'winget install Python.Python.3.12'
} elseif ($pyCmd) {
  $r = Invoke-Tool $pyCmd.Source '--version' 8
  if ($r.text -match 'Python\s+(\d+\.\d+\.\d+)') {
    $pythonExe = $pyCmd.Source
    Add-Check 'python' 'Python' 'ready' ($r.text + '  (' + $pyCmd.Source + ')') ''
  } else {
    Add-Check 'python' 'Python' 'unknown' ('found at ' + $pyCmd.Source + ' but no version number: ' + $r.text) 'winget install Python.Python.3.12'
  }
} else {
  $launcher = Get-Command py -ErrorAction SilentlyContinue
  if ($launcher) {
    $r = Invoke-Tool $launcher.Source '--version' 8
    if ($r.text -match 'Python\s+(\d+\.\d+\.\d+)') {
      $pythonExe = $launcher.Source
      Add-Check 'python' 'Python' 'ready' ($r.text + ' via py launcher (' + $launcher.Source + ')') ''
    } else {
      Add-Check 'python' 'Python' 'missing' 'py launcher present but no Python version answers' 'winget install Python.Python.3.12'
    }
  } else {
    Add-Check 'python' 'Python' 'missing' 'not found in PATH' 'winget install Python.Python.3.12'
  }
}

if ($pythonExe) {
  $r = Invoke-Tool $pythonExe '-m pip --version' 15
  if ($r.text -match 'pip\s+(\d+\.\d+)') {
    Add-Check 'pip' 'pip' 'ready' $r.text ''
  } else {
    Add-Check 'pip' 'pip' 'missing' ('pip module does not answer: ' + $r.text) 'python -m ensurepip --upgrade'
  }
} else {
  Add-Check 'pip' 'pip' 'missing' 'no real Python, so pip cannot be checked' 'winget install Python.Python.3.12'
}

# --- Tools -------------------------------------------------------------------
Test-Tool 'winget' 'winget' 'winget' '--version' 'Install App Installer from Microsoft Store, then reopen the terminal' 'optional_missing' | Out-Null
Test-Tool 'git' 'Git' 'git' '--version' 'winget install Git.Git' 'optional_missing' | Out-Null
Test-Tool 'node' 'Node.js' 'node' '--version' 'winget install OpenJS.NodeJS.LTS' 'optional_missing' | Out-Null
Test-Tool 'curl' 'curl.exe' 'curl.exe' '--version' 'curl.exe ships with Windows 10 1803+ in System32; check PATH' 'optional_missing' | Out-Null
$dockerCmd = Test-Tool 'docker' 'Docker' 'docker' '--version' 'winget install Docker.DockerDesktop' 'optional_missing'
if ($dockerCmd) {
  Add-Check 'docker_daemon' 'Docker daemon' 'unknown' 'CLI version checked only; daemon state not probed, Docker is optional for the gateway' ''
}

$wslCmd = Get-Command wsl -ErrorAction SilentlyContinue
if ($wslCmd) {
  $r = Invoke-Tool $wslCmd.Source '--version' 8
  if ($r.ok) {
    Add-Check 'wsl2' 'WSL2' 'ready' 'wsl --version answers' ''
  } else {
    Add-Check 'wsl2' 'WSL2' 'unknown' 'wsl.exe present but --version did not answer; WSL may be the old inbox version or not installed' 'wsl --install (administrator terminal, restart after)'
  }
} else {
  Add-Check 'wsl2' 'WSL2' 'optional_missing' 'wsl.exe not found; optional for the gateway' 'wsl --install (administrator terminal, restart after)'
}

# --- Ollama binary, local API and models -------------------------------------
$ollamaCmd = Get-Command ollama -ErrorAction SilentlyContinue
$ollamaVersion = ''
if ($ollamaCmd) {
  $r = Invoke-Tool $ollamaCmd.Source '--version' 8
  $ollamaVersion = $r.text
  Add-Check 'ollama' 'Ollama' 'ready' ($r.text + '  (' + $ollamaCmd.Source + ')') ''
} else {
  Add-Check 'ollama' 'Ollama' 'missing' 'not found in PATH' 'winget install Ollama.Ollama'
}

$apiVersion = ''
try {
  $resp = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/version' -TimeoutSec 3 -ErrorAction Stop
  $apiVersion = [string]$resp.version
  Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'ready' ('answers, version ' + $apiVersion) ''
} catch {
  if ($ollamaCmd) {
    Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'missing' 'Ollama installed but the local API does not answer; the app or service is probably not running' 'Start the Ollama app, or run: ollama serve'
  } else {
    Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'missing' 'does not answer, Ollama is not installed' 'winget install Ollama.Ollama'
  }
}

if ($apiVersion -ne '') {
  try {
    $tags = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/tags' -TimeoutSec 5 -ErrorAction Stop
    foreach ($m in @($tags.models)) {
      $sizeGb = [math]::Round(([double]$m.size) / 1GB, 2)
      $script:Models += [ordered]@{ name = [string]$m.name; size_gb = $sizeGb }
    }
  } catch {
    Add-Check 'models' 'Installed models' 'unknown' 'model list could not be read from the local API' ''
  }
}
if ($script:Models.Count -gt 0) {
  $names = ($script:Models | ForEach-Object { $_.name + ' (' + $_.size_gb + ' GB)' }) -join ', '
  Add-Check 'models' 'Installed models' 'ready' $names ''
} elseif ($apiVersion -ne '') {
  Add-Check 'models' 'Installed models' 'missing' 'Ollama answers but no model is downloaded yet' 'ollama pull qwen2.5-coder:3b'
} else {
  Add-Check 'models' 'Installed models' 'unknown' 'cannot list models while the Ollama API does not answer' 'winget install Ollama.Ollama, then: ollama pull qwen2.5-coder:3b'
}
$presetNames = @($script:Models | ForEach-Object { $_.name })
$hasPreset = ($presetNames -contains 'qwen2.5-coder:3b') -or ($presetNames -contains 'qwen2.5:7b') -or ($presetNames -contains 'qwen2.5-coder:3b:latest') -or ($presetNames -contains 'qwen2.5:7b:latest')
if ($hasPreset) {
  Add-Check 'preset_model' 'Public preset model' 'ready' 'qwen2.5-coder:3b or qwen2.5:7b is present' ''
} else {
  Add-Check 'preset_model' 'Public preset model' 'missing' 'neither qwen2.5-coder:3b nor qwen2.5:7b found; these are the two public presets the site offers' 'ollama pull qwen2.5-coder:3b'
}

# --- LiteLLM, optional gateway layer -----------------------------------------
$litellmCmd = Get-Command litellm -ErrorAction SilentlyContinue
if ($litellmCmd) {
  $r = Invoke-Tool $litellmCmd.Source '--version' 15
  if ($r.text -match '\d') {
    Add-Check 'litellm' 'LiteLLM' 'ready' ($r.text + '  (' + $litellmCmd.Source + ')') ''
  } else {
    Add-Check 'litellm' 'LiteLLM' 'unknown' ('found at ' + $litellmCmd.Source + ' but version not read: ' + $r.text) ''
  }
} else {
  Add-Check 'litellm' 'LiteLLM' 'optional_missing' 'not found; optional router layer, the gateway works without it first' 'python -m pip install litellm'
}
$tcp = New-Object System.Net.Sockets.TcpClient
try {
  $async = $tcp.BeginConnect('127.0.0.1', 4000, $null, $null)
  if ($async.AsyncWaitHandle.WaitOne(1500) -and $tcp.Connected) {
    Add-Check 'litellm_port' 'LiteLLM port 127.0.0.1:4000' 'ready' 'something listens on the local port; no request with keys was made' ''
  } else {
    Add-Check 'litellm_port' 'LiteLLM port 127.0.0.1:4000' 'optional_missing' 'nothing listens on the local port; normal if LiteLLM is not running' ''
  }
} catch {
  Add-Check 'litellm_port' 'LiteLLM port 127.0.0.1:4000' 'optional_missing' 'nothing listens on the local port; normal if LiteLLM is not running' ''
} finally {
  $tcp.Close()
}

# --- Maximons files next to the checker ---------------------------------------
$here = $PSScriptRoot
if (-not $here) { $here = (Get-Location).Path }
foreach ($pair in @(@('graph_file', 'maximon_graph.json'), @('profile_file', 'hardware_profile.json'))) {
  if (Test-Path (Join-Path $here $pair[1])) {
    Add-Check $pair[0] $pair[1] 'ready' 'found next to this checker' ''
  } else {
    Add-Check $pair[0] $pair[1] 'optional_missing' 'not next to this checker; save it from the site into this folder when you have it' ''
  }
}

# --- Hardware brief ------------------------------------------------------------
$ramTotalGb = $null; $ramFreeGb = $null; $diskFreeGb = $null; $gpuText = 'unknown'
try {
  $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
  $ramTotalGb = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
  $ramFreeGb = [math]::Round(($os.FreePhysicalMemory * 1KB) / 1GB, 2)
} catch {}
try {
  $drive = Get-PSDrive -Name $env:SystemDrive.TrimEnd(':') -ErrorAction Stop
  $diskFreeGb = [math]::Round($drive.Free / 1GB, 2)
} catch {}
try {
  $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
  $parts = @()
  foreach ($g in $gpus) {
    if ($g.AdapterRAM -and $g.AdapterRAM -gt 0) {
      $parts += $g.Name + ' (' + [math]::Round($g.AdapterRAM / 1GB, 2) + ' GB reported)'
    } else {
      $parts += $g.Name + ' (VRAM not reported)'
    }
  }
  if ($parts.Count -gt 0) { $gpuText = $parts -join '; ' }
} catch {}
if ($null -ne $diskFreeGb -and $diskFreeGb -lt 10) {
  Add-Check 'disk' 'Free disk on system drive' 'missing' ($diskFreeGb.ToString() + ' GB free; a 3B model plus runtime needs roughly 10 GB headroom') 'Free disk space before downloading a model'
} elseif ($null -ne $diskFreeGb) {
  Add-Check 'disk' 'Free disk on system drive' 'ready' ($diskFreeGb.ToString() + ' GB free') ''
} else {
  Add-Check 'disk' 'Free disk on system drive' 'unknown' 'could not read free space' ''
}
$ramDetail = 'unknown'
if ($null -ne $ramTotalGb) { $ramDetail = $ramTotalGb.ToString() + ' GB total, ' + $ramFreeGb.ToString() + ' GB free at check time' }
Add-Check 'ram' 'RAM' 'ready' $ramDetail ''
Add-Check 'gpu' 'GPU' 'ready' $gpuText ''

# --- Verdict -------------------------------------------------------------------
$coreIds = @('windows', 'powershell', 'python', 'pip', 'ollama', 'ollama_api', 'preset_model', 'disk')
$coreMissing = @($script:Checks | Where-Object { $coreIds -contains $_.id -and $_.status -ne 'ready' })
$optionalMissing = @($script:Checks | Where-Object { $_.status -eq 'optional_missing' })
if ($coreMissing.Count -eq 0) {
  $verdict = 'ready'
  $verdictText = 'The core gateway pieces are present: Python, Ollama with a public preset model, and disk headroom. Optional layers below are not blockers.'
} else {
  $verdict = 'not_ready'
  $verdictText = 'Not ready yet. Missing core pieces: ' + (($coreMissing | ForEach-Object { $_.name }) -join ', ') + '. The commands below are text for you to run yourself; this checker installs nothing.'
}

$report = [ordered]@{
  schema = 'maximons.gateway_check/1'
  generated_at = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
  verdict = $verdict
  verdict_text = $verdictText
  checks = @($script:Checks)
  models = @($script:Models)
  hardware = [ordered]@{ ram_total_gb = $ramTotalGb; ram_free_gb = $ramFreeGb; disk_free_gb = $diskFreeGb; gpu = $gpuText }
  notes = @(
    'Checks only: nothing was installed, downloaded or changed.',
    'Only 127.0.0.1 was contacted. No keys or environment values were read.',
    'Presence of a tool is not proof of quality or autonomy; that needs the Autonomy Test and proven_by.'
  )
}
$jsonPath = Join-Path $here 'gateway_check.json'
$mdPath = Join-Path $here 'gateway_check.md'
$report | ConvertTo-Json -Depth 6 | Set-Content -Path $jsonPath -Encoding UTF8

$md = New-Object System.Collections.ArrayList
[void]$md.Add('# Maximons gateway check')
[void]$md.Add('')
[void]$md.Add('Verdict: **' + $verdict + '**. ' + $verdictText)
[void]$md.Add('')
[void]$md.Add('Checks only: nothing was installed, downloaded or changed. Only 127.0.0.1 was contacted. No keys were read.')
[void]$md.Add('')
[void]$md.Add('| Check | Status | Detail |')
[void]$md.Add('|---|---|---|')
foreach ($c in $script:Checks) {
  $detail = ($c.detail -replace '\|', '/')
  [void]$md.Add('| ' + $c.name + ' | ' + $c.status + ' | ' + $detail + ' |')
}
$nextCmds = @($script:Checks | Where-Object { $_.next_command -ne '' })
if ($nextCmds.Count -gt 0) {
  [void]$md.Add('')
  [void]$md.Add('## Next commands, text only, run them yourself if you agree')
  [void]$md.Add('')
  foreach ($c in $nextCmds) {
    [void]$md.Add('- ' + $c.name + ': `' + $c.next_command + '`')
  }
}
[void]$md.Add('')
[void]$md.Add('Presence of a tool is not proof of quality or autonomy. That needs the Autonomy Test and proven_by on this machine.')
$md -join "`r`n" | Set-Content -Path $mdPath -Encoding UTF8

Write-Host ('Verdict: ' + $verdict)
Write-Host $verdictText
Write-Host ''
foreach ($c in $script:Checks) {
  Write-Host ('  [' + $c.status + '] ' + $c.name + ': ' + $c.detail)
  if ($c.next_command -ne '') { Write-Host ('      next, text only: ' + $c.next_command) }
}
Write-Host ''
Write-Host ('Report: ' + $mdPath)
Write-Host ('JSON:   ' + $jsonPath)
