defmodule FrontierDoc.Web.Handlers.Stage1Ai do
  @moduledoc "POST /api/ai/assistant/chat: tokenized PII plus pre-retrieval ACL."

  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.Stage1.{AiGateway, Auth}

  @schema "cms_group_command_api_v1"

  def chat(conn, params) do
    principal = conn.assigns[:stage1_principal]

    case AiGateway.chat(principal, params) do
      {:ok, data} ->
        json_resp(conn, 200, %{
          ok: true,
          schema_version: @schema,
          data: data,
          audit_id: "audit-ai-chat-#{System.unique_integer([:positive])}"
        })

      {:error, status, code} ->
        Auth.error(conn, status, code)
    end
  end
end
