defmodule FrontierDoc.Web.Handlers.Admin do
  @moduledoc """
  Контур «Администрирование»: governance-проверка фиче-флагов (Фронтир #25,
  `ADMIN-CORE-FRONTIER-NONBYPASS`, `ADMIN-FEATURE-TOGGLE-DUAL-AUTH`,
  `ADMIN-SUBSTITUTION-MCHD-CONTINUITY`).

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 2 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов.
  """
  import FrontierDoc.Web.RouterHelpers

  @doc "GET /api/admin/governance — плановая проверка панели администрирования с эталонным профилем."
  def governance(conn) do
    res =
      FrontierDoc.Admin.AdminFeatureGovernanceEngine.verify_governance(%{
        "toggle_id" => "FF-AI-COPILOT",
        "core_mandatory_frontiers_disabled" => 0,
        "has_admin_signature" => true,
        "toggled_by_ai" => false,
        "audit_reason" => "Плановая проверка панели администрирования СЭД Открытая СЭД v30",
        "substitution_active" => true,
        "principal_clearance_rank" => 4,
        "deputy_clearance_rank" => 4,
        "has_delegation_mchd" => true,
        "principal_same_as_deputy" => false
      })

    json_resp(conn, 200, res)
  end

  @doc "POST /api/admin/feature_flags — проверка переданного профиля переключения флагов."
  def feature_flags(conn) do
    res = FrontierDoc.Admin.AdminFeatureGovernanceEngine.verify_governance(conn.body_params || %{})
    json_resp(conn, 200, res)
  end
end
