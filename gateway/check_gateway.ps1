# Maximons gateway check 0.1.2, fixed after the first real XPS 15 run
# on 1 January 2027: CLI vs API, unknown vs missing, profile redaction.
# Checks only. Installs nothing, downloads nothing, changes nothing.
# By default the only network calls are to 127.0.0.1: Ollama API, a
# LiteLLM port probe and auto-discovery of local engines (Ollama 11434,
# LM Studio 1234, vLLM 8000, llama.cpp 8080) via OpenAI-compatible
# /v1/models. A remote address is contacted only when the user passes it
# explicitly with -EngineUrl. No keys, tokens or environment values are
# read or sent; no Authorization header is ever added. An engine
# answering is not proof of quality or autonomy.
# Writes gateway_check.md and gateway_check.json next to this file.
# Windows PowerShell 5.1 compatible.

param(
  [string[]]$EngineUrl = @(),
  [int]$EngineTimeoutSec = 3,
  [int]$MaxEngineModels = 20
)

$ErrorActionPreference = 'Continue'
$script:Checks = New-Object System.Collections.ArrayList
$script:Models = @()
$script:Engines = New-Object System.Collections.ArrayList
if ($EngineTimeoutSec -lt 1) { $EngineTimeoutSec = 1 }
if ($EngineTimeoutSec -gt 10) { $EngineTimeoutSec = 10 }
if ($MaxEngineModels -lt 1) { $MaxEngineModels = 1 }
if ($MaxEngineModels -gt 100) { $MaxEngineModels = 100 }

function Protect-Path([string]$Text) {
  # Redact the user profile wherever it appears in the text, not only at
  # the start: tool details embed paths mid-string, for example
  # "Python 3.12.10  (C:\Users\name\...\python.exe)".
  if ([string]::IsNullOrEmpty($Text)) { return $Text }
  $result = $Text
  $profileDir = $env:USERPROFILE
  if ($profileDir) {
    $result = [regex]::Replace($result, [regex]::Escape($profileDir), '%USERPROFILE%',
      [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  }
  # Any other C:\Users\<name> or C:/Users/<name> segment, whoever it names.
  $result = [regex]::Replace($result, '(?i)[A-Z]:\\Users\\[^\\/\s\)]+', '%USERPROFILE%')
  $result = [regex]::Replace($result, '(?i)[A-Z]:/Users/[^/\s\)]+', '%USERPROFILE%')
  return $result
}

function Add-Check([string]$Id, [string]$Name, [string]$Status, [string]$Detail, [string]$Next) {
  [void]$script:Checks.Add([ordered]@{
    id = $Id; name = $Name; status = $Status
    detail = (Protect-Path $Detail); next_command = (Protect-Path $Next)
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
      return [ordered]@{ ok = $false; timed_out = $true; text = 'timeout after ' + $TimeoutSec + ' s'; full = '' }
    }
    $text = ($outTask.Result + "`n" + $errTask.Result).Trim()
    $lines = @($text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $first = ''
    if ($lines.Count -gt 0) { $first = $lines[0].Trim() }
    return [ordered]@{ ok = ($proc.ExitCode -eq 0); timed_out = $false; text = $first; full = $text }
  } catch {
    return [ordered]@{ ok = $false; timed_out = $false; text = $_.Exception.Message; full = '' }
  }
}

function Test-Tool([string]$Id, [string]$Name, [string]$Exe, [string]$Arguments, [string]$Next, [string]$MissingStatus) {
  $cmd = Get-Command $Exe -ErrorAction SilentlyContinue
  if (-not $cmd) {
    Add-Check $Id $Name $MissingStatus 'not found in PATH' $Next
    return $null
  }
  $r = Invoke-Tool $cmd.Source $Arguments 8
  if ($r.timed_out) {
    # A timeout text contains digits; it is never a version. The binary is
    # present, its version is simply not confirmed.
    Add-Check $Id $Name 'present_slow' ('found at ' + $cmd.Source + ' but --version timed out; presence confirmed, version unknown') $Next
  } elseif ($r.full -match '\d+\.\d+') {
    Add-Check $Id $Name 'ready' ($r.text + '  (' + $cmd.Source + ')') ''
  } else {
    Add-Check $Id $Name 'unknown' ('found at ' + $cmd.Source + ' but version not read: ' + $r.text) $Next
  }
  return $cmd
}


# --- Local engine auto-discovery ----------------------------------------------
# Default candidates are loopback only. Identification is by port plus
# response shape only: something answering on 1234 is reported as the
# expected LM Studio candidate, not as a proven LM Studio. Version is
# reported only when the engine itself returns one. Model lists are
# capped at MaxEngineModels with the total count kept.

function Protect-EngineText([string]$Text) {
  if ([string]::IsNullOrEmpty($Text)) { return '' }
  $clean = [regex]::Replace($Text, '[\x00-\x1F\x7F]', ' ')
  $clean = Protect-Path $clean.Trim()
  if ($clean.Length -gt 200) { $clean = $clean.Substring(0, 200) }
  return $clean
}

function Invoke-EngineJson([string]$Url) {
  # Plain GET, no credentials, no Authorization header, no proxy from the
  # environment, redirects not followed (a loopback answer must not be
  # able to bounce this checker to a remote address), body capped.
  $result = [ordered]@{ ok = $false; status_code = $null; json = $null; error = '' }
  try {
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = 'GET'
    $req.Timeout = $EngineTimeoutSec * 1000
    $req.ReadWriteTimeout = $EngineTimeoutSec * 1000
    $req.Proxy = $null
    $req.AllowAutoRedirect = $false
    $req.UserAgent = 'Maximons gateway check'
    $resp = $req.GetResponse()
    try {
      $result.status_code = [int]$resp.StatusCode
      $stream = $resp.GetResponseStream()
      $buffer = New-Object byte[] 262144
      $read = 0
      while ($read -lt $buffer.Length) {
        $n = $stream.Read($buffer, $read, $buffer.Length - $read)
        if ($n -le 0) { break }
        $read += $n
      }
      $body = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $read)
    } finally { $resp.Close() }
    if ($result.status_code -ne 200) {
      $result.error = 'HTTP ' + $result.status_code
      return $result
    }
    $result.json = $body | ConvertFrom-Json
    $result.ok = $true
    return $result
  } catch [System.Net.WebException] {
    if ($_.Exception.Response) {
      $result.status_code = [int]$_.Exception.Response.StatusCode
      $result.error = 'HTTP ' + $result.status_code
    } else {
      $result.error = 'no answer'
    }
    return $result
  } catch {
    $result.error = 'unreadable answer'
    return $result
  }
}

function Get-EngineModelList($Json) {
  # OpenAI shape data[].id, Ollama shape models[].name. Capped list,
  # honest total, owned_by values kept as shape evidence only.
  $ids = New-Object System.Collections.ArrayList
  $owners = New-Object System.Collections.ArrayList
  $items = @()
  if ($Json -and $Json.data) { $items = @($Json.data) }
  elseif ($Json -and $Json.models) { $items = @($Json.models) }
  foreach ($item in $items) {
    $id = ''
    if ($item.id) { $id = [string]$item.id }
    elseif ($item.name) { $id = [string]$item.name }
    if ($id -ne '' -and $ids.Count -lt $MaxEngineModels) {
      [void]$ids.Add((Protect-EngineText $id))
    }
    if ($item.owned_by) {
      $owner = Protect-EngineText ([string]$item.owned_by)
      if ($owner -ne '' -and -not $owners.Contains($owner) -and $owners.Count -lt 5) {
        [void]$owners.Add($owner)
      }
    }
  }
  return [ordered]@{
    models = @($ids); models_total = $items.Count
    models_truncated = ($items.Count -gt $ids.Count); owned_by = @($owners)
  }
}

function Test-EngineCandidate([string]$Id, [string]$Name, [string]$BaseUrl,
                              [string]$Source, [string]$VersionPath) {
  $modelsResp = Invoke-EngineJson ($BaseUrl + '/v1/models')
  $version = $null
  $versionResp = $null
  if ($VersionPath -ne '') {
    $versionResp = Invoke-EngineJson ($BaseUrl + $VersionPath)
    if ($versionResp.ok -and $versionResp.json.version) {
      $version = Protect-EngineText ([string]$versionResp.json.version)
    }
  }
  $list = Get-EngineModelList $modelsResp.json
  if (-not $modelsResp.ok -and $Id -eq 'ollama') {
    # Older Ollama may lack /v1/models; its own tags endpoint is the
    # fallback, still loopback only.
    $tagsResp = Invoke-EngineJson ($BaseUrl + '/api/tags')
    if ($tagsResp.ok) {
      $modelsResp = $tagsResp
      $list = Get-EngineModelList $tagsResp.json
    }
  }
  $answeredHttp = ($null -ne $modelsResp.status_code) -or
    ($versionResp -and $null -ne $versionResp.status_code)
  if ($modelsResp.ok -or $version) { $status = 'answering' }
  elseif ($answeredHttp) { $status = 'answering_unexpected' }
  else { $status = 'not_answering' }
  $engine = [ordered]@{
    id = $Id; expected_engine = $Name; base_url = $BaseUrl; source = $Source
    status = $status; version = $version
    identification = 'port_and_response_shape_only'
    models = $list.models; models_total = $list.models_total
    models_truncated = $list.models_truncated; owned_by = $list.owned_by
    note = 'An engine answering is not proof of quality or autonomy.'
  }
  [void]$script:Engines.Add($engine)
  $checkStatus = 'optional_missing'
  if ($status -eq 'answering') { $checkStatus = 'ready' }
  elseif ($status -eq 'answering_unexpected') { $checkStatus = 'unknown' }
  $detail = $BaseUrl + ' ' + $status
  if ($version) { $detail += ', version ' + $version }
  if ($status -eq 'answering') {
    $detail += ', models ' + $list.models_total
    if ($list.models.Count -gt 0) { $detail += ': ' + ($list.models -join ', ') }
    if ($list.models_truncated) { $detail += ' (list capped at ' + $MaxEngineModels + ')' }
  }
  $detail += '; identification by port and response shape only'
  Add-Check ('engine_' + $Id) ('Engine candidate ' + $Name) $checkStatus $detail ''
  return $engine
}

function ConvertTo-EngineBaseUrl([string]$Raw) {
  # Explicit user parameter only. Credentials in the URL, query strings
  # and fragments are refused and never echoed back: they are where
  # tokens hide, and this checker sends no keys at all.
  try { $uri = New-Object System.Uri($Raw) } catch { return $null }
  if ($uri.Scheme -ne 'http' -and $uri.Scheme -ne 'https') { return $null }
  if ($uri.UserInfo -ne '') { return $null }
  if ($uri.Query -ne '' -or $uri.Fragment -ne '') { return $null }
  if ($uri.Host -eq '') { return $null }
  $path = $uri.AbsolutePath.TrimEnd('/')
  if ($path.EndsWith('/v1/models')) { $path = $path.Substring(0, $path.Length - 10) }
  elseif ($path.EndsWith('/v1')) { $path = $path.Substring(0, $path.Length - 3) }
  $base = $uri.Scheme + '://' + $uri.Authority + $path
  $hostName = $uri.Host.ToLowerInvariant()
  $isLoopback = ($hostName -eq 'localhost' -or $hostName -eq '::1' -or
    $hostName.StartsWith('127.'))
  return [ordered]@{ base_url = $base; loopback = $isLoopback }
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

# --- Ollama CLI, local API and models ----------------------------------------
# Three separate facts: the CLI binary, the local API answering, and the
# downloaded models. A stopped server makes models unknown, never missing.
$ollamaCmd = Get-Command ollama -ErrorAction SilentlyContinue
if ($ollamaCmd) {
  $r = Invoke-Tool $ollamaCmd.Source '--version' 8
  $cliVersion = ''
  if ($r.full -match '(?i)(?:client version is|ollama version is|version)\s*[: ]?\s*(\d+\.\d+\.\d+[^\s]*)') {
    $cliVersion = $Matches[1]
  }
  if ($cliVersion -ne '') {
    Add-Check 'ollama' 'Ollama CLI' 'ready' ('client version ' + $cliVersion + '  (' + $ollamaCmd.Source + '); the server API is checked separately below') ''
  } elseif ($r.timed_out) {
    Add-Check 'ollama' 'Ollama CLI' 'present_slow' ('found at ' + $ollamaCmd.Source + ' but --version timed out; presence confirmed, version unknown') ''
  } else {
    Add-Check 'ollama' 'Ollama CLI' 'unknown' ('found at ' + $ollamaCmd.Source + ' but no client version could be read; a connection warning is not a version') ''
  }
} else {
  Add-Check 'ollama' 'Ollama CLI' 'missing' 'not found in PATH' ''
}

$apiVersion = ''
try {
  $resp = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/version' -TimeoutSec 3 -ErrorAction Stop
  $apiVersion = [string]$resp.version
  Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'ready' ('answers, version ' + $apiVersion) ''
} catch {
  if ($ollamaCmd) {
    # Installed but not running: start it first, re-check, and only then
    # consider a model pull. No reinstall, no pull before the API answers.
    Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'missing' 'Ollama is installed but the local API does not answer; the app or service is probably not running' '1) Start the Ollama app, or run: ollama serve   2) Run check_gateway.bat again   3) Only after the API answers, if the preset model is still missing: ollama pull qwen2.5-coder:3b'
  } else {
    Add-Check 'ollama_api' 'Ollama local API 127.0.0.1:11434' 'missing' 'does not answer, Ollama is not installed' '1) winget install Ollama.Ollama   2) Start the Ollama app   3) Run check_gateway.bat again   4) Only after the API answers, if the preset model is still missing: ollama pull qwen2.5-coder:3b'
  }
}

$modelsKnown = $false
if ($apiVersion -ne '') {
  try {
    $tags = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/tags' -TimeoutSec 5 -ErrorAction Stop
    $modelsKnown = $true
    foreach ($m in @($tags.models)) {
      $sizeGb = [math]::Round(([double]$m.size) / 1GB, 2)
      $script:Models += [ordered]@{ name = [string]$m.name; size_gb = $sizeGb }
    }
  } catch {
    $modelsKnown = $false
  }
}
if (-not $modelsKnown) {
  Add-Check 'models' 'Installed models' 'unknown' 'cannot list models while the Ollama API does not answer; unknown is not missing' ''
} elseif ($script:Models.Count -gt 0) {
  $names = ($script:Models | ForEach-Object { $_.name + ' (' + $_.size_gb + ' GB)' }) -join ', '
  Add-Check 'models' 'Installed models' 'ready' $names ''
} else {
  Add-Check 'models' 'Installed models' 'missing' 'Ollama answers but no model is downloaded yet' 'ollama pull qwen2.5-coder:3b'
}
$presetNames = @($script:Models | ForEach-Object { $_.name })
$hasPreset = ($presetNames -contains 'qwen2.5-coder:3b') -or ($presetNames -contains 'qwen2.5:7b') -or ($presetNames -contains 'qwen2.5-coder:3b:latest') -or ($presetNames -contains 'qwen2.5:7b:latest')
if ($hasPreset) {
  Add-Check 'preset_model' 'Public preset model' 'ready' 'qwen2.5-coder:3b or qwen2.5:7b is present' ''
} elseif (-not $modelsKnown) {
  Add-Check 'preset_model' 'Public preset model' 'unknown' 'cannot be confirmed while the Ollama API does not answer; start Ollama and run this checker again before any pull' ''
} else {
  Add-Check 'preset_model' 'Public preset model' 'missing' 'neither qwen2.5-coder:3b nor qwen2.5:7b found; these are the two public presets the site offers' 'ollama pull qwen2.5-coder:3b'
}

# --- LiteLLM, optional gateway layer -----------------------------------------
$litellmCmd = Get-Command litellm -ErrorAction SilentlyContinue
if ($litellmCmd) {
  $r = Invoke-Tool $litellmCmd.Source '--version' 15
  if ($r.timed_out) {
    # LiteLLM --version imports slowly; a timeout proves presence, not a
    # version. It is optional, so this never blocks the gateway.
    Add-Check 'litellm' 'LiteLLM' 'present_slow' ('found at ' + $litellmCmd.Source + ' but --version timed out after 15 s; presence confirmed, version unknown, optional layer') ''
  } elseif ($r.full -match '\d+\.\d+') {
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


# --- Engine discovery run -----------------------------------------------------
# Loopback candidates by default; remote only via explicit -EngineUrl.
Test-EngineCandidate 'ollama' 'Ollama' 'http://127.0.0.1:11434' 'loopback_default' '/api/version' | Out-Null
Test-EngineCandidate 'lm_studio' 'LM Studio' 'http://127.0.0.1:1234' 'loopback_default' '' | Out-Null
Test-EngineCandidate 'vllm' 'vLLM' 'http://127.0.0.1:8000' 'loopback_default' '/version' | Out-Null
Test-EngineCandidate 'llama_cpp' 'llama.cpp' 'http://127.0.0.1:8080' 'loopback_default' '' | Out-Null
$explicitCount = 0
foreach ($rawUrl in @($EngineUrl)) {
  if ($explicitCount -ge 8) {
    Add-Check 'engine_explicit_limit' 'Explicit engine URLs' 'unknown' `
      'more than 8 -EngineUrl values given; the rest were not contacted' ''
    break
  }
  $explicitCount++
  $parsed = ConvertTo-EngineBaseUrl ([string]$rawUrl)
  if (-not $parsed) {
    Add-Check ('engine_explicit_' + $explicitCount) 'Explicit engine URL' 'unknown' `
      'refused: only http/https without credentials, query or fragment; the value is not echoed' ''
    continue
  }
  $source = 'explicit_parameter_loopback'
  if (-not $parsed.loopback) { $source = 'explicit_parameter_remote' }
  Test-EngineCandidate ('explicit_' + $explicitCount) 'explicit -EngineUrl' `
    $parsed.base_url $source '' | Out-Null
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
if ($null -eq $ramTotalGb -or $null -eq $ramFreeGb) {
  Add-Check 'ram' 'RAM' 'unknown' 'could not read total or free RAM' ''
} elseif ($ramFreeGb -lt 4) {
  # Heuristic warning, not a proven gate: under 4 GB free at check time a
  # model run will compete with whatever is open now.
  Add-Check 'ram' 'RAM' 'warning' ($ramTotalGb.ToString() + ' GB total, only ' + $ramFreeGb.ToString() + ' GB free at check time; close the browser and heavy apps before a model run, then run this checker again') 'Close the browser and heavy apps, then run check_gateway.bat again before a model run'
} else {
  Add-Check 'ram' 'RAM' 'ready' ($ramTotalGb.ToString() + ' GB total, ' + $ramFreeGb.ToString() + ' GB free at check time') ''
}
if ($gpuText -eq 'unknown') {
  Add-Check 'gpu' 'GPU' 'unknown' 'could not read video controllers' ''
} else {
  Add-Check 'gpu' 'GPU' 'ready' $gpuText ''
}

# --- Verdict -------------------------------------------------------------------
$coreIds = @('windows', 'powershell', 'python', 'pip', 'ollama', 'ollama_api', 'preset_model', 'disk')
$coreMissing = @($script:Checks | Where-Object { $coreIds -contains $_.id -and $_.status -eq 'missing' })
$coreUnknown = @($script:Checks | Where-Object { $coreIds -contains $_.id -and $_.status -ne 'ready' -and $_.status -ne 'missing' })
$warnings = @($script:Checks | Where-Object { $_.status -eq 'warning' })
if ($coreMissing.Count -eq 0 -and $coreUnknown.Count -eq 0) {
  $verdict = 'ready'
  $verdictText = 'The core gateway pieces are present: Python, Ollama with a public preset model, and disk headroom. Optional layers below are not blockers.'
  if ($warnings.Count -gt 0) {
    $verdictText += ' Warning: ' + (($warnings | ForEach-Object { $_.name }) -join ', ') + ' needs attention before a model run; see the table.'
  }
} else {
  $verdict = 'not_ready'
  $verdictText = 'Not ready yet.'
  if ($coreMissing.Count -gt 0) {
    $verdictText += ' Missing core pieces: ' + (($coreMissing | ForEach-Object { $_.name }) -join ', ') + '.'
  }
  if ($coreUnknown.Count -gt 0) {
    $verdictText += ' Not yet confirmed, unknown is not missing: ' + (($coreUnknown | ForEach-Object { $_.name }) -join ', ') + '.'
  }
  if ($warnings.Count -gt 0) {
    $verdictText += ' Warning: ' + (($warnings | ForEach-Object { $_.name }) -join ', ') + '; see the table.'
  }
  $verdictText += ' The commands below are text for you to run yourself, in order; this checker installs nothing.'
}

$report = [ordered]@{
  schema = 'maximons.gateway_check/1'
  generated_at = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
  verdict = $verdict
  verdict_text = $verdictText
  checks = @($script:Checks)
  engines = @($script:Engines)
  models = @($script:Models)
  hardware = [ordered]@{ ram_total_gb = $ramTotalGb; ram_free_gb = $ramFreeGb; disk_free_gb = $diskFreeGb; gpu = $gpuText }
  notes = @(
    'Checks only: nothing was installed, downloaded or changed.',
    $(if (@($EngineUrl).Count -eq 0) {
      'Only 127.0.0.1 was contacted. No keys or environment values were read or sent.'
    } else {
      'Loopback candidates plus the explicit -EngineUrl address(es) supplied by the user were contacted. No keys or environment values were read or sent.'
    }),
    'Engine identification is by port and response shape only. An engine answering is not proof of quality or autonomy; that needs the Autonomy Test and proven_by.',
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
if (@($EngineUrl).Count -eq 0) {
  [void]$md.Add('Checks only: nothing was installed, downloaded or changed. Only 127.0.0.1 was contacted. No keys were read or sent.')
} else {
  [void]$md.Add('Checks only: nothing was installed, downloaded or changed. Loopback candidates plus the explicit -EngineUrl address(es) you supplied were contacted. No keys were read or sent.')
}
[void]$md.Add('')
[void]$md.Add('| Check | Status | Detail |')
[void]$md.Add('|---|---|---|')
foreach ($c in $script:Checks) {
  $detail = ($c.detail -replace '\|', '/')
  [void]$md.Add('| ' + $c.name + ' | ' + $c.status + ' | ' + $detail + ' |')
}
[void]$md.Add('')
[void]$md.Add('## Local engine discovery')
[void]$md.Add('')
[void]$md.Add('Identification is by port and response shape only. An engine answering is not proof of quality or autonomy.')
[void]$md.Add('')
[void]$md.Add('| Expected engine | Address | Source | Status | Version | Models |')
[void]$md.Add('|---|---|---|---|---|---|')
foreach ($e in $script:Engines) {
  $ver = 'not reported'
  if ($e.version) { $ver = $e.version }
  $modelText = [string]$e.models_total
  if ($e.models.Count -gt 0) { $modelText += ': ' + (($e.models -join ', ') -replace '\|', '/') }
  if ($e.models_truncated) { $modelText += ' (capped at ' + $MaxEngineModels + ')' }
  [void]$md.Add('| ' + $e.expected_engine + ' | ' + $e.base_url + ' | ' + $e.source +
    ' | ' + $e.status + ' | ' + $ver + ' | ' + $modelText + ' |')
}
$seenNext = @{}
$nextCmds = @($script:Checks | Where-Object {
  $_.next_command -ne '' -and -not $seenNext.ContainsKey($_.next_command) -and
  ($seenNext[$_.next_command] = $true)
})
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
Write-Host ('Report: ' + (Protect-Path $mdPath))
Write-Host ('JSON:   ' + (Protect-Path $jsonPath))
