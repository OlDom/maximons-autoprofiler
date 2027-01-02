#!/usr/bin/env python3
"""Generate every derived catalog artifact from catalog.json.

catalog.json is the single public source of truth for models Maximons
offers. Derived files (site catalog data, deploy plan, autonomy test
manifest) are generated, never hand-edited: --check fails on drift.
Management plane only: this script executes nothing, downloads nothing,
and never touches the local overlay or proven_by admission.
"""
import argparse, hashlib, json, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CATALOG = HERE / "catalog.json"
GENERATED = HERE / "generated"
ISA_FLAGS = {"avx2","avx512f","avx512_vnni","amx_int8","f16c","bmi2"}
PRIVATE_KEYS = {"path", "machine", "hostname", "username", "api_key", "token",
                "measured_tok_s", "proven_by", "overlay", "local_path"}


def load_catalog(path=CATALOG):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def catalog_sha256(path=CATALOG):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def validate(catalog):
    errors = []
    seen = set()
    for m in catalog.get("models", []):
        mid = m.get("model_id")
        if not mid or mid in seen:
            errors.append(f"duplicate or missing model_id: {mid!r}")
        seen.add(mid)
        for k in m:
            if k in PRIVATE_KEYS:
                errors.append(f"{mid}: private/local field {k!r} must live in the overlay, not the public catalog")
        if "roles" in m:
            errors.append(f"{mid}: field must be candidate_roles, not roles; admission is proven_by only")
        if not m.get("candidate_roles"):
            errors.append(f"{mid}: candidate_roles missing")
        if m.get("uncensored") and m.get("variant_kind") == "original":
            errors.append(f"{mid}: uncensored flag contradicts variant_kind original")
        req = m.get("requires_isa")
        if not isinstance(req, list) or not set(req) <= ISA_FLAGS:
            errors.append(f"{mid}: requires_isa must be a list drawn from {sorted(ISA_FLAGS)}")
        if m.get("offered") and not m.get("ollama_tag"):
            errors.append(f"{mid}: offered model needs an ollama_tag; candidates stay offered=false")
    if not catalog.get("catalog_version"):
        errors.append("catalog_version missing")
    return errors


def derived(catalog, sha):
    models = catalog["models"]
    site = {"generated_from": "catalog/catalog.json", "catalog_version": catalog["catalog_version"],
            "catalog_sha256": sha,
            "note": "Generated file. Do not hand-edit; edit catalog.json and rerun generate_catalog.py. Catalog presence is not proof of availability, speed or quality.",
            "models": [{"model_id": m["model_id"], "name": m["name"], "ollama_tag": m["ollama_tag"],
                        "quant": m["quant"], "size_gb": m["size_gb"], "candidate_roles": m["candidate_roles"],
                        "requires_isa": m["requires_isa"], "runtime": m["runtime"],
                        "offered": bool(m.get("offered")),
                        "uncensored": m["uncensored"], "license": m["license"]} for m in models]}
    deploy = {"generated_from": "catalog/catalog.json", "catalog_version": catalog["catalog_version"],
              "catalog_sha256": sha,
              "note": "Deploy plan data generated from the catalog. Deploy itself still shows the plan and asks YES before installing only what is missing.",
              "presets": [m["ollama_tag"] for m in models if m.get("offered") and m.get("ollama_tag") and not m["uncensored"] and not m["split_gguf"]],
              "candidates_not_offered": [m["model_id"] for m in models if not m.get("offered")]}
    manifest = {"generated_from": "catalog/catalog.json", "catalog_version": catalog["catalog_version"],
                "catalog_sha256": sha,
                "note": "Autonomy test manifest generated from the catalog. The test is operational plane: it reads this and writes only its report, checkpoint and proven_by; it never writes the catalog or the overlay.",
                "test_profile": catalog["profiles"]["test"],
                "models": [m["ollama_tag"] for m in models if m.get("ollama_tag")],
                "candidates_not_offered": [{"model_id": m["model_id"], "candidate_roles": m["candidate_roles"],
                                            "requires_isa": m["requires_isa"]} for m in models if not m.get("offered")]}
    return {"site_catalog.json": site, "deploy_plan.json": deploy, "autonomy_manifest.json": manifest}


def render(obj):
    return json.dumps(obj, indent=2, ensure_ascii=False, sort_keys=True) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description="Generate derived catalog artifacts from catalog.json")
    ap.add_argument("--check", action="store_true", help="fail if a generated file drifted from catalog.json")
    ap.add_argument("--catalog", default=str(CATALOG))
    ap.add_argument("--out-dir", default=str(GENERATED))
    a = ap.parse_args(argv)
    catalog = load_catalog(a.catalog)
    errors = validate(catalog)
    if errors:
        for e in errors:
            print("catalog error:", e)
        return 1
    files = derived(catalog, catalog_sha256(a.catalog))
    out = Path(a.out_dir)
    if a.check:
        drift = []
        for name, obj in files.items():
            p = out / name
            if not p.is_file() or p.read_text(encoding="utf-8") != render(obj):
                drift.append(name)
        if drift:
            print("drift: generated files differ from catalog.json:", ", ".join(drift))
            print("Edit catalog.json, then run: python catalog/generate_catalog.py")
            return 1
        print(f"catalog check ok: version {catalog['catalog_version']}, sha256 {catalog_sha256(a.catalog)}, {len(files)} generated files in sync")
        return 0
    out.mkdir(parents=True, exist_ok=True)
    for name, obj in files.items():
        (out / name).write_text(render(obj), encoding="utf-8")
        print("wrote", out / name)
    return 0


if __name__ == "__main__":
    sys.exit(main())
