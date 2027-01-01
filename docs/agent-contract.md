# Maximons agent contract: detect, fit, rank, pick

One contract for a human and an agent. The site button "Copy agent JSON" emits exactly this shape from the loaded profile; the human sees the same primary pick.

```json
{
  "contract": "maximons.detect_fit_rank_pick.v1",
  "detect": {
    "ram_gb": 16, "vram_gb": 4, "avx2": true, "platform": "windows",
    "budget": { "reserve_gb": 2, "note": "reserve for system and browser; budgets are estimates until measured" }
  },
  "fit":  [ { "model": "qwen2.5:7b", "fit": true, "warnings": ["preset estimate, quality not proven until Autonomy Test"] } ],
  "rank": [ { "rank": 1, "kind": "primary", "model": "qwen2.5:7b", "reason": "minimal sufficient contour for 16 GB class RAM, partial offload preset" } ],
  "pick": { "kind": "primary", "model": "qwen2.5:7b", "runtime": "ollama", "fit": true,
            "reason": "...", "warnings": [], "context_tokens": 4096, "num_gpu_preset": 20 },
  "graph_present": true,
  "admission": "talk_only until proven_by; hardware alone never admits a role"
}
```

Rules:

- Public preset models only: `qwen2.5-coder:3b`, `qwen2.5:7b`. No local-only names, no uncensored builds, no Q2 as a norm.
- `fit` is deterministic and explainable: RAM, VRAM, AVX2, context preset. Unknown stays unknown.
- `rank` kinds: primary, fallback, safe, fast, cheap. Default answer is primary; alternatives only on request.
- Context and num_gpu are preset estimates until a benchmark on that machine measures them.
- Admission is never granted by hardware or model size: `talk_only` until `proven_by` from a measured test. Sentinel and Verifier on 3B or weak CPU stay candidate, not admitted.
- Profile import: `https://oldom.github.io/maximons-autoprofiler/#profile=<urlencoded base64 of hardware_profile.json>`. The fragment is not sent to the server; the site erases it from the address bar on read and builds the graph locally. Oversized profiles fall back to drag and drop.

## v2: local model API and catalog

`api/maximons_api.py` implements the same contract locally over the normalized
catalog in `catalog/models.normalized.json` (derived from
51bodila/all-uncensored-ai under MIT, notice in
`catalog/THIRD_PARTY_NOTICES.md`; model weights licenses unknown per variant).
Commands: detect, fit, rank, pick, list, each with `--json` for agents and a
human summary without it. Picks: primary, fallback, safe, fast, cheap.
Uncensored variants are excluded unless `--allow-uncensored` is given
explicitly, and then carry provenance and a warning; safe stays original.
Quantization is penalized (Q2 0.35, Q4 0.05), split GGUF is rejected for
Ollama, context_max and speed stay null until measured on that machine, and
admission stays talk_only until proven_by. The bootstrap still runs only the
probe after hash and attestation checks; the API is a separate local step and
downloads no weights.
