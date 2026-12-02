#!/usr/bin/env python3
"""
Герметичный верификатор комплексного Gleam/Lustre-пакета v66.1.0 («Архимед», v0.3.1 / v2.1).
Проверяет:
1. ADR-001 изоляция (0 корневых gleam.toml, src/, parity_corpus.json, FD_CODES).
2. Валидный manifest.json (frontierdoc_pkg_manifest_v1) и совпадение SHA-256 всех файлов.
3. 100% чистый Gleam в packages/ (0 .js/.py в packages/), баланс синтаксиса, Clean-Room,
   ЗАПРЕТ C-комментариев /* ... */ (фикс A1 №529) и наличие gleeunit entrypoint
   test/<package_name>_test.gleam для каждого пакета (фикс A2 №529).
4. Все требования задания №516 (MOREQ-DOC-GRAPH, UIC-IRS-30301-LINK, Verdict ADT, 13 модулей,
   scenario_player_fsm, 4 раздела UI + единственный #fd-v66-gate + live data-verdict-source).
5. 8 контрольных мутаций (M1–M8, включая M7 C-комментарий и M8 отсутствие test/<pkg>_test.gleam).
6. Запуск scripts/audit_constants_table.py --strict.
"""
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent

EXPECTED_SIGN_PROFILE_13 = [
    "doc_graph_frontier",
    "dispatch_frontier",
    "dlp_clearance_frontier",
    "lifecycle_frontier",
    "legal_hold_frontier",
    "eidas_signature_frontier",
    "semantic_clause_frontier",
    "opaque_permit_frontier",
    "contract_slop_frontier",
    "easd_workflow_frontier",
    "edms_ux_redline_hierarchy_frontier",
    "structured_authoring_frontier",
    "admin_feature_governance_frontier",
]


def sha256_file(p: pathlib.Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def check_balanced(text: str, name: str) -> None:
    pairs = {"(": ")", "{": "}", "[": "]"}
    stack = []
    in_str = False
    esc = False
    for ch in text:
        if in_str:
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == '"':
                in_str = False
            continue
        if ch == '"':
            in_str = True
        elif ch in pairs:
            stack.append(pairs[ch])
        elif ch in pairs.values():
            assert stack and stack[-1] == ch, f"unbalanced {ch!r} in {name}"
            stack.pop()
    assert not in_str and not stack, f"unclosed delimiters in {name}"


def verify_tree(root: pathlib.Path, check_manifest: bool = True) -> None:
    assert not (root / "gleam.toml").exists(), "ADR-001: root gleam.toml forbidden"
    assert not (root / "src").exists(), "ADR-001: root src/ forbidden"
    assert not (root / "parity_corpus.json").exists(), "runtime pack must not touch parity_corpus.json"

    if check_manifest:
        m_path = root / "manifest.json"
        assert m_path.is_file(), "manifest.json required"
        manifest = json.loads(m_path.read_text(encoding="utf-8"))
        assert manifest["schema_version"] == "frontierdoc_pkg_manifest_v1"
        for key in ["package_id", "version", "owner_agent", "target_layer", "verify_cmd", "supersedes", "files"]:
            assert key in manifest, f"missing manifest key: {key}"
        for entry in manifest["files"]:
            fp = root / entry["path"]
            assert fp.is_file(), f"missing file: {entry['path']}"
            assert sha256_file(fp) == entry["sha256"], f"sha256 mismatch: {entry['path']}"

    pkgs = root / "packages"
    gleam_files = sorted(p for p in pkgs.rglob("*") if p.is_file() and p.name != "gleam.toml")
    assert len(gleam_files) == 11, f"expected 11 gleam files (5 src + 6 test), got {len(gleam_files)}"
    for p in gleam_files:
        assert p.suffix == ".gleam", f"non-gleam file in packages/: {p}"
        txt = p.read_text(encoding="utf-8")
        check_balanced(txt, p.name)
        assert "/*" not in txt and "*/" not in txt, f"Gleam forbids C-style comments /* */ in {p}"
        assert not re.search(r"турникет|нитка графика", txt, re.I), f"Clean-Room violation in {p}"
        assert "Все 18 фронтиров" not in txt and "Все 27 фронтиров" not in txt, f"stale banner literal in {p}"

    # A2: every package must have test/<package_name>_test.gleam with gleeunit.main()
    for toml in sorted(pkgs.glob("*/gleam.toml")):
        m_name = re.search(r'^name\s*=\s*"([^"]+)"', toml.read_text(encoding="utf-8"), re.M)
        assert m_name, f"missing name in {toml}"
        pkg_name = m_name.group(1)
        entry = toml.parent / "test" / f"{pkg_name}_test.gleam"
        assert entry.is_file(), f"missing gleeunit entrypoint: {entry}"
        etxt = entry.read_text(encoding="utf-8")
        assert "gleeunit.main()" in etxt, f"gleeunit.main() missing in {entry}"

    # 1. doc_graph_boundary.gleam
    dgb = (pkgs / "v66_docgraph_boundary/src/frontier_doc/doc_graph_boundary.gleam").read_text(encoding="utf-8")
    m_hier = re.search(r"let hierarchy_err = case hierarchy_allowed.*?\n\s*\}", dgb, re.S)
    assert m_hier and '"MOREQ-DOC-GRAPH"' in m_hier.group(0), "hierarchy violation must emit MOREQ-DOC-GRAPH"
    assert '"UIC-IRS-30301-LINK"' not in m_hier.group(0), "hierarchy violation must not emit UIC-IRS-30301-LINK"
    m_cap = re.search(r"let single_cap_err = case child_amount\.value > parent_amount\.value.*?\n\s*\}", dgb, re.S)
    assert m_cap and '"UIC-IRS-30301-LINK"' in m_cap.group(0), "child_amount > parent_amount must emit UIC-IRS-30301-LINK"
    assert "ChildDraft" in dgb and "ChildCancelled" in dgb, "cancelled and draft children must be distinct"

    # 2. verdict_boundary.gleam
    vb = (pkgs / "v66_docgraph_boundary/src/frontier_doc/verdict_boundary.gleam").read_text(encoding="utf-8")
    for tok in [
        "pub type Verdict {",
        "Clean(coverage: ProfileCoverage, source: VerdictSource)",
        "Violated(",
        "Unavailable(failure: EngineFailure, source: VerdictSource)",
        "Incomplete(",
        "EngineUnavailable(",
        "EngineIncomplete(",
        "FrontierUndecided(",
        "pub const engine_module_count = 32",
        "pub const sign_profile_count = 13",
        '"gleam-runtime"',
        '"beam-runtime"',
    ]:
        assert tok in vb, f"missing {tok!r} in verdict_boundary.gleam"
    m_prof = re.search(r"pub fn sign_profile_modules\(\) -> List\(String\) \{(.*?)\}", vb, re.S)
    assert m_prof, "sign_profile_modules missing"
    found_mods = re.findall(r'"([a-z0-9_]+_frontier)"', m_prof.group(1))
    assert found_mods == EXPECTED_SIGN_PROFILE_13, f"sign_profile_modules mismatch: {found_mods}"
    m_sign = re.search(r"pub fn sign_allowed\(verdict: Verdict\) -> Bool \{(.*?)\n\}", vb, re.S)
    assert m_sign, "sign_allowed missing"
    assert "Unavailable(_, _) -> False" in m_sign.group(1), "Unavailable must be fail-closed"
    assert "Incomplete(_, _, _) -> False" in m_sign.group(1), "Incomplete must be fail-closed"
    assert "cov.checked == cov.profile_total" in m_sign.group(1), "Clean must require checked == profile_total"

    # 3. scenario_player_fsm.gleam
    sp = (pkgs / "v66_human_gate_lustre/src/frontier_doc/scenario_player_fsm.gleam").read_text(encoding="utf-8")
    m_h = re.search(r"pub const max_inline_hint_height_px = (\d+)", sp)
    assert m_h and int(m_h.group(1)) <= 72, "max_inline_hint_height_px must be <= 72"
    m_a = re.search(r"pub const max_primary_actions_above_fold = (\d+)", sp)
    assert m_a and int(m_a.group(1)) <= 5, "max_primary_actions_above_fold must be <= 5"
    for tok in [
        "AutoDemo",
        "GuidedManual",
        "AiAssisted",
        "DocumentsAndSign",
        "OrdersAndBudget",
        "AiAssistantAndControl",
        "AuditMapAndScenarios",
        "corpus_case_id: String",
        "gate.instance_count == 1",
        '"gleam-runtime"',
        '"beam-runtime"',
    ]:
        assert tok in sp, f"missing {tok!r} in scenario_player_fsm.gleam"
    assert 'verdict_source_attr' in sp and '"generated"' not in sp.split("pub fn verdict_source_attr")[1].split("}")[0], (
        "verdict_source_attr must not return static generated"
    )


def run_control_mutations() -> None:
    mutations = [
        (
            "M1_revert_hierarchy_code",
            "packages/v66_docgraph_boundary/src/frontier_doc/doc_graph_boundary.gleam",
            'regulation_code: "MOREQ-DOC-GRAPH",\n            detail: "Нарушена иерархия',
            'regulation_code: "UIC-IRS-30301-LINK",\n            detail: "Нарушена иерархия',
        ),
        (
            "M2_fail_open_unavailable",
            "packages/v66_docgraph_boundary/src/frontier_doc/verdict_boundary.gleam",
            "Unavailable(_, _) -> False",
            "Unavailable(_, _) -> True",
        ),
        (
            "M3_drop_profile_module",
            "packages/v66_docgraph_boundary/src/frontier_doc/verdict_boundary.gleam",
            '    "admin_feature_governance_frontier",\n',
            "",
        ),
        (
            "M4_inject_banner_literal_18",
            "packages/v66_docgraph_boundary/src/frontier_doc/verdict_boundary.gleam",
            '<> " профильных (ядро: "',
            '<> " Все 18 фронтиров ("',
        ),
        (
            "M5_hint_height_over_72px",
            "packages/v66_human_gate_lustre/src/frontier_doc/scenario_player_fsm.gleam",
            "pub const max_inline_hint_height_px = 72",
            "pub const max_inline_hint_height_px = 120",
        ),
        (
            "M6_duplicate_human_gate",
            "packages/v66_human_gate_lustre/src/frontier_doc/scenario_player_fsm.gleam",
            "gate.instance_count == 1",
            "gate.instance_count >= 1",
        ),
        (
            "M7_c_style_comment_in_gleam",
            "packages/v66_human_gate_lustre/test/human_gate_mvu_test.gleam",
            "// Сразу одобрить нельзя",
            "/* Сразу одобрить нельзя */",
        ),
        (
            "M8_remove_gleeunit_entrypoint",
            "packages/v66_docgraph_boundary/test/frontier_doc_v66_docgraph_boundary_test.gleam",
            "__DELETE_FILE__",
            "",
        ),
    ]
    for name, rel, old, new in mutations:
        with tempfile.TemporaryDirectory(prefix=f"mut_{name}_") as td:
            dst = pathlib.Path(td) / "pkg"
            shutil.copytree(ROOT, dst)
            target = dst / rel
            if old == "__DELETE_FILE__":
                target.unlink()
            else:
                src_txt = target.read_text(encoding="utf-8")
                assert old in src_txt, f"mutation anchor not found for {name}"
                target.write_text(src_txt.replace(old, new, 1), encoding="utf-8")
            failed_as_expected = False
            try:
                verify_tree(dst, check_manifest=False)
            except AssertionError:
                failed_as_expected = True
            assert failed_as_expected, f"CONTROL MUTATION {name} DID NOT FAIL RED!"
            print(f"  MUTATION_RED_OK: {name}")


def test_constants_audit_script() -> None:
    r = subprocess.run(
        [sys.executable, str(ROOT / "scripts/audit_constants_table.py"), "--root", str(ROOT), "--strict"],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0 and "CONSTANTS_AUDIT:" in r.stdout, r.stdout + r.stderr


if __name__ == "__main__":
    verify_tree(ROOT, check_manifest=True)
    print("PASS [1]: verify_tree (ADR-001, manifest SHA-256, pure Gleam, A1/A2, all №516 contracts)")
    run_control_mutations()
    print("PASS [2]: control_mutations (8/8 RED -> GREEN)")
    test_constants_audit_script()
    print("PASS [3]: audit_constants_table (--strict)")
    print("\nALL_V66_1_ARCHIMEDES_GLEAM_V2_1_CHECKS_PASSED (3/3 + 8/8 MUTATIONS RED->GREEN)")
