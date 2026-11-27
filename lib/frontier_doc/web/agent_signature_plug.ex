defmodule FrontierDoc.Web.AgentSignaturePlug do
  @moduledoc """
  Plug проверки технической подписи агента (KYA, решение №358 разд. 1.1).

  Вставлен в общий пайплайн `FrontierDoc.Web.Router` после аутентификации.
  Не меняет URL, методы и статусы немагистральных маршрутов: обычные GET
  проходят без подписи и фиксируются только в access-логе `Plug.Logger`.
  Для мутирующих/расчётных операций (см. `AgentSignature.signed_operation?/1`)
  при роли ИИ-агента требуется валидный `X-Agent-Signature`; при отсутствии
  или неверной подписи запрос Fail-Closed (403).

  Запросы человека (роль не из списка ИИ) по-прежнему идут через обычный
  Bearer + `SIGNATORY_NOT_HUMAN` — подпись агента их не заменяет.
  """

  import Plug.Conn
  alias FrontierDoc.Security.{AgentSignature, T37CircuitBreaker}
  alias FrontierDoc.Web.RouterHelpers

  @doc "Инициализация plug (опции не используются)."
  def init(opts), do: opts

  @doc "Проверка подписи для защищённых операций."
  def call(%Plug.Conn{} = conn, _opts) do
    operation? = AgentSignature.signed_operation?(conn.path_info |> Enum.join("/") |> then(&("/" <> &1)))

    cond do
      T37CircuitBreaker.tripped?() and operation? and conn.method != "GET" ->
        RouterHelpers.json_resp(conn, 503, %{
          error: :t37_kill_switch,
          reason: T37CircuitBreaker.trip_reason(),
          reset: :human_signature_only
        })
        |> halt()

      not operation? or conn.method == "GET" ->
        conn

      RouterHelpers.verified_auth(conn)[:actor_kind] != :ai_agent ->
        conn

      true ->
        verify_agent(conn)
    end
  end

  defp verify_agent(conn) do
    case {header(conn, "x-agent-id"), header(conn, "x-agent-signature"), header(conn, "x-agent-timestamp")} do
      {{:ok, id}, {:ok, sig}, {:ok, ts}} ->
        body =
          case conn.assigns[:raw_body] do
            value when is_binary(value) -> value
            _ -> ""
          end

        case AgentSignature.verify(id, sig, ts, conn.method, conn.request_path, AgentSignature.body_hash(body)) do
          :ok -> Plug.Conn.assign(conn, :agent_signature_verified, true)
          {:kill_switch, code} -> kill_switch_resp(conn, code)
          {:error, reason} -> invalid_resp(conn, reason)
        end

      _ ->
        invalid_resp(conn, :missing_header)
    end
  end

  defp kill_switch_resp(conn, code) do
    _ = T37CircuitBreaker.report("INJ-F06")

    RouterHelpers.json_resp(conn, 503, %{
      error: :kill_switch,
      code: code,
      reset: :human_signature_only
    })
    |> halt()
  end

  defp invalid_resp(conn, reason) do
    RouterHelpers.json_resp(conn, 403, %{error: :agent_signature_invalid, reason: reason})
    |> halt()
  end

  @spec header(Plug.Conn.t(), binary()) :: {:ok, binary()} | {:error, :missing_header}
  defp header(conn, name) do
    case Plug.Conn.get_req_header(conn, name) do
      [value | _] when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, :missing_header}
    end
  end
end
