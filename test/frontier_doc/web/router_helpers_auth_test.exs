defmodule FrontierDoc.Web.RouterHelpersAuthTest do
  @moduledoc """
  v66.5.1 (хвост №810): `auth_required?` — ЕДИНСТВЕННЫЙ источник истины.

  До правки предикат существовал в двух экземплярах: приватный
  `Router.auth_required?/0` и публичный `AclPlug.acl_enforced?/0` («зеркалит
  роутер»). Две копии одной политики расходятся молча: правка одной оставляет
  вторую permissive, и аутентификация/ACL начинают disagree.

  Тесты фиксируют обе стороны: (1) архитектурную — собственных определений
  предиката в `router.ex`/`acl_plug.ex` нет, оба вызывают
  `RouterHelpers.auth_required?/0`; (2) поведенческую — все четыре ветки
  единого предиката, включая fail-closed умолчание.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Web.RouterHelpers

  # Инвариант безопасности, который фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["AUTH-03"]

  @web_dir Path.expand("../../../lib/frontier_doc/web", __DIR__)

  defp src(name), do: File.read!(Path.join(@web_dir, name))

  setup do
    prev = %{
      required: Application.get_env(:frontier_doc, :require_api_auth),
      anon: Application.get_env(:frontier_doc, :allow_anonymous_api),
      env_required: System.get_env("FRONTIERDOC_REQUIRE_API_AUTH"),
      env_anon: System.get_env("FRONTIERDOC_ALLOW_ANONYMOUS_API")
    }

    # Чистый лист: ни app env, ни переменных окружения.
    Application.delete_env(:frontier_doc, :require_api_auth)
    Application.delete_env(:frontier_doc, :allow_anonymous_api)
    System.delete_env("FRONTIERDOC_REQUIRE_API_AUTH")
    System.delete_env("FRONTIERDOC_ALLOW_ANONYMOUS_API")

    on_exit(fn ->
      restore_app_env(:require_api_auth, prev.required)
      restore_app_env(:allow_anonymous_api, prev.anon)
      restore_env("FRONTIERDOC_REQUIRE_API_AUTH", prev.env_required)
      restore_env("FRONTIERDOC_ALLOW_ANONYMOUS_API", prev.env_anon)
    end)

    :ok
  end

  defp restore_app_env(key, nil), do: Application.delete_env(:frontier_doc, key)
  defp restore_app_env(key, value), do: Application.put_env(:frontier_doc, key, value)

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)

  # ─── Архитектура: одна реализация ─────────────────────────────────────────

  test "AUTH-03: предикаты аутентификации определены только в RouterHelpers" do
    for file <- ~w(router.ex acl_plug.ex) do
      source = src(file)

      refute source =~ ~r/defp?\s+auth_required\?/,
             "#{file}: остался собственный auth_required? — вторая копия политики"

      refute source =~ ~r/defp?\s+anonymous_api_allowed\?/,
             "#{file}: остался собственный anonymous_api_allowed?"

      refute source =~ ~r/defp?\s+env_flag\?/,
             "#{file}: остался собственный env_flag?"

      refute source =~ ~r/defp?\s+acl_enforced\?/,
             "#{file}: остался собственный acl_enforced?"
    end

    helpers = src("router_helpers.ex")
    assert helpers =~ ~r/def auth_required\?/
    assert helpers =~ ~r/def anonymous_api_allowed\?/
    assert helpers =~ ~r/def env_flag\?/
  end

  test "AUTH-03: роутер и AclPlug вызывают единый предикат" do
    # Роутер импортирует RouterHelpers: вызов без квалификации, а локальное
    # определение auth_required?/0 при импорте даёт ошибку компиляции
    # («conflicts with local function») — копию нельзя вернуть незаметно.
    assert src("router.ex") =~ "import FrontierDoc.Web.RouterHelpers"
    assert src("router.ex") =~ "not auth_required?()"

    # AclPlug обращается по алиасу.
    assert src("acl_plug.ex") =~ "alias FrontierDoc.Web.RouterHelpers"
    assert src("acl_plug.ex") =~ "RouterHelpers.auth_required?"
  end

  # ─── Поведение: четыре ветки ──────────────────────────────────────────────

  test "AUTH-03: по умолчанию аутентификация требуется (fail-closed)" do
    assert RouterHelpers.auth_required?()
  end

  test "AUTH-03: явный app env — источник истины" do
    Application.put_env(:frontier_doc, :require_api_auth, false)
    refute RouterHelpers.auth_required?()

    Application.put_env(:frontier_doc, :require_api_auth, true)
    assert RouterHelpers.auth_required?()
  end

  test "AUTH-03: env-флаги включают и выключают требование" do
    System.put_env("FRONTIERDOC_REQUIRE_API_AUTH", "1")
    assert RouterHelpers.auth_required?()

    System.delete_env("FRONTIERDOC_REQUIRE_API_AUTH")
    System.put_env("FRONTIERDOC_ALLOW_ANONYMOUS_API", "true")
    refute RouterHelpers.auth_required?()
  end

  test "AUTH-03: неизвестное значение флага не открывает анонимный доступ" do
    System.put_env("FRONTIERDOC_ALLOW_ANONYMOUS_API", "maybe")
    assert RouterHelpers.auth_required?()

    System.put_env("FRONTIERDOC_ALLOW_ANONYMOUS_API", "0")
    assert RouterHelpers.auth_required?()
  end
end
