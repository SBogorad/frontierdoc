defmodule FrontierDoc.Web.Handlers.Stage1Promotion do
  @moduledoc "Promotion Gate HTTP adapter (contracts/promotion_gate_v1.json)."

  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.Stage1.{Auth, Store}

  @schema "promotion_gate_v1"

  def create(conn, params) do
    case Store.create_promotion(conn.assigns[:stage1_principal], params) do
      {:ok, request} -> json_resp(conn, 201, %{ok: true, schema_version: @schema, data: request, audit_id: request.request_id})
      {:error, status, code} -> Auth.error(conn, status, code)
    end
  end

  def show(conn, %{"request_id" => request_id}) do
    case Store.promotion(request_id) do
      nil -> Auth.error(conn, 404, "PROMOTION_REQUEST_NOT_FOUND")
      request -> json_resp(conn, 200, %{ok: true, schema_version: @schema, data: request, audit_id: request_id})
    end
  end

  def signoff(conn, %{"request_id" => request_id} = params) do
    case Store.sign_promotion(conn.assigns[:stage1_principal], request_id, params) do
      {:ok, request} -> json_resp(conn, 200, %{ok: true, schema_version: @schema, data: request, audit_id: request_id})
      {:error, status, code} -> Auth.error(conn, status, code)
    end
  end
end
