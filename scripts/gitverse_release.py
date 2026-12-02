#!/usr/bin/env python3
"""Публикация релиза на GitVerse (идемпотентно: создаёт или обновляет по тегу)."""
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

API = "https://api.gitverse.ru"
OWNER, REPO = "Bogorad", "frontierdoc"
TOKEN = (Path.home() / ".config" / "gitverse" / "token").read_text(encoding="utf-8").strip()
HEADERS = {
    "Accept": "application/vnd.gitverse.object+json;version=1",
    "Content-Type": "application/json",
    "Authorization": "Bearer " + TOKEN,
    "User-Agent": "frontierdoc-release/1.0",
}


def call(method, path, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(API + path, data=data, headers=HEADERS, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            body = r.read().decode()
            return r.status, (json.loads(body) if body.strip() else {})
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:500]


def main():
    name = sys.argv[1]
    tag = sys.argv[2]
    body_path = sys.argv[3]
    body = Path(body_path).read_text(encoding="utf-8")

    status, existing = call("GET", f"/repos/{OWNER}/{REPO}/releases/tags/{tag}")
    if status == 200 and isinstance(existing, dict) and existing.get("id"):
        rid = existing["id"]
        st, res = call("PATCH", f"/repos/{OWNER}/{REPO}/releases/{rid}", {"name": name, "body": body})
        print("PATCH", st, (res.get("id") if isinstance(res, dict) else res))
        print("URL", (res.get("html_url") if isinstance(res, dict) else ""))
        return 0 if st < 300 else 1

    st, res = call("POST", f"/repos/{OWNER}/{REPO}/releases", {
        "tag_name": tag, "name": name, "body": body, "draft": False, "prerelease": False,
    })
    print("POST", st, (res.get("id") if isinstance(res, dict) else res))
    if isinstance(res, dict):
        print("URL", res.get("html_url", ""))
    return 0 if st < 300 else 1


if __name__ == "__main__":
    sys.exit(main())