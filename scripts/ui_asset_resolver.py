"""Resolve FrontierDoc UI assets after the v0.1.0 Archimedes priv/ui/ slimming.

Canonical order:
  * historical data -> priv/historical_1885/<rel> (relocated by the 1885 curator),
    then legacy priv/ui/<rel> (only if still present), then the APK static mirror;
  * active UI assets -> priv/ui/<rel>, then the APK static mirror.

The returned Path is always usable as a path: when no candidate exists the
canonical preferred path is returned so existing `is_file()` checks and error
messages keep working without restoring deleted files.
"""
from __future__ import annotations

from pathlib import Path

LEGACY_UI = "priv/ui"
HISTORICAL_UI = "priv/historical_1885"
APK_STATIC = "deploy/mobile/public/app/static"

# Paths outside the UI asset trees must be used verbatim (site/, contracts/, …).
NON_UI_REL_PREFIXES = (
    "site/", "deploy/", "contracts/", "config/", "lib/", "test/",
    "formal/", "scripts/", "docs/", "priv/static/",
)

# Data that belongs to the isolated 1885 historical contour, not to the active UI.
HISTORICAL_REL_PREFIXES = (
    "bpmn/",
    "map/",
    "fulltexts/",
    "correspondence_by_rank_v64_3.json",
    "imperial_showcase_",
    "imperial_year_1885_",
    "mps_graph_topology_v64.json",
    "mps_living_history_v64.js",
    "mps_monte_carlo_profiles_v62.json",
    "historical_bpmn_canvas_v66_5.js",
    "math_lab_v66_6.html",
)


def normalize_rel(rel: str | Path) -> str:
    """Normalize a UI-relative path to POSIX form, stripping any known prefix."""
    s = str(rel).replace("\\", "/").strip()
    while s.startswith("./"):
        s = s[2:]
    for prefix in (LEGACY_UI + "/", HISTORICAL_UI + "/", APK_STATIC + "/"):
        if s.startswith(prefix):
            s = s[len(prefix):]
            break
    return s


def is_historical_rel(rel: str | Path) -> bool:
    s = normalize_rel(rel)
    return s.startswith(HISTORICAL_REL_PREFIXES)


def ui_candidates(root: str | Path, rel: str | Path) -> list[Path]:
    """Existing candidate paths in priority order."""
    r = Path(root)
    s = normalize_rel(rel)
    if s.startswith(NON_UI_REL_PREFIXES):
        candidate = r / s
        return [candidate] if candidate.exists() else []
    if is_historical_rel(s):
        ordered = (HISTORICAL_UI, LEGACY_UI, APK_STATIC)
    else:
        ordered = (LEGACY_UI, APK_STATIC)
    return [r / base / s for base in ordered if (r / base / s).exists()]


def ui_asset(root: str | Path, rel: str | Path) -> Path:
    """Return the first existing candidate, or the canonical path if absent."""
    found = ui_candidates(root, rel)
    if found:
        return found[0]
    s = normalize_rel(rel)
    if s.startswith(NON_UI_REL_PREFIXES):
        return Path(root) / s
    base = HISTORICAL_UI if is_historical_rel(s) else LEGACY_UI
    return Path(root) / base / s


def ui_asset_rel(rel: str | Path) -> str:
    """Canonical repository-relative POSIX path for a UI asset."""
    s = normalize_rel(rel)
    base = HISTORICAL_UI if is_historical_rel(s) else LEGACY_UI
    return f"{base}/{s}"


def existing_ui_asset(root: str | Path, rel: str | Path) -> Path | None:
    """Return the first existing candidate, or None when the asset is absent."""
    found = ui_candidates(root, rel)
    return found[0] if found else None
