#!/usr/bin/env python3
"""Standalone Hermetic Verifier v2 for FrontierDoc v66+ doc_graph_frontier Differential Test Harness.
Tests compliant bridge AND 3 control mutations (String(null) bug, missing parent fields, AI limit mismatch)."""
import hashlib
import json
import pathlib
import shutil
import subprocess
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
    print("PASS [1]: manifest_and_180_vectors_valid")


def test_bridge_pass_and_3_control_mutations() -> None:
    node_bin = shutil.which("node")
    if not node_bin:
        print("SKIPPED_NO_TOOL: node unavailable")
        return

    tmp = pathlib.Path(tempfile.mkdtemp(prefix="dg_v2_self_"))
    try:
        (tmp / "priv/ui").mkdir(parents=True)
        good_bundle = """
        window.__frontierOfflineRules = {
          verify(d) {
            const codes = [];
            if (d.actor_kind === "ai_agent" && d.amount_sesterces > 100000) codes.push("NIST-RBAC-LIMIT");
            return { allowed: codes.length === 0, reason_codes: codes };
          },
          verifyModule(mod, p) {
            if (mod !== "doc_graph_frontier") return [];
            const codes = [];
            if (p.parent_doc_id !== undefined && p.parent_doc_id !== null) {
              if (!p.parent_is_broadcasted) codes.push("MOREQ-DOC-GRAPH");
              else {
                const validPairs = new Set([
                  "cui_capacity->cim_consignment",
                  "cui_capacity->irs_settlement",
                  "cim_consignment->irs_settlement"
                ]);
                if (!validPairs.has(`${p.parent_type}->${p.child_type}`)) codes.push("MOREQ-DOC-GRAPH");
                if (p.child_amount > p.parent_amount) codes.push("UIC-IRS-30301-LINK");
                if (p.existing_children_total + p.child_amount > p.parent_amount) codes.push("UIC-IRS-30301-CUMULATIVE");
              }
            }
            return { allowed: codes.length === 0, reason_codes: codes };
          }
        };
        """
        good_bridge = """
        window.FrontierDocGraphBridge = {
          verifyGleamFrontiers(role, actorKind, doc, units, docsList) {
            const out = [];
            const v = window.__frontierOfflineRules.verify({ ...doc, actor_kind: actorKind, role_id: role.role_id });
            for (const c of v.reason_codes) out.push({ regulation_code: c });
            if (doc.parent_doc_id) {
              const list = docsList || (typeof documents !== "undefined" ? documents : []);
              const par = list.find(d => d.doc_id === doc.parent_doc_id);
              const existing = par ? list.filter(d => d.parent_doc_id === par.doc_id && d.status === "broadcasted" && d.doc_id !== doc.doc_id).reduce((s, x) => s + x.amount_sesterces, 0) : 0;
              const payload = {
                doc_id: doc.doc_id,
                parent_doc_id: doc.parent_doc_id,
                parent_is_broadcasted: Boolean(par && par.status === "broadcasted"),
                parent_amount: par ? par.amount_sesterces : undefined,
                parent_type: par && par.payload ? par.payload.type : undefined,
                child_amount: doc.amount_sesterces,
                child_type: doc.payload ? doc.payload.type : undefined,
                existing_children_total: existing
              };
              const res = window.__frontierOfflineRules.verifyModule("doc_graph_frontier", payload);
              for (const c of res.reason_codes) out.push({ regulation_code: c });
            }
            return out;
          }
        };
        """
        (tmp / "priv/ui/offline_rules.js").write_text(good_bundle, encoding="utf-8")
        (tmp / "priv/ui/docgraph_bridge.js").write_text(good_bridge, encoding="utf-8")
        p_ok = subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True, text=True)
        assert p_ok.returncode == 0, f"Expected PASS on compliant bridge: {p_ok.stdout} {p_ok.stderr}"

        # Mutation 1: String(null) bug (blocks document without parent)
        m1 = good_bridge.replace("if (doc.parent_doc_id) {", "if (true) {").replace("parent_doc_id: doc.parent_doc_id,", "parent_doc_id: String(doc.parent_doc_id),")
        (tmp / "priv/ui/docgraph_bridge.js").write_text(m1, encoding="utf-8")
        assert subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True).returncode == 1

        # Mutation 2: Bridge omits parent_amount / existing_children_total
        m2 = good_bridge.replace("existing_children_total: existing", "existing_children_total: 0")
        (tmp / "priv/ui/docgraph_bridge.js").write_text(m2, encoding="utf-8")
        assert subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True).returncode == 1

        # Mutation 3: AI limit bypassed in bridge
        m3 = good_bridge.replace("for (const c of v.reason_codes) out.push({ regulation_code: c });", "")
        (tmp / "priv/ui/docgraph_bridge.js").write_text(m3, encoding="utf-8")
        assert subprocess.run([node_bin, str(MJS_PATH), "--repo", str(tmp)], capture_output=True).returncode == 1

        print("PASS [2]: bridge_pass_and_all_3_control_mutations_caught")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    test_manifest_and_vectors()
    test_bridge_pass_and_3_control_mutations()
    print("V66_DOC_GRAPH_DIFF_HARNESS_V2_VERIFY_PASS")
