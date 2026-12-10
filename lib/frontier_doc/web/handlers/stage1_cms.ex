defmodule FrontierDoc.Web.Handlers.Stage1Cms do
  @moduledoc "Unified CMS group commands, shared preview generator and AI admin plan."

  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.Stage1.{Auth, Groups, Preview, Store}

  @schema "cms_group_command_api_v1"

  def preview(conn, params) do
    generate(conn, params, "direct")
  end

  def plan(conn, params) do
    generate(conn, params, "ai_admin")
  end

  def commands(conn, params) do
    principal = conn.assigns[:stage1_principal]

    case Store.execute(Map.get(params, "command"), principal, params) do
      {:ok, data, audit} ->
        json_resp(conn, 200, %{ok: true, schema_version: @schema, data: data, audit_id: audit.audit_id})

      {:error, status, code} ->
        Auth.error(conn, status, code)
    end
  end

  def audit(conn, _params) do
    json_resp(conn, 200, %{
      ok: true,
      schema_version: @schema,
      data: %{items: Store.audit()},
      audit_id: "audit-list"
    })
  end

  defp generate(conn, params, source) do
    commands = Map.get(params, "commands") || []

    cond do
      not is_list(commands) or commands == [] ->
        Auth.error(conn, 422, "COMMANDS_REQUIRED")

      length(commands) > 50 ->
        Auth.error(conn, 422, "TOO_MANY_COMMANDS")

      true ->
        case Enum.find(commands, fn command -> not supported_command?(command) end) do
          nil ->
            actor = conn.assigns[:stage1_principal].user_id
            record = Store.generate_preview(actor, commands, source)
            json_resp(conn, 200, %{ok: true, schema_version: @schema, data: Preview.projection(record), audit_id: "audit-preview"})

          _command ->
            Auth.error(conn, 400, "UNSUPPORTED_COMMAND")
        end
    end
  end

  defp supported_command?(command) when is_map(command) do
    name = Map.get(command, "command") || Map.get(command, :command)
    is_binary(name) and name in Groups.supported_commands()
  end

  defp supported_command?(_command), do: false
end
