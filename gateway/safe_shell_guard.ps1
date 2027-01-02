# Safe Shell Guard for Maximons gateway deploy (Windows PowerShell 5.1).
# Dot-source this file, then run every external command through
# Assert-SafeShellCommand BEFORE executing it. Policy filter, honestly
# scoped: an allowlist checkpoint, not a sandbox. It does not prove the
# binary behind a name is genuine; deploy resolves exe paths itself and
# the guard checks the command shape: exact winget ids, exact public
# preset models, no shell chaining, no redirects, no remote-code
# patterns, no destructive verbs.
# Mirror implementation: safe_shell_guard.py. Keep both in sync; shared
# expectations live in test_safe_guard.py.
# Blocked commands are appended as JSON lines to
# safe_guard_journal.jsonl (redacted command plus SHA256, never raw
# secrets). Allowed commands are not journaled.

$script:SafeGuardWingetIds = @('ollama.ollama', 'python.python.3.12')
$script:SafeGuardModels = @('qwen2.5:7b', 'qwen2.5-coder:3b')
$script:SafeGuardVerbs = @(
  'rm', 'del', 'erase', 'rd', 'rmdir', 'format', 'shutdown',
  'restart-computer', 'stop-computer', 'remove-item', 'clear-disk',
  'diskpart', 'vssadmin', 'bcdedit', 'takeown', 'icacls', 'cipher',
  'invoke-expression', 'iex', 'invoke-command', 'icm',
  'powershell', 'pwsh', 'cmd', 'mshta', 'rundll32', 'regsvr32',
  'wscript', 'cscript', 'certutil', 'bitsadmin', 'curl', 'wget',
  'irm', 'iwr', 'invoke-restmethod', 'invoke-webrequest',
  'start-process', 'saps', 'net', 'sc', 'schtasks', 'reg'
)
$script:SafeGuardSubstrings = @(
  'encodedcommand', 'executionpolicy', 'downloadstring',
  'downloadfile', 'frombase64string', '-enc', '--upload-file'
)

function Get-SafeGuardBaseName([string]$Token) {
  $name = ($Token -replace '\\', '/').TrimEnd('/')
  if ($name.Contains('/')) { $name = $name.Substring($name.LastIndexOf('/') + 1) }
  $name = $name.ToLowerInvariant()
  if ($name.EndsWith('.exe')) { $name = $name.Substring(0, $name.Length - 4) }
  return $name
}

function Protect-SafeGuardCommand([string]$Text) {
  $result = [regex]::Replace($Text, '(?i)([A-Z]:[\\/]Users[\\/])[^\\/\s"'']+', '%USERPROFILE%')
  $result = [regex]::Replace($result,
    '(?i)(key|token|secret|password|authorization|bearer)\s*[:=]?\s*\S+', '$1=<redacted>')
  $result = [regex]::Replace($result, '://[^/@\s]+@', '://<redacted>@')
  $result = [regex]::Replace($result, '\b[0-9a-fA-F]{32,}\b', '<redacted>')
  if ($result.Length -gt 500) { $result = $result.Substring(0, 500) }
  return $result
}

function Split-SafeGuardCommandLine([string]$CommandLine) {
  # Windows-style split: quotes group, backslash literal except \" inside
  # double quotes. Shell metacharacters outside quotes are an error,
  # never a separator we honour. Returns @{ tokens; error }.
  $tokens = New-Object System.Collections.ArrayList
  $cur = New-Object System.Text.StringBuilder
  $quote = $null
  $metachars = @(';', '&', '|', '>', '<', '`', '$', '^')
  for ($i = 0; $i -lt $CommandLine.Length; $i++) {
    $ch = [string]$CommandLine[$i]
    if ($quote) {
      if ($ch -eq $quote) { $quote = $null }
      elseif ($ch -eq '\' -and $quote -eq '"' -and ($i + 1) -lt $CommandLine.Length -and
              [string]$CommandLine[$i + 1] -eq '"') {
        [void]$cur.Append('"'); $i++
      } else { [void]$cur.Append($ch) }
    } elseif ($ch -eq '"' -or $ch -eq "'") {
      $quote = $ch
    } elseif ($ch -eq ' ' -or $ch -eq "`t") {
      if ($cur.Length -gt 0) { [void]$tokens.Add($cur.ToString()); [void]$cur.Clear() }
    } elseif ($metachars -contains $ch) {
      return [ordered]@{ tokens = $null; error = ('shell metacharacter ' + $ch + ' is not allowed') }
    } else {
      [void]$cur.Append($ch)
    }
  }
  if ($quote) { return [ordered]@{ tokens = $null; error = 'unbalanced quote' } }
  if ($cur.Length -gt 0) { [void]$tokens.Add($cur.ToString()) }
  return [ordered]@{ tokens = @($tokens); error = $null }
}

function New-SafeGuardResult([bool]$Allowed, [string]$Reason, [string]$Detail, [string]$Text) {
  return [ordered]@{
    allowed = $Allowed; reason = $Reason; detail = $Detail
    command_redacted = (Protect-SafeGuardCommand $Text)
  }
}

function Test-SafeGuardTokens([string[]]$Tokens, [string]$Text, [string]$BaseDir) {
  if (-not $Tokens -or $Tokens.Count -eq 0) {
    return New-SafeGuardResult $false 'empty' 'empty command' $Text
  }
  foreach ($tok in $Tokens) {
    if ($tok -match '[;&|><`$\^]') {
      return New-SafeGuardResult $false 'shell_metacharacter' `
        ('metacharacter inside argument ' + $tok) $Text
    }
    if ($tok -match '(?i)%[A-Za-z_][A-Za-z0-9_]*%|\$env:') {
      return New-SafeGuardResult $false 'env_expansion' `
        'environment variable expansion is not allowed' $Text
    }
    $low = $tok.ToLowerInvariant()
    foreach ($sub in $script:SafeGuardSubstrings) {
      if ($low.Contains($sub)) {
        return New-SafeGuardResult $false 'remote_or_encoded_code' `
          ('blocked pattern ' + $sub) $Text
      }
    }
  }
  foreach ($tok in $Tokens) {
    $verb = Get-SafeGuardBaseName $tok
    if ($script:SafeGuardVerbs -contains $verb) {
      return New-SafeGuardResult $false 'destructive_or_shell_verb' `
        ('verb ' + $verb + ' is never part of deploy') $Text
    }
  }

  $exe = Get-SafeGuardBaseName $Tokens[0]
  $cmdArgs = @()
  if ($Tokens.Count -gt 1) { $cmdArgs = @($Tokens[1..($Tokens.Count - 1)]) }

  if ($exe -eq 'winget') {
    if ($cmdArgs.Count -eq 1 -and $cmdArgs[0] -eq '--version') {
      return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
    }
    if ($cmdArgs.Count -eq 0 -or $cmdArgs[0].ToLowerInvariant() -ne 'install') {
      return New-SafeGuardResult $false 'not_allowlisted' 'only winget install / --version' $Text
    }
    $pkgId = $null; $source = $null; $exact = $false
    for ($i = 1; $i -lt $cmdArgs.Count; $i++) {
      $a = $cmdArgs[$i]
      if ($a -eq '-e' -or $a -eq '--exact') { $exact = $true }
      elseif ($a -eq '--id' -and ($i + 1) -lt $cmdArgs.Count) { $pkgId = $cmdArgs[$i + 1]; $i++ }
      elseif ($a.StartsWith('--id=')) { $pkgId = $a.Substring(5) }
      elseif ($a -eq '--source' -and ($i + 1) -lt $cmdArgs.Count) { $source = $cmdArgs[$i + 1]; $i++ }
      elseif ($a.StartsWith('--source=')) { $source = $a.Substring(9) }
      else {
        return New-SafeGuardResult $false 'bad_argument' `
          ('winget argument ' + $a + ' not allowlisted') $Text
      }
    }
    if (-not $exact -or $source -ne 'winget' -or -not $pkgId) {
      return New-SafeGuardResult $false 'bad_argument' `
        'winget install needs -e, --id and --source winget' $Text
    }
    if ($script:SafeGuardWingetIds -notcontains $pkgId.ToLowerInvariant()) {
      return New-SafeGuardResult $false 'winget_id_not_allowed' `
        ('package id ' + $pkgId + ' is not Ollama.Ollama / Python.Python.3.12') $Text
    }
    return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
  }

  if ($exe -eq 'ollama') {
    if ($cmdArgs.Count -eq 1 -and @('serve', 'list', '--version') -contains $cmdArgs[0]) {
      return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
    }
    if ($cmdArgs.Count -eq 2 -and $cmdArgs[0].ToLowerInvariant() -eq 'pull') {
      if ($script:SafeGuardModels -contains $cmdArgs[1]) {
        return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
      }
      return New-SafeGuardResult $false 'model_not_preset' `
        ('model ' + $cmdArgs[1] + ' is not a public preset') $Text
    }
    return New-SafeGuardResult $false 'not_allowlisted' `
      'only ollama serve/list/--version/pull <preset>' $Text
  }

  if (@('python', 'python3', 'py') -contains $exe) {
    if ($cmdArgs.Count -eq 1 -and $cmdArgs[0] -eq '--version') {
      return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
    }
    if ($cmdArgs.Count -eq 4 -and (Get-SafeGuardBaseName $cmdArgs[0]) -eq 'weights_manifest.py' -and
        $cmdArgs[2] -eq '--model') {
      $scriptPath = $cmdArgs[0] -replace '\\', '/'
      if ($scriptPath.Contains('/') -and $BaseDir) {
        $parent = $scriptPath.Substring(0, $scriptPath.LastIndexOf('/'))
        $baseNorm = ($BaseDir -replace '\\', '/').TrimEnd('/')
        if ($parent.ToLowerInvariant() -ne $baseNorm.ToLowerInvariant()) {
          return New-SafeGuardResult $false 'script_outside_base' `
            'weights_manifest.py must sit next to deploy' $Text
        }
      }
      $blob = $cmdArgs[1] -replace '\\', '/'
      if ($blob -notmatch '(?i)(^|/)\.ollama/models/blobs/sha256-[0-9a-f]{64}$') {
        return New-SafeGuardResult $false 'blob_path_not_allowed' `
          'weights file must be an Ollama blob sha256-<64 hex>' $Text
      }
      if ($script:SafeGuardModels -notcontains $cmdArgs[3]) {
        return New-SafeGuardResult $false 'model_not_preset' `
          ('model ' + $cmdArgs[3] + ' is not a public preset') $Text
      }
      return New-SafeGuardResult $true 'allowlisted' 'exact deploy command shape' $Text
    }
    return New-SafeGuardResult $false 'not_allowlisted' `
      'only python --version and python weights_manifest.py <blob> --model <preset>' $Text
  }

  return New-SafeGuardResult $false 'not_allowlisted' `
    ('executable ' + $exe + ' is not part of deploy') $Text
}

function Write-SafeGuardJournal($Result, [string]$Text, [string]$JournalPath) {
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $hash = ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) |
      ForEach-Object { $_.ToString('x2') }) -join ''
  } finally { $sha.Dispose() }
  $entry = [ordered]@{
    ts = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    allowed = $false; reason = $Result.reason; detail = $Result.detail
    command_redacted = $Result.command_redacted; command_sha256 = $hash
  }
  Add-Content -Path $JournalPath -Value ($entry | ConvertTo-Json -Compress) -Encoding UTF8
}

function Test-SafeShellCommand {
  param(
    [string]$CommandLine,
    [string[]]$Argv,
    [string]$BaseDir,
    [string]$JournalPath,
    [switch]$NoJournal
  )
  if ($Argv -and $Argv.Count -gt 0) {
    $text = $Argv -join ' '
    $result = Test-SafeGuardTokens $Argv $text $BaseDir
  } else {
    $text = [string]$CommandLine
    if ($text.Contains("`n") -or $text.Contains("`r")) {
      $result = New-SafeGuardResult $false 'shell_metacharacter' `
        'newline/control in command' $text
    } else {
      $split = Split-SafeGuardCommandLine $text
      if ($split.error) {
        $reason = 'unparseable'
        if ($split.error -match 'metacharacter') { $reason = 'shell_metacharacter' }
        $result = New-SafeGuardResult $false $reason $split.error $text
      } else {
        $result = Test-SafeGuardTokens @($split.tokens) $text $BaseDir
      }
    }
  }
  if (-not $result.allowed -and -not $NoJournal) {
    $path = $JournalPath
    if (-not $path) {
      $dir = $PSScriptRoot
      if (-not $dir) { $dir = $BaseDir }
      if (-not $dir) { $dir = (Get-Location).Path }
      $path = Join-Path $dir 'safe_guard_journal.jsonl'
    }
    try {
      Write-SafeGuardJournal $result $text $path
      $result['journal'] = $path
    } catch {
      # Journal failure never unblocks a command: fail closed.
      $result['journal_error'] = $_.Exception.Message
    }
  }
  return $result
}

function Assert-SafeShellCommand {
  param(
    [string]$CommandLine,
    [string[]]$Argv,
    [string]$BaseDir,
    [string]$JournalPath
  )
  $result = Test-SafeShellCommand -CommandLine $CommandLine -Argv $Argv `
    -BaseDir $BaseDir -JournalPath $JournalPath
  if (-not $result.allowed) {
    throw ('Safe Shell Guard blocked a command (' + $result.reason + '): ' +
      $result.detail + '. Block journaled to safe_guard_journal.jsonl; nothing ran.')
  }
  return $result
}
