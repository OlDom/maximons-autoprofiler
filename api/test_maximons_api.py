import json, sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
sys.path.insert(0, str(Path(__file__).parent.parent / "catalog"))
import maximons_api as api
from import_catalog import normalize

RAW = {"models": [
 {"id":"orig-7b","name":"Orig-7B","base":"Orig 7B","kind":"original","pair":None,"maker":"Maker","author":"maker","params":"7B","platform":"computer","uses":["code","analysis"],"thinking":False,"vision":False,"app":"Ollama","gguf":"maker/orig-7b-GGUF","hf":"https://huggingface.co/maker/orig-7b","apiUrl":None,"ugi":30,"natint":30,"w10":5,"qs":{"Q4_K_M":[4.5,1],"Q2_K":[2.6,1]}},
 {"id":"unc-7b","name":"Orig-7B-heretic","base":"Orig 7B","kind":"uncensored","pair":"orig-7b","maker":"Maker","author":"third","params":"7B","platform":"computer","uses":["code"],"thinking":False,"vision":False,"app":"Ollama","gguf":"third/unc-GGUF","hf":"https://huggingface.co/third/unc","apiUrl":None,"ugi":60,"natint":31,"w10":10,"qs":{"Q4_K_M":[4.5,1]}},
 {"id":"split-70b","name":"Split-70B","base":"Split 70B","kind":"original","pair":None,"maker":"Maker","author":"maker","params":"70B","platform":"computer","uses":["analysis"],"thinking":False,"vision":False,"app":"Ollama","gguf":"maker/split-GGUF","hf":None,"apiUrl":None,"ugi":40,"natint":40,"w10":5,"qs":{"Q4_K_M":[40,3]}},
]}

class ApiTests(unittest.TestCase):
    def setUp(self):
        self.cat = normalize(RAW, {"checked_at":"2027-01-01T00:00:00Z"}, "test://source", "abc")
        self.det = api.detect(ram_gb=16, vram_gb=4, disk_free_gb=95)
    def test_normalize_pair_kind_checked(self):
        v = [x for x in self.cat["variants"] if x["model_id"]=="unc-7b"][0]
        self.assertEqual(v["pair"], "orig-7b"); self.assertEqual(v["kind"], "uncensored")
        self.assertEqual(v["checked_at"], "2027-01-01T00:00:00Z"); self.assertEqual(v["license"], "unknown")
        self.assertIsNone(v["context_max"]); self.assertIsNone(v["speed_tok_s"])
    def test_uncensored_not_default(self):
        p = api.pick(self.cat, self.det, "code")
        self.assertEqual(p["primary"]["variant_kind"], "original")
    def test_uncensored_explicit_with_provenance(self):
        p = api.pick(self.cat, self.det, "code", allow_uncensored=True)
        self.assertEqual(p["primary"]["variant_kind"], "uncensored")
        self.assertTrue(any("explicit user choice" in w for w in p["primary"]["warnings"]))
        self.assertEqual(p["safe"]["variant_kind"], "original")
    def test_q2_penalized(self):
        self.assertGreater(api.quant_penalty("Q2_K"), api.quant_penalty("Q4_K_M"))
        rows = api.rank(self.cat, self.det, "code")
        self.assertEqual(rows[0]["variant"]["quant"], "Q4_K_M")
    def test_split_rejected_for_ollama(self):
        v = [x for x in self.cat["variants"] if x["model_id"]=="split-70b"][0]
        f = api.fit_variant(v, api.detect(ram_gb=128, vram_gb=80))
        self.assertFalse(f["fit"]); self.assertIn("split", f["reasons"][0])
    def test_fit_explainable_and_speed_unknown(self):
        p = api.pick(self.cat, self.det)
        self.assertIn("need", p["primary"]["reason"]); self.assertIsNone(p["primary"]["speed_tok_s"])
        self.assertEqual(p["primary"]["admission"], "talk_only until proven_by")
    def test_picks_shape(self):
        p = api.pick(self.cat, self.det)
        self.assertEqual(set(p), {"primary","fallback","safe","fast","cheap"})
    def test_snapshot_catalog(self):
        cat = api.load_catalog()
        self.assertGreater(len(cat["variants"]), 1000)
        self.assertIn("51bodila", cat["attribution"])
        p = api.pick(cat, self.det, "code")
        self.assertEqual(p["primary"]["variant_kind"], "original")

    def test_derived_budgets(self):
        b = self.det["budget"]
        self.assertEqual(b["vram_budget_gb"], 3.5)
        self.assertEqual(b["ram_budget_gb"], 9.6)
        self.assertEqual(b["disk_budget_gb"], 93.0)
        self.assertEqual(b["context_budget_tokens"], 16384)
        self.assertEqual(b["reserve_gb"], 2.0)
    def test_percentiles_inside_fit_candidates(self):
        rows = api.rank(self.cat, self.det, "code")
        self.assertTrue(rows)
        for r in rows:
            self.assertEqual(r["score_parts"]["percentile_scope"], "fit_candidates")
            self.assertGreaterEqual(r["score_parts"]["fit_candidates"], len(rows))

if __name__ == "__main__":
    unittest.main()
