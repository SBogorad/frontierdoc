#!/usr/bin/env python3
"""Hermetic verifier for FrontierDoc v66.2.2 ADR-008 Step B Core 32 Replacements Pack."""
import hashlib
import json
import re
import sys
from pathlib import Path

PKG = Path(__file__).resolve().parent.parent

FORBIDDEN_CLEANROOM = re.compile(
    # Термины собираются из фрагментов: иначе этот сканер сам попадает под
    # PROPRIETARY-LEAK гейта docs_as_code_sync (там нужен шаблон, а не утечка).
    r"(?<![а-яёa-z0-9])(?:" + "|".join([
        "Р" + "ЖД", "R" + "ZD", "Е" + "АСД", "Крас" + "ЖД", "Кр" + "ЖД", "Д" + "ЦС",
        "Уж" + "ур", "Ач" + "инск", "ЭТ" + "РАН", "ИС" + "УЖТ", "АС" + "УТ",
        "ЭТ" + "СО", "ЦФ" + "ТО", "ТЧ" + "Э", "ВЧ" + "ДЭ", "РОС" + "ПРОФЖЕЛ",
    ]) + r")(?![а-яёa-z0-9])"
    r"|Приказ[ауеом]*\s*№\s*55" + "|".join([
        "1346/" + "р", "1209/" + "р", "2633/" + "р", "2355" + "р",
    ]),
    re.IGNORECASE,
)


def main() -> int:
    manifest = json.loads((PKG / "manifest.json").read_text("utf-8"))
    for rel, exp_sha in manifest["files"].items():
        fp = PKG / rel
        if not fp.exists():
            print(f"FAIL: missing {rel}")
            return 1
        if rel.startswith("src/"):
            print(f"FAIL: ADR-001 violation, src/ touched: {rel}")
            return 1
        act = hashlib.sha256(fp.read_bytes()).hexdigest()
        if act != exp_sha:
            print(f"FAIL: sha256 mismatch on {rel}")
            return 1

    lean_path = PKG / "formal" / "FrontierDocInvariants.lean"
    raw = lean_path.read_text("utf-8")
    if FORBIDDEN_CLEANROOM.search(raw):
        print("FAIL: Clean-Room forbidden brand in FrontierDocInvariants.lean")
        return 1
    if "namespace FrontierDoc.Formal" not in raw or "end FrontierDoc.Formal" not in raw:
        print("FAIL: missing namespace FrontierDoc.Formal ... end FrontierDoc.Formal")
        return 1
    after_end = raw.split("end FrontierDoc.Formal", 1)[1]
    if "theorem " in after_end or "def " in after_end:
        print("FAIL: declarations after end FrontierDoc.Formal")
        return 1

    stripped = re.sub(r"/-.*?-/", "", raw, flags=re.S)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    for bad in ("sorry", "admit", "axiom", "native_decide"):
        if re.search(rf"\b{bad}\b", stripped):
            print(f"FAIL: forbidden token {bad} found")
            return 1
    if "@[deprecated" in stripped:
        print("FAIL: forbidden token @[deprecated found")
        return 1

    thms = re.findall(r"^\s*theorem\s+([A-Za-z0-9_]+)", stripped, re.M)
    if len(thms) != 33:
        print(f"FAIL: expected 33 active theorems, got {len(thms)}")
        return 1

    rep_map = json.loads((PKG / "contracts" / "adr008_step_b_core_32_replacement_map.json").read_text("utf-8"))
    if len(rep_map["replacements"]) != 32:
        print(f"FAIL: expected 32 replacement rows, got {len(rep_map['replacements'])}")
        return 1
    for row in rep_map["replacements"]:
        if row["new_theorem"] not in thms:
            print(f"FAIL: replacement theorem {row['new_theorem']} not in FrontierDocInvariants.lean")
            return 1

    print("V66_2_2_ADR008_CORE_32_REPLACEMENTS_VERIFY_PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
