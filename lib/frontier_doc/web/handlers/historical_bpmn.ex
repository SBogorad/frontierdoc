defmodule FrontierDoc.Web.Handlers.HistoricalBpmn do
  @moduledoc """
  Read-only выдача исторических схем BPMN 2.0 (ТЗ №813, Контур 1, v66.5.0).

  Маршруты (под ACL/RBAC v66.4.1 — чтение доступно любой известной роли,
  включая `viewer`; мутаций здесь нет):
    * `GET /api/bpms/historical/catalog` — каталог 28 актов и 7 профилей;
    * `GET /api/bpms/historical/:pszri_number/bpmn` — схема указа в BPMN 2.0 XML
      (`Content-Type: application/xml`) с контрольной суммой SHA-256 в заголовке
      `x-bpmn-sha256` и компактными JSON-метаданными в `x-bpmn-metadata`;
      при `?format=json` — JSON-конверт (`xml`, `sha256`, `metadata`).

  Никаких записей в состояние: оба маршрута только читают детерминированный
  генератор `FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder`.
  """

  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder, as: Builder

  @doc "Каталог исторических схем (28 актов + 7 профилей Монте-Карло)."
  @spec catalog(Plug.Conn.t()) :: Plug.Conn.t()
  def catalog(conn) do
    conn
    |> put_resp_content_type("application/json", "utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, Builder.catalog_json())
  end

  @doc """
  Схема BPMN 2.0 для указа (`pszri_number`) или профиля Монте-Карло (`profile_id`).

  Идентичность: числовой `id` — указ; нечисловой `id` — профиль каталога.
  Все 35 элементов каталога (28 актов + 7 профилей) обслуживаются одним
  detail-роутом (RED->GREEN: CATALOG_PROFILE_DETAIL_ROUTE_MISSING).
  """
  @spec bpmn(Plug.Conn.t()) :: Plug.Conn.t()
  def bpmn(conn) do
    raw = conn.path_params["pszri_number"]
    conn = fetch_query_params(conn)

    case build(raw) do
      {:ok, built} ->
        meta = built.metadata

        if Map.get(conn.query_params, "format") == "json" do
          json_envelope(conn, built)
        else
          xml_response(conn, built, meta)
        end

      {:error, :not_found} ->
        json_resp(conn, 404, %{error: "not_found", id: raw})

      {:error, :invalid_number} ->
        json_resp(conn, 400, %{error: "invalid_pszri_number", id: raw})

      {:error, reason} ->
        json_resp(conn, 422, %{error: "bpmn_build_failed", reason: inspect(reason)})
    end
  end

  # Число — указ; нечисловой id — профиль. Мусорный нечисловой id остаётся
  # 400, если он не похож на идентификатор профиля.
  defp build(raw) when is_binary(raw) do
    case Integer.parse(raw) do
      {number, ""} ->
        Builder.build(number)

      _ ->
        if Regex.match?(~r/^[a-z][a-z0-9_]*$/, raw) do
          case Builder.build_profile(raw) do
            {:ok, built} -> {:ok, built}
            {:error, :not_found} -> {:error, :invalid_number}
            err -> err
          end
        else
          {:error, :invalid_number}
        end
    end
  end

  defp xml_response(conn, built, meta) do
    compact =
      Jason.encode!(%{
        pszri_number: meta.pszri_number,
        source_ref: meta.source_ref,
        approval_date: meta.approval_date,
        publication_date: meta.publication_date,
        monte_carlo_profile_id: meta.monte_carlo_profile_id,
        required_min_class: meta.required_min_class,
        lane_count: meta.lane_count,
        node_count: meta.node_count,
        flow_count: meta.flow_count,
        sha256: built.sha256
      })

    conn
    |> put_resp_content_type("application/xml", "utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-bpmn-sha256", built.sha256)
    |> put_resp_header("x-bpmn-pszri-number", to_string(meta.pszri_number))
    |> put_resp_header("x-bpmn-monte-carlo-profile-id", to_string(meta.monte_carlo_profile_id))
    |> put_resp_header("x-bpmn-source-ref", to_string(meta.source_ref))
    |> put_resp_header("x-bpmn-lane-count", to_string(meta.lane_count))
    |> put_resp_header("x-bpmn-node-count", to_string(meta.node_count))
    |> put_resp_header("x-bpmn-flow-count", to_string(meta.flow_count))
    |> put_resp_header("x-bpmn-metadata", compact)
    |> send_resp(200, built.xml)
  end

  defp json_envelope(conn, built) do
    meta = built.metadata

    json_resp(conn, 200, %{
      pszri_number: meta.pszri_number,
      title: meta.title,
      source_ref: meta.source_ref,
      approval_date: meta.approval_date,
      publication_date: meta.publication_date,
      monte_carlo_profile_id: meta.monte_carlo_profile_id,
      profile_params: meta.profile_params,
      required_min_class: meta.required_min_class,
      sender_role_id: meta.sender_role_id,
      recipient_role_ids: meta.recipient_role_ids,
      signatory_role_id: meta.signatory_role_id,
      copy_or_review_role_ids: meta.copy_or_review_role_ids,
      escalation_role_id: meta.escalation_role_id,
      lanes: meta.lanes,
      nodes: meta.nodes,
      flows: meta.flows,
      branches: meta.branches,
      bpmn_namespace: meta.bpmn_namespace,
      bytes: meta.bytes,
      sha256: built.sha256,
      xml: built.xml
    })
  end
end
