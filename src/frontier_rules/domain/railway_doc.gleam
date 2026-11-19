//// Документы корпоративной СЭД (OTIF COTIF 1999: CUI, CIM, RID и UIC 406 / IRS 30301, MoReq2010 / ISO 15489).

import gleam/option.{type Option}

/// Специфические параметры трех видов документов СЭД
pub type DocPayload {
  /// Директива выделения пропускной способности и квоты коридора (COTIF CUI + UIC 406)
  CuiCapacityDirective(
    corridor_name: String,
    capacity_utilization_percent: Int,
    headway_minutes: Int,
  )
  /// Грузовая накладная международного сообщения (COTIF CIM + опасные грузы RID)
  CimConsignmentNote(
    cargo_title: String,
    axle_load_tons_x10: Int,
    is_dangerous_rid: Bool,
    un_code: Option(String),
  )
  /// Межведомственная расчетно-клиринговая ведомость (UIC IRS 30301)
  IrsSettlementSheet(clearing_period: String, contract_max_sesterces: Int)
}

/// Паспорт регламентных сроков согласования (SLA) и архивного хранения дела (MoReq2010 M05 / ISO 15489)
pub type RecordSlaPolicy {
  RecordSlaPolicy(ack_sla_hours: Int, retention_years: Int)
}

/// Карточка электронного документа, проходящая через Фронтир верификации СЭД
pub type RailwayDocument {
  RailwayDocument(
    doc_id: String,
    title: String,
    amount_sesterces: Int,
    payload: DocPayload,
    parent_doc_id: Option(String),
    sla_policy: Option(RecordSlaPolicy),
  )
}
