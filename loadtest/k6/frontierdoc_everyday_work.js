// FrontierDoc v57.2 — Нагрузочный тест Grafana k6: «Обычная работа» (указания, ответы и «Мой день»).
// Режимы (переменная PROFILE): smoke | average | stress | spike
// Открытый цикл (constant-arrival-rate) защищает замеры p95/p99 от Coordinated Omission.
//
// Пример запуска (с отдельной клиентской машины!):
//   BASE_URL="https://62-113-108-70.sslip.io" API_TOKEN="$TOKEN" PROFILE="smoke" \
//     k6 run loadtest/k6/frontierdoc_everyday_work.js

import http from "k6/http";
import { check, group, sleep } from "k6";
import { Counter, Trend } from "k6/metrics";

const BASE_URL = (__ENV.BASE_URL || "http://127.0.0.1:4000").replace(/\/+$/, "");
const API_TOKEN = __ENV.API_TOKEN || "";
const PROFILE = (__ENV.PROFILE || "smoke").toLowerCase();

const directiveDispatchMs = new Trend("fd_directive_dispatch_ms", true);
const directiveReplyMs = new Trend("fd_directive_reply_ms", true);
const inboxReadMs = new Trend("fd_inbox_read_ms", true);
const myDayMs = new Trend("fd_my_day_ms", true);
const completedCycles = new Counter("fd_completed_work_cycles");

function buildScenarios(profile) {
  if (profile === "average") {
    return {
      inbox_and_meetings: {
        executor: "constant-arrival-rate",
        exec: "scenarioInboxRead",
        rate: 18,
        timeUnit: "1s",
        duration: "3m",
        preAllocatedVUs: 20,
        maxVUs: 80,
      },
      directives_and_replies: {
        executor: "constant-arrival-rate",
        exec: "scenarioDirectiveAndReply",
        rate: 8,
        timeUnit: "1s",
        duration: "3m",
        preAllocatedVUs: 15,
        maxVUs: 60,
      },
      my_day_potential: {
        executor: "constant-arrival-rate",
        exec: "scenarioMyDay",
        rate: 4,
        timeUnit: "1s",
        duration: "3m",
        preAllocatedVUs: 10,
        maxVUs: 40,
      },
    };
  }

  if (profile === "stress") {
    return {
      directives_stress: {
        executor: "ramping-arrival-rate",
        exec: "scenarioDirectiveAndReply",
        startRate: 5,
        timeUnit: "1s",
        preAllocatedVUs: 30,
        maxVUs: 250,
        stages: [
          { target: 20, duration: "1m" },
          { target: 50, duration: "2m" },
          { target: 100, duration: "2m" },
          { target: 0, duration: "30s" },
        ],
      },
      inbox_stress: {
        executor: "ramping-arrival-rate",
        exec: "scenarioInboxRead",
        startRate: 10,
        timeUnit: "1s",
        preAllocatedVUs: 30,
        maxVUs: 250,
        stages: [
          { target: 40, duration: "1m" },
          { target: 100, duration: "2m" },
          { target: 160, duration: "2m" },
          { target: 0, duration: "30s" },
        ],
      },
    };
  }

  if (profile === "spike") {
    return {
      morning_login_spike: {
        executor: "ramping-arrival-rate",
        exec: "scenarioMixedEveryday",
        startRate: 5,
        timeUnit: "1s",
        preAllocatedVUs: 40,
        maxVUs: 300,
        stages: [
          { target: 10, duration: "30s" },
          { target: 150, duration: "20s" },
          { target: 150, duration: "1m" },
          { target: 10, duration: "30s" },
        ],
      },
    };
  }

  // Профиль по умолчанию: smoke (быстрая проверка всех 3 рабочих сценариев)
  return {
    smoke_everyday: {
      executor: "constant-vus",
      exec: "scenarioMixedEveryday",
      vus: 3,
      duration: "30s",
    },
  };
}

export const options = {
  scenarios: buildScenarios(PROFILE),
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<400", "p(99)<800"],
    fd_directive_dispatch_ms: ["p(95)<500"],
    fd_directive_reply_ms: ["p(95)<400"],
    fd_inbox_read_ms: ["p(95)<300"],
    fd_my_day_ms: ["p(95)<300"],
  },
};

function authHeaders(idemKey) {
  const h = {
    "Content-Type": "application/json",
    Accept: "application/json",
  };
  if (API_TOKEN) {
    h["Authorization"] = `Bearer ${API_TOKEN}`;
  }
  if (idemKey) {
    h["X-Idempotency-Key"] = idemKey;
  }
  return h;
}

// Сценарий 1: Обычное чтение входящей ленты указаний и статуса совещаний
export function scenarioInboxRead() {
  group("Чтение ленты указаний и совещаний", () => {
    const rState = http.get(`${BASE_URL}/api/state`, { headers: authHeaders() });
    inboxReadMs.add(rState.timings.duration);
    check(rState, { "GET /api/state == 200": (r) => r.status === 200 });

    const rMeet = http.get(`${BASE_URL}/api/meetings`, { headers: authHeaders() });
    check(rMeet, { "GET /api/meetings == 200": (r) => r.status === 200 });

    const rStats = http.get(`${BASE_URL}/api/events/stats`, { headers: authHeaders() });
    check(rStats, { "GET /api/events/stats == 200": (r) => r.status === 200 });
  });
}

// Сценарий 2: Передача указания -> ответ / квитанция получателя (85% принято, 15% уточнение)
export function scenarioDirectiveAndReply() {
  group("Передача указания и ответ получателя", () => {
    const uniqueSuffix = `${__VU}-${__ITER}-${Date.now()}`;
    const docId = `K6-DIR-${uniqueSuffix}`;

    const dispatchPayload = JSON.stringify({
      doc_id: docId,
      role_id: "agrippa",
      actor_kind: "human",
      doc_type: "cui_capacity",
      title: `Указание о плановой проверке узла Северный-Синтез (${uniqueSuffix})`,
      body_text: "Провести контрольную проверку пропускной способности участка и подтвердить готовность смены в установленный срок.",
      amount_sesterces: 45000,
      corridor: "Северный-Синтез — Узел-02",
      util_pct: 72,
      headway_min: 6,
      ack_sla_hours: 24,
      retention_years: 5,
    });

    const rDispatch = http.post(`${BASE_URL}/api/dispatch`, dispatchPayload, {
      headers: authHeaders(`idem-disp-${uniqueSuffix}`),
    });
    directiveDispatchMs.add(rDispatch.timings.duration);
    const dispatchedOk = check(rDispatch, {
      "POST /api/dispatch == 200": (r) => r.status === 200,
    });

    if (!dispatchedOk) return;

    let actualDocId = docId;
    try {
      const body = rDispatch.json();
      if (body && body.doc_id) actualDocId = body.doc_id;
    } catch (_) {}

    const isDisputed = __ITER % 7 === 0;
    const replyPayload = JSON.stringify({
      doc_id: actualDocId,
      role_id: "gallia",
      status: isDisputed ? "disputed" : "acknowledged",
      note: isDisputed
        ? "Запрос уточнения сроков поставки комплектующих перед запуском работ"
        : "Указание получено и принято к исполнению в подразделении Д-01",
    });

    const rReply = http.post(`${BASE_URL}/api/acknowledge`, replyPayload, {
      headers: authHeaders(`idem-ack-${uniqueSuffix}`),
    });
    directiveReplyMs.add(rReply.timings.duration);
    const repliedOk = check(rReply, {
      "POST /api/acknowledge == 200": (r) => r.status === 200,
    });

    if (repliedOk) {
      completedCycles.add(1);
    }
  });
}

// Сценарий 3: Обычная работа экрана «Мой день без рутины» (v56 PotentialGuard)
export function scenarioMyDay() {
  group("Мой день без рутины (v56)", () => {
    const recPayload = JSON.stringify({
      profile: {
        employee_id: `emp-k6-${__VU}`,
        role: "engineer",
        skills: ["audit", "routing"],
        growth_skills: ["simulation"],
        daily_capacity_min: 480,
        assigned_min: 120,
        focus_window_active: true,
        max_load_ratio: 0.85,
      },
      tasks: [
        { id: "r1", category: "routine", duration_min: 30 },
        { id: "c1", category: "core", duration_min: 60, impact: 3, required_skills: ["audit", "simulation"] },
        { id: "c2", category: "core", duration_min: 45, impact: 2, required_skills: ["routing"] },
      ],
    });

    const rRec = http.post(`${BASE_URL}/api/v1/potential/recommend`, recPayload, {
      headers: authHeaders(),
    });
    myDayMs.add(rRec.timings.duration);
    check(rRec, { "POST /api/v1/potential/recommend == 200": (r) => r.status === 200 });

    const evalPayload = JSON.stringify({
      profile: {
        employee_id: `emp-k6-${__VU}`,
        daily_capacity_min: 480,
        assigned_min: 180,
        focus_window_active: true,
      },
      task: { id: "r-probe", category: "routine", duration_min: 20, urgent: false },
    });

    const rEval = http.post(`${BASE_URL}/api/v1/potential/evaluate`, evalPayload, {
      headers: authHeaders(),
    });
    check(rEval, { "POST /api/v1/potential/evaluate == 200": (r) => r.status === 200 });
  });
}

// Смешанный сценарий (для smoke и утреннего spike)
export function scenarioMixedEveryday() {
  const mod = __ITER % 10;
  if (mod < 6) {
    scenarioInboxRead();
  } else if (mod < 9) {
    scenarioDirectiveAndReply();
  } else {
    scenarioMyDay();
  }
  sleep(0.2);
}
