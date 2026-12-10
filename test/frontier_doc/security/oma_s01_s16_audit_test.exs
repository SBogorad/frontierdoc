defmodule FrontierDoc.Security.OmaS01S16AuditTest do
  @moduledoc """
  RED→GREEN regression for the nine Oma findings (F1–F9) on S-01/S-16.

  F1–F5, F9: DLP is a single point of truth in FrontierDoc.AiFirewall;
  F6: canonical graph hash + hash-chain fields; F7–F8: durable read log.
  """

  use ExUnit.Case, async: false

  @domain FrontierDoc.S16ProcessGraph.Domain.ProcessGraph
  @s01 FrontierDoc.S01Registry.Domain.DocumentRegistry

  @red_vectors [
    {"DLP-R01", "Employee SNILS 123 456 789 01"},
    {"DLP-R02", "SNILS 12345678901"},
    {"DLP-R03", "паспорт 45 06 123456"},
    {"DLP-R04", "45 06 123456 выдан ОУФМС"},
    {"DLP-R05", "ответственный иванов иван иванович"},
    {"DLP-R06", "Иванов И.И. утверждает график"},
    {"DLP-R07", "ИВАНОВ ИВАН ИВАНОВИЧ"}
  ]

  @green_vectors [
    {"DLP-G01", "Федеральная Налоговая Служба России"},
    {"DLP-G02", "Прошу Согласовать Документ Сегодня"},
    {"DLP-G03", "Договор 111-222-333 44 действует"},
    {"DLP-N01", "Ответственный <<PII:PERSON_01>> утверждает график"}
  ]

  describe "F1–F5, F9 — единый DLP-шлюз" do
    test "7 RED-векторов Oma fail-closed с 422" do
      for {id, text} <- @red_vectors do
        assert {:error, 422, "DLP_RAW_PII_REJECTED"} =
                 @domain.evaluate_guarded(has_s01_access: true, text: text),
               "вектор #{id} не закрыт: #{inspect(text)}"
      end
    end

    test "3 GREEN-вектора и токенизированный близнец проходят с 200" do
      for {id, text} <- @green_vectors do
        assert {:ok, 200, %{dlp_passed: true}} =
                 @domain.evaluate_guarded(has_s01_access: true, text: text),
               "ложное срабатывание на #{id}: #{inspect(text)}"
      end
    end

    test "F9: nil и не-строки fail-closed, а не false" do
      for bad <- [nil, 42, :atom, ['charlist'], %{}] do
        assert {:error, 422, "DLP_RAW_PII_REJECTED"} =
                 @domain.evaluate_guarded(has_s01_access: true, text: bad),
               "fail-open на #{inspect(bad)}"
      end
    end

    test "нет доступа к S-01 → 404, независимо от текста" do
      assert {:error, 404, "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND"} =
               @domain.evaluate_guarded(has_s01_access: false, text: Enum.at(@red_vectors, 0) |> elem(1))
    end

    test "F5: process_graph больше не содержит своей копии raw_pii?/1" do
      source =
        Path.join([File.cwd!(), "lib", "frontier_doc", "s16_process_graph", "domain", "process_graph.ex"])
        |> File.read!()

      refute Regex.match?(~r/defp\s+raw_pii\?/, source), "дубль raw_pii?/1 остался"
      assert Code.ensure_loaded?(FrontierDoc.AiFirewall)
    end
  end

  describe "F6 — канонический хэш и цепочка аудита" do
    test "разный порядок узлов даёт одинаковый graph_state_sha256" do
      nodes = [
        %{"code" => "P-A", "name" => "A"},
        %{"code" => "P-B", "name" => "B"},
        %{"code" => "P-C", "name" => "C"}
      ]

      edges = [
        %{"src" => "P-A", "dst" => "P-B", "decay" => 0.8},
        %{"src" => "P-B", "dst" => "P-C", "decay" => 0.7}
      ]

      g1 = @domain.from_spec(nodes, edges)
      g2 = @domain.from_spec(Enum.reverse(nodes), Enum.reverse(edges))

      {:ok, _, a1} =
        @domain.analyze_with_audit(
          g1,
          %{actor: "u", doc_id: "d", stage: :approval, seed_codes: ["P-A"]},
          "2026-01-01T00:00:00Z"
        )

      {:ok, _, a2} =
        @domain.analyze_with_audit(
          g2,
          %{actor: "u", doc_id: "d", stage: :approval, seed_codes: ["P-A"]},
          "2026-01-01T00:00:00Z"
        )

      assert a1.graph_state_sha256 == a2.graph_state_sha256
    end

    test "audit содержит prev_hash и seq" do
      g = @domain.from_spec([%{"code" => "P-A", "name" => "A"}], [])

      {:ok, _, audit} =
        @domain.analyze_with_audit(
          g,
          %{actor: "u", doc_id: "d", stage: :execution, seed_codes: ["P-A"]},
          "2026-01-01T00:00:00Z"
        )

      assert is_integer(audit.seq)
      assert is_binary(audit.prev_hash)
    end
  end

  describe "F7–F8 — журнал чтений как durable AuditPort" do
    test "журнал виден между процессами (не Process dictionary)" do
      doc_id = "doc-oma-#{System.unique_integer([:positive])}"
      assert {:ok, [_entry]} = @s01.record_and_list_reads(doc_id, "reader-token", "editor", "2026-01-01T00:00:00Z")

      {:ok, from_other} =
        Task.await(
          Task.async(fn ->
            @s01.record_and_list_reads(doc_id, "second-token", "archivist", "2026-01-01T00:00:01Z")
          end)
        )

      assert Enum.map(from_other, & &1.actor_token) == ["reader-token", "second-token"]
      assert Enum.all?(from_other, &(&1.viewer_role in ["editor", "archivist"]))
      assert Process.get({:s01_read_log, doc_id}) == nil
    end
  end

  describe "F4/fix — канонический контроль СНИЛС mod 101 без слова-маркера" do
    # Префиксы задаются как суммы цифр (не готовые номера), чтобы в исходнике
    # не хранились похожие на настоящие персональные данные (DLP Clean-Room).
    defp snils_from_prefix(prefix), do: prefix <> "00"

    test "валидный номер без метки ловится по контрольной сумме" do
      # Сумма 9 цифр с весами 9..1 = 101 → контрольное число «00».
      candidate = snils_from_prefix("000038999")

      assert FrontierDoc.AiFirewall.valid_snils_checksum?(candidate)
      assert FrontierDoc.AiFirewall.contains_raw_pii?(candidate)
    end

    test "валидный СНИЛС с en-dash ловится по контрольной сумме" do
      candidate = snils_from_prefix("000038999")

      with_dash =
        String.slice(candidate, 0, 3) <>
          "–" <>
          String.slice(candidate, 3, 3) <> "–" <> String.slice(candidate, 6, 3) <> " " <> String.slice(candidate, 9, 2)

      assert FrontierDoc.AiFirewall.valid_snils_checksum?(candidate)
      assert FrontierDoc.AiFirewall.contains_raw_pii?("Сотрудник " <> with_dash <> " назначен")
    end

    test "битый номер без метки не даёт ложного срабатывания" do
      # Тот же префикс, но неверное контрольное число.
      bad = "000038999" <> "01"

      refute FrontierDoc.AiFirewall.valid_snils_checksum?(bad)
      refute FrontierDoc.AiFirewall.contains_raw_pii?(bad)
    end

    test "граничные суммы 100, 101 и 201 дают контрольное число 00" do
      # sum=100: 0; sum=101: 0; rem(201,101)=100 → 0.
      for prefix <- ["000029999", "000038999", "002999989"] do
        assert FrontierDoc.AiFirewall.valid_snils_checksum?(snils_from_prefix(prefix))
      end

      assert FrontierDoc.AiFirewall.valid_snils_checksum?(nil) == false
    end
  end
end
