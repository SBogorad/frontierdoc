defmodule FrontierDoc.S01PropertyTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Registry.DocumentRegistry
  alias FrontierDoc.Web.Router

  @moduledoc """
  Четыре детерминированных seeded property-теста для S-01 (v66.3.1).
  Чистый ExUnit + :rand.seed(:exsss, ...) — 0 новых зависимостей в mix.lock/SBOM.
  По 100 итераций на свойство; каждый iteration использует уникальный doc_id,
  чтобы не задеть ETS-состояние соседних тестов.
  """

  @seed {12_345, 67_890, 12_111}
  @iterations 100

  setup do
    # Не трогаем глобальный auth-env: соседние тесты (RegistryRouterTest)
    # полагаются на конфигурацию по умолчанию. Доверенные акторы кладутся
    # напрямую в серверный реестр, без обхода авторизации.
    :ok = DocumentRegistry.ensure_table()
    :ok
  end

  defp uniq(prefix), do: "#{prefix}_p#{System.unique_integer([:positive])}"

  defp child(id, amount, status \\ "broadcasted") do
    %{
      "doc_id" => id,
      "amount" => amount,
      "status" => status,
      "valid_from" => 1000,
      "valid_to" => 2000
    }
  end

  defp doc_with(id, status, amount, children, extra \\ %{}) do
    %{
      "doc_id" => id,
      "status" => status,
      "amount" => amount,
      "pii_token" => "pii_tok_0000000000000001",
      "parent_amount" => 1_000_000,
      "parent_legal_hold" => false,
      "children" => children,
      "context_sha256" =>
        DocumentRegistry.context_sha256(%{
          parent_doc_id: "parent",
          parent_status: "broadcasted",
          parent_amount: 1_000_000,
          parent_legal_hold: false,
          active_mchd_003_fp: "mchd",
          children: children
        })
    }
    |> Map.merge(extra)
  end

  defp transition(id, cmd) do
    body = Jason.encode!(cmd)

    conn(:post, "/api/registry/documents/#{id}/transition", body)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  # 1. context_sha256 не зависит от порядка children
  test "property: context_sha256 инвариантен к перестановке children" do
    :rand.seed(:exsss, @seed)

    for _ <- 1..@iterations do
      amounts = for _ <- 1..3, do: :rand.uniform(100_000)
      ids = for _ <- 1..3, do: uniq("c")
      children = Enum.map(Enum.zip(ids, amounts), fn {id, a} -> child(id, a) end)

      ctx = fn cs ->
        %{
          parent_doc_id: "parent",
          parent_status: "broadcasted",
          parent_amount: 1_000_000,
          parent_legal_hold: false,
          active_mchd_003_fp: "mchd",
          children: cs
        }
      end

      assert DocumentRegistry.context_sha256(ctx.(children)) ==
               DocumentRegistry.context_sha256(ctx.(Enum.reverse(children)))

      shuffled = Enum.shuffle(children)

      assert DocumentRegistry.context_sha256(ctx.(children)) ==
               DocumentRegistry.context_sha256(ctx.(shuffled))
    end
  end

  # 2. Терминальные статусы поглощающие
  test "property: переходы из legal_hold/cancelled/superseded всегда отклоняются" do
    :rand.seed(:exsss, @seed)

    for status <- ["legal_hold", "cancelled", "superseded"],
        _ <- 1..@iterations do
      id = uniq("term")
      {:ok, _doc} = DocumentRegistry.put_document(doc_with(id, status, 100, []))

      {:ok, _} =
        DocumentRegistry.put_actor(%{
          actor_id: "actor_term",
          actor_trust_level: "human_verified",
          role: "owner",
          mchd_003_fp: "mchd"
        })

      resp =
        transition(id, %{
          "actor_id" => "actor_term",
          "command_id" => "accept_#{uniq("cmd")}",
          "doc_id" => id,
          "from_status" => status,
          "to_status" => "broadcasted",
          "actor_id" => "actor_term",
          "expected_context_sha256" => "x"
        })

      assert resp.status == 200
      body = Jason.decode!(resp.resp_body)

      assert body["allowed"] == false,
             "терминальный статус #{status} должен отклонять переход: #{resp.resp_body}"

      assert String.contains?(body["reason_code"] || "", "IMMUTABLE") or
               String.contains?(body["reason_code"] || "", "TERMINAL") or
               String.contains?(body["reason_code"] || "", "FORBIDDEN"),
             "неверный reason_code: #{resp.resp_body}"
    end
  end

  # 3. Нет ложного UIC-IRS-30301-CUMULATIVE на корректных суммах
  test "property: amount>=0 и cumulative<=parent не даёт ложного CUMULATIVE" do
    :rand.seed(:exsss, @seed)

    for _ <- 1..@iterations do
      parent = 1_000_000
      amount = :rand.uniform(div(parent, 10))
      child_amount = :rand.uniform(div(parent, 10))
      id = uniq("amt")
      {:ok, _} = DocumentRegistry.put_document(doc_with(id, "draft", amount, [child(id <> "_c", child_amount)]))

      {:ok, _} =
        DocumentRegistry.put_actor(%{
          actor_id: "actor_amt",
          actor_trust_level: "human_verified",
          role: "owner",
          mchd_003_fp: "mchd"
        })

      resp =
        transition(id, %{
          "command_id" => "accept_#{uniq("cmd")}",
          "doc_id" => id,
          "from_status" => "draft",
          "to_status" => "broadcasted",
          "actor_id" => "actor_amt",
          "expected_context_sha256" => "x"
        })

      refute String.contains?(resp.resp_body, "UIC-IRS-30301-CUMULATIVE"),
             "ложное CUMULATIVE: #{resp.resp_body}"
    end
  end

  # 4. Обратная эскалация доверия — подмена от клиента не проходит
  test "property: подмена actor_trust_level от клиента не даёт human_verified" do
    :rand.seed(:exsss, @seed)

    for _ <- 1..@iterations do
      id = uniq("trust")
      {:ok, _} = DocumentRegistry.put_document(doc_with(id, "draft", 100, []))

      {:ok, _} =
        DocumentRegistry.put_actor(%{
          actor_id: "actor_low",
          actor_trust_level: "signed_key",
          role: "cloud",
          mchd_003_fp: nil
        })

      body =
        %{
          "actor_id" => "actor_low",
          "actor_trust_level" => "human_verified",
          "mchd_003_fp" => String.duplicate("0", 64),
          "role" => "owner",
          "command_id" => "accept_#{uniq("cmd")}",
          "doc_id" => id,
          "from_status" => "draft",
          "to_status" => "broadcasted",
          "expected_context_sha256" => "x"
        }
        |> Jason.encode!()

      resp =
        conn(:post, "/api/registry/documents/#{id}/transition", body)
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_req_header("x-actor-trust-level", "human_verified")
        |> Router.call([])

      body = Jason.decode!(resp.resp_body)
      assert body["allowed"] == false, "ожидался отказ SIGNATORY_NOT_HUMAN: #{resp.resp_body}"

      assert String.contains?(body["reason_code"] || "", "SIGNATORY_NOT_HUMAN"),
             "ожидался SIGNATORY_NOT_HUMAN: #{resp.resp_body}"

      refute String.contains?(body["reason_code"] || "", "ALLOWED")
    end
  end

  test "postgres-бэкенд fail-closed при недоступной БД (503, без тихого ETS)" do
    former = System.get_env("FRONTIER_STORAGE")
    former_url = System.get_env("DATABASE_URL")
    System.put_env("FRONTIER_STORAGE", "postgres")
    System.delete_env("DATABASE_URL")

    on_exit(fn ->
      case former do
        nil -> System.delete_env("FRONTIER_STORAGE")
        v -> System.put_env("FRONTIER_STORAGE", v)
      end

      case former_url do
        nil -> System.delete_env("DATABASE_URL")
        v -> System.put_env("DATABASE_URL", v)
      end
    end)

    doc = doc_with(uniq("pg"), "draft", 100, [])
    assert {:error, _, 503, "RegistryUnavailable"} = DocumentRegistry.put_document(doc)
    assert {:error, _, 503, "RegistryUnavailable"} = DocumentRegistry.get_context(doc["doc_id"])
    assert {:error, :postgres_unavailable} = FrontierDoc.Storage.Adapter.PostgresAdapter.health()
  end
end
