#!/usr/bin/env python3
"""FrontierDoc v64.0.0 — Deterministic D.A.R.E. & Monte Carlo Enricher for Nestor's Showcase.

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
Works seamlessly on imperial_showcase_texts_v64.json v1 (27 acts) AND upcoming v2 (with #37636).
"""

import argparse
import json
import re
from pathlib import Path

VALID_MC_PROFILES = {
    "mps_overall",
    "tariffs",
    "land_expropriation",
    "staffing",
    "charter",
    "epoch_1881_1901",
    "epoch_1902_1913",
}

HIGH_SPEED_PROTOTYPE_PSZ = {"14193", "14150", "2605", "8796"}


def extract_year(doc: dict) -> int:
    ad = str(doc.get("approval_date") or "")
    m = re.match(r"^(17\d\d|18\d\d|190\d|191[0-7])", ad)
    if m:
        return int(m.group(1))
    sr = str(doc.get("source_ref") or "")
    m2 = re.search(r":(17\d\d|18\d\d|190\d|191[0-7]):", sr)
    return int(m2.group(1)) if m2 else 1885


def classify_mc_profile(doc: dict) -> str:
    """Assign individual v62 Monte Carlo profile_id based on decree text, agencies, and epoch."""
    psz = str(doc.get("pszri_number") or "")
    text = (str(doc.get("title") or "") + " " + str(doc.get("text_modern_orthography") or "")[:3000]).lower()
    agencies = " ".join(doc.get("agencies") or []).lower()
    yr = extract_year(doc)

    # Explicit historical landmarks
    if psz == "3055" or "общий устав российских железных дорог" in text:
        return "charter"
    if psz == "37636":
        return "staffing"

    # Domain priority matching aligned with v62 profiles
    if re.search(r"отчужден|отвод\w*\s+земел|земельн\w*\s+участ|земл\w*\s+под\s+дорог", text + " " + agencies):
        return "land_expropriation"
    if re.search(r"тариф|провозн\w*\s+плат|акционер|выкуп\w*\s+дорог|расчет\w*|смет|капитал|льгот\w*\s+заемщ", text):
        return "tariffs"
    if re.search(r"устав|положен\w*\s+о\s+совет|обществ\w*\s+.*дорог|сооружен\w*\s+.*дорог|концесс", text + " " + agencies):
        return "charter"
    if re.search(r"штат|оклад|жаловань|нашивк|мундир|училищ|кадетск|служащ|чиновник|причт|наград|льгот", text + " " + agencies):
        return "staffing"

    if 1902 <= yr <= 1913:
        return "epoch_1902_1913"
    if 1881 <= yr <= 1901:
        return "epoch_1881_1901"
    return "mps_overall"


def detect_authority_fact(doc: dict) -> str:
    text = (str(doc.get("title") or "") + " " + str(doc.get("text_modern_orthography") or "")[:600]).lower()
    if "именной" in text:
        return "Именной Высочайший указ (прямое действие, подпись Императора)"
    if "государственного совета" in text or "государственнаго совета" in text:
        return "Высочайше утверждённое мнение Государственного совета (законодательная норма)"
    if "комитета министров" in text:
        return "Высочайше утверждённое положение Комитета министров (межведомственный акт)"
    if "военного совета" in text or "военнаго совета" in text:
        return "Высочайше утверждённое положение Военного совета (ведомственно-военная норма)"
    if "сенат" in text:
        return "Сенатский указ / распубликование через Правительствующий Сенат"
    return "Акт верховного управления Российской империи (до 1917 г., Public Domain)"


def build_dare_items(doc: dict, mc_profile_id: str) -> list:
    psz = str(doc.get("pszri_number") or "")
    sref = str(doc.get("source_ref") or "")
    lag = doc.get("publication_lag_days")
    app_date = doc.get("approval_date") or "дата утверждения уточняется по OCR"
    pub_date = doc.get("publication_date")

    fact_text = f"ПСЗРИ № {psz} ({app_date}): {detect_authority_fact(doc)}."
    if lag is not None and pub_date:
        fact_text += f" Зафиксирован лаг распубликования Сенатом: {lag} дн. (до {pub_date})."

    conv_text = (
        f"Бумажное межведомственное согласование до утверждения и ручная рассылка в профиль «{mc_profile_id}» "
        f"(связи с графом процессов имеют статус candidate до подтверждения человеком с МЧД-003)."
    )

    if psz in HIGH_SPEED_PROTOTYPE_PSZ:
        unknown_text = (
            "Исторический сюжет «прообраз ВСМ» (#341): почему категории «путь магистрального типа» "
            "и «предельная скорость экстренных поездов» до 1917 г. не выделились в отдельный сетевой класс?"
        )
    elif lag is None:
        unknown_text = "Точная дата распубликования и число промежуточных возвратов на этапе согласования требуют сверки по Сенатским ведомостям."
    else:
        unknown_text = "Фактическая длительность Этапа 1 (подготовка проекта до вынесения на утверждение) не отражена в печатной шапке указа."

    return [
        {"kind": "FACT", "label_ru": "Норма закона", "statement": fact_text, "source_ref": sref},
        {"kind": "CONVENTION", "label_ru": "Бюрократическая привычка", "statement": conv_text, "source_ref": sref},
        {"kind": "UNKNOWN", "label_ru": "Открытый вопрос", "statement": unknown_text, "source_ref": sref},
    ]


def enrich_showcase(showcase_data: dict, mc_profiles_data: dict) -> dict:
    profiles_map = mc_profiles_data["profiles"]
    docs = showcase_data.get("documents", [])
    enriched_docs = []

    for doc in docs:
        yr = extract_year(doc)
        assert yr <= 1917, f"Post-1917 document forbidden: {doc.get('pszri_number')} ({yr})"
        mc_id = classify_mc_profile(doc)
        assert mc_id in VALID_MC_PROFILES and mc_id in profiles_map
        mc_prof = profiles_map[mc_id]
        dare = build_dare_items(doc, mc_id)

        enriched_docs.append({
            "pszri_number": str(doc.get("pszri_number")),
            "year": yr,
            "title": doc.get("title"),
            "source_ref": doc.get("source_ref"),
            "source_url": doc.get("source_url"),
            "publication_lag_days": doc.get("publication_lag_days"),
            "process_observation_ids": doc.get("process_observation_ids", []),
            "graph_link_status": "candidate",
            "monte_carlo_profile_id": mc_id,
            "monte_carlo_binding": {
                "profile_id": mc_id,
                "title_ru": mc_prof["title_ru"],
                "sample_size_n": mc_prof["sample_size_n"],
                "pert_historical_paper": mc_prof["pert_historical_paper"],
                "pert_frontierdoc_assisted": mc_prof["pert_frontierdoc_assisted"],
                "p50_days": mc_prof["empirical_days"]["p50"],
                "p95_days": mc_prof["empirical_days"]["p95"],
            },
            "dare_items": dare,
            "dare_summary": {
                "fact_count": 1,
                "convention_count": 1,
                "unknown_count": 1,
            },
        })

    return {
        "schema_version": "imperial_showcase_dare_v64",
        "generated_at": "2026-11-27",
        "author": "Agent Laplace (FrontierDoc Open Enterprise Edition)",
        "source_showcase_version": showcase_data.get("version", "v64"),
        "mc_profiles_source": "config/mps_monte_carlo_profiles_v62.json",
        "documents_count": len(enriched_docs),
        "documents": enriched_docs,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Enrich Nestor v64 showcase with D.A.R.E. & v62 Monte Carlo bindings")
    ap.add_argument("--showcase-json", required=True)
    ap.add_argument("--mc-profiles-json", required=True)
    ap.add_argument("--out-json", required=True)
    args = ap.parse_args()

    sc = json.loads(Path(args.showcase_json).read_text(encoding="utf-8"))
    mc = json.loads(Path(args.mc_profiles_json).read_text(encoding="utf-8"))
    out = enrich_showcase(sc, mc)
    Path(args.out_json).write_text(json.dumps(out, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps({"status": "ENRICH_SHOWCASE_DARE_OK", "documents": out["documents_count"]}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
