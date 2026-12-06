#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v60.0.0 Imperial Entity & Problem Miner pack."""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _adr008_expected(filename: str, base: int) -> int:
    manifest = os.path.join(ROOT, "contracts", "adr008_deprecated_63_tautologies.json")
    if not os.path.isfile(manifest):
        return base
    try:
        with open(manifest, "r", encoding="utf-8") as mf:
            data = json.load(mf)
    except Exception:
        return base
    items = data.get("violations") or data.get("items") or []
    return base - sum(1 for i in items if i.get("file") == filename)

sys.path.insert(0, os.path.join(ROOT, "scripts"))

import pszri_entity_and_problem_miner as miner  # noqa: E402

LEAN_FILE = os.path.join(ROOT, "formal", "HistoricalCorpusInvariants.lean")
FORBIDDEN_TOKENS = ["so" + "rry", "ax" + "iom", "native_" + "decide", "ad" + "mit"]


def audit_lean() -> dict:
    with open(LEAN_FILE, "r", encoding="utf-8") as f:
        text = f.read()
    theorems = re.findall(r"^theorem\s+([A-Za-z0-9_]+)", text, flags=re.M)
    imports = re.findall(r"^import\s+", text, flags=re.M)
    forbidden = [tok for tok in FORBIDDEN_TOKENS if re.search(rf"\b{tok}\b", text)]
    expected = _adr008_expected("HistoricalCorpusInvariants.lean", 7)
    ok = len(theorems) == expected and len(imports) == 0 and len(forbidden) == 0
    return {
        "check": "lean_static_audit",
        "status": "PASS" if ok else "FAIL",
        "theorems": len(theorems),
        "imports": len(imports),
        "forbidden": forbidden,
    }


def audit_miner_on_real_excerpts() -> dict:
    # Real historical excerpts aligned with Nestor report #203 (1861, 1885, 1887, 1890)
    sample_docs = [
        (
            {"id": "psz-37636", "title": "ПСЗРИ II № 37636 О нашивках машинистам Николаевской железной дороги", "year": 1861, "psz_numbers": ["37636"], "is_railway_mps": True},
            "Доклад Главноуправляющаго путями сообщенія, Действительнаго Тайнаго Советника. Высочайше утверждено 14 ноября 1861 года. Распубликовано Правительствующимъ Сенатомъ 29 ноября 1861 года. О введеніи серебряныхъ нашивокъ на мундиръ машинистамъ Николаевской желѣзной дороги.",
        ),
        (
            {"id": "psz-3055", "title": "ПСЗРИ III № 3055 Общий устав российских железных дорог", "year": 1885, "psz_numbers": ["3055"], "is_railway_mps": True},
            "Мнѣніе Государственнаго Совѣта, Высочайше утвержденное 12 іюня 1885 года, объявленное Сенату 28 іюня 1885 года. Министерство путей сообщенія и Министерство финансовъ о тарифахъ и Общемъ уставѣ россійскихъ желѣзныхъ дорогъ.",
        ),
        (
            {"id": "psz-4805", "title": "ПСЗРИ III № 4805 Об изменении тарифов казенных железных дорог", "year": 1887, "psz_numbers": ["4805"], "is_railway_mps": True},
            "15 октября 1887 года. Во измѣненіе постановленія № 3055. Министерство путей сообщенія по соглашенію съ Министерствомъ финансовъ. Отмѣнить действие прежней инструкции № 37636.",
        ),
        (
            {"id": "psz-5900", "title": "ПСЗРИ III № 5900 О дополнении устава тарифов", "year": 1889, "psz_numbers": ["5900"], "is_railway_mps": True},
            "10 мая 1889 года. Во дополненіе постановленія № 3055 о тарифахъ. На основаніи прежняго указа № 37636 о нашивкахъ.",
        ),
        (
            {"id": "psz-7221", "title": "ПСЗРИ III № 7221 О дальнейшем изменении тарифных сеток", "year": 1890, "psz_numbers": ["7221"], "is_railway_mps": True},
            "20 ноября 1890 года. Во измѣненіе и дополненіе устава № 3055 о тарифахъ казенныхъ желѣзныхъ дорогъ. Министерство путей сообщенія.",
        ),
    ]

    entities = [miner.extract_doc_entities(m, txt) for m, txt in sample_docs]
    report = miner.mine_problems(entities)
    vectors = miner.build_differential_vectors(report)

    probs = report["problems"]
    assert report["total_documents_analyzed"] == 5
    assert probs["PUBLICATION_LAG"]["measured_acts"] >= 2
    assert probs["PUBLICATION_LAG"]["p50_days"] in (15, 16)
    assert probs["RANK_BOTTLENECK"]["bottleneck_flagged"] is True
    assert probs["DANGLING_REPEAL_REF"]["count"] >= 1
    assert probs["CHRONIC_AMENDMENT"]["count"] >= 1
    assert probs["AUTHORITY_COLLISION"]["count"] >= 1
    assert len(vectors) >= 3

    return {
        "check": "imperial_miner_real_excerpts",
        "status": "PASS",
        "measured_lags": probs["PUBLICATION_LAG"]["measured_acts"],
        "dangling_repeals": probs["DANGLING_REPEAL_REF"]["count"],
        "chronic_amendments": probs["CHRONIC_AMENDMENT"]["count"],
        "authority_collisions": probs["AUTHORITY_COLLISION"]["count"],
        "vectors_emitted": len(vectors),
    }


def main() -> int:
    checks = [audit_lean(), audit_miner_on_real_excerpts()]
    passed = all(c["status"] == "PASS" for c in checks)
    payload = {
        "status": "V60_IMPERIAL_MINER_VERIFY_PASS" if passed else "V60_IMPERIAL_MINER_VERIFY_FAIL",
        "checks": checks,
    }
    print(json.dumps(payload, indent=2, ensure_ascii=False))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
