defmodule FrontierDoc.Web.RouterContractTest do
  @moduledoc """
  Hermes (v63 backend): контракт маршрутов после разрезки `router.ex`.

  Разрезка (`web/router_helpers.ex`, `web/handlers/*.ex`) обязана быть
  чисто структурной: HTTP-метод, путь и plug-пайплайн не меняются.
  Тест читает исходник роутера и сверяет список маршрутов с эталоном,
  зафиксированным на `2c9406f` (v61.0.0) перед разрезкой.
  """
  use ExUnit.Case, async: true

  @router "lib/frontier_doc/web/router.ex"

  # Метод + путь в порядке объявления. Порядок важен: Plug.Router матчит
  # сверху вниз, и перестановка `match _` изменила бы диспетчеризацию.
  @contract [
    {"get", "/"},
    {"get", "/healthz"},
    {"post", "/api/demo/reset"},
    {"get", "/api/audit/export"},
    {"get", "/api/audit/siem.jsonl"},
    {"get", "/api/audit/evidence/:doc_id"},
    {"get", "/api/meetings/preflight"},
    {"post", "/api/meetings/preflight"},
    {"get", "/api/meetings"},
    {"post", "/api/meetings"},
    {"post", "/api/documents/:id/attachments"},
    {"get", "/api/documents/:id/attachments/:att_id"},
    {"get", "/api/documents/:id/attachments"},
    {"get", "/api/events/stats"},
    {"get", "/api/meetings/:meeting_id/participants.docx"},
    {"get", "/api/vacations"},
    {"post", "/api/vacations"},
    {"get", "/app"},
    {"get", "/app/sw.js"},
    {"get", "/app/static/*path"},
    {"get", "/api/state"},
    {"get", "/api/legal/nlvk/watchdog"},
    {"post", "/api/legal/nlvk/shadow_rehearsal"},
    {"get", "/api/ocel2"},
    {"get", "/api/simulate"},
    {"get", "/api/federation/sync"},
    {"get", "/api/easd/workflow"},
    {"get", "/api/easd/distribution_gate"},
    {"get", "/api/easd/smart_normative"},
    {"get", "/api/workload/goal_seek"},
    {"get", "/api/events/stream"},
    {"get", "/api/edo/medo_etran_clearing"},
    {"get", "/api/easd/archival_epk"},
    {"get", "/api/workload/feasibility"},
    {"get", "/api/easd/crew_briefing"},
    {"get", "/api/enterprise/sap_sandbox"},
    {"get", "/api/iot/atomvm"},
    {"get", "/api/otp/supervision"},
    {"get", "/api/convoy/evaluate"},
    {"get", "/api/bpms/evaluate"},
    # v66.5.0 (ТЗ №813, Контур 1): read-only выдача исторических схем BPMN 2.0.
    {"get", "/api/bpms/historical/catalog"},
    {"get", "/api/bpms/historical/:pszri_number/bpmn"},
    {"get", "/api/cqrs/stream"},
    {"get", "/llms.txt"},
    {"get", "/openapi.json"},
    {"post", "/api/agent/draft"},
    {"post", "/api/ai/demo-assist"},
    {"post", "/api/dispatch"},
    {"post", "/api/acknowledge"},
    {"post", "/api/revoke"},
    {"post", "/api/legal_hold"},
    {"get", "/api/admin/governance"},
    {"post", "/api/admin/feature_flags"},
    {"get", "/api/easd/ux_redline_hierarchy"},
    {"post", "/api/easd/ux_redline_hierarchy"},
    {"get", "/api/easd/structured_authoring"},
    {"post", "/api/easd/structured_authoring"},
    {"get", "/api/simulation/monte_carlo_twin"},
    {"post", "/api/simulation/monte_carlo_twin"},
    {"get", "/api/simulation/counterfactual_patch"},
    {"post", "/api/simulation/counterfactual_patch"},
    {"get", "/api/security/ten_attack_vectors"},
    {"post", "/api/security/ten_attack_vectors"},
    {"post", "/api/security/t37/reset"},
    {"get", "/api/easd/core_services"},
    {"post", "/api/easd/core_services"},
    {"get", "/api/storage/longevity_20yr"},
    {"post", "/api/storage/longevity_20yr"},
    {"get", "/api/v1/dogfooding/documents"},
    {"post", "/api/v1/dogfooding/documents"},
    {"get", "/api/v1/dogfooding/documents/:doc_id/discussions"},
    {"post", "/api/v1/dogfooding/documents/:doc_id/discussions"},
    {"post", "/api/v1/dogfooding/diagnostics"},
    {"get", "/api/v1/dogfooding/events/stream"},
    {"get", "/api/v1/webrtc/rooms/:room_id/events"},
    {"post", "/api/v1/webrtc/rooms/:room_id/sdp/offer"},
    {"post", "/api/v1/webrtc/rooms/:room_id/sdp/answer"},
    {"get", "/api/messages/events"},
    {"get", "/ui/tokens.css"},
    {"get", "/showcase/1885"},
    {"get", "/historical_1885/*path"},
    {"get", "/api/sim/year1885/state"},
    {"post", "/api/sim/year1885/reset"},
    {"post", "/api/sim/year1885/step"},
    {"post", "/api/sim/year1885/run"},
    {"post", "/api/sim/year1885/intervene"},
    {"post", "/api/messages/send"},
    {"get", "/api/messages/inbox"},
    {"post", "/api/messages/:id/ack"},
    # ADR-012 Stage 1 backend (dev/v0.1.0).
    {"post", "/api/auth/login"},
    {"post", "/api/auth/register"},
    {"post", "/api/auth/invite/accept"},
    {"post", "/api/auth/logout"},
    {"get", "/api/auth/me"},
    {"post", "/api/cms/commands/preview"},
    {"post", "/api/cms/ai-admin/plan"},
    {"post", "/api/cms/commands"},
    {"get", "/api/cms/audit"},
    {"post", "/api/ai/assistant/chat"},
    {"post", "/api/promotion-gate/requests"},
    {"get", "/api/promotion-gate/requests/:request_id"},
    {"post", "/api/promotion-gate/requests/:request_id/human-signoff"},
    {"post", "/api/s01/documents"},
    {"get", "/api/s01/documents"},
    {"get", "/api/s01/documents/:doc_id"},
    {"patch", "/api/s01/documents/:doc_id/body"},
    {"post", "/api/s01/documents/:doc_id/attachments"},
    {"post", "/api/s01/documents/:doc_id/revoke"},
    {"post", "/api/s01/documents/:doc_id/register"},
    {"post", "/api/s01/documents/:doc_id/branches/:branch_id/resolve"},
    {"post", "/api/s01/documents/:doc_id/branches/:branch_id/discard"},
    {"delete", "/api/s01/documents/:doc_id"},
    {"post", "/api/s01/documents/:doc_id/restore"},
    {"post", "/api/s01/documents/:doc_id/archive"},
    {"patch", "/api/s01/documents/:doc_id/agent-processing"},
    {"post", "/api/s16/graph/import"},
    {"patch", "/api/s16/graph/nodes/:code"},
    {"get", "/api/s16/graph/state"},
    {"post", "/api/s16/analyze"}
  ]

  # Эталон сгенерирован из 2c9406f той же нормализацией, что и plug_names/1.
  @plugs [
    "Plug.Logger",
    # SEC-HOST-01: проверка Host до разбора тела.
    ":reject_unknown_host",
    # v66.2.3 (№668/№669): сырое HTTP-тело шины читается до Plug.Parsers.
    ":read_bus_raw_body",
    "Plug.Parsers",
    ":read_raw_body",
    ":cors",
    ":authenticate_api",
    # ADR-012 Stage 1: cookie XOR Bearer authentication contour.
    "FrontierDoc.Web.Stage1AuthPlug",
    # v66.4.1 (ТЗ №794, Контур 1): ACL/RBAC-плаг ролевого порога на
    # админских/критических маршрутах — намеренное изменение пайплайна.
    "FrontierDoc.Web.AclPlug",
    "FrontierDoc.Security.AgentKyaPlug",
    "FrontierDoc.Web.IdempotencyPlug",
    ":match",
    ":dispatch"
  ]

  defp source, do: File.read!(@router)

  # Нормализация одинаково применяется к эталону (2c9406f) и текущему файлу:
  # "plug Plug.Parsers," и "plug(:cors)" -> "Plug.Parsers" / ":cors".
  defp plug_names(src) do
    src
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&String.starts_with?(&1, "plug"))
    |> Enum.map(fn l ->
      l
      |> String.replace_prefix("plug(", "")
      |> String.replace_prefix("plug", "")
      |> String.replace(~r/[),].*$/, "")
      |> String.trim()
    end)
  end

  defp routes(src) do
    Regex.scan(~r/^  (get|post|put|patch|delete) "([^"]+)" do$/m, src, capture: :all_but_first)
    |> Enum.map(fn [m, p] -> {m, p} end)
  end

  test "все маршруты из эталона v61 присутствуют, порядок сохранён" do
    now = routes(source())
    missing = @contract -- now
    assert missing == [], "исчезли маршруты: #{inspect(missing)}"
    assert Enum.filter(@contract, &(&1 in now)) == @contract, "порядок маршрутов изменился"
  end

  test "новые маршруты не появились (разрезка структурная)", %{} do
    now = routes(source())
    extra = now -- @contract
    assert extra == [], "появились маршруты вне контракта: #{inspect(extra)}"
  end

  test "plug-пайплайн не изменён" do
    src = source()
    assert plug_names(src) == @plugs, "пайплайн изменился: #{inspect(plug_names(src))}"
  end

  test "обработчики контуров legal/admin вызваны из роутера, а не продублированы" do
    src = source()
    assert src =~ "FrontierDoc.Web.Handlers.LegalAudit.export(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.LegalAudit.nlvk_watchdog(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.LegalAudit.shadow_rehearsal(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.Admin.governance(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.Admin.feature_flags(conn)"
    # Шаг 3: четыре контура.
    assert src =~ "FrontierDoc.Web.Handlers.Easd.workflow(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.Meetings.preflight_post(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.Attachments.upload(conn)"
    assert src =~ "FrontierDoc.Web.Handlers.V1Dogfooding.events_stream(conn)"
    refute src =~ "defp json_resp(", "json_resp должен жить только в RouterHelpers"
    refute src =~ "defp safe_id?(", "safe_id? должен жить только в RouterHelpers"
    refute src =~ "defp attach_binary(", "attach_binary должен жить только в Handlers.Attachments"
    refute src =~ "defp v57_verified_auth(", "verified_auth должен жить только в RouterHelpers"
    refute src =~ "defp elem_or_empty(", "elem_or_empty должен жить только в Handlers.Meetings"
    assert src =~ "import FrontierDoc.Web.RouterHelpers"
  end

  test "тела обработчиков вынесенных контуров не остались в роутере (по маркерам движков)" do
    src = source()
    refute src =~ "EasdWorkflowEngine.evaluate_easd_workflow"
    refute src =~ "CostMeter.preview"
    refute src =~ "attach_binary("
    refute src =~ "DogfoodingHub.register_document"
    # То, что осталось в роутере по плану (dispatch и console), — на месте.
    assert src =~ "DocumentActor.sign_and_broadcast"
    assert src =~ "stream_sse_forever"
  end
end
