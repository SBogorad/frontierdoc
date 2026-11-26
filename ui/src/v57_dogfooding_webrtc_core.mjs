// FrontierDoc v57.0.0 — Чистое ядро Dogfooding (Реестр + CRDT/HLC ветки),
// Zero-Server WebRTC Offer/Answer (.fdoc-call), ICE/CGNAT-диагностика и санитайзер техлогов.
// Clean-Room, MIT, 0 внешних зависимостей. Работает поверх FrontierV57TrustGuard.

export const DOC_STATUSES = {
  active: { id: "active", label: "Действует" },
  discussing: { id: "discussing", label: "На обсуждении" },
  archived: { id: "archived", label: "Архив" },
};

export function createHlcTick(prevHlc, wallMs, nodeId = "local") {
  const prev = prevHlc && typeof prevHlc === "object" ? prevHlc : { wall: 0, logical: 0 };
  const now = Math.max(Math.trunc(Number(wallMs) || Date.now()), 0);
  if (now > prev.wall) {
    return { wall: now, logical: 0, node: String(nodeId) };
  }
  return { wall: prev.wall, logical: (prev.logical || 0) + 1, node: String(nodeId) };
}

export function compareHlc(a, b) {
  const ha = a || { wall: 0, logical: 0, node: "" };
  const hb = b || { wall: 0, logical: 0, node: "" };
  if (ha.wall !== hb.wall) return ha.wall - hb.wall;
  if (ha.logical !== hb.logical) return ha.logical - hb.logical;
  return String(ha.node || "").localeCompare(String(hb.node || ""));
}

export function mergeDiscussionThreads(localMsgs = [], remoteMsgs = []) {
  const byId = new Map();
  for (const m of [...(localMsgs || []), ...(remoteMsgs || [])]) {
    if (!m || !m.msg_id) continue;
    const prev = byId.get(m.msg_id);
    if (!prev || compareHlc(prev.hlc, m.hlc) < 0) {
      byId.set(m.msg_id, m);
    }
  }
  return Array.from(byId.values()).sort((a, b) => {
    const cmp = compareHlc(a.hlc, b.hlc);
    return cmp !== 0 ? cmp : String(a.msg_id).localeCompare(String(b.msg_id));
  });
}

export function createRegistryEntry(raw = {}) {
  const status = DOC_STATUSES[raw.status] ? raw.status : "discussing";
  return {
    doc_id: String(raw.doc_id || "DOC-LOCAL"),
    title: String(raw.title || "Без названия"),
    version: String(raw.version || "v57.0.0"),
    status,
    status_label: DOC_STATUSES[status].label,
    owner_role: String(raw.owner_role || "Команда проекта"),
    updated_utc: String(raw.updated_utc || new Date().toISOString()),
  };
}

function toBase64Url(utf8Str) {
  if (typeof Buffer !== "undefined") {
    return Buffer.from(utf8Str, "utf8").toString("base64url");
  }
  const bytes = new TextEncoder().encode(utf8Str);
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function fromBase64Url(b64url) {
  if (typeof Buffer !== "undefined") {
    return Buffer.from(b64url, "base64url").toString("utf8");
  }
  const pad = "=".repeat((4 - (b64url.length % 4)) % 4);
  const b64 = b64url.replace(/-/g, "+").replace(/_/g, "/") + pad;
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new TextDecoder().decode(bytes);
}

export function encodeCallEnvelope(trustGuard, env) {
  if (!trustGuard || typeof trustGuard.canonicalSdpPayload !== "function") {
    throw new Error("FrontierV57TrustGuard is required");
  }
  const normalized = {
    room_id: String(env.room_id || ""),
    sender_id: String(env.sender_id || ""),
    sdp_type: String(env.sdp_type || "offer"),
    nonce: String(env.nonce || ""),
    expires_at: Math.trunc(Number(env.expires_at) || 0),
    sdp: String(env.sdp || ""),
    sig_b64: env.sig_b64 ? String(env.sig_b64) : "",
  };
  const canonicalPayload = trustGuard.canonicalSdpPayload(normalized);
  const token = "FDOCCALL1:" + toBase64Url(JSON.stringify(normalized));
  return {
    token,
    envelope: normalized,
    canonical_payload: canonicalPayload,
  };
}

export function decodeCallEnvelope(trustGuard, token, nowUnix = Math.floor(Date.now() / 1000)) {
  if (!trustGuard || typeof trustGuard.canonicalSdpPayload !== "function") {
    throw new Error("FrontierV57TrustGuard is required");
  }
  const raw = String(token || "").trim();
  if (!raw.startsWith("FDOCCALL1:")) {
    return { ok: false, code: "invalid_call_token_prefix" };
  }
  try {
    const parsed = JSON.parse(fromBase64Url(raw.slice("FDOCCALL1:".length)));
    if (!parsed || typeof parsed !== "object" || !parsed.room_id || !parsed.sdp) {
      return { ok: false, code: "incomplete_call_envelope" };
    }
    if (Number(parsed.expires_at) > 0 && Number(parsed.expires_at) < Number(nowUnix)) {
      return { ok: false, code: "call_envelope_expired" };
    }
    return {
      ok: true,
      envelope: parsed,
      canonical_payload: trustGuard.canonicalSdpPayload(parsed),
    };
  } catch (_) {
    return { ok: false, code: "malformed_call_token" };
  }
}

export function classifyIceStatus(iceState, candidateTypes = []) {
  const st = String(iceState || "new").toLowerCase();
  const types = new Set((candidateTypes || []).map((t) => String(t).toLowerCase()));
  if (st === "connected" || st === "completed") {
    if (types.has("relay")) {
      return { code: "relay_turn", ok: true, label: "Соединение через ретранслятор TURN" };
    }
    if (types.has("srflx") || types.has("prflx")) {
      return { code: "p2p_srflx", ok: true, label: "Прямое P2P-соединение через NAT (STUN)" };
    }
    return { code: "p2p_host", ok: true, label: "Прямое локальное P2P-соединение (Wi-Fi/LAN)" };
  }
  if (st === "failed" || st === "disconnected") {
    return {
      code: "cgnat_blocked",
      ok: false,
      label: "Прямой P2P заблокирован мобильным NAT (CGNAT) — нужен TURN-ретранслятор или локальный Wi-Fi",
    };
  }
  return { code: "connecting", ok: true, label: "Установка P2P-соединения (ICE)..." };
}

export function buildSafeBugReport(trustGuard, rawDiag = {}, shortSummary = "") {
  if (!trustGuard || typeof trustGuard.sanitizeDiagnostics !== "function") {
    throw new Error("FrontierV57TrustGuard is required");
  }
  const cleanDiag = trustGuard.sanitizeDiagnostics(rawDiag);
  const cleanNote = String(shortSummary || "")
    .replace(/Bearer\s+[A-Za-z0-9._\-]+/gi, "Bearer [REDACTED]")
    .replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, "[IP_REDACTED]")
    .slice(0, 240);
  return {
    schema: "frontierdoc.selftest.v57",
    diagnostics: cleanDiag,
    summary: cleanNote,
  };
}
