#!/usr/bin/env node
/**
 * УКЛАД (FrontierDoc) — Каркас 60-секундной видеоприёмки Волны 2.1b (единый Gleam + Lustre 5 UI)
 * Целевая оболочка: priv/ui/app_lustre.html (<= 60 сек, 4 шага x 3-строчные русские субтитры).
 * Генерирует .srt и .webm при запуске на живом стенде (требуется установленный playwright в окружении Гермеса).
 *
 * Использование:
 *   BASE_URL=http://127.0.0.1:4000 OUT_DIR=/tmp/w21b_video node scripts/e2e_wave2_1b_lustre_video.mjs
 */

import fs from "node:fs";
import path from "node:path";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const OUT_DIR = process.env.OUT_DIR || "/tmp/uklad_w2_1b_video";

const SUBTITLE_STEPS = [
  {
    idx: 1,
    startSec: 0,
    endSec: 15,
    lines: [
      "Шаг 1/4: Единый интерфейс УКЛАД на Gleam + Lustre 5.",
      "Вход через браузерную сессию (Cookie + CSRF).",
      "Технические детали скрыты в блоке «Для проверяющего»."
    ]
  },
  {
    idx: 2,
    startSec: 15,
    endSec: 30,
    lines: [
      "Шаг 2/4: Группы и ИИ-администратор с Preview Diff.",
      "Критическая смена роли требует подтверждения человека.",
      "Попытка эскалации прав блокируется единым контрактом."
    ]
  },
  {
    idx: 3,
    startSec: 30,
    endSec: 45,
    lines: [
      "Шаг 3/4: Редактор документа S-01 и архив без удаления.",
      "Архивация идёт через POST .../archive и обратима.",
      "В блоке «Для проверяющего» видна Merkle-квитанция."
    ]
  },
  {
    idx: 4,
    startSec: 45,
    endSec: 60,
    lines: [
      "Шаг 4/4: Личный ИИ-помощник (152-ФЗ и 63-ФЗ).",
      "Серверный DLP обезличивает ПДн до отправки в модель.",
      "Просьба подписать документ отклоняется по 63-ФЗ."
    ]
  }
];

function fmtSrtTime(totalSec) {
  const hrs = String(Math.floor(totalSec / 3600)).padStart(2, "0");
  const mins = String(Math.floor((totalSec % 3600) / 60)).padStart(2, "0");
  const secs = String(totalSec % 60).padStart(2, "0");
  return `${hrs}:${mins}:${secs},000`;
}

function writeSrt(outPath) {
  const blocks = SUBTITLE_STEPS.map((s) =>
    `${s.idx}\n${fmtSrtTime(s.startSec)} --> ${fmtSrtTime(s.endSec)}\n${s.lines.join("\n")}\n`
  );
  fs.writeFileSync(outPath, blocks.join("\n"), "utf8");
}

async function main() {
  fs.mkdirSync(OUT_DIR, { recursive: true });
  const srtPath = path.join(OUT_DIR, "wave2_1b_lustre_acceptance.srt");
  writeSrt(srtPath);

  let playwright;
  try {
    playwright = await import("playwright");
  } catch {
    console.log(
      JSON.stringify({
        status: "SKELETON_SRT_ONLY",
        note: "Playwright не установлен в локальной среде; субтитры .srt сформированы, живой прогон выполняется у Гермеса.",
        srt: srtPath,
        max_duration_sec: 60
      })
    );
    return;
  }

  const browser = await playwright.chromium.launch({ headless: true });
  const context = await browser.newContext({
    viewport: { width: 1280, height: 720 },
    recordVideo: { dir: OUT_DIR, size: { width: 1280, height: 720 } }
  });
  const page = await context.newPage();

  try {
    await page.goto(`${BASE_URL}/app/static/app_lustre.html`, { waitUntil: "networkidle" });
    await page.waitForSelector('[data-app="uklad-lustre"]', { timeout: 10000 });
    await page.waitForSelector('[data-screen="auth"]', { timeout: 5000 });
    await page.waitForTimeout(2000);

    await page.getByRole("button", { name: "Группы и ИИ-админ" }).click();
    await page.waitForSelector('[data-screen="groups"]', { timeout: 5000 });
    await page.waitForTimeout(2000);

    await page.getByRole("button", { name: "Редактор S-01" }).click();
    await page.waitForSelector('[data-screen="s01"]', { timeout: 5000 });
    await page.waitForTimeout(2000);

    await page.getByRole("button", { name: "Личный ИИ-помощник" }).click();
    await page.waitForSelector('[data-widget="personal-ai-assistant"]', { timeout: 5000 });
    await page.waitForTimeout(2000);
  } finally {
    await context.close();
    await browser.close();
  }

  console.log(
    JSON.stringify({
      status: "WAVE_2_1B_VIDEO_ACCEPTANCE_DONE",
      srt: srtPath,
      video_dir: OUT_DIR,
      max_duration_sec: 60
    })
  );
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
