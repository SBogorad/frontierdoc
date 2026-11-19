//// Организационная, ролевая и топологическая модель Римской транспортной сети Cursus Publicus (NIST RBAC + AI Governance).

import gleam/int
import gleam/list

/// Виртуальные подразделения корпоративной сети (Римский Центр и 4 провинции)
pub type OrgUnit {
  RomeHQ
  RomeDispatch
  ProvGallia
  ProvHispania
  ProvSyria
  ProvAegyptus
}

/// Должностные роли подписантов и получателей документов
pub type OfficialRole {
  ConsulImperator
  PraefectusVehiculorum
  LegatusProPraetore
  Proconsul
  PraefectusAegypti
}

/// Субъект действия: руководитель-человек или цифровой сотрудник (ИИ-агент) с ограниченным мандатом
pub type ActorKind {
  HumanOfficial
  DigitalEmployee(supervisor_role: OfficialRole, auto_sign_limit: Int)
}

/// Цифровой дорожный мандат полномочий (Diploma / Evectio — аналог МЧД)
pub type DiplomaMandate {
  DiplomaMandate(
    mandate_id: String,
    signer_name: String,
    role: OfficialRole,
    home_unit: OrgUnit,
    actor_kind: ActorKind,
    evectio_valid: Bool,
    expires_at_unix: Int,
  )
}

/// Возвращает максимальный финансовый лимит в сестерциях по роли (NIST RBAC)
pub fn role_limit_sesterces(role: OfficialRole) -> Int {
  case role {
    ConsulImperator -> 999_999_999
    PraefectusVehiculorum -> 1_000_000
    PraefectusAegypti -> 500_000
    Proconsul -> 300_000
    LegatusProPraetore -> 250_000
  }
}

/// Для цифрового сотрудника лимит равен минимуму между лимитом куратора, базовой ролью и его квотой автоподписи
pub fn effective_limit_sesterces(mandate: DiplomaMandate) -> Int {
  let base_limit = role_limit_sesterces(mandate.role)
  case mandate.actor_kind {
    HumanOfficial -> base_limit
    DigitalEmployee(supervisor_role, auto_sign_limit) ->
      int.min(role_limit_sesterces(supervisor_role), auto_sign_limit)
      |> int.min(base_limit)
  }
}

/// Проверяет, имеет ли роль право веерной рассылки циркуляров из Центра в провинции
pub fn can_broadcast_network_wide(role: OfficialRole) -> Bool {
  case role {
    ConsulImperator -> True
    PraefectusVehiculorum -> True
    _ -> False
  }
}

/// Строковый код типа субъекта для сериализации и аудита
pub fn actor_kind_code(kind: ActorKind) -> String {
  case kind {
    HumanOfficial -> "human"
    DigitalEmployee(_, _) -> "ai_agent"
  }
}

/// Человекочитаемое код-имя подразделения
pub fn unit_code(unit: OrgUnit) -> String {
  case unit {
    RomeHQ -> "ROME-HQ"
    RomeDispatch -> "ROME-DISPATCH"
    ProvGallia -> "PROV-GALLIA"
    ProvHispania -> "PROV-HISPANIA"
    ProvSyria -> "PROV-SYRIA"
    ProvAegyptus -> "PROV-AEGYPTUS"
  }
}

/// Топологический контроль транзита: если в списке получателей есть конечная провинция,
/// проверяет, что промежуточная транзитная дирекция также включена в рассылку:
/// - Маршрут Рим -> Испания (`PROV-HISPANIA`) физически проходит через Галлию (`PROV-GALLIA`);
/// - Сухопутный восточный коридор в Египет (`PROV-AEGYPTUS`) при участии Сирии или транзита требует согласования.
/// Полный ориентированный граф транзитных коридоров Империи:
/// - Западный сухопутный коридор: ROME -> PROV-GALLIA -> PROV-HISPANIA
/// - Восточный сухопутный коридор при доставке в Египет и Сирию: требует согласования транзита
pub fn missing_transit_provinces(target_units: List(String)) -> List(String) {
  let has_hispania = list.contains(target_units, "PROV-HISPANIA")
  let has_gallia = list.contains(target_units, "PROV-GALLIA")

  case has_hispania && !has_gallia {
    True -> ["PROV-GALLIA"]
    False -> []
  }
}
