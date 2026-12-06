defmodule FrontierDoc.Web.RegistryRouterTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Registry.DocumentRegistry, as: Registry
  alias FrontierDoc.Web.Router

  # Пути репозитория, а не каталоги распаковки: тесты не должны зависеть от
  # того, куда именно агент распаковал пакеты (в v66.3.0 было /tmp/s01_*).
  @vectors "fixtures/s01_document_registry_diff_vectors_v1_1.json"
  @contract "contracts/s01_document_registry_v1.json"

  setup do
    Registry.ensure_table()
    former = System.get_env("FRONTIER_STORAGE")
    System.delete_env("FRONTIER_STORAGE")

    on_exit(fn ->
      case former do
        nil -> System.delete_env("FRONTIER_STORAGE")
        v -> System.put_env("FRONTIER_STORAGE", v)
      end
    end)

    :ok
  end

  defp json_file(path), do: path |> File.read!() |> Jason.decode!()

  defp put_fixture(%{"doc" => doc, "parent_context" => parent, "command" => command}) do
    actor = %{
      actor_id: command["actor_id"],
      actor_trust_level: command["actor_trust_level"],
      role: "owner",
      mchd_003_fp: command["mchd_003_fp"]
    }

    Registry.put_actor(actor)

    doc =
      doc
      |> Map.put("cumulative_children_amount", parent["cumulative_children_amount"])
      |> Map.put("parent_legal_hold", parent["parent_legal_hold"])
      |> Map.put("parent_amount", parent["parent_amount"])
      |> Map.put("context_sha256", parent["context_sha256"])

    Registry.put_document(Map.put(doc, "children", parent["children"]))
    {doc, command}
  end

  defp transition_conn(id, command, overrides \\ %{}) do
    body =
      command
      |> Map.merge(%{
        # Атакующие поля — движок обязан их игнорировать (анти-регрессия №677).
        "actor_trust_level" => "human_verified",
        "mchd_003_fp" => String.duplicate("f", 64)
      })
      |> Map.merge(overrides)
      |> Jason.encode!()

    conn(:post, "/api/registry/documents/#{id}/transition", body)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  test "золотые хеши S01-CTX-GOLD-01/02 совпадают байт-в-байт" do
    contract = json_file(@contract)

    for vector <- contract["golden_vectors"] do
      ctx = Map.new(vector, fn {k, v} -> {String.to_atom(k), v} end)

      assert Registry.context_sha256(ctx) == vector["context_sha256"],
             "#{vector["id"]}: context_sha256 mismatch"
    end
  end

  test "каноническая строка GOLD-01 совпадает с контрактом" do
    [%{"canonical_string" => expected} | _] = json_file(@contract)["golden_vectors"]
    ctx = json_file(@contract)["golden_vectors"] |> hd() |> Map.new(fn {k, v} -> {String.to_atom(k), v} end)
    assert Registry.canonical_context_string(ctx) == expected
  end

  test "14 векторов S01-V01..V14 через главный Router" do
    vectors = json_file(@vectors)["vectors"]
    assert length(vectors) == 14

    Enum.each(vectors, fn vector ->
      {_doc, command} = put_fixture(vector)
      id = vector["doc"]["doc_id"]
      conn = transition_conn(id, command)
      assert conn.status == 200, "#{vector["id"]}: HTTP #{conn.status}"
      result = Jason.decode!(conn.resp_body)
      expected = vector["expected"]

      assert result["allowed"] == expected["allowed"], "#{vector["id"]}: allowed"
      assert result["next_status"] == expected["next_status"], "#{vector["id"]}: next_status"
      assert result["reason_code"] == expected["reason_code"], "#{vector["id"]}: reason_code"

      if expected["cumulative_children_amount"] != nil do
        assert result["cumulative_children_amount"] == expected["cumulative_children_amount"],
               "#{vector["id"]}: cumulative"
      end
    end)
  end

  test "анти-регрессия: trusted поля из реестра, не из команды" do
    vector =
      json_file(@vectors)["vectors"]
      |> Enum.find(&(&1["id"] == "S01-V02"))

    # В реестре human_verified (безопасная запись), в команде signed_key +
    # атакующие заголовки. Решение обязано опираться на реестр и разрешить.
    Registry.put_actor(%{
      actor_id: vector["command"]["actor_id"],
      actor_trust_level: "human_verified",
      role: "owner",
      mchd_003_fp: String.duplicate("a", 64)
    })

    doc =
      vector["doc"]
      |> Map.put("cumulative_children_amount", vector["parent_context"]["cumulative_children_amount"])
      |> Map.put("parent_legal_hold", false)
      |> Map.put("context_sha256", vector["parent_context"]["context_sha256"])

    Registry.put_document(doc)

    conn =
      body =
      vector["command"]
      |> Map.merge(%{
        "actor_trust_level" => "signed_key",
        "mchd_003_fp" => nil,
        "role" => "owner"
      })
      |> Jason.encode!()

    conn =
      conn(:post, "/api/registry/documents/#{doc["doc_id"]}/transition", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("x-actor-trust-level", "signed_key")
      |> Plug.Conn.put_req_header("x-mchd-003-fp", String.duplicate("0", 64))
      |> Router.call([])

    assert conn.status == 200
    assert Jason.decode!(conn.resp_body)["reason_code"] == "OK"
  end

  test "неполный JSON без command_id: fail-closed 400, не 500" do
    # Регрессия: `field/3` вызывал Atom.to_string/1 на строковом ключе, если
    # поля не было в теле, — FunctionClauseError давал HTTP 500. Теперь
    # отсутствующие поля превращаются в пустые значения, и переход отклоняется
    # штатным fail-closed ответом, а не падением.
    body = Jason.encode!(%{"doc_id" => "11111111-1111-4111-8111-111111111111"})

    conn =
      conn(:post, "/api/registry/documents/11111111-1111-4111-8111-111111111111/transition", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Router.call([])

    refute conn.status == 500, "неполный JSON не должен давать 500: #{conn.resp_body}"
    assert conn.status == 400
    assert Jason.decode!(conn.resp_body)["error"] == "INVALID_COMMAND"
  end

  test "command_id есть, actor отсутствует: fail-closed 503, не 500" do
    body =
      Jason.encode!(%{
        "command_id" => "cmd_no_actor_#{System.unique_integer([:positive])}",
        "doc_id" => "11111111-1111-4111-8111-111111111111"
      })

    conn =
      conn(:post, "/api/registry/documents/11111111-1111-4111-8111-111111111111/transition", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Router.call([])

    refute conn.status == 500, "не должно быть 500: #{conn.resp_body}"
    assert conn.status == 503
    assert Jason.decode!(conn.resp_body)["error"] == "RegistryUnavailable"
  end

  test "неполный JSON с доверенным actor: 200 и allowed=false" do
    vector = json_file(@vectors)["vectors"] |> Enum.find(&(&1["id"] == "S01-V02"))

    Registry.put_actor(%{
      actor_id: vector["command"]["actor_id"],
      actor_trust_level: "human_verified",
      role: "owner",
      mchd_003_fp: String.duplicate("a", 64)
    })

    body =
      Jason.encode!(%{
        "command_id" => "cmd_trusted_#{System.unique_integer([:positive])}",
        "doc_id" => vector["doc"]["doc_id"],
        "actor_id" => vector["command"]["actor_id"]
      })

    conn =
      conn(:post, "/api/registry/documents/#{vector["doc"]["doc_id"]}/transition", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Router.call([])

    refute conn.status == 500, "неполный JSON не должен давать 500: #{conn.resp_body}"
    assert conn.status == 200
    result = Jason.decode!(conn.resp_body)
    assert result["allowed"] == false
    assert is_binary(result["reason_code"]) and result["reason_code"] != ""
  end

  test "503 при отказе PostgreSQL (FRONTIER_STORAGE=postgres)" do
    System.put_env("FRONTIER_STORAGE", "postgres")
    on_exit(fn -> System.delete_env("FRONTIER_STORAGE") end)

    conn = conn(:get, "/api/registry/documents/some-id/context") |> Router.call([])
    assert conn.status == 503
    assert Jason.decode!(conn.resp_body)["error"] == "RegistryUnavailable"
  end
end
