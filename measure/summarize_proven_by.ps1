# Build proven_by.json from bench_*.json in the current folder.
# Records measured speed and conditions only; it does not admit roles.
# Written as UTF-8 without BOM so Python json.load does not fail on it.
$ErrorActionPreference = "Stop"
$files = Get-ChildItem .\bench_*.json -ErrorAction SilentlyContinue | Sort-Object Name
if (-not $files) { throw "No bench_*.json found. Run measure_contours.ps1 first." }
$free = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB,2)
$proven = [ordered]@{
  schema = "maximons.proven_by/0.1"
  measured_at = (Get-Date -Format "yyyy-MM-dd")
  conditions = @{ free_ram_gb_at_summary = $free; note = "Speed and endurance only. Quality admission requires Autonomy Test." }
  raw_files = @($files.Name)
  results = @()
}
foreach ($f in $files) {
  $j = Get-Content $f.FullName -Raw | ConvertFrom-Json
  foreach ($r in $j) {
    if ($null -eq $r.avg_ts) { Write-Warning "Skipping row without avg_ts in $($f.Name)"; continue }
    $proven.results += [ordered]@{
      file=$f.Name; model=$r.model_filename; n_gpu_layers=$r.n_gpu_layers; n_cpu_moe=$r.n_cpu_moe
      n_prompt=$r.n_prompt; n_gen=$r.n_gen; avg_ts=[math]::Round($r.avg_ts,2)
      stddev_ts=$(if ($null -ne $r.stddev_ts) { [math]::Round($r.stddev_ts,2) } else { $null })
    }
  }
}
if ($proven.results.Count -eq 0) { throw "bench_*.json contained no measured rows; proven_by.json was not written." }
$json = $proven | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText((Join-Path (Get-Location) "proven_by.json"), $json, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Wrote proven_by.json with $($proven.results.Count) measured rows. Speed only; quality admission still requires an Autonomy Test."
