#!/usr/bin/env python3
"""Import the 51bodila/all-uncensored-ai model list into Maximons normalized form.

License audit (2027-01-01): source repository is MIT, Copyright (c) 2026
51bodila. MIT permits copying the catalog data with the copyright and
permission notice preserved; see catalog/THIRD_PARTY_NOTICES.md. The MIT
license covers the repository, not the model weights: every variant keeps
license="unknown" until its own model card is checked, and uncensored
variants keep full provenance and are never a default pick.

Usage:
  python3 catalog/import_catalog.py                 # fetch external catalog
  python3 catalog/import_catalog.py --source FILE   # local models.json
  python3 catalog/import_catalog.py --status FILE   # local models-status.json
"""
import argparse, hashlib, json, re, sys, urllib.request
from datetime import datetime, timezone
from pathlib import Path

DEFAULT_SOURCE = "https://raw.githubusercontent.com/51bodila/all-uncensored-ai/main/data/models.json"
DEFAULT_STATUS = "https://raw.githubusercontent.com/51bodila/all-uncensored-ai/main/data/models-status.json"
ATTRIBUTION = "Model catalog data derived from 51bodila/all-uncensored-ai (MIT License, Copyright (c) 2026 51bodila). Scores UGI/NatInt as published there; model weights licenses unknown unless checked per model."

def load(src):
    if src.startswith("http"):
        with urllib.request.urlopen(src, timeout=30) as r:
            return r.read()
    return Path(src).read_bytes()

def params_b(text):
    m = re.search(r"([\d.]+)\s*B", str(text or ""), re.I)
    return float(m.group(1)) if m else None

def normalize(raw, status, source_url, source_sha256):
    checked_at = (status or {}).get("checked_at")
    variants, models = [], []
    for m in raw.get("models", []):
        models.append({"model_id": m.get("id"), "name": m.get("name"), "base_model": m.get("base"),
                       "kind": m.get("kind"), "pair": m.get("pair"), "maker": m.get("maker"),
                       "author": m.get("author"), "params_b": params_b(m.get("params")),
                       "platform": m.get("platform"), "uses": m.get("uses", []),
                       "thinking": m.get("thinking"), "vision": m.get("vision"),
                       "license": "unknown", "checked_at": checked_at})
        for quant, spec in (m.get("qs") or {}).items():
            if isinstance(spec, list):
                size, files = spec[0], (spec[1] if len(spec) > 1 else 1)
            else:
                size, files = spec, 1
            runtime = "ollama" if m.get("app") == "Ollama" else ("llama.cpp" if m.get("app") == "llama.cpp" else str(m.get("app") or "unknown").lower())
            variants.append({
                "variant_id": f"{m.get('id')}:{quant}", "model_id": m.get("id"),
                "name": m.get("name"), "base_model": m.get("base"), "kind": m.get("kind"),
                "pair": m.get("pair"), "maker": m.get("maker"), "author": m.get("author"),
                "params_b": params_b(m.get("params")), "quant": quant,
                "size_gb": size, "file_count": files, "platform": m.get("platform"),
                "uses": m.get("uses", []), "thinking": m.get("thinking"), "vision": m.get("vision"),
                "untested": bool(m.get("untested")),
                "scores": {"ugi": m.get("ugi"), "natint": m.get("natint"), "w10": m.get("w10")},
                "runtime": runtime,
                "provider": {"type": "local", "gguf_repo": m.get("gguf"), "hf_url": m.get("hf"),
                             "api_url": m.get("apiUrl"), "api_provider_unknown": bool(m.get("apiUrl"))},
                "context_max": None, "speed_tok_s": None,
                "license": "unknown", "checked_at": checked_at,
                "gguf_repo": m.get("gguf"), "hf_url": m.get("hf"),
            })
    return {"schema": "maximons.catalog.v1", "source": "51bodila/all-uncensored-ai",
            "source_url": source_url, "source_sha256": source_sha256,
            "imported_at": datetime.now(timezone.utc).isoformat(),
            "checked_at": checked_at, "attribution": ATTRIBUTION,
            "license_note": "Repository MIT with notice preserved; model weights licenses unknown per variant.",
            "models_count": len(models), "variants": variants}

def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", default=DEFAULT_SOURCE)
    ap.add_argument("--status", default=DEFAULT_STATUS)
    ap.add_argument("--out", default=str(Path(__file__).with_name("models.normalized.json")))
    a = ap.parse_args(argv)
    raw_bytes = load(a.source)
    raw = json.loads(raw_bytes)
    try:
        status = json.loads(load(a.status))
    except Exception as e:
        print(f"warning: status unavailable ({e}); checked_at unknown", file=sys.stderr)
        status = None
    cat = normalize(raw, status, a.source, hashlib.sha256(raw_bytes).hexdigest())
    Path(a.out).write_text(json.dumps(cat, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"models {cat['models_count']} variants {len(cat['variants'])} checked_at {cat['checked_at']} -> {a.out}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
