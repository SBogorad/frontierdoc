//// Юнит-тесты декодеров клиента.
////
//// Эталоны соответствуют priv/contracts/api_examples.json (реальные ответы
//// сервера, снятые при прогоне). Встроены в тест, потому что JS-таргет
//// не читает файловую систему.

import api
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleeunit/should

const state_json =
  "{\"documents\": [{\"status\": \"quarantined\", \"title\": \"Сверхнормативный график прохода через Альпийский однопутный перевал\", \"doc_id\": \"DIR-UIC406-QUARANTINE\", \"amount_sesterces\": 310000, \"payload\": {\"type\": \"cui_capacity\", \"util_pct\": 94, \"headway_min\": 2, \"corridor\": \"Alpes Maritimae Single-Track Pass\"}, \"parent_doc_id\": null, \"classification\": \"internal_use\", \"created_at_ms\": 1795132770148, \"deliveries\": {}, \"legal_hold\": false, \"mandate\": {\"role\": \"praefectus_vehiculorum\", \"signer_name\": \"Марк Випсаний Агриппа\", \"actor_kind\": \"human\", \"evectio_valid\": true, \"home_unit\": \"rome_dispatch\", \"mandate_id\": \"DIPLOMA-AGRIPPA-002\"}, \"quorum_met\": false, \"violations\": [{\"description\": \"Загрузка пропускной способности участка должна быть в диапазоне 1..85% по UIC 406\", \"clause\": \"Sec. 3.2 (Timetable Compression)\", \"regulation_code\": \"UIC-406-CAPACITY\", \"violation_type\": \"capacity_overload_uic406\"}, {\"description\": \"Межпоездной интервал попутного следования меньше минимально допустимых 4 минут\", \"clause\": \"Sec. 4.1 (Minimum Block Headway)\", \"regulation_code\": \"UIC-406-HEADWAY\", \"violation_type\": \"headway_too_short_uic406\"}]}, {\"status\": \"quarantined\", \"title\": \"Попытка автономной рассылки графика цифровым сотрудником без визы Цезаря\", \"doc_id\": \"DIR-UIC406-AI-BLOCKED\", \"amount_sesterces\": 210000, \"payload\": {\"type\": \"cui_capacity\", \"util_pct\": 76, \"headway_min\": 5, \"corridor\": \"Roma — Capua Express\"}, \"parent_doc_id\": null, \"classification\": \"internal_use\", \"created_at_ms\": 1795132770143, \"deliveries\": {}, \"legal_hold\": false, \"mandate\": {\"role\": \"consul_imperator\", \"signer_name\": \"Цифровой референт Тирон (AI)\", \"actor_kind\": \"ai_agent\", \"evectio_valid\": true, \"home_unit\": \"rome_h_q\", \"mandate_id\": \"DIPLOMA-TIRO-AI-009\"}, \"quorum_met\": false, \"violations\": [{\"description\": \"Цифровой сотрудник вправе подготовить и проверить черновик, но не запускать боевую рассылку графика\", \"clause\": \"Sec. 2.1 (Human-in-the-Loop)\", \"regulation_code\": \"AI-GOV-FRONTIER\", \"violation_type\": \"agent_human_approval_required\"}]}, {\"status\": \"broadcasted\", \"title\": \"Междорожная клиринговая ведомость IRS 30301 по накладной CIM-RID-709-B\", \"doc_id\": \"IRS-30301-709-C\", \"amount_sesterces\": 160000, \"payload\": {\"type\": \"irs_settlement\", \"period\": \"709 AUC Q4\", \"contract_max\": 500000}, \"parent_doc_id\": \"CIM-RID-709-B\", \"classification\": \"internal_use\", \"created_at_ms\": 1795132770135, \"deliveries\": {\"PROV-AEGYPTUS\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Аудитор узла PROV-AEGYPTUS: клиринговая ведомость за 709 AUC Q4 (160000 HS ≤ лимита 500000 HS). Рекомендуется акцепт.\", \"official_name\": null, \"unit_code\": \"PROV-AEGYPTUS\", \"updated_at_ms\": null}, \"PROV-SYRIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Аудитор узла PROV-SYRIA: клиринговая ведомость за 709 AUC Q4 (160000 HS ≤ лимита 500000 HS). Рекомендуется акцепт.\", \"official_name\": null, \"unit_code\": \"PROV-SYRIA\", \"updated_at_ms\": null}}, \"legal_hold\": false, \"mandate\": {\"role\": \"praefectus_vehiculorum\", \"signer_name\": \"Марк Випсаний Агриппа\", \"actor_kind\": \"human\", \"evectio_valid\": true, \"home_unit\": \"rome_dispatch\", \"mandate_id\": \"DIPLOMA-AGRIPPA-002\"}, \"quorum_met\": false, \"sla_policy\": {\"ack_sla_hours\": 24, \"retention_years\": 10}, \"frontier_receipt\": {\"doc_id\": \"IRS-30301-709-C\", \"signer_name\": \"Марк Випсаний Агриппа\", \"signature_sha256\": \"3cc41abc5c73dafc87e0a943f48187509116c5c2150844c8fe7b4297dc4f19a2\", \"canonical_fingerprint\": \"15:IRS-30301-709-C|70:Междорожная клиринговая ведомость IRS 30301 по накладной CIM-RID-709-B|160000|13:CIM-RID-709-B|IRS|10:709 AUC Q4|500000\", \"actor_kind\": \"human\", \"ed25519_public_key\": \"9db28abd8f440532efffde9fb0b232d33e57c84974324eba4c22fc7050b82e89\", \"ed25519_signature\": \"37111fec8fd8672efc0e45d9cfeabe915258cac632446380b5e9fa1179f751d9ff140d943c9765494afa18cbee8575f41e482bcd97fdbbc970322da27ef4120e\", \"ed25519_verified\": true, \"frontier_name\": \"CURSUS_PUBLICUS_DISPATCH_FRONTIER\", \"opaque_permit_id\": \"PERMIT-IRS-30301-709-C\", \"origin_unit\": \"ROME-DISPATCH\", \"policy_version\": \"2026.11-UIC-COTIF-AI-HARDENED\"}}, {\"status\": \"broadcasted\", \"title\": \"Международная накладная CIM на перевозку сигнального масла (RID UN 1267, во исполнение DIR-UIC406-709-A)\", \"doc_id\": \"CIM-RID-709-B\", \"amount_sesterces\": 185000, \"payload\": {\"type\": \"cim_consignment\", \"is_rid\": true, \"cargo\": \"Масло сигнальное для семафоров (RID Class 3)\", \"axle_x10\": 210, \"un_code\": \"UN1267\"}, \"parent_doc_id\": \"DIR-UIC406-709-A\", \"classification\": \"internal_use\", \"created_at_ms\": 1795132770129, \"deliveries\": {\"PROV-AEGYPTUS\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Инспектор узла PROV-AEGYPTUS: накладная CIM на «Масло сигнальное для семафоров (RID Class 3)» (ось 21.0 т ≤ 22.5 т, RID-опасный груз проверен). Коллизий не выявлено.\", \"official_name\": null, \"unit_code\": \"PROV-AEGYPTUS\", \"updated_at_ms\": null}, \"PROV-SYRIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Инспектор узла PROV-SYRIA: накладная CIM на «Масло сигнальное для семафоров (RID Class 3)» (ось 21.0 т ≤ 22.5 т, RID-опасный груз проверен). Коллизий не выявлено.\", \"official_name\": null, \"unit_code\": \"PROV-SYRIA\", \"updated_at_ms\": null}}, \"legal_hold\": false, \"mandate\": {\"role\": \"praefectus_vehiculorum\", \"signer_name\": \"Марк Випсаний Агриппа\", \"actor_kind\": \"human\", \"evectio_valid\": true, \"home_unit\": \"rome_dispatch\", \"mandate_id\": \"DIPLOMA-AGRIPPA-002\"}, \"quorum_met\": false, \"sla_policy\": {\"ack_sla_hours\": 8, \"retention_years\": 10}, \"frontier_receipt\": {\"doc_id\": \"CIM-RID-709-B\", \"signer_name\": \"Марк Випсаний Агриппа\", \"signature_sha256\": \"877cb4528a6a3b3b6471522141338be2116e31ab126a712769b96906daef8866\", \"canonical_fingerprint\": \"13:CIM-RID-709-B|104:Международная накладная CIM на перевозку сигнального масла (RID UN 1267, во исполнение DIR-UIC406-709-A)|185000|16:DIR-UIC406-709-A|CIM|44:Масло сигнальное для семафоров (RID Class 3)|210|RID1|6:UN1267\", \"actor_kind\": \"human\", \"ed25519_public_key\": \"9db28abd8f440532efffde9fb0b232d33e57c84974324eba4c22fc7050b82e89\", \"ed25519_signature\": \"205216bad917bab4951f714240f7a67a7d53839d22eb79e0775c0cb18b3a3a0b91cdced4a4e3d827b34d740d531b150d285280ee983ec9cbc2d3e9e901e4cd0f\", \"ed25519_verified\": true, \"frontier_name\": \"CURSUS_PUBLICUS_DISPATCH_FRONTIER\", \"opaque_permit_id\": \"PERMIT-CIM-RID-709-B\", \"origin_unit\": \"ROME-DISPATCH\", \"policy_version\": \"2026.11-UIC-COTIF-AI-HARDENED\"}}, {\"status\": \"broadcasted\", \"title\": \"Императорский приказ о выделении ниток графика для зерновых эшелонов (UIC 406 / COTIF CUI)\", \"doc_id\": \"DIR-UIC406-709-A\", \"amount_sesterces\": 420000, \"payload\": {\"type\": \"cui_capacity\", \"util_pct\": 78, \"headway_min\": 6, \"corridor\": \"Roma — Mediolanum — Tarraco — Alexandria\"}, \"parent_doc_id\": null, \"classification\": \"internal_use\", \"created_at_ms\": 1795132770056, \"deliveries\": {\"PROV-AEGYPTUS\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-AEGYPTUS: нитка «Roma — Mediolanum — Tarraco — Alexandria» проверена (загрузка 78% ≤ 85%, интервал 6 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-AEGYPTUS\", \"updated_at_ms\": null}, \"PROV-GALLIA\": {\"status\": \"acknowledged\", \"comment\": \"Принято к исполнению по узлу Медиолан, пути свободны\", \"agent_review\": \"Референт узла PROV-GALLIA: нитка «Roma — Mediolanum — Tarraco — Alexandria» проверена (загрузка 78% ≤ 85%, интервал 6 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": \"Децим Юний Брут (Legatus Pro Praetore)\", \"unit_code\": \"PROV-GALLIA\", \"updated_at_ms\": 1795132770102}, \"PROV-HISPANIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-HISPANIA: нитка «Roma — Mediolanum — Tarraco — Alexandria» проверена (загрузка 78% ≤ 85%, интервал 6 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-HISPANIA\", \"updated_at_ms\": null}, \"PROV-SYRIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-SYRIA: нитка «Roma — Mediolanum — Tarraco — Alexandria» проверена (загрузка 78% ≤ 85%, интервал 6 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-SYRIA\", \"updated_at_ms\": null}}, \"legal_hold\": false, \"mandate\": {\"role\": \"consul_imperator\", \"signer_name\": \"Гай Юлий Цезарь\", \"actor_kind\": \"human\", \"evectio_valid\": true, \"home_unit\": \"rome_h_q\", \"mandate_id\": \"DIPLOMA-CAESAR-001\"}, \"quorum_met\": false, \"sla_policy\": {\"ack_sla_hours\": 12, \"retention_years\": 15}, \"frontier_receipt\": {\"doc_id\": \"DIR-UIC406-709-A\", \"signer_name\": \"Гай Юлий Цезарь\", \"signature_sha256\": \"c08a9b69e7db74862f1793852732c239dbd703b502d1e8fd221f60fd5126bd5b\", \"canonical_fingerprint\": \"16:DIR-UIC406-709-A|90:Императорский приказ о выделении ниток графика для зерновых эшелонов (UIC 406 / COTIF CUI)|420000|0:|CUI|40:Roma — Mediolanum — Tarraco — Alexandria|78|6\", \"actor_kind\": \"human\", \"ed25519_public_key\": \"b3bf8185474cd5e0b6641821a70feffeacce715477462aea82066d0f601614f3\", \"ed25519_signature\": \"9e4e508094164bae5909fc5021f7a604df350946288c7deaadbafbb2bffa2b788310b52d0751c1ace29942472a0cb5408bc5f929c6584d8e41b2aeb8fbf77601\", \"ed25519_verified\": true, \"frontier_name\": \"CURSUS_PUBLICUS_DISPATCH_FRONTIER\", \"opaque_permit_id\": \"PERMIT-DIR-UIC406-709-A\", \"origin_unit\": \"ROME-HQ\", \"policy_version\": \"2026.11-UIC-COTIF-AI-HARDENED\"}}], \"audit_chain\": {\"status\": \":ok\", \"verified_entries\": 6}, \"roles\": {\"aegyptus\": {\"id\": \"aegyptus\", \"title\": \"Praefectus Aegypti — Южная дирекция Египет (Александрия)\", \"role\": \"praefectus_aegypti\", \"signer_name\": \"Гай Корнелий Галл\", \"unit_code\": \"PROV-AEGYPTUS\", \"actor_kind\": \"human\", \"home_unit\": \"prov_aegyptus\", \"mandate_id\": \"DIPLOMA-AEGYPTUS-006\", \"is_hq\": false, \"limit_sesterces\": 500000}, \"agrippa\": {\"id\": \"agrippa\", \"title\": \"Praefectus Vehiculorum (Главное управление Cursus Publicus)\", \"role\": \"praefectus_vehiculorum\", \"signer_name\": \"Марк Випсаний Агриппа\", \"unit_code\": \"ROME-DISPATCH\", \"actor_kind\": \"human\", \"home_unit\": \"rome_dispatch\", \"mandate_id\": \"DIPLOMA-AGRIPPA-002\", \"is_hq\": true, \"limit_sesterces\": 1000000}, \"caesar\": {\"id\": \"caesar\", \"title\": \"Consul & Imperator (Центральный Сенат, Рим)\", \"role\": \"consul_imperator\", \"signer_name\": \"Гай Юлий Цезарь\", \"unit_code\": \"ROME-HQ\", \"actor_kind\": \"human\", \"home_unit\": \"rome_h_q\", \"mandate_id\": \"DIPLOMA-CAESAR-001\", \"is_hq\": true, \"limit_sesterces\": 999999999}, \"gallia\": {\"id\": \"gallia\", \"title\": \"Legatus Pro Praetore — Цизальпийская Галлия (Медиолан)\", \"role\": \"legatus_pro_praetore\", \"signer_name\": \"Децим Юний Брут\", \"unit_code\": \"PROV-GALLIA\", \"actor_kind\": \"human\", \"home_unit\": \"prov_gallia\", \"mandate_id\": \"DIPLOMA-GALLIA-003\", \"is_hq\": false, \"limit_sesterces\": 250000}, \"hispania\": {\"id\": \"hispania\", \"title\": \"Legatus Pro Praetore — Тарраконская Испания (Тарракон)\", \"role\": \"legatus_pro_praetore\", \"signer_name\": \"Гай Азиний Поллион\", \"unit_code\": \"PROV-HISPANIA\", \"actor_kind\": \"human\", \"home_unit\": \"prov_hispania\", \"mandate_id\": \"DIPLOMA-HISPANIA-004\", \"is_hq\": false, \"limit_sesterces\": 250000}, \"syria\": {\"id\": \"syria\", \"title\": \"Proconsul — Восточная дирекция Сирия (Антиохия)\", \"role\": \"proconsul\", \"signer_name\": \"Публий Корнелий Долабелла\", \"unit_code\": \"PROV-SYRIA\", \"actor_kind\": \"human\", \"home_unit\": \"prov_syria\", \"mandate_id\": \"DIPLOMA-SYRIA-005\", \"is_hq\": false, \"limit_sesterces\": 300000}}, \"storage_adapter\": \"ETS\"}"

const dispatch_json =
  "{\"result\": \"broadcasted\", \"allowed\": true, \"hint\": \"Документ прошёл все фронтиры и разослан адресатам.\", \"doc_id\": \"DOC-196\", \"document\": {\"status\": \"broadcasted\", \"title\": \"Приказ о выделении нитки графика на декабрь\", \"doc_id\": \"DOC-196\", \"amount_sesterces\": 150000, \"payload\": {\"type\": \"cui_capacity\", \"util_pct\": 75, \"headway_min\": 5, \"corridor\": \"Via Appia — Brundisium\"}, \"parent_doc_id\": null, \"classification\": \"internal_use\", \"created_at_ms\": 1795133186397, \"deliveries\": {\"PROV-AEGYPTUS\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-AEGYPTUS: нитка «Via Appia — Brundisium» проверена (загрузка 75% ≤ 85%, интервал 5 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-AEGYPTUS\", \"updated_at_ms\": null}, \"PROV-GALLIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-GALLIA: нитка «Via Appia — Brundisium» проверена (загрузка 75% ≤ 85%, интервал 5 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-GALLIA\", \"updated_at_ms\": null}, \"PROV-HISPANIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-HISPANIA: нитка «Via Appia — Brundisium» проверена (загрузка 75% ≤ 85%, интервал 5 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-HISPANIA\", \"updated_at_ms\": null}, \"PROV-SYRIA\": {\"status\": \"pending_ack\", \"comment\": null, \"agent_review\": \"Референт узла PROV-SYRIA: нитка «Via Appia — Brundisium» проверена (загрузка 75% ≤ 85%, интервал 5 мин ≥ 4 мин). Готово к квитированию.\", \"official_name\": null, \"unit_code\": \"PROV-SYRIA\", \"updated_at_ms\": null}}, \"legal_hold\": false, \"mandate\": {\"role\": \"consul_imperator\", \"signer_name\": \"Гай Юлий Цезарь\", \"actor_kind\": \"human\", \"evectio_valid\": true, \"home_unit\": \"rome_h_q\", \"mandate_id\": \"DIPLOMA-CAESAR-001\"}, \"quorum_met\": false, \"sla_policy\": null, \"frontier_receipt\": {\"doc_id\": \"DOC-196\", \"signer_name\": \"Гай Юлий Цезарь\", \"signature_sha256\": \"96f6f257214b61a4628debddbd6fc9ac7bad1c5a56f78a1029cd9a5d5ef477cb\", \"canonical_fingerprint\": \"7:DOC-196|43:Приказ о выделении нитки графика на декабрь|150000|0:|CUI|22:Via Appia — Brundisium|75|5\", \"actor_kind\": \"human\", \"ed25519_public_key\": \"b3bf8185474cd5e0b6641821a70feffeacce715477462aea82066d0f601614f3\", \"ed25519_signature\": \"bbde1a27f0a52053854bb4cc6933551fa58602ccdf5e74d2fef4c994bf1b9f0f55ce38564ee848dbbc76b61de305be1d80baf5eeb531a6c36455a2eec4563d0f\", \"ed25519_verified\": true, \"frontier_name\": \"CURSUS_PUBLICUS_DISPATCH_FRONTIER\", \"opaque_permit_id\": \"PERMIT-DOC-196\", \"origin_unit\": \"ROME-HQ\", \"policy_version\": \"2026.11-UIC-COTIF-AI-HARDENED\"}}, \"reason_codes\": []}"

const meetings_json =
  "{\"code\": \"EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM\", \"status\": \"ok\", \"violations\": [], \"meeting_id\": \"СВ-2026-001\", \"participants\": [{\"name\": \"Гай Юлий Цезарь\", \"status\": \"confirmed\", \"role\": \"Председатель\"}, {\"name\": \"Марк Випсаний Агриппа\", \"status\": \"confirmed\", \"role\": \"Докладчик\"}, {\"name\": \"Децим Юний Брут\", \"status\": \"pending\", \"role\": \"Участник\"}, {\"name\": \"Цифровой референт Тирон\", \"status\": \"confirmed\", \"role\": \"Секретарь (ИИ)\"}], \"frontier\": 18}"

const vacations_json =
  "{\"code\": \"ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY\", \"status\": \"ok\", \"requests\": [{\"status\": \"requested\", \"period\": \"20.11 — 04.12\", \"days\": 15, \"deputy\": \"Соколов Д. М.\", \"employee\": \"Воронов А. К.\"}, {\"status\": \"approved\", \"period\": \"01.10 — 10.10\", \"days\": 10, \"deputy\": \"Воронов А. К.\", \"employee\": \"Соколов Д. М.\"}], \"violations\": [], \"frontier\": 25, \"employee_id\": \"EMP-001\"}"

pub fn state_decoder_test() {
  let assert Ok(state) = json.parse(state_json, api.decode_state())
  should.equal(state.storage_adapter, "ETS")
  should.be_true(list.length(state.documents) > 0)
  should.be_true(list.length(state.roles) > 0)

  let assert [first, ..] = state.documents
  should.be_true(first.id != "")
  should.be_true(first.title != "")
}

pub fn audit_event_decoder_test() {
  let raw =
    "{\"audit_events\":[{\"seq\":1,\"event\":\"DISPATCH_BROADCASTED\",\"doc_id\":\"DOC-1\",\"actor\":\"Цезарь\",\"ts_ms\":1795165783654,\"hash_short\":\"b00aa801acba\"}]}"

  let assert Ok(events) = json.parse(raw, api.decode_audit_events())
  let assert [ev] = events
  should.equal(ev.seq, 1)
  should.equal(ev.event, "DISPATCH_BROADCASTED")
  should.equal(ev.hash_short, "b00aa801acba")
}

pub fn dispatch_decoder_test() {
  let assert Ok(result) = json.parse(dispatch_json, api.decode_dispatch())
  should.equal(result.allowed, True)
  should.be_true(result.doc_id != "")
  should.equal(result.reason_codes, [])
}

pub fn meetings_decoder_test() {
  let assert Ok(meeting) = json.parse(meetings_json, api.decode_meeting())
  should.equal(meeting.status, "ok")
  should.be_true(list.length(meeting.participants) > 0)
}

pub fn vacations_decoder_test() {
  let assert Ok(vacations) = json.parse(vacations_json, api.decode_vacations())
  should.be_true(list.length(vacations.requests) > 0)
}

/// Синтетический ответ: {doc_id, attachments:[...]}.
pub fn attachments_decoder_test() {
  let raw =
    "{\"doc_id\":\"DOC-1\",\"attachments\":[{\"att_id\":\"abc\",\"filename\":\"f.txt\",\"size\":5,\"sha256\":\"deadbeef\"}]}"

  let assert Ok(items) = json.parse(raw, api.decode_attachments())
  let assert [item] = items
  should.equal(item.att_id, "abc")
  should.equal(item.size, 5)
  should.equal(item.sha256, "deadbeef")
}

pub fn short_sha_truncates_test() {
  should.equal(api.short_sha("0123456789abcdef"), "0123456789ab…")
  should.equal(api.short_sha("abc"), "abc")
}

/// Капсула .fdoc-bundle разбирается тем же декодером, что и /api/state.
pub fn state_encode_decode_roundtrip_test() {
  let payload =
    "{\"documents\":[{\"doc_id\":\"LOCAL-1\",\"title\":\"Локальный приказ\","
    <> "\"status\":\"broadcasted\",\"amount_sesterces\":1000,\"quorum_met\":false,"
    <> "\"deliveries\":{},\"mandate\":{\"signer_name\":\"Оператор\","
    <> "\"home_unit\":\"local_device\"}}],"
    <> "\"roles\":{\"local\":{\"title\":\"Локальный оператор\"}},"
    <> "\"audit_chain\":{\"verified_entries\":1},"
    <> "\"storage_adapter\":\"IndexedDB\",\"audit_events\":[]}"
  let assert Ok(state) = json.parse(from: payload, using: api.decode_state())
  let assert Ok(again) =
    json.parse(from: api.encode_state(state), using: api.decode_state())
  should.equal(again.documents, state.documents)
  should.equal(again.roles, state.roles)
  should.equal(again.chain_verified, 1)
}
