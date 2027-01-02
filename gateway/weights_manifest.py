#!/usr/bin/env python3
"""Weights audit manifest for one local model file (GGUF or any blob).

Per-tensor audit idea, honestly scoped: SHA256 of a ZIP catches file
damage, not a broken GGUF conversion, a truncated Ollama pull, or a
foreign quant under the same tag. At deploy time this computes, for
the exact local weights file: size, SHA256, GGUF tensor count when
the header parses, and a cheap per-tensor byte statistic (sum and
sum of squares of raw tensor bytes). The manifest goes into the
local overlay and the deploy report; the autonomy test preflight
recomputes the hash and checks it tests the same artifact that was
deployed. Nothing is downloaded, nothing is installed, no network.
A parse failure is reported, never hidden: hash and size still pin
the artifact.
"""
import argparse, hashlib, json, struct, sys
from pathlib import Path

GGUF_TYPES = {0:1,1:2,2:4,3:8,4:1,5:2,6:4,7:1,8:2,9:4,10:8,11:8,12:8}  # scalar sizes; arrays handled below

def _read_str(f):
    n = struct.unpack("<Q", f.read(8))[0]
    if n > 10_000_000:
        raise ValueError("gguf string too long")
    return f.read(n).decode("utf-8", "replace")

def _skip_value(f, vtype):
    if vtype == 8:  # string
        _read_str(f)
    elif vtype == 9:  # array
        etype = struct.unpack("<I", f.read(4))[0]
        count = struct.unpack("<Q", f.read(8))[0]
        if count > 100_000_000:
            raise ValueError("gguf array too long")
        for _ in range(count):
            _skip_value(f, etype)
    elif vtype in GGUF_TYPES:
        f.read(GGUF_TYPES[vtype])
    else:
        raise ValueError(f"unknown gguf metadata type {vtype}")

def parse_gguf(path):
    """Return (tensor_count, [(name, offset)], data_start) or raise."""
    with open(path, "rb") as f:
        magic = f.read(4)
        if magic != b"GGUF":
            raise ValueError("not a GGUF file (magic mismatch)")
        version, tensor_count, kv_count = struct.unpack("<IQQ", f.read(20))
        if version not in (2, 3):
            raise ValueError(f"unsupported GGUF version {version}")
        alignment = 32
        for _ in range(kv_count):
            key = _read_str(f)
            vtype = struct.unpack("<I", f.read(4))[0]
            if key == "general.alignment" and vtype == 4:
                alignment = struct.unpack("<I", f.read(4))[0] or 32
            else:
                _skip_value(f, vtype)
        tensors = []
        for _ in range(tensor_count):
            name = _read_str(f)
            ndims = struct.unpack("<I", f.read(4))[0]
            if ndims > 8:
                raise ValueError("gguf tensor dims implausible")
            f.read(8 * ndims)
            _ttype, offset = struct.unpack("<IQ", f.read(12))
            tensors.append((name, offset))
        pos = f.tell()
        data_start = pos + ((alignment - pos % alignment) % alignment)
        return tensor_count, tensors, data_start

def manifest(path, model=None):
    p = Path(path)
    data_hash = hashlib.sha256()
    size = p.stat().st_size
    out = {"schema": "maximons.weights_manifest.v1", "model": model,
           "file_name": p.name, "file_size_bytes": size,
           "sha256": None, "tensor_count": None,
           "tensor_byte_sum": None, "tensor_byte_sumsq": None,
           "per_tensor": None, "parse_error": None,
           "note": "hash pins the exact local artifact; per-tensor byte statistics catch a broken conversion or truncated pull under the same tag; this is provenance, not quality proof"}
    tensors = None
    try:
        count, tensors, data_start = parse_gguf(p)
        out["tensor_count"] = count
    except Exception as e:
        out["parse_error"] = f"{type(e).__name__}: {e}"
        data_start = None
    # One streaming pass: whole-file hash plus, when GGUF parsed,
    # per-tensor raw byte sum/sumsq over each tensor segment.
    segments = []
    if tensors:
        ordered = sorted(tensors, key=lambda t: t[1])
        for i, (name, off) in enumerate(ordered):
            start = data_start + off
            end = data_start + ordered[i + 1][1] if i + 1 < len(ordered) else size
            segments.append([name, start, max(start, min(end, size)), 0, 0])
    seg_idx = 0
    pos = 0
    with open(p, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            data_hash.update(chunk)
            if segments:
                cstart, cend = pos, pos + len(chunk)
                while seg_idx < len(segments) and segments[seg_idx][2] <= cstart:
                    seg_idx += 1
                j = seg_idx
                while j < len(segments) and segments[j][1] < cend:
                    lo = max(segments[j][1], cstart) - cstart
                    hi = min(segments[j][2], cend) - cstart
                    if hi > lo:
                        part = chunk[lo:hi]
                        segments[j][3] += sum(part)
                        segments[j][4] += sum(b * b for b in part)
                    j += 1
            pos += len(chunk)
    out["sha256"] = data_hash.hexdigest()
    if segments:
        out["tensor_byte_sum"] = sum(s[3] for s in segments)
        out["tensor_byte_sumsq"] = sum(s[4] for s in segments)
        out["per_tensor"] = [{"name": s[0], "bytes": s[2] - s[1],
                              "byte_sum": s[3], "byte_sumsq": s[4]} for s in segments]
    return out

def main(argv=None):
    ap = argparse.ArgumentParser(description="Weights audit manifest for a local model file")
    ap.add_argument("file")
    ap.add_argument("--model", default=None)
    a = ap.parse_args(argv)
    print(json.dumps(manifest(a.file, a.model), indent=2, ensure_ascii=False))
    return 0

if __name__ == "__main__":
    sys.exit(main())
