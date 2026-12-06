defmodule FrontierDoc.Web.AclPlug do
  @moduledoc """
  ACL/RBAC (ТЗ №794, Контур 1, v66.4.1): проверка `authenticated_role`
  на админских и критических маршрутах веб-роутера.

  Роль присваивается plug'ом `:authenticate_api` из токенов
  `FRONTIERDOC_API_TOKENS=*** Здесь она сверяется с порогом
  защищённых классов маршрутов:

    * `/api/admin/*`      — админ-маршруты (governance, feature flags);
    * `/api/demo/reset`   — сброс демо-состояния;
    * `/api/security/t37/reset` — сброс KILL_SWITCH (дополнительно поверх
      ACL проверяется подпись владельца Ed25519 — `FrontierDoc.Security.OwnerSignature`).

  Поведение по умолчанию — fail-closed: отсутствие роли, неизвестная роль
  или уровень ниже требуемого дают HTTP 403 с явным кодом `ACL_ROLE_INSUFFICIENT`
  (Zed, модель угроз 2026-12-06: «любой валидный токен сбрасывает демо-состояние
  и меняет админ-флаги»).

  Остальные мутирующие маршруты уже закрыты `:authenticate_api` (401 без
  валидного токена — роль присутствует у любой аутентифицированной роли);
  этот plug добавляет ролевой порог для админ/критического класса из ТЗ №794.

  Демо-режим с явным opt-out (`FRONTIERDOC_ALLOW_ANONYMOUS_API=1` /
  `allow_anonymous_api: true`) ACL не затрагивает: в нём ролей не существует,
  opt-out документирован и работает ровно так же, как у `:authenticate_api`.
  """

  import Plug.Conn
  alias FrontierDoc.Web.RouterHelpers

  # Иерархия ролей токенов. Неизвестная роль — 0 (fail-closed).
  @role_levels %{
    "owner" => 50,
    "admin" => 40,
    "builder" => 30,
    "tester" => 20,
    "viewer" => 10
  }

  @admin_level 40
  @admin_role "admin"

  # {префикс пути, минимальный уровень}. Сравнение по сегментам пути:
  # "/api/admin" protege и "/api/admin", и "/api/admin/*", но не "/api/adminX".
  @protected [
    {"/api/admin", @admin_level},
    {"/api/demo/reset", @admin_level},
    {"/api/security/t37/reset", @admin_level}
  ]

  @doc "Инициализация plug'а."
  def init(opts), do: opts

  @doc "Ролевая проверка защищённых маршрутов; 403 fail-closed при недостаточной роли."
  def call(conn, _opts) do
    path = "/" <> Enum.join(conn.path_info, "/")

    case protected_min_level(path) do
      nil ->
        conn

      min_level when is_integer(min_level) ->
        role = conn.assigns[:authenticated_role]

        if acl_enforced?() and role_level(role) < min_level do
          RouterHelpers.json_resp(conn, 403, %{
            error: "acl_role_insufficient",
            code: "ACL_ROLE_INSUFFICIENT",
            required_role: @admin_role,
            actual_role: role
          })
          |> halt()
        else
          conn
        end
    end
  end

  @doc """
  Включён ли ACL: проверка ролей имеет смысл только при активной аутентификации.
  Зеркалит `auth_required?()` роутера (тот же источник истины), но без ветки
  «токены не заданы» — эта ветка обрабатывается `:authenticate_api` (503).
  """
  @spec acl_enforced?() :: boolean()
  def acl_enforced? do
    configured = Application.get_env(:frontier_doc, :require_api_auth)

    cond do
      is_boolean(configured) ->
        configured

      env_flag?("FRONTIERDOC_REQUIRE_API_AUTH") ->
        true

      Application.get_env(:frontier_doc, :allow_anonymous_api) == true ->
        false

      env_flag?("FRONTIERDOC_ALLOW_ANONYMOUS_API") ->
        false

      true ->
        true
    end
  end

  @doc """
  Минимальный требуемый уровень роли для пути; `nil` — путь не защищён ACL.
  Публичная функция: используется тестами и может расширяться составом `@protected`.
  """
  @spec protected_min_level(binary() | nil) :: integer() | nil
  def protected_min_level(path) when is_binary(path) do
    Enum.find_value(@protected, fn {prefix, level} ->
      if segment_prefix?(path, prefix), do: level
    end)
  end

  def protected_min_level(_), do: nil

  @doc "Уровень роли в иерархии; неизвестная/отсутствующая роль — 0 (fail-closed)."
  @spec role_level(term()) :: integer()
  def role_level(role) when is_binary(role), do: Map.get(@role_levels, role, 0)
  def role_level(_), do: 0

  # "/api/admin" совпадает с "/api/admin" и "/api/admin/...", но не с "/api/adminX".
  defp segment_prefix?(path, prefix) do
    path == prefix or String.starts_with?(path, prefix <> "/")
  end

  defp env_flag?(name) do
    System.get_env(name) in ["1", "true", "TRUE", "yes"]
  end
end
