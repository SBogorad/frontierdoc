defmodule FrontierDoc.Web.PreMeetingRouter do
  @moduledoc """
  Подмаршрутизатор Слоя II (v58.0.0) для HTTP API движка «Нулевого совещания» (`FrontierDoc.PreMeetingAnalyzer`).
  Подключается одной строкой в `FrontierDoc.Web.Router`:
      forward "/api/v1/pre_meeting", to: FrontierDoc.Web.PreMeetingRouter
  Автоматически наследует проверку Bearer-токена (`authenticate_api`), CORS и `IdempotencyPlug`.
  """
  use Plug.Router
  alias FrontierDoc.PreMeetingAnalyzer

  plug(:match)
  plug(:dispatch)

  post "/analyze" do
    action_items = Map.get(conn.body_params, "action_items", [])
    profiles = Map.get(conn.body_params, "profiles", [])

    opts =
      []
      |> maybe_put_int(:now_unix, Map.get(conn.body_params, "now_unix"))
      |> maybe_put_int(:chronic_deferral_limit, Map.get(conn.body_params, "chronic_deferral_limit"))
      |> maybe_put_int(:min_per_item, Map.get(conn.body_params, "min_per_item"))

    if is_list(action_items) and is_list(profiles) do
      report = PreMeetingAnalyzer.analyze(action_items, profiles, opts)
      send_json(conn, 200, serialize_report(report))
    else
      send_json(conn, 422, %{error: "action_items and profiles must be lists"})
    end
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  defp maybe_put_int(opts, key, val) when is_integer(val), do: Keyword.put(opts, key, val)
  defp maybe_put_int(opts, _key, _val), do: opts

  defp serialize_report(report) do
    %{
      decision: Atom.to_string(report.decision),
      decision_label: report.decision_label,
      agenda_items: Enum.map(report.agenda_items, &serialize_item/1),
      auto_cleared_items: Enum.map(report.auto_cleared_items, &serialize_item/1),
      cycles: report.cycles,
      critical_path: report.critical_path,
      overloaded_owners: report.overloaded_owners,
      metrics: report.metrics
    }
  end

  defp serialize_item(item) do
    item
    |> Map.update!(:status, &to_str/1)
    |> Map.update!(:blocker_reasons, fn list -> Enum.map(list, &to_str/1) end)
  end

  defp to_str(v) when is_atom(v), do: Atom.to_string(v)
  defp to_str(v), do: to_string(v)

  defp send_json(conn, status, payload) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(payload))
  end
end
