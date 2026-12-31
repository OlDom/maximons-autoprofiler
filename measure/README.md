# Measurement tests

Scripts that replace hardware estimates with measured contours. They measure
speed and endurance only; role admission still requires an Autonomy Test
recorded in `proven_by`.

## Files
- `measure_contours.ps1` - Fast 3B, Worker 8B layer sweep (ngl 16,20,24,28,30,31),
  Thinker MoE expert sweep (ncmoe 48,42,40,38,36). Optional `-Download`,
  `-VerifyHash`, `-SkipMoE`. The sweep is deliberate: the optimum sits at a
  memory cliff and is found by measurement, including the collapse past it.
- `endurance.ps1` - sustained generation with temperature, GPU clock, VRAM
  and free RAM logged every 10 seconds (`endurance_log.csv`, 15 minutes by
  default, `-Minutes` to change).
- `summarize_proven_by.ps1` - builds `proven_by.json` (UTF-8 without BOM)
  from raw `bench_*.json` files.

## Requirements
Windows, PowerShell 5.1, llama.cpp `llama-bench.exe` (CUDA build) in the
working folder, NVIDIA GPU for the GPU contours. The scripts do not download
tools. Nothing downloads unless `-Download` is passed; model hashes are
checked against Hugging Face only with `-VerifyHash`. The MoE model file is
about 12 GB: check free disk space before `-Download`, or use `-SkipMoE`.
A missing model skips its contour with a warning; it is never measured
silently as if present.

If PowerShell refuses to run a script, read it first, then allow local
scripts for this session only, for example
`Set-ExecutionPolicy -Scope Process RemoteSigned`. Do not bypass the
execution policy as a routine first step.

## Run
```powershell
.\measure_contours.ps1 -Download -VerifyHash
.\endurance.ps1
.\summarize_proven_by.ps1
```

## Measured example, 31 December 2026
i7-8750H, 15.72 GB RAM, GTX 1050 Ti Max-Q 4 GB VRAM, llama.cpp b13852,
6 threads, KV q8_0, daytime with Chrome open (49 processes), 9.37 GB RAM
free before MoE. All three model SHA256 values matched Hugging Face.
Fast Qwen2.5-3B instruct Q4_K_M (not coder) fully on GPU: pp512 484 tok/s,
tg128 22.8 tok/s. Worker Qwen3-8B Q4_K_M at ngl 30 of 36: pp512 197 peak /
140 hot, tg128 9.2; speed collapses at ngl 31. Thinker Qwen3-30B-A3B
IQ3_XXS at ncmoe 38 of 48: pp512 169, pp2048 166, tg128 8.31, sustained
tg4096 7.68; prompt processing halves at ncmoe 36. Endurance 15 minutes:
GPU 62 to 72 C, clock 1430 to 1177 MHz, VRAM 3851 of 4095 MiB, free RAM
fell to 0.74 GB with the browser open. Health gate: check free RAM before
admitting the thinker contour.

Honest limits: quality of the MoE thinker, night conditions with browser
closed, wall power, long context and autonomy are not proven by these
scripts. Peak and sustained prompt speed are different numbers; both are
recorded.
