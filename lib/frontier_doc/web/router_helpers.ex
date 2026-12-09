defmodule FrontierDoc.Web.RouterHelpers do
  @moduledoc """
  Общие чистые хелперы HTTP-слоя, вынесенные из `FrontierDoc.Web.Router`
  (v63, Hermes, шаг 1 разрезки router.ex).

  Здесь только функции без состояния роутера: JSON-ответ, разбор целых из
  query, проверка идентификаторов, MIME по расширению. Контурные обработчики
  (`web/handlers/*.ex`) импортируют этот модуль вместо копирования кода.
  """
  import Plug.Conn

  @doc "JSON-ответ с корректным content-type."
  def json_resp(conn, status, data) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> send_resp(status, Jason.encode!(data))
  end

  @doc """
  Безопасный идентификатор документа/вложения: 1..128 байт, только
  `[A-Za-z0-9_-]`. Отсекает `..`, `/`, пустые и чрезмерно длинные значения
  до построения пути файловой системы.
  """
  def safe_id?(value) when is_binary(value) and byte_size(value) > 0 and byte_size(value) <= 128 do
    Regex.match?(~r/^[a-zA-Z0-9_-]+$/, value)
  end

  def safe_id?(_), do: false

  @doc "Целое из query-параметра: число проходит как есть, строка парсится, иначе default."
  def parse_int(val, _default) when is_integer(val), do: val

  def parse_int(val, default) when is_binary(val) do
    case Integer.parse(val) do
      {num, _} -> num
      :error -> default
    end
  end

  def parse_int(_, default), do: default

  # Незаданный эффект резолюций != нулевой: ROI считается только по явному числу.
  def parse_optional_int(value) when is_binary(value) and value != "",
    do: parse_int(value, nil)

  def parse_optional_int(_), do: nil

  @doc "Целое из query, ограниченное диапазоном; вне диапазона — default."
  def bounded_int(value, default, min, max) do
    parsed = parse_int(value, default)
    if is_integer(parsed) and parsed >= min and parsed <= max, do: parsed, else: default
  end

  @doc "MIME по расширению статического файла UI."
  def mime_for(path) do
    case Path.extname(path) do
      ".mjs" -> "text/javascript"
      ".js" -> "text/javascript"
      ".css" -> "text/css"
      ".html" -> "text/html"
      ".map" -> "application/json"
      ".webmanifest" -> "application/manifest+json"
      ".svg" -> "image/svg+xml"
      ".png" -> "image/png"
      _ -> "application/octet-stream"
    end
  end

  @doc """
  v57: `author_kind` определяется только сервером из проверенного Bearer-токена
  (роль из токена), никогда не из тела JSON. Список ролей ИИ — конфигурация сервера.
  """
  def verified_auth(conn) do
    role = conn.assigns[:authenticated_role]

    if is_binary(role) and role in ai_roles() do
      %{role: role, actor_kind: :ai_agent}
    else
      %{role: to_string(role || "anonymous"), actor_kind: :human}
    end
  end

  @doc """
  `actor_kind` в виде, пригодном для JSON. Внутри актора ИИ-агент представлен
  кортежем `{:ai_agent, role, limit}`, который `Jason` не кодирует; наружу отдаём
  строку `"ai_agent"` (роль отдельным полем), как уже делает `/api/state`.
  """
  def normalize_actor_kind(:human), do: "human"
  def normalize_actor_kind(:human_official), do: "human"
  def normalize_actor_kind({:ai_agent, _role, _limit}), do: "ai_agent"
  def normalize_actor_kind(other) when is_binary(other), do: other
  def normalize_actor_kind(_), do: "human"

  @doc """
  Документы с нормализованным `mandate.actor_kind`. Сырой кортеж в мандате
  (`{:ai_agent, role, limit}` из `SeedDemo`) ломает `Jason.encode!` — так отвечал 500
  `/api/audit/export` в v62.0.0.
  """
  def normalize_documents_actor_kind(docs) do
    Enum.map(docs, fn doc ->
      case Map.get(doc, :mandate) do
        %{actor_kind: kind} = mandate ->
          Map.put(doc, :mandate, Map.put(mandate, :actor_kind, normalize_actor_kind(kind)))

        _ ->
          doc
      end
    end)
  end

  @doc """
  Одна запись `/api/dispatch`: нормализует `mandate.actor_kind` перед `Jason.encode!`.
  Без этого `actor_kind=ai_agent` давал 500 (Protocol.UndefinedError для кортежа).
  """
  def normalize_dispatch_record(record) when is_map(record) do
    case Map.get(record, :mandate) do
      %{actor_kind: kind} = mandate ->
        Map.put(record, :mandate, Map.put(mandate, :actor_kind, normalize_actor_kind(kind)))

      _ ->
        record
    end
  end

  def normalize_dispatch_record(other), do: other

  @doc """
  Требуется ли аутентификация API — ЕДИНЫЙ источник истины для
  `FrontierDoc.Web.Router` и `FrontierDoc.Web.AclPlug` (v66.5.1, хвост №810).

  До правки предикат существовал в двух экземплярах (приватный в роутере и
  `AclPlug.acl_enforced?/0`, «зеркаливший» роутер): две копии одной политики
  расходятся молча — правка одной оставляет вторую permissive.

  Порядок: явный Application env `:require_api_auth` (boolean) → env-флаг
  `FRONTIERDOC_REQUIRE_API_AUTH` → явный демо-режим (`allow_anonymous_api` /
  `FRONTIERDOC_ALLOW_ANONYMOUS_API`) → fail-closed `true`.
  """
  @spec auth_required?() :: boolean()
  def auth_required? do
    configured = Application.get_env(:frontier_doc, :require_api_auth)

    cond do
      is_boolean(configured) -> configured
      env_flag?("FRONTIERDOC_REQUIRE_API_AUTH") -> true
      anonymous_api_allowed?() -> false
      true -> true
    end
  end

  @doc "Явный демо-режим без аутентификации API (app env или env-флаг)."
  @spec anonymous_api_allowed?() :: boolean()
  def anonymous_api_allowed? do
    Application.get_env(:frontier_doc, :allow_anonymous_api) == true or
      env_flag?("FRONTIERDOC_ALLOW_ANONYMOUS_API")
  end

  @doc "Переменная окружения как булев флаг: `1`/`true`/`TRUE`/`yes`."
  @spec env_flag?(binary()) :: boolean()
  def env_flag?(name), do: System.get_env(name) in ["1", "true", "TRUE", "yes"]

  @doc "Роли ИИ-агентов из `FRONTIERDOC_V57_AI_ROLES` (конфигурация сервера)."
  def ai_roles do
    System.get_env("FRONTIERDOC_V57_AI_ROLES", "laplace,agent_zed,zed,droid")
    |> String.split(",", trim: true)
  end
end
