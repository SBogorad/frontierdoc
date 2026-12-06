/* FrontierDoc v66.4.1 — компактный UI-пакет карточки документа («Архимед»).
 *
 * Содержит:
 * 1. Рабочее гипертекст-представление карточки документа и панель файловых действий
 *    (работает с сервером и полностью офлайн в Android APK):
 *    - «Экспорт в Word (.docx)» — встроенный генератор валидного OOXML .docx (Stored ZIP);
 *    - «Импорт из Word (.docx)» — <input type="file" accept=".docx,.txt"> с живым запуском
 *      «честной сверки» (3 явных действия: отказ / замена / видимый флажок о различии);
 *    - «Экспорт в PDF» — неизменяемый печатный вид (%PDF-1.4 без внешних библиотек);
 *    - «Экспорт ЭЦП (.sig.json)» — канонический пакет откреплённой подписи человека (МЧД-003)
 *      с жёстким запретом SIGNATORY_NOT_HUMAN для ИИ-агентов.
 * 2. Блок навигации по связям карточки: «Предшествующие / Связанные / Последующие документы»
 *    с переключением активной карточки и честной блокировкой при обрыве графа (CHAIN_ISOLATED).
 * 3. Перетаскивание (drag-and-drop) документа в раздел «Исполнение» для десктопа (> 520 px);
 *    на мобильной ширине 390-412 px основным путём остаётся кнопка «Направить в «Исполнение»».
 *
 * Строго minimalist-ui / DESIGN.md, STATIC_ONLY, 0 CDN, 0 плавающих кнопок, 0 градиентов, 0 теней,
 * только безопасный DOM API (document.createElement + textContent), Clean-Room MIT.
 * Не изменяет Слой I (ADR-001), замороженные гейты (ADR-007), app.html и sw.js.
 */
(function () {
  "use strict";

  var VERSION = "66.4.1";
  var DESKTOP_DND_MIN_WIDTH = 521;

  /* ---------- Встроенные демо-документы (офлайн-режим APK и стартовый граф связей) ---------- */
  function createInitialStore() {
    return {
      activeUuid: "doc-v651-directive-042",
      history: [],
      actor: { id: "human-lead-01", kind: "human", role: "Руководитель подразделения", mandate_id: "MCHD-003-2026-0142" },
      pendingImport: null,
      statusMessage: "",
      statusTone: "neutral",
      executionQueue: ["doc-v651-order-043"],
      documents: {
        "doc-v651-base-010": {
          uuid: "doc-v651-base-010",
          number: "ПР-2026/010",
          title: "Приказ о регламенте сменного планирования",
          group: "ORGANIZATIONAL",
          group_label: "Организационно-распорядительные",
          kind: "decree",
          kind_label: "Приказ",
          lifecycle_status: "signed",
          mutable: false,
          registrable: true,
          agent_processing_allowed: false,
          stream: "initiative",
          commit_sha: "c91f4a02e7b1",
          updated_at: "2026-11-20T09:15:00Z",
          author: "Дирекция по управлению процессами",
          divergence_flag: false,
          divergence_summary: "",
          sections: [
            {
              id: "sec-scope",
              heading: "1. Область применения",
              paragraphs: [
                { text: "Настоящий приказ устанавливает единый порядок формирования сменных заданий и контроля сроков исполнения." }
              ]
            },
            {
              id: "sec-control",
              heading: "2. Контроль и неизменяемость",
              paragraphs: [
                { text: "Подписанный приказ переходит в неизменяемый контур. Внесение изменений допускается только новым распорядительным документом." }
              ]
            }
          ],
          relations: {
            preceding: [],
            related: [],
            following: [
              { uuid: "doc-v651-directive-042", number: "РП-2026/042", title: "Распоряжение о графике технологических окон", accessible: true }
            ]
          }
        },
        "doc-v651-directive-042": {
          uuid: "doc-v651-directive-042",
          number: "РП-2026/042",
          title: "Распоряжение о графике технологических окон",
          group: "ORGANIZATIONAL",
          group_label: "Организационно-распорядительные",
          kind: "directive",
          kind_label: "Распоряжение",
          lifecycle_status: "draft",
          mutable: true,
          registrable: true,
          agent_processing_allowed: true,
          stream: "initiative",
          commit_sha: "a48d9e31f20c",
          updated_at: "2026-11-29T10:30:00Z",
          author: "Оперативный отдел",
          divergence_flag: false,
          divergence_summary: "",
          sections: [
            {
              id: "sec-basis",
              heading: "1. Основание и цель",
              paragraphs: [
                {
                  text: "Утвердить сводный график технологических окон на декабрь 2026 года с учётом требований базового приказа.",
                  refUuid: "doc-v651-base-010",
                  refLabel: "Приказ ПР-2026/010"
                }
              ]
            },
            {
              id: "sec-tasks",
              heading: "2. Поручения исполнителям",
              paragraphs: [
                {
                  text: "Дежурным сменам подготовить карточки готовности ресурсов за 24 часа до начала работ.",
                  refUuid: "doc-v651-order-043",
                  refLabel: "Поручение ПОР-2026/043"
                },
                {
                  text: "Сверка внешних правок из Word выполняется строго в режиме ручного подтверждения без тихой подмены текста."
                }
              ]
            },
            {
              id: "sec-audit",
              heading: "3. Юридическая значимость",
              paragraphs: [
                {
                  text: "Право подписания ЭЦП закреплено исключительно за уполномоченным человеком по машиночитаемой доверенности МЧД-003."
                }
              ]
            }
          ],
          relations: {
            preceding: [
              { uuid: "doc-v651-base-010", number: "ПР-2026/010", title: "Приказ о регламенте сменного планирования", accessible: true },
              { uuid: "doc-v651-restricted-001", number: "СЛУЖ-2026/001", title: "Закрытая служебная записка (родительский контур)", accessible: false, access_mode: "ISOLATE_CURRENT" }
            ],
            related: [
              { uuid: "doc-v651-tech-019", number: "ТЗ-2026/019", title: "Техническое задание на диагностику узла Б", accessible: true }
            ],
            following: [
              { uuid: "doc-v651-order-043", number: "ПОР-2026/043", title: "Поручение дежурной смене на проверку готовности", accessible: true }
            ]
          }
        },
        "doc-v651-tech-019": {
          uuid: "doc-v651-tech-019",
          number: "ТЗ-2026/019",
          title: "Техническое задание на диагностику узла Б",
          group: "TECHNICAL",
          group_label: "Производственно-технические",
          kind: "tech_spec",
          kind_label: "Техническое задание",
          lifecycle_status: "rework",
          mutable: true,
          registrable: false,
          agent_processing_allowed: true,
          stream: "initiative",
          commit_sha: "b72e110c44ad",
          updated_at: "2026-11-28T16:40:00Z",
          author: "Техническая служба",
          divergence_flag: false,
          divergence_summary: "",
          sections: [
            {
              id: "sec-tech-1",
              heading: "1. Требования к диагностике",
              paragraphs: [
                { text: "Выполнить проверку контрольных датчиков и зафиксировать журнал измерений в неизменяемом виде." }
              ]
            }
          ],
          relations: {
            preceding: [],
            related: [
              { uuid: "doc-v651-directive-042", number: "РП-2026/042", title: "Распоряжение о графике технологических окон", accessible: true }
            ],
            following: []
          }
        },
        "doc-v651-order-043": {
          uuid: "doc-v651-order-043",
          number: "ПОР-2026/043",
          title: "Поручение дежурной смене на проверку готовности",
          group: "ORGANIZATIONAL",
          group_label: "Информационно-справочные",
          kind: "order",
          kind_label: "Поручение",
          lifecycle_status: "in_execution",
          mutable: false,
          registrable: false,
          agent_processing_allowed: true,
          stream: "execution",
          commit_sha: "e30a8b94d11f",
          updated_at: "2026-11-29T11:05:00Z",
          author: "Оперативный отдел",
          divergence_flag: false,
          divergence_summary: "",
          sections: [
            {
              id: "sec-ord-1",
              heading: "1. Состав работ",
              paragraphs: [
                {
                  text: "Подтвердить комплектность бригады и наличие резервного инструмента до 18:00.",
                  refUuid: "doc-v651-directive-042",
                  refLabel: "Распоряжение РП-2026/042"
                }
              ]
            }
          ],
          relations: {
            preceding: [
              { uuid: "doc-v651-directive-042", number: "РП-2026/042", title: "Распоряжение о графике технологических окон", accessible: true }
            ],
            related: [],
            following: []
          }
        }
      }
    };
  }

  /* ---------- Утилиты кодирования, CRC-32, SHA-256 (чистый JS, 0 внешних зависимостей) ---------- */
  function utf8Encode(str) {
    if (typeof TextEncoder !== "undefined") {
      return new TextEncoder().encode(String(str));
    }
    var out = [];
    var s = String(str);
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c < 0x80) {
        out.push(c);
      } else if (c < 0x800) {
        out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
      } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
        var c2 = s.charCodeAt(++i);
        var cp = 0x10000 + (((c & 0x3ff) << 10) | (c2 & 0x3ff));
        out.push(
          0xf0 | (cp >> 18),
          0x80 | ((cp >> 12) & 0x3f),
          0x80 | ((cp >> 6) & 0x3f),
          0x80 | (cp & 0x3f)
        );
      } else {
        out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
      }
    }
    return new Uint8Array(out);
  }

  function utf8Decode(bytes) {
    if (typeof TextDecoder !== "undefined") {
      return new TextDecoder("utf-8").decode(bytes);
    }
    var out = "";
    var i = 0;
    while (i < bytes.length) {
      var b1 = bytes[i++];
      if (b1 < 0x80) out += String.fromCharCode(b1);
      else if (b1 < 0xe0) out += String.fromCharCode(((b1 & 0x1f) << 6) | (bytes[i++] & 0x3f));
      else if (b1 < 0xf0) out += String.fromCharCode(((b1 & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
      else {
        var cp = (((b1 & 0x07) << 18) | ((bytes[i++] & 0x3f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f)) - 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      }
    }
    return out;
  }

  var CRC32_TABLE = (function () {
    var table = new Uint32Array(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[n] = c >>> 0;
    }
    return table;
  })();

  function crc32(bytes) {
    var c = 0xffffffff;
    for (var i = 0; i < bytes.length; i++) {
      c = CRC32_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
    }
    return (c ^ 0xffffffff) >>> 0;
  }

  /* Чистый синхронный SHA-256 (работает в офлайн APK, file:// и Node без WebCrypto) */
  function sha256Hex(input) {
    var msg = typeof input === "string" ? utf8Encode(input) : new Uint8Array(input);
    var K = [
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ];
    var H = [
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ];
    var bitLen = msg.length * 8;
    var padLen = ((msg.length + 9 + 63) & ~63);
    var buf = new Uint8Array(padLen);
    buf.set(msg);
    buf[msg.length] = 0x80;
    var dv = new DataView(buf.buffer);
    dv.setUint32(padLen - 8, Math.floor(bitLen / 0x100000000), false);
    dv.setUint32(padLen - 4, bitLen >>> 0, false);

    var W = new Uint32Array(64);
    for (var off = 0; off < padLen; off += 64) {
      for (var i = 0; i < 16; i++) W[i] = dv.getUint32(off + i * 4, false);
      for (var j = 16; j < 64; j++) {
        var s0 = ((W[j - 15] >>> 7) | (W[j - 15] << 25)) ^ ((W[j - 15] >>> 18) | (W[j - 15] << 14)) ^ (W[j - 15] >>> 3);
        var s1 = ((W[j - 2] >>> 17) | (W[j - 2] << 15)) ^ ((W[j - 2] >>> 19) | (W[j - 2] << 13)) ^ (W[j - 2] >>> 10);
        W[j] = (W[j - 16] + s0 + W[j - 7] + s1) >>> 0;
      }
      var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
      for (var t = 0; t < 64; t++) {
        var S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
        var ch = (e & f) ^ ((~e) & g);
        var temp1 = (h + S1 + ch + K[t] + W[t]) >>> 0;
        var S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var temp2 = (S0 + maj) >>> 0;
        h = g; g = f; f = e; e = (d + temp1) >>> 0;
        d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
      }
      H[0] = (H[0] + a) >>> 0; H[1] = (H[1] + b) >>> 0; H[2] = (H[2] + c) >>> 0; H[3] = (H[3] + d) >>> 0;
      H[4] = (H[4] + e) >>> 0; H[5] = (H[5] + f) >>> 0; H[6] = (H[6] + g) >>> 0; H[7] = (H[7] + h) >>> 0;
    }
    var hex = "";
    for (var hi = 0; hi < 8; hi++) {
      hex += ("00000000" + H[hi].toString(16)).slice(-8);
    }
    return hex;
  }

  function escapeXml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&apos;");
  }

  function unescapeXml(str) {
    return String(str)
      .replace(/&lt;/g, "<")
      .replace(/&gt;/g, ">")
      .replace(/&quot;/g, "\"")
      .replace(/&apos;/g, "'")
      .replace(/&amp;/g, "&");
  }

  /* ---------- Сбор плоского списка абзацев карточки ---------- */
  function flattenParagraphs(doc) {
    var list = [];
    if (!doc || !Array.isArray(doc.sections)) return list;
    for (var i = 0; i < doc.sections.length; i++) {
      var sec = doc.sections[i];
      var pars = Array.isArray(sec.paragraphs) ? sec.paragraphs : [];
      for (var j = 0; j < pars.length; j++) {
        var text = typeof pars[j] === "string" ? pars[j] : String(pars[j].text || "");
        if (text.trim()) list.push({ sectionIndex: i, paragraphIndex: j, text: text.trim() });
      }
    }
    return list;
  }

  /* ---------- 1A. Генератор валидного OOXML .docx (Stored ZIP, работает офлайн в APK) ---------- */
  function buildStoredZip(entries) {
    var localParts = [];
    var centralParts = [];
    var offset = 0;

    for (var i = 0; i < entries.length; i++) {
      var nameBytes = utf8Encode(entries[i].name);
      var dataBytes = typeof entries[i].data === "string" ? utf8Encode(entries[i].data) : new Uint8Array(entries[i].data);
      var crc = crc32(dataBytes);

      var lfh = new Uint8Array(30 + nameBytes.length);
      var ldv = new DataView(lfh.buffer);
      ldv.setUint32(0, 0x04034b50, true);
      ldv.setUint16(4, 20, true);
      ldv.setUint16(6, 0x0800, true); /* UTF-8 */
      ldv.setUint16(8, 0, true); /* Stored */
      ldv.setUint16(10, 0, true);
      ldv.setUint16(12, 0x5421, true);
      ldv.setUint32(14, crc, true);
      ldv.setUint32(18, dataBytes.length, true);
      ldv.setUint32(22, dataBytes.length, true);
      ldv.setUint16(26, nameBytes.length, true);
      ldv.setUint16(28, 0, true);
      lfh.set(nameBytes, 30);

      localParts.push(lfh, dataBytes);

      var cdh = new Uint8Array(46 + nameBytes.length);
      var cdv = new DataView(cdh.buffer);
      cdv.setUint32(0, 0x02014b50, true);
      cdv.setUint16(4, 20, true);
      cdv.setUint16(6, 20, true);
      cdv.setUint16(8, 0x0800, true);
      cdv.setUint16(10, 0, true);
      cdv.setUint16(12, 0, true);
      cdv.setUint16(14, 0x5421, true);
      cdv.setUint32(16, crc, true);
      cdv.setUint32(20, dataBytes.length, true);
      cdv.setUint32(24, dataBytes.length, true);
      cdv.setUint16(28, nameBytes.length, true);
      cdv.setUint16(30, 0, true);
      cdv.setUint16(32, 0, true);
      cdv.setUint16(34, 0, true);
      cdv.setUint16(36, 0, true);
      cdv.setUint32(38, 0, true);
      cdv.setUint32(42, offset, true);
      cdh.set(nameBytes, 46);
      centralParts.push(cdh);

      offset += lfh.length + dataBytes.length;
    }

    var centralSize = 0;
    for (var c = 0; c < centralParts.length; c++) centralSize += centralParts[c].length;

    var eocd = new Uint8Array(22);
    var edv = new DataView(eocd.buffer);
    edv.setUint32(0, 0x06054b50, true);
    edv.setUint16(4, 0, true);
    edv.setUint16(6, 0, true);
    edv.setUint16(8, entries.length, true);
    edv.setUint16(10, entries.length, true);
    edv.setUint32(12, centralSize, true);
    edv.setUint32(16, offset, true);
    edv.setUint16(20, 0, true);

    var totalLen = offset + centralSize + eocd.length;
    var out = new Uint8Array(totalLen);
    var pos = 0;
    for (var lp = 0; lp < localParts.length; lp++) {
      out.set(localParts[lp], pos);
      pos += localParts[lp].length;
    }
    for (var cp = 0; cp < centralParts.length; cp++) {
      out.set(centralParts[cp], pos);
      pos += centralParts[cp].length;
    }
    out.set(eocd, pos);
    return out;
  }

  function buildDocxBytes(doc) {
    var contentTypes =
      "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
      "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
      "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
      "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
      "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
      "</Types>";

    var rels =
      "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
      "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
      "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
      "</Relationships>";

    var bodyXml = [];
    bodyXml.push("<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>" + escapeXml(doc.number + " — " + doc.title) + "</w:t></w:r></w:p>");
    bodyXml.push("<w:p><w:r><w:t>" + escapeXml("UUID: " + doc.uuid + " | Коммит: " + doc.commit_sha + " | Вид: " + doc.kind_label) + "</w:t></w:r></w:p>");

    var paragraphs = flattenParagraphs(doc);
    for (var i = 0; i < paragraphs.length; i++) {
      bodyXml.push("<w:p><w:r><w:t xml:space=\"preserve\">" + escapeXml(paragraphs[i].text) + "</w:t></w:r></w:p>");
    }

    var documentXml =
      "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
      "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
      "<w:body>" + bodyXml.join("") + "<w:sectPr/></w:body></w:document>";

    return buildStoredZip([
      { name: "[Content_Types].xml", data: contentTypes },
      { name: "_rels/.rels", data: rels },
      { name: "word/document.xml", data: documentXml }
    ]);
  }

  /* ---------- 1B. Парсер .docx / .txt для обратного импорта ---------- */
  function extractParagraphsFromDocumentXml(xmlText) {
    var res = [];
    var pRegex = /<w:p\b[^>]*>([\s\S]*?)<\/w:p>/g;
    var tRegex = /<w:t\b[^>]*>([\s\S]*?)<\/w:t>/g;
    var pMatch;
    while ((pMatch = pRegex.exec(xmlText)) !== null) {
      var chunk = pMatch[1];
      var text = "";
      var tMatch;
      tRegex.lastIndex = 0;
      while ((tMatch = tRegex.exec(chunk)) !== null) {
        text += unescapeXml(tMatch[1]);
      }
      var clean = text.trim();
      if (!clean) continue;
      if (clean.indexOf("UUID: ") === 0 && clean.indexOf("Коммит:") !== -1) continue;
      res.push(clean);
    }
    return res;
  }

  function inflateRawCompat(compressedBytes, customInflater) {
    if (typeof customInflater === "function") {
      return Promise.resolve(customInflater(compressedBytes));
    }
    if (typeof DecompressionStream === "function") {
      var ds = new DecompressionStream("deflate-raw");
      var writer = ds.writable.getWriter();
      writer.write(compressedBytes);
      writer.close();
      return new Response(ds.readable).arrayBuffer().then(function (ab) {
        return new Uint8Array(ab);
      });
    }
    return Promise.reject(new Error("DEFLATE_NOT_SUPPORTED_IN_ENV"));
  }

  function parseDocxBytes(rawBytes, docTitlePrefix, customInflater) {
    var bytes = rawBytes instanceof Uint8Array ? rawBytes : new Uint8Array(rawBytes);
    var dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    var pos = 0;

    function scanNext() {
      while (pos + 30 <= bytes.length) {
        var sig = dv.getUint32(pos, true);
        if (sig !== 0x04034b50) break;
        var method = dv.getUint16(pos + 8, true);
        var compSize = dv.getUint32(pos + 18, true);
        var nameLen = dv.getUint16(pos + 26, true);
        var extraLen = dv.getUint16(pos + 28, true);
        var nameStart = pos + 30;
        var name = utf8Decode(bytes.subarray(nameStart, nameStart + nameLen));
        var dataStart = nameStart + nameLen + extraLen;
        var dataEnd = dataStart + compSize;

        if (name === "word/document.xml") {
          var slice = bytes.subarray(dataStart, dataEnd);
          var decodePromise = method === 0
            ? Promise.resolve(slice)
            : (method === 8 ? inflateRawCompat(slice, customInflater) : Promise.reject(new Error("UNSUPPORTED_ZIP_METHOD_" + method)));
          return decodePromise.then(function (xmlBytes) {
            var xmlStr = utf8Decode(xmlBytes);
            var pars = extractParagraphsFromDocumentXml(xmlStr);
            if (pars.length > 0 && docTitlePrefix && pars[0].indexOf(docTitlePrefix) === 0) {
              pars = pars.slice(1);
            }
            return pars.map(function (t) { return { text: t }; });
          });
        }
        pos = dataEnd;
      }
      return Promise.reject(new Error("WORD_DOCUMENT_XML_NOT_FOUND"));
    }

    return scanNext();
  }

  function parsePlainText(text) {
    return String(text || "")
      .replace(/\r\n/g, "\n")
      .split(/\n+/)
      .map(function (line) { return line.trim(); })
      .filter(Boolean)
      .map(function (t) { return { text: t }; });
  }

  /* ---------- Честная сверка (интеграция с FrontierLayer2V65 + автономный fallback) ---------- */
  function reconcileParagraphs(originalPars, importedPars, userChoice) {
    if (typeof window !== "undefined" && window.FrontierLayer2V65 && typeof window.FrontierLayer2V65.reconcileImport === "function") {
      return window.FrontierLayer2V65.reconcileImport(originalPars, importedPars, userChoice);
    }
    var orig = Array.isArray(originalPars) ? originalPars : [];
    var imp = Array.isArray(importedPars) ? importedPars : [];
    var maxLen = Math.max(orig.length, imp.length);
    var diffs = [];
    for (var i = 0; i < maxLen; i++) {
      var oText = orig[i] ? String(orig[i].text || "") : "";
      var iText = imp[i] ? String(imp[i].text || "") : "";
      if (oText !== iText) {
        diffs.push({ index: i, original: oText, imported: iText });
      }
    }
    if (diffs.length === 0) {
      return { ok: true, status: "NO_CHANGES", diffs: [], divergence_flag: false };
    }
    if (!userChoice) {
      return {
        ok: true,
        status: "NEEDS_CHOICE",
        diffs: diffs,
        choices: ["REJECT_IMPORT", "REPLACE_WORKING_COPY", "MARK_DIVERGENCE"],
        silent_autofix_allowed: false
      };
    }
    if (userChoice === "REJECT_IMPORT") {
      return { ok: true, status: "REJECTED", diffs: diffs, divergence_flag: false };
    }
    if (userChoice === "REPLACE_WORKING_COPY") {
      return { ok: true, status: "REPLACED", diffs: diffs, divergence_flag: false };
    }
    if (userChoice === "MARK_DIVERGENCE") {
      return { ok: true, status: "MARKED_DIVERGENT", diffs: diffs, divergence_flag: true };
    }
    return { ok: false, code: "INVALID_RECONCILE_CHOICE" };
  }

  /* ---------- 1C. Генератор неизменяемого PDF 1.4 (офлайн APK, 0 внешних библиотек) ---------- */
  var TRANSLIT_MAP = {
    "А": "A", "Б": "B", "В": "V", "Г": "G", "Д": "D", "Е": "E", "Ё": "Yo", "Ж": "Zh", "З": "Z",
    "И": "I", "Й": "Y", "К": "K", "Л": "L", "М": "M", "Н": "N", "О": "O", "П": "P", "Р": "R",
    "С": "S", "Т": "T", "У": "U", "Ф": "F", "Х": "Kh", "Ц": "Ts", "Ч": "Ch", "Ш": "Sh", "Щ": "Shch",
    "Ъ": "", "Ы": "Y", "Ь": "", "Э": "E", "Ю": "Yu", "Я": "Ya",
    "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z",
    "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
    "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
    "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya", "—": "-", "«": "\"", "»": "\"", "№": "No."
  };

  function toPdfAscii(str) {
    var out = "";
    var s = String(str || "");
    for (var i = 0; i < s.length; i++) {
      var ch = s[i];
      if (Object.prototype.hasOwnProperty.call(TRANSLIT_MAP, ch)) out += TRANSLIT_MAP[ch];
      else if (ch.charCodeAt(0) >= 32 && ch.charCodeAt(0) <= 126) out += ch;
      else out += " ";
    }
    return out.replace(/\\/g, "\\\\").replace(/\(/g, "\\(").replace(/\)/g, "\\)");
  }

  function wrapLine(text, maxChars) {
    var words = String(text).split(/\s+/);
    var lines = [];
    var cur = "";
    for (var i = 0; i < words.length; i++) {
      var w = words[i];
      if (!cur) cur = w;
      else if (cur.length + 1 + w.length <= maxChars) cur += " " + w;
      else { lines.push(cur); cur = w; }
    }
    if (cur) lines.push(cur);
    return lines;
  }

  function buildImmutablePdfBytes(doc) {
    var lines = [];
    lines.push("FRONTIERDOC IMMUTABLE PRINT VIEW (v" + VERSION + ")");
    lines.push("Document: " + toPdfAscii(doc.number + " - " + doc.title));
    lines.push("UUID: " + toPdfAscii(doc.uuid) + " | Commit: " + toPdfAscii(doc.commit_sha));
    lines.push("Status: " + toPdfAscii(doc.lifecycle_status) + " | Mutable: " + (doc.mutable ? "yes" : "no"));
    lines.push("Author: " + toPdfAscii(doc.author) + " | Updated: " + toPdfAscii(doc.updated_at));
    lines.push("------------------------------------------------------------------------");
    var secs = Array.isArray(doc.sections) ? doc.sections : [];
    for (var i = 0; i < secs.length; i++) {
      lines.push(toPdfAscii(secs[i].heading));
      var pars = Array.isArray(secs[i].paragraphs) ? secs[i].paragraphs : [];
      for (var j = 0; j < pars.length; j++) {
        var wrapped = wrapLine(toPdfAscii(pars[j].text), 78);
        for (var k = 0; k < wrapped.length; k++) lines.push("  " + wrapped[k]);
      }
      lines.push("");
    }
    if (doc.divergence_flag) {
      lines.push("[DIVERGENCE FLAG] External Word import differs from working copy.");
    }

    var streamLines = ["BT", "/F1 10 Tf", "48 780 Td", "14 TL"];
    for (var li = 0; li < lines.length && li < 48; li++) {
      streamLines.push("(" + lines[li] + ") Tj T*");
    }
    streamLines.push("ET");
    var streamBody = streamLines.join("\n");

    var objs = [
      "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
      "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
      "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n",
      "4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n",
      "5 0 obj\n<< /Length " + streamBody.length + " >>\nstream\n" + streamBody + "\nendstream\nendobj\n"
    ];

    var pdf = "%PDF-1.4\n";
    var offsets = [0];
    for (var oi = 0; oi < objs.length; oi++) {
      offsets.push(pdf.length);
      pdf += objs[oi];
    }
    var xrefPos = pdf.length;
    pdf += "xref\n0 " + (objs.length + 1) + "\n";
    pdf += "0000000000 65535 f \n";
    for (var xi = 1; xi < offsets.length; xi++) {
      pdf += ("0000000000" + offsets[xi]).slice(-10) + " 00000 n \n";
    }
    pdf += "trailer\n<< /Size " + (objs.length + 1) + " /Root 1 0 R >>\n";
    pdf += "startxref\n" + xrefPos + "\n%%EOF\n";
    return utf8Encode(pdf);
  }

  /* ---------- 1D. Генератор ЭЦП (.sig.json) с инвариантом SIGNATORY_NOT_HUMAN ---------- */
  function buildSignatureBundle(doc, actor, nowIso) {
    if (!actor || actor.kind !== "human") {
      return {
        ok: false,
        code: "SIGNATORY_NOT_HUMAN",
        message: "Экспорт ЭЦП заблокирован: подписывать документ может только человек с МЧД-003 (SIGNATORY_NOT_HUMAN)."
      };
    }
    var canonicalPayload = JSON.stringify({
      uuid: doc.uuid,
      number: doc.number,
      title: doc.title,
      commit_sha: doc.commit_sha,
      paragraphs: flattenParagraphs(doc).map(function (p) { return p.text; })
    });
    var digest = sha256Hex(canonicalPayload);
    var bundle = {
      schema: "frontierdoc.sig.v1",
      doc_uuid: doc.uuid,
      doc_number: doc.number,
      commit_sha: doc.commit_sha,
      payload_sha256: digest,
      signatory_kind: "human_mchd003",
      signer_id: actor.id,
      signer_role: actor.role,
      mandate_id: actor.mandate_id || "MCHD-003",
      signed_at_utc: nowIso || new Date().toISOString(),
      immutable_snapshot: true,
      divergence_flag_at_sign: Boolean(doc.divergence_flag)
    };
    return { ok: true, bundle: bundle, json: JSON.stringify(bundle, null, 2) };
  }

  /* ---------- Навигация по связям и перевод в «Исполнение» ---------- */
  function openRelatedDocument(store, targetUuid, relMeta) {
    if (relMeta && (relMeta.accessible === false || relMeta.access_mode === "ISOLATE_CURRENT")) {
      return {
        ok: false,
        code: "CHAIN_ISOLATED",
        message: "Переход заблокирован графом доверенностей: доступ ограничен текущим поручением (CHAIN_ISOLATED)."
      };
    }
    if (!store.documents[targetUuid]) {
      return { ok: false, code: "DOCUMENT_NOT_FOUND", message: "Связанный документ не найден в локальном снимке." };
    }
    if (store.activeUuid !== targetUuid) {
      store.history.push(store.activeUuid);
      store.activeUuid = targetUuid;
      store.pendingImport = null;
    }
    return { ok: true, activeUuid: store.activeUuid };
  }

  function moveToExecution(store, docUuid) {
    var doc = store.documents[docUuid];
    if (!doc) return { ok: false, code: "DOCUMENT_NOT_FOUND" };
    doc.stream = "execution";
    if (store.executionQueue.indexOf(docUuid) === -1) {
      store.executionQueue.push(docUuid);
    }
    return { ok: true, doc_uuid: docUuid, stream: "execution" };
  }

  function moveBackToInitiative(store, docUuid) {
    var doc = store.documents[docUuid];
    if (!doc) return { ok: false, code: "DOCUMENT_NOT_FOUND" };
    doc.stream = "initiative";
    store.executionQueue = store.executionQueue.filter(function (id) { return id !== docUuid; });
    return { ok: true, doc_uuid: docUuid, stream: "initiative" };
  }

  function isDesktopDragEnabled(viewportWidth) {
    var w = typeof viewportWidth === "number"
      ? viewportWidth
      : (typeof window !== "undefined" && window.innerWidth ? window.innerWidth : 1024);
    return w >= DESKTOP_DND_MIN_WIDTH;
  }

  /* ---------- Скачивание файла (офлайн Blob + опциональный серверный путь) ---------- */
  function triggerBrowserDownload(bytesOrString, mimeType, fileName) {
    if (typeof document === "undefined" || typeof Blob === "undefined" || typeof URL === "undefined") {
      return false;
    }
    var blob = new Blob([bytesOrString], { type: mimeType });
    var url = URL.createObjectURL(blob);
    var a = document.createElement("a");
    a.href = url;
    a.download = fileName;
    a.style.display = "none";
    document.body.appendChild(a);
    a.click();
    setTimeout(function () {
      if (a.parentNode) a.parentNode.removeChild(a);
      URL.revokeObjectURL(url);
    }, 100);
    return true;
  }

  /* ---------- Безопасные DOM-конструкторы (0 сырых HTML-вставок) ---------- */
  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function clearChildren(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }


  /* ---------- v66.4.1: Полнотекстовая читалка документов из /api/state (онлайн + офлайн APK) ---------- */
  var STATUS_LABELS_RU = {
    broadcasted: "Разослан",
    quarantined: "В карантине",
    acknowledged: "Согласован",
    disputed: "На доработке",
    revoked: "Отозван",
    draft: "Черновик",
    signed: "Подписан",
    rework: "На доработке",
    in_execution: "В исполнении",
    legal_hold: "Юридическая заморозка"
  };

  var EVENT_LABELS_RU = {
    DISPATCH_BROADCASTED: "Документ проверен и разослан",
    DISPATCH_QUARANTINED: "Документ направлен в карантин",
    PROVINCE_RECEIPT: "Получено подтверждение адресата",
    ACK_LOCAL: "Локальное согласование (офлайн)",
    DOC_REVOKED: "Документ отозван",
    LEGAL_HOLD_SET: "Установлена юридическая заморозка"
  };

  /* Канонические полные тексты для 5 базовых документов офлайн-снимка (когда body_text отсутствует в JSON) */
  var CANONICAL_DOCUMENT_TEXTS = {
    "DIR-UIC406-709-A": [
      {
        id: "sec-basis",
        heading: "1. Основание и предмет указа",
        paragraphs: [
          { text: "По Высочайшему повелению о достройке линейных кораблей Балтийского флота к летней навигации 1721 года предписывается обеспечить своевременный отпуск корабельного леса и парусного полотна на Санкт-Петербургскую Адмиралтейскую верфь." }
        ]
      },
      {
        id: "sec-order",
        heading: "2. Распорядительная часть",
        paragraphs: [
          { text: "Камер-коллегии и профильным интендантским службам отпустить 1 200 дубовых кряжей первой статьи и 800 трубок парусного полотна вышневолоцких мануфактур на общую сумму 14 500 рублей 50 копеек." },
          { text: "Отпуск материалов, обмер и приёмку качества осуществлять под непосредственным надзором корабельного мастера с фиксацией расписок в приходно-расходной книге." }
        ]
      },
      {
        id: "sec-logistics",
        heading: "3. Маршрут и контрольные сроки",
        paragraphs: [
          { text: "Транспортный коридор поставки: Санкт-Петербург — Вышний Волочек — Адмиралтейская верфь (загрузка коридора 70%, расчётный интервал отправок 6 ч). Срок квитирования адресатами — 12 часов; срок архивного хранения — 15 лет." }
        ]
      }
    ],
    "CIM-RID-709-B": [
      {
        id: "sec-basis",
        heading: "1. Предмет доношения Берг-коллегии",
        paragraphs: [
          { text: "Настоящим доношением Берг-коллегия уведомляет о сформированной партии казённого уральского железа и пушечной меди с Невьянских заводов во исполнение базового указа DIR-UIC406-709-A." }
        ]
      },
      {
        id: "sec-cargo",
        heading: "2. Номенклатура, объём и расчёт",
        paragraphs: [
          { text: "К отправке на Сестрорецкие заводы для отливки орудий подготовлено 5 000 пуд кричного железа и 1 200 пуд чистой меди. Расчётная нагрузка партии соответствует нормативу (индекс 210, опасный груз не заявлен)." },
          { text: "Финансовый расчёт по приёмным ведомостям составляет 8 900 рублей за вычетом десятинной пошлины. Срок подтверждения приёмки — 8 часов; срок хранения — 10 лет." }
        ]
      }
    ],
    "IRS-30301-709-C": [
      {
        id: "sec-audit",
        heading: "1. Итоги ревизии Камер-коллегии",
        paragraphs: [
          { text: "Сводная ведомость составлена по итогам проверки казённых сборов и расчётов по Сибирской губернии за 1721 год на основании счётных книг Тобольской и Иркутской канцелярий." }
        ]
      },
      {
        id: "sec-finance",
        heading: "2. Финансовые показатели и взыскание недоимки",
        paragraphs: [
          { text: "Подтверждённая сумма сборов к зачёту составляет 64 300 рублей 20 копеек, что находится в пределах установленного договорного лимита 70 000 рублей." },
          { text: "Выявленная при сверке недоимка в размере 420 рублей полностью взыскана с ответственных канцеляристов; акт ревизии направлен на квитирование уполномоченным адресатам (SLA 24 часа)." }
        ]
      }
    ],
    "DIR-UIC406-AI-BLOCKED": [
      {
        id: "sec-proto",
        heading: "1. Содержание проекта протокола",
        paragraphs: [
          { text: "Проект протокола присутствия Правительствующего Сената об освидетельствовании ладожских каналов и плотин комиссией инженерных офицеров при полном кворуме сенаторов." },
          { text: "На проезд и содержание комиссии по маршруту Санкт-Петербург — Ладога — Шлиссельбург предусмотрено 1 500 рублей." }
        ]
      },
      {
        id: "sec-block",
        heading: "2. Причина помещения в карантин",
        paragraphs: [
          { text: "Документ подготовлен канцелярским помощником (ИИ) и автоматически остановлен до ручного рассмотрения: автономная рассылка без личной визы генерал-прокурора запрещена правилами допуска." }
        ]
      }
    ],
    "DIR-UIC406-QUARANTINE": [
      {
        id: "sec-request",
        heading: "1. Текст прошения об отпуске",
        paragraphs: [
          { text: "Прошение обер-секретаря канцелярии о предоставлении отпуска с отбытием в родовое имение сроком на 30 дней с передачей текущих дел, печатей и производств временному исправляющему должность." },
          { text: "Перед направлением выполнена проверка пересечений с графиком заседаний Сената по маршруту Санкт-Петербург — родовое имение." }
        ]
      },
      {
        id: "sec-quarantine",
        heading: "2. Причина помещения в карантин",
        paragraphs: [
          { text: "Финансовая оценка распорядительного документа указана как 0 рублей, что требует подтверждения по правилам стоимостной валидации перед рассылкой." }
        ]
      }
    ]
  };

  function formatRubles(amount) {
    var num = Number(amount);
    if (!isFinite(num)) return "0 ₽";
    var s = String(Math.round(num));
    var out = "";
    var cnt = 0;
    for (var i = s.length - 1; i >= 0; i--) {
      if (cnt > 0 && cnt % 3 === 0) out = " " + out;
      out = s[i] + out;
      cnt++;
    }
    return out + " ₽";
  }

  function formatTimestampIso(ms) {
    if (!ms || !isFinite(Number(ms))) return "—";
    try {
      return new Date(Number(ms)).toISOString().slice(0, 16).replace("T", " ") + " UTC";
    } catch (_) {
      return "—";
    }
  }

  function humanStatusLabel(status) {
    var key = String(status || "draft").toLowerCase();
    return Object.prototype.hasOwnProperty.call(STATUS_LABELS_RU, key) ? STATUS_LABELS_RU[key] : String(status || "draft");
  }

  function humanEventLabel(evName) {
    var key = String(evName || "");
    return Object.prototype.hasOwnProperty.call(EVENT_LABELS_RU, key) ? EVENT_LABELS_RU[key] : key;
  }

  function buildSectionsFromRawDoc(rawDoc) {
    var bodyText = String(rawDoc.body_text || rawDoc.body || rawDoc.content || rawDoc.text || "").trim();
    if (bodyText) {
      var userPars = parsePlainText(bodyText);
      if (userPars.length > 0) {
        return [{
          id: "sec-body",
          heading: "1. Полный текст документа",
          paragraphs: userPars
        }];
      }
    }
    if (rawDoc.doc_id && Object.prototype.hasOwnProperty.call(CANONICAL_DOCUMENT_TEXTS, rawDoc.doc_id)) {
      return JSON.parse(JSON.stringify(CANONICAL_DOCUMENT_TEXTS[rawDoc.doc_id]));
    }
    var sections = [];
    var mainPars = [];
    if (rawDoc.title) {
      mainPars.push({ text: String(rawDoc.title) });
    }
    var payload = rawDoc.payload && typeof rawDoc.payload === "object" ? rawDoc.payload : null;
    if (payload) {
      var details = [];
      if (payload.corridor) details.push("Маршрут / коридор: " + payload.corridor);
      if (payload.cargo) details.push("Груз / предмет: " + payload.cargo);
      if (payload.period) details.push("Период: " + payload.period);
      if (payload.contract_max !== undefined && payload.contract_max !== null) details.push("Лимит договора: " + formatRubles(payload.contract_max));
      if (payload.util_pct !== undefined && payload.util_pct !== null) details.push("Загрузка: " + payload.util_pct + "%");
      if (payload.headway_min !== undefined && payload.headway_min !== null) details.push("Интервал: " + payload.headway_min + " мин");
      if (details.length > 0) {
        mainPars.push({ text: details.join(" • ") + "." });
      }
    }
    sections.push({
      id: "sec-main",
      heading: "1. Содержание документа",
      paragraphs: mainPars.length > 0 ? mainPars : [{ text: "Текст документа не содержит дополнительных абзацев." }]
    });
    return sections;
  }

  function appendDeliveryAndViolationSections(sections, rawDoc) {
    var deliveries = rawDoc.deliveries && typeof rawDoc.deliveries === "object" ? rawDoc.deliveries : null;
    if (deliveries) {
      var dKeys = Object.keys(deliveries);
      var reviewPars = [];
      for (var i = 0; i < dKeys.length; i++) {
        var unit = dKeys[i];
        var d = deliveries[unit] || {};
        var line = unit + " (" + humanStatusLabel(d.status || "pending_ack") + "): ";
        if (d.comment) line += d.comment;
        else if (d.agent_review) line += d.agent_review;
        else line += "ожидает подтверждения адресата.";
        reviewPars.push({ text: line });
      }
      if (reviewPars.length > 0) {
        sections.push({
          id: "sec-deliveries",
          heading: (sections.length + 1) + ". Резолюции и отметки адресатов",
          paragraphs: reviewPars
        });
      }
    }
    var violations = Array.isArray(rawDoc.violations) ? rawDoc.violations : [];
    if (violations.length > 0) {
      var vPars = violations.map(function (v) {
        var code = v.regulation_code ? "[" + v.regulation_code + "] " : "";
        var clause = v.clause ? " (" + v.clause + ")" : "";
        return { text: code + String(v.description || v.violation_type || "Нарушение правила") + clause };
      });
      sections.push({
        id: "sec-violations",
        heading: (sections.length + 1) + ". Замечания автоматической проверки",
        paragraphs: vPars
      });
    }
    return sections;
  }

  function convertStateDocumentToCard(rawDoc, allDocs, auditEvents) {
    var docId = String(rawDoc.doc_id || rawDoc.id || rawDoc.uuid || "");
    var mandate = rawDoc.mandate && typeof rawDoc.mandate === "object" ? rawDoc.mandate : {};
    var status = String(rawDoc.status || "draft");
    var isImmutable = status === "broadcasted" || status === "signed" || status === "revoked" || rawDoc.legal_hold === true;
    var receipt = rawDoc.frontier_receipt && typeof rawDoc.frontier_receipt === "object" ? rawDoc.frontier_receipt : null;
    var commitSha = receipt && receipt.signature_sha256
      ? String(receipt.signature_sha256).slice(0, 12)
      : sha256Hex(docId + "|" + String(rawDoc.title || "") + "|" + status).slice(0, 12);

    var sections = appendDeliveryAndViolationSections(buildSectionsFromRawDoc(rawDoc), rawDoc);

    var preceding = [];
    var following = [];
    var docsList = Array.isArray(allDocs) ? allDocs : [];
    if (rawDoc.parent_doc_id) {
      var parentDoc = null;
      for (var pi = 0; pi < docsList.length; pi++) {
        if (String(docsList[pi].doc_id || docsList[pi].id) === String(rawDoc.parent_doc_id)) {
          parentDoc = docsList[pi];
          break;
        }
      }
      preceding.push({
        uuid: String(rawDoc.parent_doc_id),
        number: String(rawDoc.parent_doc_id),
        title: parentDoc ? String(parentDoc.title || rawDoc.parent_doc_id) : String(rawDoc.parent_doc_id),
        accessible: Boolean(parentDoc)
      });
    }
    for (var fi = 0; fi < docsList.length; fi++) {
      var cand = docsList[fi];
      if (cand && cand.parent_doc_id && String(cand.parent_doc_id) === docId) {
        var cid = String(cand.doc_id || cand.id);
        following.push({
          uuid: cid,
          number: cid,
          title: String(cand.title || cid),
          accessible: true
        });
      }
    }

    var history = [];
    var events = Array.isArray(auditEvents) ? auditEvents : [];
    for (var ei = 0; ei < events.length; ei++) {
      var ev = events[ei];
      if (ev && String(ev.doc_id || "") === docId) {
        history.push({
          seq: ev.seq,
          event: humanEventLabel(ev.event),
          raw_event: String(ev.event || ""),
          actor: String(ev.actor || "Система"),
          ts_label: formatTimestampIso(ev.ts_ms),
          hash_short: String(ev.hash_short || "")
        });
      }
    }

    var kindLabel = "Распорядительный документ";
    if (rawDoc.payload && rawDoc.payload.type === "cim_consignment") kindLabel = "Доношение / Накладная";
    else if (rawDoc.payload && rawDoc.payload.type === "irs_settlement") kindLabel = "Сводная ведомость";
    else if (rawDoc.payload && rawDoc.payload.type === "cui_capacity") kindLabel = "Указ / Протокол";

    return {
      uuid: docId,
      number: docId,
      title: String(rawDoc.title || docId),
      group: "REGISTRY",
      group_label: "Реестр документов",
      kind: (rawDoc.payload && rawDoc.payload.type) || "document",
      kind_label: kindLabel,
      lifecycle_status: status,
      status_label: humanStatusLabel(status),
      mutable: !isImmutable,
      registrable: true,
      agent_processing_allowed: mandate.actor_kind !== "ai_agent" && rawDoc.legal_hold !== true,
      stream: status === "broadcasted" ? "execution" : "initiative",
      commit_sha: commitSha,
      updated_at: rawDoc.created_at_ms ? new Date(Number(rawDoc.created_at_ms)).toISOString() : "2026-12-05T00:00:00Z",
      author: String(mandate.signer_name || rawDoc.signer || "Уполномоченный сотрудник"),
      author_unit: String(mandate.home_unit || rawDoc.home_unit || ""),
      mandate_id: String(mandate.mandate_id || ""),
      amount_rub: typeof rawDoc.amount_sesterces === "number" ? rawDoc.amount_sesterces : (typeof rawDoc.amount === "number" ? rawDoc.amount : null),
      quorum_met: rawDoc.quorum_met === true,
      legal_hold: rawDoc.legal_hold === true,
      divergence_flag: false,
      divergence_summary: "",
      sections: sections,
      audit_history: history,
      relations: {
        preceding: preceding,
        related: [],
        following: following
      },
      source_origin: "app_state"
    };
  }

  function syncFromAppState(statePayload) {
    if (!statePayload || typeof statePayload !== "object") return 0;
    var stateObj = statePayload.state && typeof statePayload.state === "object" ? statePayload.state : statePayload;
    var docs = Array.isArray(stateObj.documents) ? stateObj.documents : [];
    var events = Array.isArray(stateObj.audit_events) ? stateObj.audit_events : [];
    var count = 0;
    for (var i = 0; i < docs.length; i++) {
      var raw = docs[i];
      var docId = raw && (raw.doc_id || raw.id);
      if (!docId) continue;
      var card = convertStateDocumentToCard(raw, docs, events);
      store.documents[String(docId)] = card;
      count++;
    }
    store.syncedStateCount = count;
    return count;
  }

  function openDocumentById(docId, optionalStatePayload) {
    if (optionalStatePayload) {
      syncFromAppState(optionalStatePayload);
    }
    var key = String(docId || "").trim();
    if (!key || !store.documents[key]) {
      return { ok: false, code: "DOCUMENT_NOT_FOUND", doc_id: key };
    }
    if (store.activeUuid !== key) {
      store.history.push(store.activeUuid);
      store.activeUuid = key;
      store.pendingImport = null;
    }
    return {
      ok: true,
      activeUuid: store.activeUuid,
      doc: store.documents[key],
      paragraphCount: flattenParagraphs(store.documents[key]).length
    };
  }

  function detectSelectedDocIdFromDom() {
    if (typeof document === "undefined") return null;
    var decision = document.querySelector("main.main-decision");
    if (!decision) return null;
    var fields = decision.querySelectorAll(".doc-card .doc-field");
    for (var i = 0; i < fields.length; i++) {
      var text = String(fields[i].textContent || "");
      if (text.indexOf("Регистрационный номер") !== -1) {
        var children = fields[i].children;
        if (children && children.length >= 2) {
          var val = String(children[children.length - 1].textContent || "").trim();
          if (val) return val;
        }
        var stripped = text.replace("Регистрационный номер", "").trim();
        if (stripped) return stripped;
      }
    }
    return null;
  }

  var stateFetchInFlight = false;
  function ensureAppStateLoaded(onDone) {
    if (store.syncedStateCount > 0) {
      if (typeof onDone === "function") onDone();
      return;
    }
    if (stateFetchInFlight || typeof window === "undefined" || typeof window.fetch !== "function") return;
    stateFetchInFlight = true;
    window.fetch("/api/state", { cache: "no-store" })
      .then(function (r) { return r && r.ok ? r.json() : null; })
      .then(function (data) {
        stateFetchInFlight = false;
        if (data) {
          syncFromAppState(data);
          if (typeof onDone === "function") onDone();
        }
      })
      .catch(function () {
        stateFetchInFlight = false;
      });
  }

  /* ---------- Основной контроллер UI ---------- */
  var store = createInitialStore();

  function applyReconcileChoice(choiceId) {
    var doc = store.documents[store.activeUuid];
    if (!store.pendingImport || !doc) return { ok: false, code: "NO_PENDING_IMPORT" };

    if (choiceId === "REPLACE_WORKING_COPY" && !doc.mutable) {
      store.statusTone = "err";
      store.statusMessage = "Замена отклонена: документ уже в неизменяемом статусе (IMMUTABLE_LOCKED).";
      return { ok: false, code: "IMMUTABLE_LOCKED" };
    }

    var res = reconcileParagraphs(store.pendingImport.original, store.pendingImport.imported, choiceId);
    if (!res.ok) return res;

    if (choiceId === "REJECT_IMPORT") {
      store.pendingImport = null;
      store.statusTone = "neutral";
      store.statusMessage = "Импорт из Word отклонён. Рабочая версия документа осталась без изменений.";
    } else if (choiceId === "REPLACE_WORKING_COPY") {
      var imported = store.pendingImport.imported;
      doc.sections = [{
        id: "sec-imported",
        heading: "1. Обновлённый текст (импорт из Word)",
        paragraphs: imported.map(function (p) { return { text: p.text }; })
      }];
      doc.commit_sha = sha256Hex(doc.commit_sha + JSON.stringify(imported)).slice(0, 12);
      doc.updated_at = new Date().toISOString();
      doc.divergence_flag = false;
      doc.divergence_summary = "";
      store.pendingImport = null;
      store.statusTone = "ok";
      store.statusMessage = "Рабочая версия заменена по вашему явному подтверждению. Новый коммит: " + doc.commit_sha + ".";
    } else if (choiceId === "MARK_DIVERGENCE") {
      doc.divergence_flag = true;
      doc.divergence_summary = "Обнаружены отличия в " + res.diffs.length + " абз. (файл: " + store.pendingImport.fileName + ")";
      store.pendingImport = null;
      store.statusTone = "warn";
      store.statusMessage = "Установлен видимый флажок о различии с внешним Word-файлом. Текст карточки не подменялся.";
    }
    return res;
  }

  function handleImportBuffer(rawBytesOrText, fileName, customInflater) {
    var doc = store.documents[store.activeUuid];
    var lower = String(fileName || "").toLowerCase();
    var parsePromise;

    if (lower.slice(-5) === ".docx") {
      parsePromise = parseDocxBytes(rawBytesOrText, doc.number, customInflater);
    } else {
      var text = typeof rawBytesOrText === "string"
        ? rawBytesOrText
        : utf8Decode(rawBytesOrText instanceof Uint8Array ? rawBytesOrText : new Uint8Array(rawBytesOrText));
      parsePromise = Promise.resolve(parsePlainText(text));
    }

    return parsePromise.then(function (importedPars) {
      var origPars = flattenParagraphs(doc).map(function (p) { return { text: p.text }; });
      var check = reconcileParagraphs(origPars, importedPars, null);
      if (check.status === "NO_CHANGES") {
        store.pendingImport = null;
        store.statusTone = "ok";
        store.statusMessage = "Честная сверка (" + fileName + "): расхождений с рабочей карточкой не обнаружено.";
      } else {
        store.pendingImport = {
          fileName: fileName,
          original: origPars,
          imported: importedPars,
          diffs: check.diffs
        };
        store.statusTone = "warn";
        store.statusMessage = "Честная сверка (" + fileName + "): найдено расхождений — " + check.diffs.length + ". Выберите действие ниже.";
      }
      return check;
    }).catch(function (err) {
      store.pendingImport = null;
      store.statusTone = "err";
      store.statusMessage = "Не удалось разобрать файл " + fileName + ": " + (err && err.message ? err.message : "ошибка формата");
      return { ok: false, code: "IMPORT_PARSE_ERROR", error: err && err.message };
    });
  }

  function renderWidget(host) {
    if (!host || typeof document === "undefined") return;
    clearChildren(host);

    var doc = store.documents[store.activeUuid];
    if (!doc) return;
    var desktopDnd = isDesktopDragEnabled();

    var shell = el("section", "fd-v651-shell");
    shell.setAttribute("aria-label", "Карточка документа v66.4.1");
    shell.setAttribute("data-doc-uuid", doc.uuid);
    shell.setAttribute("data-dnd-mode", desktopDnd ? "desktop" : "mobile");

    /* Заголовок карточки */
    var header = el("div", "fd-v651-header");
    var titleWrap = el("div", "");
    titleWrap.appendChild(el("h2", "fd-v651-title", doc.number + " — " + doc.title));
    titleWrap.appendChild(el("p", "fd-v651-subtitle", "Гипертекст-карточка документа (v" + VERSION + ") • офлайн APK и серверный контур"));
    header.appendChild(titleWrap);

    var badges = el("div", "fd-v651-badges");
    badges.appendChild(el("span", "fd-v651-pill " + (doc.stream === "execution" ? "fd-v651-pill-blue" : "fd-v651-pill-neutral"),
      doc.stream === "execution" ? "Поток: Исполнение" : "Поток: Инициатива"));
    badges.appendChild(el("span", "fd-v651-pill " + (doc.mutable ? "fd-v651-pill-green" : "fd-v651-pill-neutral"),
      doc.mutable ? "Изменяемый (" + doc.lifecycle_status + ")" : "Неизменяемый (" + doc.lifecycle_status + ")"));
    badges.appendChild(el("span", "fd-v651-pill " + (doc.agent_processing_allowed ? "fd-v651-pill-green" : "fd-v651-pill-red"),
      doc.agent_processing_allowed ? "Обработка ИИ: разрешена" : "Обработка ИИ: запрещена"));
    if (doc.divergence_flag) {
      badges.appendChild(el("span", "fd-v651-pill fd-v651-pill-yellow", "Флаг различий: " + (doc.divergence_summary || "есть расхождение с Word")));
    }
    header.appendChild(badges);
    shell.appendChild(header);

    /* Панель файловых действий */
    var toolbar = el("div", "fd-v651-toolbar");

    if (store.history.length > 0) {
      var backBtn = el("button", "fd-v651-btn", "Назад");
      backBtn.type = "button";
      backBtn.addEventListener("click", function () {
        var prev = store.history.pop();
        if (prev && store.documents[prev]) {
          store.activeUuid = prev;
          store.pendingImport = null;
          renderWidget(host);
        }
      });
      toolbar.appendChild(backBtn);
    }

    var exportDocxBtn = el("button", "fd-v651-btn fd-v651-btn-primary", "Экспорт в Word (.docx)");
    exportDocxBtn.type = "button";
    exportDocxBtn.addEventListener("click", function () {
      var bytes = buildDocxBytes(doc);
      var fname = doc.uuid + ".docx";
      triggerBrowserDownload(bytes, "application/vnd.openxmlformats-officedocument.wordprocessingml.document", fname);
      store.statusTone = "ok";
      store.statusMessage = "Сформирован файл Word: " + fname + " (" + bytes.length + " Б, офлайн OOXML).";
      renderWidget(host);
    });
    toolbar.appendChild(exportDocxBtn);

    var fileLabel = el("label", "fd-v651-file-label", "Импорт из Word (.docx)");
    var fileInput = document.createElement("input");
    fileInput.type = "file";
    fileInput.accept = ".docx,.txt";
    fileInput.className = "fd-v651-file-input";
    fileInput.setAttribute("aria-label", "Импорт из Word (.docx или .txt)");
    fileInput.addEventListener("change", function (ev) {
      var file = ev.target && ev.target.files && ev.target.files[0];
      if (!file) return;
      file.arrayBuffer().then(function (ab) {
        return handleImportBuffer(new Uint8Array(ab), file.name);
      }).then(function () {
        renderWidget(host);
      });
    });
    fileLabel.appendChild(fileInput);
    toolbar.appendChild(fileLabel);

    var exportPdfBtn = el("button", "fd-v651-btn", "Экспорт в PDF");
    exportPdfBtn.type = "button";
    exportPdfBtn.addEventListener("click", function () {
      var pdfBytes = buildImmutablePdfBytes(doc);
      var fname = doc.uuid + ".pdf";
      triggerBrowserDownload(pdfBytes, "application/pdf", fname);
      store.statusTone = "ok";
      store.statusMessage = "Сформирован неизменяемый печатный вид: " + fname + " (" + pdfBytes.length + " Б).";
      renderWidget(host);
    });
    toolbar.appendChild(exportPdfBtn);

    var exportSigBtn = el("button", "fd-v651-btn", "Экспорт ЭЦП (.sig.json)");
    exportSigBtn.type = "button";
    exportSigBtn.addEventListener("click", function () {
      var sigRes = buildSignatureBundle(doc, store.actor);
      if (!sigRes.ok) {
        store.statusTone = "err";
        store.statusMessage = sigRes.message;
        renderWidget(host);
        return;
      }
      var fname = doc.uuid + ".sig.json";
      triggerBrowserDownload(sigRes.json, "application/json", fname);
      store.statusTone = "ok";
      store.statusMessage = "Экспортирован пакет ЭЦП: " + fname + " (подписант: " + store.actor.role + ", МЧД-003).";
      renderWidget(host);
    });
    toolbar.appendChild(exportSigBtn);

    /* Кнопка перевода в «Исполнение» (основной путь на мобильном 390-412 px и альтернатива на десктопе) */
    if (doc.stream !== "execution") {
      var execBtn = el("button", "fd-v651-btn", "Направить в «Исполнение»");
      execBtn.type = "button";
      execBtn.addEventListener("click", function () {
        moveToExecution(store, doc.uuid);
        store.statusTone = "ok";
        store.statusMessage = "Документ " + doc.number + " направлен в раздел «Исполнение».";
        renderWidget(host);
      });
      toolbar.appendChild(execBtn);
    }

    /* Переключатель роли для наглядной проверки SIGNATORY_NOT_HUMAN */
    var actorSwitch = el("div", "fd-v651-actor-switch");
    actorSwitch.appendChild(el("span", "", "Актор:"));
    var actorBtn = el("button", "fd-v651-btn", store.actor.kind === "human" ? "Человек (МЧД-003)" : "ИИ-агент (без ЭЦП)");
    actorBtn.type = "button";
    actorBtn.addEventListener("click", function () {
      if (store.actor.kind === "human") {
        store.actor = { id: "agent-secretary-01", kind: "agent", role: "Агент-секретарь", mandate_id: "AGENT-DELEG-01" };
      } else {
        store.actor = { id: "human-lead-01", kind: "human", role: "Руководитель подразделения", mandate_id: "MCHD-003-2026-0142" };
      }
      renderWidget(host);
    });
    actorSwitch.appendChild(actorBtn);
    toolbar.appendChild(actorSwitch);

    shell.appendChild(toolbar);

    /* Строка статуса */
    if (store.statusMessage) {
      var toneClass = store.statusTone === "ok" ? "fd-v651-status-ok"
        : (store.statusTone === "warn" ? "fd-v651-status-warn"
        : (store.statusTone === "err" ? "fd-v651-status-err" : ""));
      shell.appendChild(el("div", "fd-v651-status-bar " + toneClass, store.statusMessage));
    }

    /* Панель живой «честной сверки» после импорта Word */
    if (store.pendingImport) {
      var diffBox = el("div", "fd-v651-diff-box");
      diffBox.appendChild(el("h3", "fd-v651-diff-title", "Честная сверка импорта: " + store.pendingImport.fileName));
      var diffList = el("div", "fd-v651-diff-list");
      store.pendingImport.diffs.forEach(function (d) {
        var row = el("div", "fd-v651-diff-row");
        row.appendChild(el("div", "fd-v651-diff-old", "Было (абз. " + (d.index + 1) + "): " + (d.original || "—")));
        row.appendChild(el("div", "fd-v651-diff-new", "Стало: " + (d.imported || "—")));
        diffList.appendChild(row);
      });
      diffBox.appendChild(diffList);

      var diffActions = el("div", "fd-v651-diff-actions");
      [
        { id: "REJECT_IMPORT", label: "Отказаться от импорта", cls: "fd-v651-btn fd-v651-btn-danger" },
        { id: "REPLACE_WORKING_COPY", label: "Заменить рабочую версию", cls: "fd-v651-btn fd-v651-btn-primary" },
        { id: "MARK_DIVERGENCE", label: "Установить видимый флажок о различии", cls: "fd-v651-btn fd-v651-btn-warn" }
      ].forEach(function (act) {
        var b = el("button", act.cls, act.label);
        b.type = "button";
        b.addEventListener("click", function () {
          applyReconcileChoice(act.id);
          renderWidget(host);
        });
        diffActions.appendChild(b);
      });
      diffBox.appendChild(diffActions);
      shell.appendChild(diffBox);
    }

    /* Основная двухколоночная сетка: слева гипертекст-карточка, справа связи и зона «Исполнение» */
    var grid = el("div", "fd-v651-grid");

    /* Левая колонка: гипертекст-карточка (перетаскиваемая на десктопе) */
    var card = el("article", "fd-v651-card");
    if (desktopDnd) {
      card.setAttribute("draggable", "true");
      card.addEventListener("dragstart", function (ev) {
        card.classList.add("is-dragging");
        if (ev.dataTransfer) {
          ev.dataTransfer.setData("text/plain", doc.uuid);
          ev.dataTransfer.effectAllowed = "move";
        }
      });
      card.addEventListener("dragend", function () {
        card.classList.remove("is-dragging");
      });
    } else {
      card.setAttribute("draggable", "false");
    }

    var metaItems = [
      { label: "Номер / ID документа", val: doc.uuid, mono: true },
      { label: "Статус / Хеш коммита", val: (doc.status_label || humanStatusLabel(doc.lifecycle_status)) + " • " + doc.commit_sha, mono: true },
      { label: "Группа / Вид", val: doc.group_label + " — " + doc.kind_label },
      { label: "Автор / Подписант", val: doc.author + (doc.mandate_id ? " (" + doc.mandate_id + ")" : "") + " • " + String(doc.updated_at || "").slice(0, 10) }
    ];
    if (typeof doc.amount_rub === "number") {
      metaItems.push({ label: "Сумма документа", val: formatRubles(doc.amount_rub) });
    }
    if (doc.author_unit) {
      metaItems.push({ label: "Подразделение", val: doc.author_unit });
    }
    var metaGrid = el("div", "fd-v651-meta-grid");
    metaItems.forEach(function (m) {
      var cell = el("div", "");
      cell.appendChild(el("span", "fd-v651-meta-label", m.label));
      cell.appendChild(el("span", "fd-v651-meta-value" + (m.mono ? " fd-v651-mono" : ""), m.val));
      metaGrid.appendChild(cell);
    });
    card.appendChild(metaGrid);

    /* Оглавление разделов (гипертекст-переходы внутри карточки) */
    if (doc.sections.length > 1) {
      var toc = el("nav", "fd-v651-toc");
      toc.setAttribute("aria-label", "Оглавление документа");
      doc.sections.forEach(function (sec) {
        var anchor = el("button", "fd-v651-anchor", sec.heading);
        anchor.type = "button";
        anchor.addEventListener("click", function () {
          var target = host.querySelector("[data-section-id=\"" + sec.id + "\"]");
          if (target && typeof target.scrollIntoView === "function") {
            target.scrollIntoView({ behavior: "smooth", block: "nearest" });
          }
        });
        toc.appendChild(anchor);
      });
      card.appendChild(toc);
    }

    /* Полный читаемый текст документа (содержание) */
    var readerBody = el("div", "fd-v651-reader-body");
    readerBody.setAttribute("data-role", "doc-reader-body");
    readerBody.setAttribute("data-doc-id", doc.uuid);
    readerBody.setAttribute("data-reader-ready", "true");
    doc.sections.forEach(function (sec) {
      var secEl = el("div", "fd-v651-section");
      secEl.setAttribute("data-section-id", sec.id);
      secEl.appendChild(el("h3", "fd-v651-section-title", sec.heading));
      sec.paragraphs.forEach(function (p) {
        var pEl = el("p", "fd-v651-paragraph", p.text);
        if (p.refUuid && p.refLabel) {
          var refBtn = el("button", "fd-v651-inline-ref", "→ " + p.refLabel);
          refBtn.type = "button";
          refBtn.addEventListener("click", function () {
            var res = openRelatedDocument(store, p.refUuid);
            if (!res.ok) {
              store.statusTone = "err";
              store.statusMessage = res.message;
            } else {
              store.statusTone = "neutral";
              store.statusMessage = "Открыт связанный документ: " + p.refLabel + ".";
            }
            renderWidget(host);
          });
          pEl.appendChild(document.createTextNode(" "));
          pEl.appendChild(refBtn);
        }
        secEl.appendChild(pEl);
      });
      readerBody.appendChild(secEl);
    });
    card.appendChild(readerBody);

    /* История действий по документу */
    if (Array.isArray(doc.audit_history) && doc.audit_history.length > 0) {
      var histBox = el("div", "fd-v651-history");
      histBox.setAttribute("data-role", "doc-reader-history");
      histBox.appendChild(el("h3", "fd-v651-section-title", "История документа"));
      var histUl = el("ul", "fd-v651-history-list");
      doc.audit_history.forEach(function (ev) {
        var li = el("li", "fd-v651-history-item");
        li.appendChild(el("span", "fd-v651-mono", "#" + ev.seq));
        li.appendChild(document.createTextNode(" " + ev.event + " — " + ev.actor));
        if (ev.hash_short) {
          li.appendChild(document.createTextNode(" (" + ev.hash_short + ")"));
        }
        histUl.appendChild(li);
      });
      histBox.appendChild(histUl);
      card.appendChild(histBox);
    }

    grid.appendChild(card);

    /* Правая колонка: связи карточки + зона перетаскивания «Исполнение» */
    var side = el("aside", "");

    var relCard = el("div", "fd-v651-card fd-v651-card-muted");
    relCard.appendChild(el("h3", "fd-v651-section-title", "Связи карточки документа"));

    [
      { key: "preceding", label: "Предшествующие документы" },
      { key: "related", label: "Связанные документы" },
      { key: "following", label: "Последующие документы" }
    ].forEach(function (grp) {
      var groupEl = el("div", "fd-v651-rel-group");
      groupEl.appendChild(el("h4", "fd-v651-rel-heading", grp.label));
      var items = (doc.relations && doc.relations[grp.key]) || [];
      if (items.length === 0) {
        groupEl.appendChild(el("div", "fd-v651-subtitle", "Нет связей"));
      } else {
        var ul = el("ul", "fd-v651-rel-list");
        items.forEach(function (item) {
          var locked = item.accessible === false || item.access_mode === "ISOLATE_CURRENT";
          var li = el("li", "fd-v651-rel-item" + (locked ? " fd-v651-rel-item-locked" : ""));
          var btn = el("button", "fd-v651-anchor", item.number + " — " + item.title);
          btn.type = "button";
          btn.addEventListener("click", function () {
            var res = openRelatedDocument(store, item.uuid, item);
            if (!res.ok) {
              store.statusTone = "warn";
              store.statusMessage = res.message;
            } else {
              store.statusTone = "neutral";
              store.statusMessage = "Переход к карточке " + item.number + ".";
            }
            renderWidget(host);
          });
          li.appendChild(btn);
          if (locked) {
            li.appendChild(el("span", "fd-v651-pill fd-v651-pill-yellow", "CHAIN_ISOLATED — доступ ограничен"));
          }
          ul.appendChild(li);
        });
        groupEl.appendChild(ul);
      }
      relCard.appendChild(groupEl);
    });
    side.appendChild(relCard);

    /* Раздел «Исполнение» с приёмом drag-and-drop на десктопе */
    var dropzone = el("div", "fd-v651-dropzone");
    dropzone.setAttribute("data-drop-target", "execution");
    dropzone.appendChild(el("h3", "fd-v651-dropzone-title", "Раздел «Исполнение»"));
    dropzone.appendChild(el("p", "fd-v651-dropzone-hint fd-v651-desktop-only-hint",
      "Перетащите карточку документа сюда (десктоп) или нажмите «Направить в «Исполнение»»."));

    if (desktopDnd) {
      dropzone.addEventListener("dragover", function (ev) {
        ev.preventDefault();
        dropzone.classList.add("is-dragover");
      });
      dropzone.addEventListener("dragleave", function () {
        dropzone.classList.remove("is-dragover");
      });
      dropzone.addEventListener("drop", function (ev) {
        ev.preventDefault();
        dropzone.classList.remove("is-dragover");
        var droppedUuid = ev.dataTransfer ? ev.dataTransfer.getData("text/plain") : doc.uuid;
        var res = moveToExecution(store, droppedUuid || doc.uuid);
        if (res.ok) {
          var targetDoc = store.documents[res.doc_uuid];
          store.statusTone = "ok";
          store.statusMessage = "Документ " + targetDoc.number + " перенесён перетаскиванием в раздел «Исполнение».";
          renderWidget(host);
        }
      });
    }

    var execUl = el("ul", "fd-v651-exec-list");
    store.executionQueue.forEach(function (eid) {
      var edoc = store.documents[eid];
      if (!edoc) return;
      var li = el("li", "fd-v651-exec-item");
      var link = el("button", "fd-v651-anchor", edoc.number + " — " + edoc.title);
      link.type = "button";
      link.addEventListener("click", function () {
        openRelatedDocument(store, edoc.uuid);
        renderWidget(host);
      });
      li.appendChild(link);
      var retBtn = el("button", "fd-v651-btn", "Вернуть");
      retBtn.type = "button";
      retBtn.addEventListener("click", function () {
        moveBackToInitiative(store, edoc.uuid);
        store.statusTone = "neutral";
        store.statusMessage = "Документ " + edoc.number + " возвращён в «Инициативу».";
        renderWidget(host);
      });
      li.appendChild(retBtn);
      execUl.appendChild(li);
    });
    dropzone.appendChild(execUl);
    side.appendChild(dropzone);

    grid.appendChild(side);
    shell.appendChild(grid);
    host.appendChild(shell);
  }

  function mountDocCard() {
    if (typeof document === "undefined") return;
    var main = document.querySelector("main.main:not(.routes-screen)");
    if (!main) return;

    var selectedId = detectSelectedDocIdFromDom();
    if (selectedId && store.documents[selectedId] && store.activeUuid !== selectedId) {
      store.activeUuid = selectedId;
      store.pendingImport = null;
    }

    var host = document.getElementById("fd-doc-card-v651-host");
    var isDecision = main.classList && main.classList.contains("main-decision");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-doc-card-v651-host";
      if (isDecision) {
        var metaCard = main.querySelector(".doc-card");
        if (metaCard && metaCard.nextSibling) {
          main.insertBefore(host, metaCard.nextSibling);
        } else {
          main.appendChild(host);
        }
      } else {
        main.appendChild(host);
      }
      renderWidget(host);
    } else if (selectedId && store.documents[selectedId]) {
      var renderedId = host.querySelector("[data-doc-uuid]") && host.querySelector("[data-doc-uuid]").getAttribute("data-doc-uuid");
      if (renderedId !== selectedId) {
        renderWidget(host);
      }
    }

    ensureAppStateLoaded(function () {
      var sid = detectSelectedDocIdFromDom();
      if (sid && store.documents[sid]) {
        store.activeUuid = sid;
        var h = document.getElementById("fd-doc-card-v651-host");
        if (h) renderWidget(h);
      }
    });
  }

  var api = {
    version: VERSION,
    createInitialStore: createInitialStore,
    getStore: function () { return store; },
    resetStore: function () { store = createInitialStore(); return store; },
    flattenParagraphs: flattenParagraphs,
    buildDocxBytes: buildDocxBytes,
    parseDocxBytes: parseDocxBytes,
    parsePlainText: parsePlainText,
    reconcileParagraphs: reconcileParagraphs,
    buildImmutablePdfBytes: buildImmutablePdfBytes,
    buildSignatureBundle: buildSignatureBundle,
    openRelatedDocument: openRelatedDocument,
    moveToExecution: moveToExecution,
    moveBackToInitiative: moveBackToInitiative,
    isDesktopDragEnabled: isDesktopDragEnabled,
    handleImportBuffer: handleImportBuffer,
    applyReconcileChoice: applyReconcileChoice,
    renderWidget: renderWidget,
    syncFromAppState: syncFromAppState,
    convertStateDocumentToCard: convertStateDocumentToCard,
    openDocumentById: openDocumentById,
    detectSelectedDocIdFromDom: detectSelectedDocIdFromDom,
    mountDocCard: mountDocCard
  };

  if (typeof window !== "undefined") {
    window.FrontierDocCardV651 = api;
    if (typeof document !== "undefined") {
      var boot = function () {
        mountDocCard();
        if (!document.getElementById("fd-v651-observer")) {
          var marker = document.createElement("span");
          marker.id = "fd-v651-observer";
          marker.hidden = true;
          document.documentElement.appendChild(marker);
          var schedule = function () {
            if (schedule.pending) return;
            schedule.pending = true;
            (window.requestAnimationFrame || setTimeout)(function () {
              schedule.pending = false;
              mountDocCard();
            });
          };
          if (typeof MutationObserver === "function") {
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
          }
          window.addEventListener("resize", function () {
            var h = document.getElementById("fd-doc-card-v651-host");
            if (h) renderWidget(h);
          });
          document.addEventListener("click", function (ev) {
            var target = ev.target;
            var taskEl = target && typeof target.closest === "function" ? target.closest("li.task") : null;
            if (!taskEl) return;
            ensureAppStateLoaded(function () {
              mountDocCard();
            });
          });
        }
      };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }

  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
})();
