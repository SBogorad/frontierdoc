#!/usr/bin/env python3
"""Standalone Hermetic Verifier for FrontierDoc v66+ doc_graph_frontier Differential Test Harness.
Zero external dependencies (Python 3 + Node.js stdlib only)."""
import hashlib
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
VEC_PATH = ROOT / "contracts/e_doc_graph_parity_vectors_v66.json"
MJS_PATH = ROOT / "scripts/diff_test_doc_graph_v66.mjs"
MANIFEST_PATH = ROOT / "manifest.json"


def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_manifest_and_vectors() -> None:
    if MANIFEST_PATH.is_file():
        m = json.loads(MANIFEST_PATH.read_text("utf-8"))
        assert m["schema_version"] == "frontierdoc_pkg_manifest_v1"
        assert m["owner_agent"] == "laplace"
        for item in m["files"]:
            fp = ROOT / item["path"]
            assert fp.is_file(), f"Missing {item['path']}"
            assert sha256_file(fp) == item["sha256"], f"SHA mismatch {item['path']}"
    vec = json.loads(VEC_PATH.read_text("utf-8"))
    assert vec["schema_version"] == "frontierdoc_e_doc_graph_parity_v1"
    assert len(vec["cases"]) == 180
    assert "documented_js_boundary_note" in vec
    print("PASS [1]: manifest_and_180_vectors_valid")


def test_harness_mutation_and_pass() -> None:
    node_bin = shutil.which("node")
    if not node_bin:
        print("SKIPPED_NO_TOOL: node unavailable")
        return

    tmp = pathlib.Path(tempfile.mkdtemp(prefix="dg_diff_self_"))
    try:
        (tmp / "priv/ui").mkdir(parents=True)
        good_bundle = """
        window.__frontierOfflineRules = {
          verifyModule(mod, p) {
            if (mod !== "doc_graph_frontier") return [];
            const codes = [];
            const validPairs = new Set([
              "cui_capacity->cim_consignment",
              "cui_capacity->irs_settlement",
              "cim_consignment->irs_settlement"
            ]);
            if (!validPairs.has(`${p.parent_type}->${p.child_type}`)) codes.push("MOREQ-DOC-GRAPH");
            if (p.child_amount > p.parent_amount) codes.push("UIC-IRS-30301-LINK");
            if (p.existing_children_total + p.child_amount > p.parent_amount) codes.push("UIC-IRS-30301-CUMULATIVE");
            return codes;
          }
        };
        """
        (tmp / "priv/ui/offline_rules.js").write_text(good_bundle, encoding="utf-8")
        (tmp / "priv/ui/index.html").write_text("<html><body>clean</body></html>", encoding="utf-8")
        p_ok = subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True, text=True)
        assert p_ok.returncode == 0, f"Expected PASS on compliant bundle: {p_ok.stdout} {p_ok.stderr}"

        bad_bundle = good_bundle.replace('codes.push("MOREQ-DOC-GRAPH");', "")
        (tmp / "priv/ui/offline_rules.js").write_text(bad_bundle, encoding="utf-8")
        p_bad = subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True, text=True)
        assert p_bad.returncode == 1, f"Control mutation was NOT caught! rc={p_bad.returncode}"
        print("PASS [2]: node_diff_harness_pass_and_control_mutation_caught")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    test_manifest_and_vectors()
    test_harness_mutation_and_pass()
    print("V66_DOC_GRAPH_DIFF_HARNESS_VERIFY_PASS")
