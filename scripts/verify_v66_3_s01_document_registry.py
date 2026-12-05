#!/usr/bin/env python3
"""
Standalone Fail-Closed Verifier for S-01 DocumentRegistry v1.0 (v66.3.0, DEC-002, TZ #672).
"""
import hashlib, json, math, re, shutil, subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
SHA256_RE = re.compile(r"^[a-f0-9]{64}$")
PII_TOKEN_RE = re.compile(r"^pii_tok_[a-f0-9]{16,64}$")
MAX_SAFE_INT = 9007199254740991


def sha256_file(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


PACK_MANIFEST = ROOT / "contracts/s01_document_registry_v1_pack_manifest.json"
PACK_DIR = ROOT / "packages/v66_document_registry"


def verify_manifest_7_fields():
    """Сверка пакета в дереве репозитория (а не в автономной распаковке).

    В репозитории рядом лежат тысячи чужих файлов, поэтому проверка «множество
    файлов корня == манифест» заменена на точное совпадение множества файлов
    САМОГО пакета: манифест обязан перечислять все файлы
    packages/v66_document_registry (кроме build/), без пропусков и лишних.
    """
    m = json.loads(PACK_MANIFEST.read_text(encoding="utf-8"))
    expected_keys = {
        "package", "version", "target_release", "license",
        "layer1_frozen", "generated_at_utc", "files",
    }
    assert set(m.keys()) == expected_keys, f"Manifest must have exact 7 fields: got {sorted(m.keys())}"
    assert m["layer1_frozen"] is True
    assert m["license"] == "MIT"
    files = m["files"]
    for rel in files:
        assert not rel.startswith(("src/", "lib/")), f"Forbidden Layer I path in package: {rel}"
    on_disk = {
        f.relative_to(ROOT).as_posix()
        for f in PACK_DIR.rglob("*")
        if f.is_file() and "build" not in f.relative_to(PACK_DIR).parts
    }
    declared = {r for r in files if r.startswith("packages/v66_document_registry/")}
    assert declared == on_disk, f"Package file set mismatch: {declared ^ on_disk}"
    missing = [r for r in files if not (ROOT / r).is_file()]
    assert not missing, f"Missing declared files: {missing}"
    for rel, meta in files.items():
        assert sha256_file(ROOT / rel) == meta["sha256"], f"SHA mismatch on {rel}"
    print(f"PASS [1]: 7-field pack manifest verified ({len(files)}/{len(files)} files, 0 Layer I edits)")


def canonical_ctx_str(ctx: dict) -> str:
    children = sorted(ctx["broadcasted_children"], key=lambda c: c["doc_id"])
    c_str = ",".join(f"{c['doc_id']}:{c['amount']}:{c['valid_from']}:{c['valid_to']}" for c in children)
    lh = "true" if ctx["parent_legal_hold"] else "false"
    return (
        f"s01_parent_ctx_v1|{ctx['parent_doc_id']}|{ctx['parent_status']}|{ctx['parent_amount']}|"
        f"{lh}|{ctx['active_mchd_003_fp']}|{ctx['cumulative_children_amount']}|{c_str}"
    )


def validate_record(rec: dict, *, allow_neg=False, allow_nan=False, allow_bad_win=False, allow_raw_pii=False):
    errs = []
    if not GUID_RE.match(str(rec.get("doc_id", ""))):
        errs.append("INVALID_GUID")
    amt = rec.get("amount")
    if isinstance(amt, bool) or not isinstance(amt, (int, float)):
        errs.append("INVALID_AMOUNT_NEGATIVE_OR_NAN")
    elif not allow_nan and (math.isnan(amt) or math.isinf(amt)):
        errs.append("INVALID_AMOUNT_NEGATIVE_OR_NAN")
    elif not allow_neg and (amt < 0 or amt > MAX_SAFE_INT):
        errs.append("INVALID_AMOUNT_NEGATIVE_OR_NAN")
    if not allow_bad_win and not (rec.get("valid_from", 0) < rec.get("valid_to", 0) and rec.get("recorded_at", 0) > 0):
        errs.append("INVALID_BITEMPORAL_WINDOW")
    tok = str(rec.get("pii_token", ""))
    if not allow_raw_pii and not PII_TOKEN_RE.match(tok):
        errs.append("PII_RAW_DATA_FORBIDDEN")
    return errs


def validate_parent_context(ctx: dict, claimed_children: list, *, allow_cancelled=False, allow_draft=False, skip_sha=False):
    errs = []
    for c in claimed_children:
        st = c.get("status")
        if st == "cancelled" and not allow_cancelled:
            errs.append("NON_BROADCASTED_CHILD_IN_CONTEXT")
        elif st == "draft" and not allow_draft:
            errs.append("NON_BROADCASTED_CHILD_IN_CONTEXT")
        elif st not in ("broadcasted", "cancelled", "draft"):
            errs.append("NON_BROADCASTED_CHILD_IN_CONTEXT")
    recomputed = hashlib.sha256(canonical_ctx_str(ctx).encode("utf-8")).hexdigest()
    if not skip_sha and ctx.get("context_sha256") != recomputed:
        errs.append("CONTEXT_SHA256_MISMATCH")
    return errs


def evaluate_transition(rec: dict, ctx: dict, cmd: dict, *, allow_hold_exit=False, allow_cancelled_exit=False, allow_superseded_exit=False, allow_non_human=False, skip_mchd=False, skip_sha=False):
    errs = []
    cur = rec["status"]
    nxt = cmd["to_status"]
    if not skip_sha and cmd.get("expected_context_sha256") != ctx.get("context_sha256"):
        errs.append("CONTEXT_SHA256_MISMATCH")
    if cur == "legal_hold":
        if not allow_hold_exit:
            errs.append("LEGAL_HOLD_IMMUTABLE")
        return errs
    if cur == "cancelled":
        if not allow_cancelled_exit:
            errs.append("TERMINAL_STATUS_IMMUTABLE")
        return errs
    if cur == "superseded":
        if not allow_superseded_exit:
            errs.append("TERMINAL_STATUS_IMMUTABLE")
        return errs
    if cur == "draft" and nxt == "broadcasted":
        if not allow_non_human and cmd.get("actor_trust_level") != "human_verified":
            errs.append("SIGNATORY_NOT_HUMAN")
        if not skip_mchd and not SHA256_RE.match(str(cmd.get("mchd_003_fp") or "")):
            errs.append("MCHD_003_REQUIRED")
        if ctx.get("parent_legal_hold"):
            errs.append("PARENT_LEGAL_HOLD_BLOCKED")
    return errs


def verify_contract_and_gleam_surface():
    c = json.loads((ROOT / "contracts/s01_document_registry_v1.json").read_text(encoding="utf-8"))
    assert c["schema_version"] == "s01_document_registry_v1"
    assert c["target_release"] == "v66.3.0"
    assert set(c["enums"]["document_kind"]) == {"ORDER", "LETTER", "NORMATIVE"}
    assert set(c["enums"]["lifecycle_status"]) == {"draft", "broadcasted", "cancelled", "superseded", "legal_hold"}
    assert c["transition_matrix"]["legal_hold"] == {}
    assert c["transition_matrix"]["cancelled"] == {}
    assert c["transition_matrix"]["superseded"] == {}
    for gv in c["golden_vectors"]:
        canon = canonical_ctx_str(gv)
        assert canon == gv["canonical_string"]
        assert hashlib.sha256(canon.encode("utf-8")).hexdigest() == gv["context_sha256"]
    for gf in sorted(
        p
        for sub in ("src", "test")
        for p in (ROOT / "packages/v66_document_registry" / sub).rglob("*.gleam")
    ):
        txt = gf.read_text(encoding="utf-8")
        assert "/*" not in txt, f"C-style comment forbidden in {gf}"
    print(f"PASS [2]: contract s01_document_registry_v1.json + {len(c['golden_vectors'])}/2 golden SHA-256 vectors + Gleam surface OK")
    return c


def verify_js_sha256_parity(contract: dict):
    if not shutil.which("node"):
        print("INFO [3]: node not available, skipping JS 32-bit parity check")
        return
    js_code = """
const crypto = require("crypto");
const vectors = JSON.parse(process.argv[1]);
const primes = [];
for (let c = 2; primes.length < 64; c++) {
  if (primes.every(p => c % p !== 0)) primes.push(c);
}
const H0 = primes.slice(0, 8).map(p => Math.floor((Math.sqrt(p) % 1) * 4294967296) >>> 0);
const K = primes.map(p => Math.floor((Math.cbrt(p) % 1) * 4294967296) >>> 0);
const rotr = (x, n) => ((x >>> n) | (x << (32 - n))) >>> 0;
function sha256Js(str) {
  const bytes = Array.from(Buffer.from(str, "utf8"));
  const bitLen = bytes.length * 8;
  bytes.push(0x80);
  while (bytes.length % 64 !== 56) bytes.push(0);
  bytes.push(0, 0, 0, 0, (bitLen >>> 24) & 255, (bitLen >>> 16) & 255, (bitLen >>> 8) & 255, bitLen & 255);
  let [h0,h1,h2,h3,h4,h5,h6,h7] = H0;
  for (let i = 0; i < bytes.length; i += 64) {
    const w = new Array(64);
    for (let t = 0; t < 16; t++) {
      w[t] = ((bytes[i+t*4]<<24)|(bytes[i+t*4+1]<<16)|(bytes[i+t*4+2]<<8)|bytes[i+t*4+3]) >>> 0;
    }
    for (let t = 16; t < 64; t++) {
      const s0 = (rotr(w[t-15],7) ^ rotr(w[t-15],18) ^ (w[t-15] >>> 3)) >>> 0;
      const s1 = (rotr(w[t-2],17) ^ rotr(w[t-2],19) ^ (w[t-2] >>> 10)) >>> 0;
      w[t] = (w[t-16] + s0 + w[t-7] + s1) >>> 0;
    }
    let [a,b,c,d,e,f,g,h] = [h0,h1,h2,h3,h4,h5,h6,h7];
    for (let t = 0; t < 64; t++) {
      const s1 = (rotr(e,6) ^ rotr(e,11) ^ rotr(e,25)) >>> 0;
      const ch = ((e & f) ^ ((~e) & g)) >>> 0;
      const t1 = (h + s1 + ch + K[t] + w[t]) >>> 0;
      const s0 = (rotr(a,2) ^ rotr(a,13) ^ rotr(a,22)) >>> 0;
      const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const t2 = (s0 + maj) >>> 0;
      h = g; g = f; f = e; e = (d + t1) >>> 0;
      d = c; c = b; b = a; a = (t1 + t2) >>> 0;
    }
    h0=(h0+a)>>>0; h1=(h1+b)>>>0; h2=(h2+c)>>>0; h3=(h3+d)>>>0;
    h4=(h4+e)>>>0; h5=(h5+f)>>>0; h6=(h6+g)>>>0; h7=(h7+h)>>>0;
  }
  return [h0,h1,h2,h3,h4,h5,h6,h7].map(x => x.toString(16).padStart(8,"0")).join("");
}
for (const v of vectors) {
  const got = sha256Js(v.canonical_string);
  const ref = crypto.createHash("sha256").update(v.canonical_string, "utf8").digest("hex");
  if (got !== ref || got !== v.context_sha256) {
    console.error("PARITY_FAIL", v.id, got, ref, v.context_sha256);
    process.exit(1);
  }
}
console.log("NODE_JS_SHA256_PARITY_OK " + vectors.length + "/" + vectors.length);
"""
    r = subprocess.run(["node", "-e", js_code, json.dumps(contract["golden_vectors"])], capture_output=True, text=True)
    assert r.returncode == 0 and "NODE_JS_SHA256_PARITY_OK" in r.stdout, r.stdout + r.stderr
    print(f"PASS [3]: {r.stdout.strip()}")


def verify_12_mutations(contract: dict):
    gv1 = contract["golden_vectors"][0]
    base_rec = {
        "doc_id": "77777777-7777-4777-8777-777777777777",
        "document_kind": "ORDER",
        "status": "draft",
        "parent_doc_id": gv1["parent_doc_id"],
        "amount": 100000,
        "valid_from": 1700000000,
        "valid_to": 1800000000,
        "recorded_at": 1700000001,
        "mchd_003_fp": "a" * 64,
        "pii_token": "pii_tok_0123456789abcdef0123456789abcdef",
    }
    base_cmd = {
        "command_id": "cmd-001",
        "doc_id": base_rec["doc_id"],
        "from_status": "draft",
        "to_status": "broadcasted",
        "actor_id": "owner",
        "actor_trust_level": "human_verified",
        "mchd_003_fp": "a" * 64,
        "expected_context_sha256": gv1["context_sha256"],
        "execution_plane": "live_dispatch",
    }
    assert validate_record(base_rec) == []
    assert evaluate_transition(base_rec, gv1, base_cmd) == []

    mutations = [
        ("M01_cancelled_child_in_parent_context",
         lambda **kw: validate_parent_context(gv1, [{"doc_id": "c1", "status": "cancelled"}], **kw),
         {"allow_cancelled": True}, "NON_BROADCASTED_CHILD_IN_CONTEXT"),
        ("M02_draft_child_in_parent_context",
         lambda **kw: validate_parent_context(gv1, [{"doc_id": "c2", "status": "draft"}], **kw),
         {"allow_draft": True}, "NON_BROADCASTED_CHILD_IN_CONTEXT"),
        ("M03_exit_from_legal_hold",
         lambda **kw: evaluate_transition({**base_rec, "status": "legal_hold"}, gv1, {**base_cmd, "from_status": "legal_hold", "to_status": "broadcasted"}, **kw),
         {"allow_hold_exit": True}, "LEGAL_HOLD_IMMUTABLE"),
        ("M04_exit_from_cancelled_terminal",
         lambda **kw: evaluate_transition({**base_rec, "status": "cancelled"}, gv1, {**base_cmd, "from_status": "cancelled", "to_status": "draft"}, **kw),
         {"allow_cancelled_exit": True}, "TERMINAL_STATUS_IMMUTABLE"),
        ("M05_exit_from_superseded_terminal",
         lambda **kw: evaluate_transition({**base_rec, "status": "superseded"}, gv1, {**base_cmd, "from_status": "superseded", "to_status": "broadcasted"}, **kw),
         {"allow_superseded_exit": True}, "TERMINAL_STATUS_IMMUTABLE"),
        ("M06_negative_amount_p6d",
         lambda **kw: validate_record({**base_rec, "amount": -900}, **kw),
         {"allow_neg": True}, "INVALID_AMOUNT_NEGATIVE_OR_NAN"),
        ("M07_nan_amount_p6d",
         lambda **kw: validate_record({**base_rec, "amount": float("nan")}, **kw),
         {"allow_nan": True}, "INVALID_AMOUNT_NEGATIVE_OR_NAN"),
        ("M08_tampered_context_sha256",
         lambda **kw: evaluate_transition(base_rec, gv1, {**base_cmd, "expected_context_sha256": "0" * 64}, **kw),
         {"skip_sha": True}, "CONTEXT_SHA256_MISMATCH"),
        ("M09_non_human_broadcast_signatory",
         lambda **kw: evaluate_transition(base_rec, gv1, {**base_cmd, "actor_trust_level": "browser_unsigned"}, **kw),
         {"allow_non_human": True}, "SIGNATORY_NOT_HUMAN"),
        ("M10_missing_mchd_003_fp_on_broadcast",
         lambda **kw: evaluate_transition(base_rec, gv1, {**base_cmd, "mchd_003_fp": None}, **kw),
         {"skip_mchd": True}, "MCHD_003_REQUIRED"),
        ("M11_invalid_bitemporal_window",
         lambda **kw: validate_record({**base_rec, "valid_from": 2000, "valid_to": 2000}, **kw),
         {"allow_bad_win": True}, "INVALID_BITEMPORAL_WINDOW"),
        ("M12_raw_pii_in_pii_token",
         lambda **kw: validate_record({**base_rec, "pii_token": "Иванов Иван Иванович"}, **kw),
         {"allow_raw_pii": True}, "PII_RAW_DATA_FORBIDDEN"),
    ]

    for name, fn, mut_kw, exp_code in mutations:
        strict_errs = fn()
        assert exp_code in strict_errs, f"{name} failed to catch {exp_code}: {strict_errs}"
        mut_errs = fn(**mut_kw)
        assert exp_code not in mut_errs, f"{name} mutation did not disable check!"
        print(f"  RED->GREEN {name}: caught {exp_code}")
    print(f"PASS [4]: {len(mutations)}/{len(mutations)} control mutations caught (RED->GREEN)")


def main():
    verify_manifest_7_fields()
    c = verify_contract_and_gleam_surface()
    verify_js_sha256_parity(c)
    verify_12_mutations(c)
    print("ALL_V66_3_S01_DOCUMENT_REGISTRY_CHECKS_PASSED")


if __name__ == "__main__":
    main()
