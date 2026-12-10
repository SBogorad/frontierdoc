#!/usr/bin/env python3
"""Детерминированная подстановка версии релиза из VERSION в статические UI-ассеты.

Меняем только версии с префиксом «v» (v59.0.2 → v61.0.0) и ключ онбординга
с подчёркиваниями; номера ГОСТ/даты/прочие числа не трогаем. Fail-Closed.
"""
from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGETS = (
    "priv/ui/first_run_onboarding.js",
    "priv/ui/sw.js",
    "priv/ui/index.html",
    "priv/ui/app.html",
    "priv/ui/mps_living_history_v64.js",
    "priv/ui/workspace_ia_nav.js",
    "priv/ui/ai_firewall_tco_widget.js",
    "priv/ui/tabel_cabinet_v64_3.js",
    "priv/ui/map/imperial-map.html",
    "priv/ui/error_probe.js",
    "priv/ui/kya_indicator.js",
    "priv/ui/layer2_v65_workspace_panel.js",
    "priv/ui/doc_card_v65_1.js",
    "priv/ui/doc_card_v65_1.css",
)

# В этих файлах есть СВОИ версии (например, схема карты v0.2.0), поэтому общая
# замена «любой vX.Y.Z» их бы испортила. Меняем только видимую подпись релиза.
SIGNATURE_ONLY = {
    "priv/ui/map/imperial-map.html": (r"(?<=FrontierDoc · v)\d+\.\d+\.\d+", "FrontierDoc · v"),
}


def main() -> int:
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        print(f"UI_VERSION_SYNC_FAIL: VERSION={version!r} не X.Y.Z", file=sys.stderr)
        return 1
    changed = []
    for rel in TARGETS:
        path = ROOT / rel
        if not path.is_file():
            # ADR-010: legacy/historical UI assets were removed from priv/ui/.
            # Never recreate them; skip missing targets, sync only live core files.
            print(f"UI_VERSION_SYNC_SKIP: нет файла {rel} (ADR-010)", file=sys.stderr)
            continue
        original = path.read_text(encoding="utf-8")
        if rel in SIGNATURE_ONLY:
            pattern, marker = SIGNATURE_ONLY[rel]
            text = re.sub(pattern, version, original)
            if text != original:
                path.write_text(text, encoding="utf-8")
                # Патч карты поставляется со своим .sha256: после смены подписи
                # контрольная сумма обязана описывать отгружаемые байты, иначе
                # приёмка справедливо ловит расхождение (Д3-класс дефекта).
                sidecar = path.with_name(path.name + ".sha256")
                if sidecar.is_file():
                    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
                    sidecar.write_text(f"{digest}  {path.name}\n", encoding="utf-8")
                changed.append(rel)
            stale = [
                m.group(0)
                for m in re.finditer(marker + r"(\d+\.\d+\.\d+)", text)
                if m.group(1) != version
            ]
            if stale:
                print(f"UI_VERSION_SYNC_FAIL: {rel}: подпись релиза {sorted(set(stale))}", file=sys.stderr)
                return 1
            continue
        text = re.sub(r"(?<=v)\d+\.\d+\.\d+", version, original)
        text = re.sub(r"(?<=onboarding_v)\d+_\d+_\d+", version.replace(".", "_"), text)
        text = re.sub(r'(?<=version === ")\d+\.\d+\.\d+', version, text)
        text = re.sub(r'(?<=version: ")\d+\.\d+\.\d+', version, text)
        # «Живая история МПС» (v64.1.0): var VERSION = "X.Y.Z" и видимая метка "(vX.Y.Z)".
        text = re.sub(r'(?<=var VERSION = ")\d+\.\d+\.\d+', version, text)
        text = re.sub(r'(?<=\(v)\d+\.\d+\.\d+', version, text)
        # Подзаголовок карточки первого входа: «… процессов · vX.Y.Z».
        text = re.sub(r'(?<=· v)\d+\.\d+\.\d+', version, text)
        if text != original:
            path.write_text(text, encoding="utf-8")
            changed.append(rel)
        leftovers = []
        for pattern in (r"(?<=v)\d+\.\d+\.\d+", r'(?<=version === ")\d+\.\d+\.\d+', r'(?<=version: ")\d+\.\d+\.\d+'):
            leftovers += [m.group(0) for m in re.finditer(pattern, text) if m.group(0) != version]
        if leftovers:
            print(f"UI_VERSION_SYNC_FAIL: {rel}: остались версии {sorted(set(leftovers))}", file=sys.stderr)
            return 1
    print(f"UI_VERSION_SYNC_OK version={version} files_changed={len(changed)} ({', '.join(changed)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
