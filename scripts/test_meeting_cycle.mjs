// Автономные тесты модуля «Цикл совещания» и нагрузочного стенда BEAM (v57.1).
// Запуск: node scripts/test_meeting_cycle.mjs

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const require = createRequire(import.meta.url);

const guard = require(path.join(rootDir, "priv/ui/potential_guard.js"));
const {
  reviewPriorActionItems,
  createProtocolRecord,
  issueActionItemWithGuard,
  closeActionItem,
} = await import(path.join(rootDir, "ui/src/meeting_cycle_core.mjs"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. reviewPriorActionItems auto-flags overdue and blocked items before meeting", () => {
  const rev = reviewPriorActionItems(
    [
      { id: "A1", title: "Просроченное", owner_id: "u1", due_utc: "2026-11-20T10:00:00Z", status: "open" },
      { id: "A2", title: "С блокером", owner_id: "u2", due_utc: "2026-11-30T10:00:00Z", status: "blocked", blocker: "Ждём доступ" },
      { id: "A3", title: "Готово", owner_id: "u1", due_utc: "2026-11-20T10:00:00Z", status: "done" },
    ],
    "2026-11-25T10:00:00Z"
  );
  assert.equal(rev.summary.overdue, 1);
  assert.equal(rev.summary.blocked, 1);
  assert.equal(rev.summary.done, 1);
  assert.equal(rev.agenda_attention.length, 2);
  assert.equal(rev.zero_meeting_ready, false);
});

test("2. reviewPriorActionItems marks zero_meeting_ready when all items are clean", () => {
  const rev = reviewPriorActionItems(
    [{ id: "A1", title: "Выполнено", owner_id: "u1", status: "done" }],
    "2026-11-25T10:00:00Z"
  );
  assert.equal(rev.zero_meeting_ready, true);
});

test("3. createProtocolRecord requires quorum and at least one decision", () => {
  const ok = createProtocolRecord({ meeting_title: "Разбор", quorum_confirmed: true, decisions: ["Утвердить график"] });
  const bad = createProtocolRecord({ meeting_title: "Пустой", quorum_confirmed: true, decisions: [] });
  assert.equal(ok.valid, true);
  assert.equal(bad.valid, false);
});

test("4. issueActionItemWithGuard enforces 85% overload cap via real FrontierPotentialGuard", () => {
  const overloadedOwner = { employee_id: "emp-star", daily_capacity_min: 480, assigned_min: 395, max_load_ratio: 0.85 };
  const denied = issueActionItemWithGuard(guard, overloadedOwner, {
    title: "Срочная проверка узла",
    owner_id: "emp-star",
    deadline_hours: 24,
    duration_min: 45,
  });
  assert.equal(denied.allowed, false);
  assert.equal(denied.code, "overload_cap_exceeded");
});

test("5. issueActionItemWithGuard allows valid action item under 85% cap", () => {
  const healthyOwner = { employee_id: "emp-ok", daily_capacity_min: 480, assigned_min: 200, max_load_ratio: 0.85 };
  const ok = issueActionItemWithGuard(guard, healthyOwner, {
    title: "Провести диагностику резервного канала",
    owner_id: "emp-ok",
    deadline_hours: 24,
    duration_min: 45,
  });
  assert.equal(ok.allowed, true);
  assert.equal(ok.action_item.status, "open");
});

test("6. closeActionItem rejects empty/short report and closes with valid report", () => {
  const item = { id: "A1", title: "Задача", status: "open" };
  const bad = closeActionItem(item, "ок");
  assert.equal(bad.closed, false);
  assert.equal(bad.code, "execution_report_too_short");

  const good = closeActionItem(item, "Канал проверен, задержка в норме (18 мс).");
  assert.equal(good.closed, true);
  assert.equal(good.action_item.status, "done");
});

test("7. BEAM concurrency benchmark script exists and contains CLI + JSON report support", () => {
  const bench = fs.readFileSync(path.join(rootDir, "scripts/beam_concurrency_bench.exs"), "utf8");
  assert.ok(bench.includes("defmodule FrontierDoc.BeamConcurrencyBench"));
  assert.ok(bench.includes("--connections") || bench.includes("connections: :integer"));
  assert.ok(bench.includes("max_p99_ms"));
  assert.ok(bench.includes("bytes_per_connection"));
});

test("8. IIFE panel syntax check (vm.Script) + strict Clean-Room MIT hygiene", () => {
  const files = [
    "ui/src/meeting_cycle_core.mjs",
    "priv/ui/meeting_cycle_panel.js",
    "scripts/beam_concurrency_bench.exs",
  ];
  // Сегменты собираются в рантайме: сам тест обязан оставаться Clean-Room.
  const banned = [
    "турникет",
    "нитка графика",
    "€",
    ["ОАО \"Р", "ЖД\""].join(""),
    ["Крас", "ЖД"].join(""),
    ["ст. ", "Уж", "ур"].join(""),
    ["Е", "АСД"].join(""),
  ];
  for (const rel of files) {
    const content = fs.readFileSync(path.join(rootDir, rel), "utf8");
    const lower = content.toLowerCase();
    for (const w of banned) {
      assert.ok(!lower.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${rel}`);
    }
  }
  const panelCode = fs.readFileSync(path.join(rootDir, "priv/ui/meeting_cycle_panel.js"), "utf8");
  new vm.Script(panelCode, { filename: "meeting_cycle_panel.js" });
});

console.log(`MEETING_CYCLE_AND_BENCH_TEST_OK ${passed}/${passed} version=57.1.0`);
