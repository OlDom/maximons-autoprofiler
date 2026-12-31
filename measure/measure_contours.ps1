# Maximons AutoProfiler - contour measurement (Windows, PowerShell 5.1)
# Measures speed only. Quality admission still requires Autonomy Test / proven_by.
# Nothing is downloaded unless you pass -Download. Models are hash-checked
# against Hugging Face only when -VerifyHash is set. Use -SkipMoE to skip
# the large MoE model. This script never installs tools and never sends data.
param(
  [string]$BenchExe = ".\llama-bench.exe",
  [string]$ModelsDir = ".\models",
  [int]$Threads = 6,
  [switch]$Download,
  [switch]$VerifyHash,
  [switch]$SkipMoE
)
$ErrorActionPreference = "Stop"

if (-not (Test-Path $BenchExe)) {
  throw "llama-bench not found at $BenchExe. Put llama-bench.exe (llama.cpp CUDA build) in the working folder or pass -BenchExe. This script does not download tools."
}
New-Item -ItemType Directory -Force $ModelsDir | Out-Null

$models = @(
  @{ Name="fast";        File="qwen2.5-3b-instruct-q4_k_m.gguf";   Url="https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf"; Repo="Qwen/Qwen2.5-3B-Instruct-GGUF" },
  @{ Name="worker";      File="Qwen3-8B-Q4_K_M.gguf";              Url="https://huggingface.co/Qwen/Qwen3-8B-GGUF/resolve/main/Qwen3-8B-Q4_K_M.gguf";                        Repo="Qwen/Qwen3-8B-GGUF" },
  @{ Name="thinker_moe"; File="Qwen3-30B-A3B-UD-IQ3_XXS.gguf";     Url="https://huggingface.co/unsloth/Qwen3-30B-A3B-GGUF/resolve/main/Qwen3-30B-A3B-UD-IQ3_XXS.gguf";       Repo="unsloth/Qwen3-30B-A3B-GGUF" }
)

function Get-FreeRamGB {
  [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB,2)
}
function Show-Bench($file) {
  $j = Get-Content $file -Raw | ConvertFrom-Json
  $j | Select-Object n_gpu_layers, n_cpu_moe, n_prompt, n_gen,
    @{n='tok_s';e={[math]::Round($_.avg_ts,2)}},
    @{n='std';e={[math]::Round($_.stddev_ts,2)}} | Format-Table -AutoSize
}
function Invoke-Bench($outFile, $benchArgs) {
  & $BenchExe @benchArgs -o json > $outFile
  if ($LASTEXITCODE -ne 0) { throw "llama-bench failed with exit code $LASTEXITCODE (see $outFile)" }
  Show-Bench $outFile
}

Write-Host "Free RAM GB: $(Get-FreeRamGB)"
if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
  nvidia-smi --query-gpu=name,memory.total,driver_version,temperature.gpu --format=csv
} else {
  Write-Warning "nvidia-smi not found; GPU contours need an NVIDIA GPU and driver."
}

$available = @{}
foreach ($m in $models) {
  if ($SkipMoE -and $m.Name -eq "thinker_moe") { continue }
  $path = Join-Path $ModelsDir $m.File
  if (-not (Test-Path $path)) {
    if ($Download) {
      if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
        throw "curl.exe not found; cannot download $($m.File). Download it manually from $($m.Url)"
      }
      Write-Host "Downloading $($m.File) from Hugging Face (explicit -Download)..."
      curl.exe -L -C - --fail -o $path $m.Url
      if ($LASTEXITCODE -ne 0) { throw "Download failed for $($m.File) with curl.exe exit code $LASTEXITCODE" }
    } else {
      Write-Warning "Missing $path - contour '$($m.Name)' will be skipped. Rerun with -Download to fetch it from Hugging Face."
      continue
    }
  }
  if ($VerifyHash) {
    $local = (Get-FileHash $path -Algorithm SHA256).Hash.ToLower()
    $tree = Invoke-RestMethod "https://huggingface.co/api/models/$($m.Repo)/tree/main"
    $remote = ($tree | Where-Object { $_.path -eq $m.File }).lfs.oid
    if (-not $remote) { throw "No LFS SHA256 for $($m.File) in $($m.Repo); cannot verify hash." }
    Write-Host "$($m.File) sha256=$local match=$($local -eq $remote)"
    if ($local -ne $remote) { throw "Hash mismatch: $($m.File). Do not use this file." }
  }
  $available[$m.Name] = $path
}
if ($available.Count -eq 0) {
  throw "No models available. Nothing was measured. Rerun with -Download or place the .gguf files in $ModelsDir."
}

# Fast contour: 3B fully on GPU
if ($available.ContainsKey("fast")) {
  Invoke-Bench "bench_fast.json" @("-m", $available["fast"], "-ngl", "99", "-t", "$Threads", "-p", "512", "-n", "128", "-r", "5", "-ctk", "q8_0", "-ctv", "q8_0")
}

# Worker contour: find the VRAM cliff, do not assume the optimum
if ($available.ContainsKey("worker")) {
  Invoke-Bench "bench_worker_sweep.json" @("-m", $available["worker"], "-ngl", "16,20,24,28,30,31", "-t", "$Threads", "-p", "512", "-n", "128", "-r", "3", "-ctk", "q8_0", "-ctv", "q8_0")
}

if (-not $SkipMoE -and $available.ContainsKey("thinker_moe")) {
  # Thinker MoE contour: experts on CPU, attention on GPU. Watch free RAM.
  Write-Host "Free RAM before MoE GB: $(Get-FreeRamGB)"
  Invoke-Bench "bench_moe_sweep.json" @("-m", $available["thinker_moe"], "-ngl", "99", "-ncmoe", "48,42,40,38,36", "-t", "$Threads", "-p", "512", "-n", "128", "-r", "3", "-ctk", "q8_0", "-ctv", "q8_0")
}
Write-Host "Done. Raw results: bench_*.json. Speed is measured; quality is not proven by this script."
