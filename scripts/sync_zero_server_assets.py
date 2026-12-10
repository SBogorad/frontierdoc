#!/usr/bin/env python3
"""Копирует собранный Lustre UI + Zero-Server шим в WebView-ассеты Capacitor."""

from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "priv" / "ui"
PUBLIC = ROOT / "deploy" / "mobile" / "public"
APP = PUBLIC / "app"
STATIC = APP / "static"

FILES = [
    "app.html",
    # ADR-011: legacy app.css retired; стили живут в tokens.css и *.css ниже.
    # ADR-011: legacy app.js retired; Lustre bundle is copied separately below.
    "mps_monte_carlo_profiles_v62.json",
    "imperial_showcase_texts_v64.json",
    "imperial_showcase_dare_v64.json",
    "correspondence_by_rank_v64_3.json",
    "mps_graph_topology_v64.json",
    "sw.js",
    "manifest.webmanifest",
    "offline_rules.js",
    "rule_inspector_panel.js",
    "offline_shim.js",
    "selftest.js",
    "offline_state.json",
]

def main() -> None:
    # ADR-011: canonical Lustre bundle -> /app/static/lustre/frontierdoc_ui.js.
    lustre_src = SRC / "lustre" / "frontierdoc_ui.js"
    if not lustre_src.exists():
        raise SystemExit(f"нет ассета: {lustre_src} (запустите scripts/build_lustre_ui.sh)")
    (STATIC / "lustre").mkdir(parents=True, exist_ok=True)
    shutil.copy2(lustre_src, STATIC / "lustre" / "frontierdoc_ui.js")
    for directory in (STATIC, STATIC / "icons"):
        directory.mkdir(parents=True, exist_ok=True)
    html = (SRC / "app.html").read_text(encoding="utf-8")
    (PUBLIC / "index.html").write_text(html, encoding="utf-8")
    (APP / "index.html").write_text(html, encoding="utf-8")
    for name in FILES[1:]:
        source = SRC / name
        if not source.exists():
            print(f"[ADR-011-SKIP] нет ассета: {source} (legacy retired)")
            continue
        shutil.copy2(source, STATIC / name)
    icons = SRC / "icons"
    if icons.exists():
        for icon in icons.iterdir():
            if icon.is_file():
                shutil.copy2(icon, STATIC / "icons" / icon.name)
    # v56.0.0: все корневые UI-скрипты (включая potential_guard.js,
    # route_studio.js и sync_settings_panel.js) обязаны попасть в APK/PWA.
    for source in sorted(SRC.glob("*.js")):
        shutil.copy2(source, STATIC / source.name)
    # v64.2.0 (пакет «Архимеда» №362): любые дополнительные таблицы стилей
    # (например, тематические оверлеи) обязаны попадать в APK/PWA так же, как JS.
    for source in sorted(SRC.glob("*.css")):
        shutil.copy2(source, STATIC / source.name)

    # v64.4.0: историческая карта (пакет Oma/Nestor v2) — каталог статики целиком,
    # чтобы витрина открывалась и в офлайн-APK.
    map_dir = SRC / "map"
    if map_dir.is_dir():
        target_map = STATIC / "map"
        target_map.mkdir(parents=True, exist_ok=True)
        for item in map_dir.iterdir():
            if item.is_file():
                shutil.copy2(item, target_map / item.name)

    board_core = SRC / "board-core"
    core_files = 0
    if board_core.is_dir():
        target_core = STATIC / "board-core"
        target_core.mkdir(parents=True, exist_ok=True)
        for item in board_core.iterdir():
            if item.is_file():
                shutil.copy2(item, target_core / item.name)
                core_files += 1
    else:
        print(f"[ADR-011-SKIP] нет ассетов board-core: {board_core} (legacy retired)")
    # v66.5.0 (ТЗ №813): офлайн-статика исторических BPMN 2.0 (36 файлов) и полных
    # текстов витрины (29 JSON) обязана попадать в APK/PWA так же, как map/ и
    # board-core/. Без этого APK собирается без новых контуров (класс дефекта F-14).
    extra_dirs: dict[str, int] = {}
    for sub in ("bpmn", "fulltexts"):
        src_dir = SRC / sub
        # ADR-010: historical corpora moved to priv/historical_1885/.
        if not src_dir.is_dir():
            relocated = ROOT / "priv" / "historical_1885" / sub
            if relocated.is_dir():
                src_dir = relocated
        if not src_dir.is_dir():
            print(f"[ADR-011-SKIP] нет ассетов {sub}: {src_dir} (legacy retired)")
            continue
        target = STATIC / sub
        target.mkdir(parents=True, exist_ok=True)
        copied = 0
        for item in sorted(src_dir.iterdir()):
            if item.is_file():
                shutil.copy2(item, target / item.name)
                copied += 1
        extra_dirs[sub] = copied

    print(f"Zero-Server assets synchronized: {len(FILES)} files + {core_files} board-core files")
    print("Zero-Server extra dirs: " + ", ".join(f"{k}={v}" for k, v in extra_dirs.items()))

if __name__ == "__main__":
    main()
