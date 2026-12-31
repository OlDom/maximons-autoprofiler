# Maximons endurance test: sustained MoE generation + telemetry log.
# Log columns: time,temp_c,clock_mhz,vram_used_mib,free_ram_gb (every 10 s).
# Measures speed and endurance only; it does not admit roles and sends nothing.
param(
  [string]$BenchExe = ".\llama-bench.exe",
  [string]$Model = ".\models\Qwen3-30B-A3B-UD-IQ3_XXS.gguf",
  [int]$NCpuMoe = 38,
  [int]$Threads = 6,
  [int]$Minutes = 15
)
$ErrorActionPreference = "Stop"
if (-not (Test-Path $BenchExe)) { throw "llama-bench not found at $BenchExe. This script does not download tools." }
if (-not (Test-Path $Model)) { throw "Model not found at $Model. Run measure_contours.ps1 -Download first, or pass -Model." }
if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) { throw "nvidia-smi not found; endurance telemetry needs an NVIDIA GPU and driver." }

$log = Join-Path (Get-Location) "endurance_log.csv"
"time,temp_c,clock_mhz,vram_used_mib,free_ram_gb" | Out-File $log -Encoding ascii
$samples = [math]::Max(1, $Minutes * 6)
$job = Start-Job -ScriptBlock {
  param($log, $samples)
  1..$samples | ForEach-Object {
    $t = Get-Date -Format "HH:mm:ss"
    $gpu = nvidia-smi --query-gpu=temperature.gpu,clocks.sm,memory.used --format=csv,noheader,nounits
    $free = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB,2)
    "$t,$gpu,$free" | Out-File -Append $log -Encoding ascii
    Start-Sleep -Seconds 10
  }
} -ArgumentList $log, $samples
try {
  & $BenchExe -m $Model -ngl 99 -ncmoe $NCpuMoe -t $Threads -p 2048 -n 4096 -r 2 -ctk q8_0 -ctv q8_0 -o json > bench_endurance.json
  if ($LASTEXITCODE -ne 0) { throw "llama-bench failed with exit code $LASTEXITCODE" }
} finally {
  Stop-Job $job -ErrorAction SilentlyContinue
  Remove-Job $job -Force -ErrorAction SilentlyContinue
}
$j = Get-Content .\bench_endurance.json -Raw | ConvertFrom-Json
$j | Select-Object n_prompt,n_gen,@{n='tok_s';e={[math]::Round($_.avg_ts,2)}},@{n='std';e={[math]::Round($_.stddev_ts,2)}}
Write-Host "Telemetry: $log"
Get-Content $log -TotalCount 4; Get-Content $log -Tail 3
