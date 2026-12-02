#!/usr/bin/env python3
"""Проверка смешения алфавитов в названиях Русской империи.

Поймала реальный случай: `Cемипалатинская` — первая буква латинская (U+0043),
остальные кириллица. Глазом неразличимо, сравнение строк — разные значения.
Это класс HomographGuard, но для данных карты, а не для доменов.
"""
import re
import sys
from pathlib import Path

MIXED = re.compile(r"[A-Za-z][а-яёА-ЯЁ]+|[а-яёА-ЯЁ]+[A-Za-z]")
# Латинские слова в смешанной строке допустимы только как часть оригинального
# названия на другом языке (Gubernia … / …), целиком отделённые пробелом.
ALLOWED_PREFIX = re.compile(r"^(Gubernia|Woiwodschaft|Gubernia\s)")


def check(text: str) -> list[str]:
    problems = []
    for m in MIXED.finditer(text):
        word = m.group(0)
        start = m.start()
        line_start = text.rfind("\n", 0, start) + 1
        frag = text[line_start:m.end() + 40]
        if ALLOWED_PREFIX.match(frag.strip()):
            continue
        problems.append(f"{word!r} (позиция {start})")
    return problems


def main() -> int:
    targets = sys.argv[1:] or ["priv/ui/map/imperial-map.html"]
    bad = 0
    for target in targets:
        path = Path(target)
        if not path.is_file():
            print(f"нет файла: {target}")
            continue
        problems = check(path.read_text(encoding="utf-8", errors="replace"))
        if problems:
            bad += len(problems)
            print(f"{target}: смешанных слов {len(problems)}")
            for p in problems[:10]:
                print("   ", p)
        else:
            print(f"{target}: OK (смешанных слов нет)")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
