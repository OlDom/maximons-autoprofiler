#!/usr/bin/env python3
"""Fixture tests for catalog discipline. Offline, seconds, no Ollama."""
import copy, json, sys, tempfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "api"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import maximons_api as api
import generate_catalog as gen

fails = []
def check(name, cond):
    print(("ok  " if cond else "FAIL"), name)
    if not cond: fails.append(name)

catalog = gen.load_catalog()
check("catalog validates", gen.validate(catalog) == [])
check("candidate_roles naming, no roles field",
      all("candidate_roles" in m and "roles" not in m for m in catalog["models"]))
check("no local measurements in public catalog",
      not any(k in gen.PRIVATE_KEYS for m in catalog["models"] for k in m))

# drift: hand-editing a generated file must fail --check
with tempfile.TemporaryDirectory() as td:
    out = Path(td)
    assert gen.main(["--out-dir", str(out)]) == 0
    check("generated in sync", gen.main(["--check", "--out-dir", str(out)]) == 0)
    p = out / "deploy_plan.json"
    p.write_text(p.read_text().replace("qwen2.5:7b", "hand-edited:7b"))
    check("hand edit drift fails check", gen.main(["--check", "--out-dir", str(out)]) == 1)

# duplicate and private entries are rejected
bad = copy.deepcopy(catalog); bad["models"].append(dict(bad["models"][0]))
check("duplicate model rejected", gen.validate(bad) != [])
bad = copy.deepcopy(catalog); bad["models"][0]["measured_tok_s"] = 9.2
check("private measurement rejected from catalog", gen.validate(bad) != [])
bad = copy.deepcopy(catalog); bad["models"][0]["roles"] = ["worker"]
check("roles field rejected, candidate only", gen.validate(bad) != [])

# fit rules on synthetic variants (XPS 15 class budget)
det = api.detect(ram_gb=16, vram_gb=4, disk_free_gb=90)
def variant(**kw):
    v = {"variant_id": "x:Q4_K_M", "model_id": "x", "name": "X", "base_model": "X",
         "kind": "original", "quant": "Q4_K_M", "size_gb": 4.7, "params_b": 7.6,
         "file_count": 1, "platform": "computer", "uses": ["analysis"],
         "scores": {"natint": 30, "ugi": 40}, "runtime": "ollama", "license": "unknown"}
    v.update(kw); return v

check("split GGUF rejected for Ollama",
      api.fit_variant(variant(file_count=3), det)["fit"] is False)
check("Q2 penalized harder than Q4",
      api.quant_penalty("Q2_K") > api.quant_penalty("Q4_K_M"))
check("over-budget model does not fit",
      api.fit_variant(variant(size_gb=40), det)["fit"] is False)

snap = {"variants": [variant(variant_id="big:Q2_K", quant="Q2_K", size_gb=40),
                     variant(variant_id="unc:Q4_K_M", kind="uncensored"),
                     variant()]}
rows = api.rank(snap, det)
ids = [r["variant"]["variant_id"] for r in rows]
check("uncensored excluded without explicit flag", "unc:Q4_K_M" not in ids)
check("over-budget not in candidates, never primary", "big:Q2_K" not in ids)
rows = api.rank(snap, det, allow_uncensored=True)
check("uncensored appears only with explicit flag",
      "unc:Q4_K_M" in [r["variant"]["variant_id"] for r in rows])

# ISA gate: known-absent rejects before deploy, unknown only warns
det_no_vnni = api.detect(profile={"cpu":{"instruction_sets":{"avx2":True,"avx512":False,"avx512_vnni":False}}},
                         ram_gb=16, vram_gb=4, disk_free_gb=90)
check("isa profile normalized avx512->avx512f", det_no_vnni["isa"]["avx512f"] is False)
check("ISA gate rejects VNNI contour on Coffee Lake class CPU",
      api.fit_variant(variant(requires_isa=["avx512_vnni"]), det_no_vnni)["fit"] is False)
check("ISA unknown warns, never guessed",
      any("ISA unknown" in w for w in api.fit_variant(variant(requires_isa=["amx_int8"]), det_no_vnni)["warnings"]))
bad = copy.deepcopy(catalog); bad["models"][0]["requires_isa"] = ["avx1024"]
check("unknown ISA flag rejected in catalog", gen.validate(bad) != [])
bitnet = [m for m in catalog["models"] if m["model_id"]=="bitnet-b1.58-2b"]
check("BitNet candidate present, not offered, sentinel/fast candidate",
      len(bitnet)==1 and bitnet[0]["offered"] is False and bitnet[0]["ollama_tag"] is None
      and set(bitnet[0]["candidate_roles"])=={"sentinel","fast"})
derived = gen.derived(catalog, gen.catalog_sha256())
check("BitNet never in deploy presets",
      "bitnet-b1.58-2b" in derived["deploy_plan.json"]["candidates_not_offered"]
      and all("bitnet" not in t for t in derived["deploy_plan.json"]["presets"]))

print("FAILURES:", fails if fails else "none")
sys.exit(1 if fails else 0)
