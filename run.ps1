<#
  Maximons bootstrap - visible, verify-before-run. Not a bare remote pipe into a shell.

  What it does:
    1. Downloads the pinned probe 0.1.1 easy-start ZIP from the v0.1.2 release
       into a temporary folder.
    2. Verifies its SHA256 against the value pinned in this script.
       On mismatch it stops and runs nothing.
    3. If the GitHub CLI is present, checks the Sigstore build-provenance
       attestation (gh attestation verify). With -RequireAttestation a
       missing or invalid attestation also stops the run.
    4. Shows the archive contents and asks before running anything.
    5. Runs run_probe.bat from the unpacked archive. The probe installs
       nothing and sends nothing; it writes local files only.

  This is GitHub artifact attestation (Sigstore), not a Windows
  Authenticode code-signing certificate. No such certificate exists yet.
#>
[CmdletBinding()]
param(
  [switch]$RequireAttestation,
  [switch]$Yes
)
$ErrorActionPreference = 'Stop'
$Repo = 'OlDom/maximons-autoprofiler'
$ZipUrl = 'https://github.com/OlDom/maximons-autoprofiler/releases/download/v0.1.2/llmplus-autoprofiler-probe-easy-start-v0.1.2.zip'
$ZipSha256 = '6689e0ee2ac6a90ad435d240e5fadebbecbef0ebb47315de78ccbcdf9a9435ee'

$work = Join-Path ([IO.Path]::GetTempPath()) ('maximons-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$zip = Join-Path $work 'probe-easy-start.zip'
Write-Host "Downloading pinned probe archive to $zip"
Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing

$actual = (Get-FileHash -Path $zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $ZipSha256) {
  Write-Host "SHA256 mismatch. Expected $ZipSha256, got $actual." -ForegroundColor Red
  Write-Host 'Nothing was run. Delete the temp folder and report this.'
  exit 1
}
Write-Host "SHA256 verified: $actual"

$gh = Get-Command gh -ErrorAction SilentlyContinue
if ($gh) {
  & gh attestation verify $zip --repo $Repo
  if ($LASTEXITCODE -ne 0) {
    if ($RequireAttestation) {
      Write-Host 'Attestation check failed and -RequireAttestation was given. Nothing was run.' -ForegroundColor Red
      exit 1
    }
    Write-Host 'Warning: no valid attestation confirmed for this archive yet (pre-attestation release). SHA256 pin still matched.' -ForegroundColor Yellow
  } else {
    Write-Host 'Sigstore attestation verified by gh.'
  }
} elseif ($RequireAttestation) {
  Write-Host 'GitHub CLI (gh) not found and -RequireAttestation was given. Nothing was run.' -ForegroundColor Red
  exit 1
} else {
  Write-Host 'GitHub CLI not found; attestation not checked. SHA256 pin matched.'
}

$dest = Join-Path $work 'probe'
Expand-Archive -Path $zip -DestinationPath $dest
Write-Host 'Archive contents:'
Get-ChildItem -Path $dest -Recurse -File | ForEach-Object { Write-Host ('  ' + $_.FullName.Substring($dest.Length + 1)) }
$bat = Get-ChildItem -Path $dest -Recurse -Filter 'run_probe.bat' | Select-Object -First 1
if (-not $bat) { Write-Host 'run_probe.bat not found in archive. Nothing was run.' -ForegroundColor Red; exit 1 }
Write-Host "Will run: $($bat.FullName)"
Write-Host 'The probe installs nothing and sends nothing; it writes local files only.'
if (-not $Yes) {
  $answer = Read-Host 'Press Enter to run the probe, or type no to stop'
  if ($answer -eq 'no') { Write-Host 'Stopped by user. Nothing was run.'; exit 0 }
}
& $bat.FullName
exit $LASTEXITCODE
