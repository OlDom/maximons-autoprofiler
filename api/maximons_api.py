#!/usr/bin/env python3
"""Maximons model API: detect -> fit -> rank -> pick.

Stdlib only. Reads a normalized catalog snapshot (catalog/models.normalized.json)
or an external catalog URL/file through the importer. Never downloads model
weights, never installs anything, never grants admission: talk_only until
proven_by from a measured test on that machine.
"""
import argparse, json, math, os, sys
from pathlib import Path

CONTRACT = "maximons.detect_fit_rank_pick.v4"
QUANT_PENALTY = {"Q2": 0.35, "IQ2": 0.38, "Q3": 0.18, "IQ3": 0.20, "Q4": 0.05, "IQ4": 0.06, "Q5": 0.02, "Q6": 0.01, "Q8": 0.0}
ISA_FLAGS = ["avx2","avx512f","avx512_vnni","amx_int8","f16c","bmi2"]
TASK_USES = {"default": ["analysis"], "code": ["code"], "fast": ["fast"], "think": ["think", "analysis"], "vision": ["vision"], "ideas": ["ideas"]}

def quant_family(q):
    q = (q or "").upper()
    for k in sorted(QUANT_PENALTY, key=len, reverse=True):
        if k in q:
            return k
    return None

def quant_penalty(q):
    fam = quant_family(q)
    return QUANT_PENALTY.get(fam, 0.10)

def load_catalog(path=None):
    if path:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    here = Path(__file__).resolve().parent
    for cand in [here.parent / "catalog" / "models.normalized.json", here / "models.normalized.json", Path.cwd() / "catalog" / "models.normalized.json"]:
        if cand.exists():
            return json.loads(cand.read_text(encoding="utf-8"))
    raise SystemExit("catalog not found; run catalog/import_catalog.py first or pass --catalog")

def detect(profile=None, ram_gb=None, vram_gb=None, disk_free_gb=None, platform="windows"):
    p = profile or {}
    def pick(*keys):
        for k in keys:
            if isinstance(p.get(k), (int, float)):
                return float(p[k])
        return None
    ram = ram_gb if ram_gb is not None else pick("ram_gb", "ram_total_gb", "memory_gb")
    vram = vram_gb if vram_gb is not None else pick("vram_gb", "gpu_vram_gb")
    disk = disk_free_gb if disk_free_gb is not None else pick("disk_free_gb", "free_disk_gb")
    reserve = 2.0
    # Honest budgets: reserve for system/browser/screen/agent; RAM budget is a share, not all RAM.
    vram_budget = max(0.0, vram - 0.5) if vram is not None else None
    ram_budget = max(0.0, ram * 0.60) if ram is not None else None
    disk_budget = max(0.0, disk - 2.0) if disk is not None else None
    # Context budget is an estimate from RAM class, not a model promise:
    # KV cache grows with context, so cap honestly until measured.
    if ram is None:
        context_budget = None
    elif ram >= 32:
        context_budget = 32768
    elif ram >= 16:
        context_budget = 16384
    elif ram >= 8:
        context_budget = 8192
    else:
        context_budget = 4096
    total = None
    if vram_budget is not None or ram_budget is not None:
        total = round((vram_budget or 0) + (ram_budget or 0), 2)
    # ISA profile: probe nests cpu.instruction_sets; flat isa dict and
    # flat flags are also accepted. avx512 means avx512f; a generic amx
    # flag is NOT amx_int8 and is never promoted. Unknown stays null.
    isa_src = {}
    if isinstance(p.get("cpu"), dict) and isinstance(p["cpu"].get("instruction_sets"), dict):
        isa_src.update(p["cpu"]["instruction_sets"])
    if isinstance(p.get("isa"), dict):
        isa_src.update(p["isa"])
    for k in ISA_FLAGS + ["avx512"]:
        if isinstance(p.get(k), bool):
            isa_src[k] = p[k]
    isa = {k: (isa_src.get(k) if isinstance(isa_src.get(k), bool) else None) for k in ISA_FLAGS}
    if isa["avx512f"] is None and isinstance(isa_src.get("avx512"), bool):
        isa["avx512f"] = isa_src["avx512"]
    return {
        "platform": p.get("platform", platform), "ram_gb": ram, "vram_gb": vram,
        "disk_free_gb": disk, "avx2": isa["avx2"], "isa": isa,
        "budget": {"reserve_gb": reserve, "vram_budget_gb": vram_budget,
                   "ram_budget_gb": round(ram_budget, 2) if ram_budget is not None else None,
                   "disk_budget_gb": round(disk_budget, 2) if disk_budget is not None else None,
                   "context_budget_tokens": context_budget,
                   "total_budget_gb": total,
                   "note": "estimates until measured on this machine; free RAM at launch must be health-gated"},
    }

def fit_variant(variant, det, context_tokens=4096, runtime=None):
    """Deterministic, explainable fit for one normalized variant."""
    warnings, reasons = [], []
    size = variant.get("size_gb")
    runtime = runtime or variant.get("runtime") or "ollama"
    if size is None:
        return {"fit": False, "verdict": "no", "reasons": ["size unknown"], "warnings": warnings}
    if variant.get("file_count", 1) and variant["file_count"] > 1 and runtime == "ollama":
        return {"fit": False, "verdict": "no", "reasons": [f"split GGUF ({variant['file_count']} files): Ollama cannot pull it; use llama.cpp explicitly"],
                "warnings": ["split_gguf_rejected_for_ollama"]}
    if variant.get("file_count", 1) and variant["file_count"] > 1:
        warnings.append("split GGUF: llama.cpp path only, not verified by Maximons")
    # ISA gate: a known-absent required instruction set rejects the
    # contour before deploy, like split GGUF for Ollama. Unknown (null)
    # is a warning, never guessed true.
    isa = det.get("isa") or {}
    for flag in variant.get("requires_isa") or []:
        if isa.get(flag) is False:
            return {"fit": False, "verdict": "no",
                    "reasons": [f"ISA gate: this contour requires {flag.upper()} and the probe measured it absent on this CPU; rejected before deploy, not after"],
                    "warnings": warnings + [f"requires_isa_{flag}_absent"]}
        if isa.get(flag) is None:
            warnings.append(f"ISA unknown: {flag} was not measured by the probe (null); fit is conditional until measured")
    # KV cache estimate: rough, labelled estimate. ~0.5 GB per 4k ctx for 7B class, scaled by params.
    params = variant.get("params_b") or 7
    kv_gb = round(0.06 * params * (context_tokens / 4096.0), 2)
    need = round(size + kv_gb + 1.0, 2)  # weights + KV estimate + runtime buffer
    budget = det["budget"]["total_budget_gb"]
    vram_budget = det["budget"]["vram_budget_gb"]
    disk = det.get("disk_free_gb")
    if disk is not None and size + 2 > disk:
        return {"fit": False, "verdict": "no", "need_gb": need, "kv_estimate_gb": kv_gb,
                "reasons": [f"disk: needs {size}+2 GB free, only {disk} GB free"], "warnings": warnings}
    if budget is None:
        return {"fit": False, "verdict": "unknown", "need_gb": need, "kv_estimate_gb": kv_gb,
                "reasons": ["hardware budget unknown: run probe first"], "warnings": warnings}
    if need <= budget:
        placement = "gpu" if (vram_budget is not None and need <= vram_budget) else ("partial_offload" if vram_budget else "cpu_ram")
        verdict = "fits" if placement == "gpu" else "slow"
        reasons.append(f"need {need} GB (weights {size} + KV est {kv_gb} + 1.0 buffer) <= budget {budget} GB")
        if placement != "gpu":
            warnings.append("partial offload or CPU: speed unknown until measured on this machine")
        return {"fit": True, "verdict": verdict, "placement": placement, "need_gb": need,
                "kv_estimate_gb": kv_gb, "context_tokens": context_tokens,
                "context_max": variant.get("context_max"), "speed_tok_s": None,
                "speed_note": "unknown until measured on this machine", "reasons": reasons, "warnings": warnings}
    return {"fit": False, "verdict": "no", "need_gb": need, "kv_estimate_gb": kv_gb,
            "reasons": [f"need {need} GB > budget {budget} GB"], "warnings": warnings}

def percentile_ranks(values):
    vals = sorted(v for v in values if isinstance(v, (int, float)))
    if not vals:
        return {}
    out = {}
    for v in vals:
        below = sum(1 for x in vals if x < v)
        out[v] = below / max(1, len(vals) - 1) if len(vals) > 1 else 1.0
    return out

def rank(catalog, det, task="default", allow_uncensored=False, context_tokens=4096, limit=20):
    variants = catalog.get("variants", [])
    wanted = TASK_USES.get(task, TASK_USES["default"])
    # First fit, then rank: percentiles are computed inside the candidates
    # that actually fit this budget, not across the whole catalog.
    candidates = []
    for v in variants:
        if v.get("platform") not in (None, "computer"):
            continue
        if v.get("kind") == "uncensored" and not allow_uncensored:
            continue
        f = fit_variant(v, det, context_tokens)
        if f["fit"]:
            candidates.append((v, f))
    nat = percentile_ranks([v.get("scores", {}).get("natint") for v, _ in candidates])
    ugi = percentile_ranks([v.get("scores", {}).get("ugi") for v, _ in candidates])
    rows = []
    for v, f in candidates:
        s = v.get("scores", {})
        nat_raw = min(1.0, (s.get("natint") or 0) / 50.0)
        ugi_raw = min(1.0, (s.get("ugi") or 0) / 70.0)
        base = 0.75 * (0.5 * nat.get(s.get("natint"), 0.0) + 0.5 * nat_raw) + 0.25 * (0.5 * ugi.get(s.get("ugi"), 0.0) + 0.5 * ugi_raw)
        pen = quant_penalty(v.get("quant"))
        score = base * (1 - pen)
        if v.get("untested"):
            score *= 0.85
        if wanted and not (set(wanted) & set(v.get("uses", []))):
            score *= 0.80
        if f["verdict"] == "slow":
            score *= 0.92
        rows.append({"variant": v, "fit": f, "score": round(score, 4),
                     "score_parts": {"natint_percentile": round(nat.get(s.get("natint"), 0.0), 3),
                                     "ugi_percentile": round(ugi.get(s.get("ugi"), 0.0), 3),
                                     "quant_penalty": pen, "untested": bool(v.get("untested")), "percentile_scope": "fit_candidates", "fit_candidates": len(candidates)}})
    rows.sort(key=lambda r: (-r["score"], r["variant"].get("size_gb") or 999))
    return rows[:limit]

def public_pick(row, kind):
    if row is None:
        return None
    v, f = row["variant"], row["fit"]
    warnings = list(f.get("warnings", []))
    if v.get("kind") == "uncensored":
        warnings.append("uncensored variant: third-party build, provenance shown, explicit user choice only")
    if v.get("license") in (None, "unknown"):
        warnings.append("model weights license unknown in source catalog: check before redistribution")
    return {"kind": kind, "model_id": v.get("model_id"), "variant_id": v.get("variant_id"),
            "name": v.get("name"), "base_model": v.get("base_model"), "variant_kind": v.get("kind"),
            "pair": v.get("pair"), "quant": v.get("quant"), "size_gb": v.get("size_gb"),
            "runtime": v.get("runtime"), "provider": v.get("provider"),
            "fit": True, "verdict": f["verdict"], "placement": f.get("placement"),
            "context_tokens": f.get("context_tokens"), "context_max": v.get("context_max"),
            "speed_tok_s": None, "score": row["score"], "score_parts": row["score_parts"],
            "reason": "; ".join(f.get("reasons", [])), "warnings": warnings,
            "provenance": {"source": "51bodila/all-uncensored-ai", "gguf_repo": v.get("gguf_repo"),
                             "hf_url": v.get("hf_url"), "kind": v.get("kind")}, "checked_at": v.get("checked_at"),
            "admission": "talk_only until proven_by"}

def pick(catalog, det, task="default", allow_uncensored=False, context_tokens=4096):
    rows = rank(catalog, det, task, allow_uncensored, context_tokens, limit=200)
    if not rows:
        return {"primary": None, "fallback": None, "safe": None, "fast": None, "cheap": None,
                "note": "nothing fits this budget honestly; smaller quant, more RAM, or cloud executor with explicit consent"}
    primary = rows[0]
    fallback = next((r for r in rows[1:] if r["variant"].get("base_model") != primary["variant"].get("base_model")), rows[1] if len(rows) > 1 else None)
    safe = next((r for r in rows if r["variant"].get("kind") == "original" and quant_family(r["variant"].get("quant")) in ("Q4", "IQ4", "Q5", "Q6", "Q8") and not r["variant"].get("untested")), None)
    scored = [r for r in rows if r["score"] > 0] or rows
    fast = min(scored, key=lambda r: (r["variant"].get("params_b") or 999, r["variant"].get("size_gb") or 999))
    cheap = min(scored, key=lambda r: r["variant"].get("size_gb") or 999)
    return {"primary": public_pick(primary, "primary"), "fallback": public_pick(fallback, "fallback"),
            "safe": public_pick(safe, "safe"), "fast": public_pick(fast, "fast"), "cheap": public_pick(cheap, "cheap")}

def main(argv=None):
    ap = argparse.ArgumentParser(prog="maximons-api", description="Maximons detect/fit/rank/pick. One contract for human and agent.")
    ap.add_argument("command", choices=["detect", "fit", "rank", "pick", "list"])
    ap.add_argument("--json", action="store_true", help="machine-readable JSON (agent mode)")
    ap.add_argument("--catalog", help="normalized catalog JSON path")
    ap.add_argument("--profile", help="hardware_profile.json from probe")
    ap.add_argument("--ram-gb", type=float); ap.add_argument("--vram-gb", type=float)
    ap.add_argument("--disk-free-gb", type=float); ap.add_argument("--platform", default="windows")
    ap.add_argument("--task", default="default", choices=sorted(TASK_USES))
    ap.add_argument("--context", type=int, default=4096)
    ap.add_argument("--allow-uncensored", action="store_true", help="explicit user choice: include uncensored variants")
    ap.add_argument("--model", help="variant_id or model_id for fit")
    ap.add_argument("--limit", type=int, default=10)
    a = ap.parse_args(argv)
    profile = json.loads(Path(a.profile).read_text(encoding="utf-8")) if a.profile else None
    # probe profiles may nest hardware; accept flat or one level nested
    if profile and "ram_gb" not in profile:
        for v in profile.values():
            if isinstance(v, dict) and ("ram_gb" in v or "vram_gb" in v):
                profile = {**profile, **v}; break
    det = detect(profile, a.ram_gb, a.vram_gb, a.disk_free_gb, a.platform)
    out = {"contract": CONTRACT, "detect": det}
    if a.command != "detect":
        catalog = load_catalog(a.catalog)
        out["catalog"] = {"source": catalog.get("source"), "checked_at": catalog.get("checked_at"),
                          "variants": len(catalog.get("variants", [])), "attribution": catalog.get("attribution")}
        if a.command == "list":
            rows = rank(catalog, det, a.task, a.allow_uncensored, a.context, a.limit)
            out["rank"] = [public_pick(r, "candidate") for r in rows]
        elif a.command == "rank":
            rows = rank(catalog, det, a.task, a.allow_uncensored, a.context, a.limit)
            out["rank"] = [dict(public_pick(r, "candidate"), rank=i + 1) for i, r in enumerate(rows)]
        elif a.command == "pick":
            out["pick"] = pick(catalog, det, a.task, a.allow_uncensored, a.context)
        elif a.command == "fit":
            vs = [v for v in catalog.get("variants", []) if a.model in (v.get("variant_id"), v.get("model_id"))]
            out["fit"] = [{"variant_id": v.get("variant_id"), "quant": v.get("quant"),
                           **fit_variant(v, det, a.context)} for v in vs] or [{"fit": False, "reasons": ["model not in catalog"]}]
    if a.json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        print(f"Budget: {det['budget']['total_budget_gb']} GB total (VRAM {det['budget']['vram_budget_gb']}, RAM share {det['budget']['ram_budget_gb']})")
        picks = out.get("pick") or {}
        for kind in ["primary", "fallback", "safe", "fast", "cheap"]:
            p = picks.get(kind)
            if p:
                print(f"{kind}: {p['name']} {p['quant']} {p['size_gb']} GB, {p['verdict']}, score {p['score']}")
                for w in p["warnings"]:
                    print(f"  warning: {w}")
        for r in out.get("rank", []):
            print(f"{r.get('rank','-')}. {r['name']} {r['quant']} {r['size_gb']} GB score {r['score']}")
        if a.command == "fit":
            print(json.dumps(out["fit"], ensure_ascii=False, indent=2))
    return 0

if __name__ == "__main__":
    sys.exit(main())
