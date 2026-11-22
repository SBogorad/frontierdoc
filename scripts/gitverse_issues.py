#!/usr/bin/env python3
"""Задачи FrontierDoc в трекере GitVerse через публичный API.

Токен берётся из GITVERSE_TOKEN или из файла ~/.config/gitverse/token.
Сам токен никогда не печатается.

Примеры:
    scripts/gitverse_issues.py list
    scripts/gitverse_issues.py create --dry-run
    scripts/gitverse_issues.py create
    scripts/gitverse_issues.py create --close-done
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

OWNER = "Bogorad"
REPO = "frontierdoc"
API = "https://api.gitverse.ru"
TOKEN_FILE = Path.home() / ".config" / "gitverse" / "token"
BREAKDOWN = Path(__file__).resolve().parent.parent / "docs" / "v54_task_breakdown.md"

# Приоритеты задач V54: остальные получают Medium.
PRIORITY = {
    "V54-03": "Priority/High",
    "V54-05": "Priority/High",
    "V54-06": "Priority/High",
    "V54-08": "Priority/High",
}

HEADERS = {
    "Accept": "application/vnd.gitverse.object+json;version=1",
    "Content-Type": "application/json",
    "User-Agent": "frontierdoc-gitverse-issues/1.0",
}


def token() -> str:
    value = os.environ.get("GITVERSE_TOKEN", "").strip()
    if not value and TOKEN_FILE.is_file():
        value = TOKEN_FILE.read_text(encoding="utf-8").strip()
    if not value:
        sys.exit(
            "Нет токена: задайте GITVERSE_TOKEN или положите его в "
            f"{TOKEN_FILE} (chmod 600)."
        )
    return value


def api(method: str, path: str, payload: dict | None = None, retries: int = 3):
    url = path if path.startswith("http") else API + path
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8") if payload else None
    for attempt in range(retries):
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("Authorization", f"Bearer {token()}")
        for key, value in HEADERS.items():
            request.add_header(key, value)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                body = response.read().decode("utf-8")
                return response.status, json.loads(body) if body.strip() else None
        except urllib.error.HTTPError as error:
            body = error.read().decode("utf-8", "replace")
            if error.code == 429 and attempt + 1 < retries:
                wait = int(error.headers.get("Retry-After", "30"))
                print(f"429: ждём {wait} с", file=sys.stderr)
                time.sleep(min(wait, 120))
                continue
            try:
                parsed = json.loads(body)
            except json.JSONDecodeError:
                parsed = {"raw": body[:300]}
            return error.code, parsed
    return 599, {"error": {"message": "исчерпаны попытки"}}


def parse_breakdown(path: Path) -> list[dict]:
    text = path.read_text(encoding="utf-8")
    pattern = re.compile(r"^## (V54-\d+) — (.+?)(\[(?:DONE|TODO)\])?$", re.MULTILINE)
    matches = list(pattern.finditer(text))
    tasks = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        section = text[match.end():end]
        section = section.split("\n## ")[0]
        body = section.strip()
        body = re.sub(r"\nСтатус: (выполнено в этой ветке|TODO)\.?", "", body).strip()
        title = match.group(2).strip().replace("WASМ", "WASM")
        tasks.append(
            {
                "code": match.group(1),
                "title": f"{match.group(1)} — {title}",
                "body": body,
                "done": (match.group(3) or "").strip("[]") == "DONE",
            }
        )
    return tasks


def issue_body(task: dict) -> str:
    head = (
        f"Ветка: `release/v54.0.0` (от v53.3.2, коммит `28081b7`). "
        "Слой I заморожен.\n"
        f"Источник: `docs/v54_task_breakdown.md`, карточка №86.\n\n"
    )
    tail = ""
    if task["done"]:
        tail = "\n\n---\n\nЗадача закрыта: работа выполнена в ветке `release/v54.0.0`."
    return head + task["body"] + tail


def existing_titles() -> dict[str, int]:
    status, issues = api("GET", f"/repos/{OWNER}/{REPO}/issues?state=all&per_page=100")
    if status != 200 or not isinstance(issues, list):
        sys.exit(f"Не удалось прочитать задачи: HTTP {status} {issues}")
    return {issue["title"]: issue["number"] for issue in issues}


def cmd_list(_args) -> None:
    status, issues = api("GET", f"/repos/{OWNER}/{REPO}/issues?state=all&per_page=100")
    if status != 200 or not isinstance(issues, list):
        sys.exit(f"HTTP {status}: {issues}")
    if not issues:
        print("Задач нет")
        return
    for issue in issues:
        labels = ",".join(label["name"] for label in issue.get("labels", []))
        print(f"#{issue['number']:<3} {issue['state']:<6} {issue['title']}  [{labels}]")


def cmd_create(args) -> None:
    tasks = parse_breakdown(args.breakdown)
    if not tasks:
        sys.exit(f"В {args.breakdown} не найдено задач вида «## V54-01 — …»")
    known = existing_titles()
    created = 0
    for task in tasks:
        number = known.get(task["title"])
        if number:
            print(f"есть  #{number} {task['title']}")
            if args.close_done and task["done"]:
                status, _ = api(
                    "PATCH",
                    f"/repos/{OWNER}/{REPO}/issues/{number}",
                    {"state": "closed"},
                )
                print(f"      закрытие -> HTTP {status}")
            continue
        payload = {
            "title": task["title"],
            "body": issue_body(task),
            "labels": [PRIORITY.get(task["code"], "Priority/Medium")],
        }
        if args.dry_run:
            print(f"план  {task['title']}  [{payload['labels'][0]}]  тело {len(payload['body'])} Б")
            continue
        status, response = api("POST", f"/repos/{OWNER}/{REPO}/issues", payload)
        if status != 201:
            print(f"ОШИБКА {task['title']}: HTTP {status} {response}", file=sys.stderr)
            continue
        number = response["number"]
        print(f"создана #{number} {task['title']}  {response.get('html_url', '')}")
        created += 1
        if task["done"]:
            status, _ = api(
                "PATCH", f"/repos/{OWNER}/{REPO}/issues/{number}", {"state": "closed"}
            )
            print(f"      сразу закрыта (сделано в ветке) -> HTTP {status}")
    if not args.dry_run:
        print(f"Итого создано: {created}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    listing = sub.add_parser("list", help="показать задачи репозитория")
    listing.set_defaults(func=cmd_list)

    create = sub.add_parser("create", help="создать задачи из разбивки v54")
    create.add_argument("--dry-run", action="store_true", help="только показать план")
    create.add_argument(
        "--close-done",
        action="store_true",
        help="закрыть задачи, помеченные в разбивке как DONE",
    )
    create.add_argument("--breakdown", type=Path, default=BREAKDOWN)
    create.set_defaults(func=cmd_create)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
