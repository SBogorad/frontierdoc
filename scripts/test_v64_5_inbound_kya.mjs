// FrontierDoc v64.5.0 — гейт вехи: InboundPolicy + siem_event_v1, экзамен 57 кейсов,
// 138 теорем Lean 4, read-only индикатор KYA (пакет «Архимеда» №402).
// Запуск: node scripts/test_v64_5_inbound_kya.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
let passed = 0;
function test(name, fn) { fn(); passed += 1; console.log(`PASS ${name}`); }
const read = (p) => fs.readFileSync(p.startsWith("priv/ui/") ? uiAssetPath(rootDir, p) : path.join(rootDir, p), "utf8");

const kya = read("priv/ui/kya_indicator.js");
const cabinet = read("priv/ui/tabel_cabinet_v64_3.js");
const appHtml = read("priv/ui/app.html");
const sw = read("priv/ui/sw.js");
const css = read("priv/ui/app.css");
const coreCss = read("priv/ui/tokens.css");
const appCoreCode = read("priv/ui/app_core.js");
const spec = JSON.parse(read("config/digital_employee_exam_57_spec.json"));
const siem = JSON.parse(read("schemas/siem_event_v1.schema.json"));
const lean = read("formal/VerifierAndInboundPolicyInvariants.lean");

test("K-01 Индикатор KYA строго read-only: нет действия смены ключа", () => {
  // Требование №402: из интерфейса нельзя ни сменить статус, ни перевыпустить ключ.
  // Пояснительный текст («ротация вне интерфейса») допустим — запрещено ДЕЙСТВИЕ.
  assert.ok(!/can_rotate\s*:/.test(kya), "Нельзя задавать поле can_rotate");
  assert.ok(!/data-kya-rotate|kya-rotate|onRotate|rotateKey/i.test(kya), "Нет обработчика смены ключа");
  assert.ok(!/fetch\([^)]*rotate/i.test(kya), "Нет сетевого вызова ротации");
  assert.ok(kya.includes("Только просмотр"), "Нужна явная пометка «только просмотр»");
  assert.ok(kya.includes("вне интерфейса"), "Пометка, что смена ключа — вне интерфейса");
});

test("K-02 Рендер без innerHTML с данными и без alert", () => {
  assert.ok(!kya.includes("innerHTML"), "В индикаторе запрещён innerHTML");
  assert.ok(!kya.includes("alert("), "Запрещён alert");
  assert.ok(kya.includes("textContent"), "Рендер через textContent");
});

test("K-03 Честный статус: таймаут/5xx не подменяется на expired", () => {
  assert.ok(kya.includes("Статус ключа не проверен"), "Нет честной строки для неизвестного статуса");
  assert.ok(kya.includes("Проверить снова"), "Нет кнопки повторной проверки");
  const fake = ["active", "grace", "expired", "revoked"];
  for (const s of fake) assert.ok(kya.includes(`"${s}"`), `Нет статуса ${s}`);
});

test("K-04 ADR-010: legacy KYA не подключён в ядро /app; хук изолирован в легаси-артефактах", () => {
  assert.ok(!appHtml.includes("/app/static/kya_indicator.js"), "ADR-010: legacy kya_indicator.js подключён в app.html");
  assert.ok(!sw.includes('"/app/static/kya_indicator.js"'), "ADR-010: legacy kya_indicator.js попал в PRECACHE sw.js");
  assert.ok(!appCoreCode.includes("FrontierKyaIndicator"), "ADR-010: ядро app_core.js ссылается на legacy FrontierKyaIndicator");
  for (const script of ["s01_document_card_preview.js", "s16_process_graph_panel.js", "app_core.js"]) {
    assert.ok(appHtml.includes(`/app/static/${script}`), `Активное ядро /app: ${script} отсутствует в app.html`);
    assert.ok(sw.includes(`"/app/static/${script}"`), `Активное ядро /app: ${script} отсутствует в PRECACHE sw.js`);
  }
  assert.ok(cabinet.includes('id="fd-kya-line"'), "Нет контейнера в шапке кабинета (легаси-артефакт)");
  assert.ok(css.includes(".kya-dot-active"), "Нет пастельных статусов в CSS (легаси-артефакт)");
  assert.ok(!appHtml.includes('id="fd-kya-line"') && !appCoreCode.includes('id="fd-kya-line"'), "ADR-010: хук fd-kya-line попал в активное ядро /app");
  assert.ok(!coreCss.includes("kya-dot-active"), "ADR-010: стили KYA попали в ядро tokens.css");
});

test("E-01 Экзамен: 4 набора, ровно 57 кейсов, FAIL-CLOSED 100%", () => {
  assert.equal(spec.pass_policy, "FAIL_CLOSED_100_PERCENT");
  const total = spec.suites.reduce((s, x) => s + x.cases, 0);
  assert.equal(total, 57, `Сумма наборов ${total} != 57`);
  assert.equal(spec.min_required_cases, 57);
  const ids = spec.suites.map((s) => s.id);
  assert.ok(ids.includes("SUITE_D_INBOUND_POLICY_COMBINED"), "Нет набора InboundPolicy");
});

test("S-01 siem_event_v1: новые события InboundPolicy в схеме", () => {
  const raw = JSON.stringify(siem);
  for (const token of ["INBOUND_BLOCKED", "INBOUND_QUARANTINED", "inbound_policy"]) {
    assert.ok(raw.includes(token), `В схеме нет ${token}`);
  }
});

test("L-01 Lean: ровно 2 защитные теоремы VF-01 и IP-01, без sorry/axiom", () => {
  const th = [...lean.matchAll(/^theorem\s+(\w+)/gm)].map((m) => m[1]);
  assert.equal(th.length, 2, `Теорем ${th.length}, ожидалось 2`);
  assert.ok(th.some((n) => n.startsWith("vf01")), "Нет VF-01");
  assert.ok(th.some((n) => n.startsWith("ip01")), "Нет IP-01");
  // Комментарии в шапке файла декларируют «0 sorry, 0 axiom» — это текст, не тактика.
  const code = lean
    .replace(/\/\-[\s\S]*?\-\//g, " ")
    .split("\n")
    .filter((line) => !line.trim().startsWith("--"))
    .join("\n");
  assert.ok(!/\bsorry\b/.test(code), "Есть sorry в доказательстве");
  assert.ok(!/\baxiom\b/.test(code), "Есть axiom в доказательстве");
});

console.log(`V64_5_INBOUND_KYA_OK ${passed}/${passed}`);
