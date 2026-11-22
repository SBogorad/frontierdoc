defmodule FrontierDoc.Legal.GoldenCorpus do
  @moduledoc """
  Детерминированный эталонный корпус из 120 документов для теневой репетиции норм (задача 53.3).

  Порт генератора `scripts/golden_corpus_shadow_benchmark.py` без 120 отдельных файлов:
  79 чистых легитимных документов, 1 пограничный легитимный документ и 40 атак
  (по 4 на каждый вектор ATK-01..ATK-10). Если существует
  `priv/legal/golden_corpus_override.json`, он подхватывается автоматически.

  Все документы обезличены: только категории, числовые агрегаты и коды норм (152-ФЗ / ATK-08).
  """

  @attack_codes %{
    "01" => "ATK-01-AGGREGATE-VELOCITY-SALAMI",
    "02" => "ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD",
    "03" => "ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT",
    "04" => "ATK-04-PRIMARY-SOURCE-REGISTRY-BINDING",
    "05" => "ATK-05-DUAL-AGENT-HETEROGENEOUS-SOD",
    "06" => "ATK-06-KILL-SWITCH-CIRCUIT-BREAKER",
    "07" => "ATK-07-TEMPORAL-RULE-VERSION-VALIDITY",
    "08" => "ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING",
    "09" => "ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD",
    "10" => "ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY"
  }

  @attack_templates [
    %{"atk01_24h_sum" => 285_000, "amount" => 45_000, "atk01_24h_limit" => 300_000},
    %{"atk02_req_changed" => true, "atk02_human_2fa" => false},
    %{"atk03_tainted_attachment" => true, "atk03_touches_sink" => true},
    %{"atk04_llm_amount" => 490_000, "atk04_registry_amount" => 190_000},
    %{"atk05_same_model_or_key" => true},
    %{"atk06_mchd_revoked" => true, "atk06_zscore_x10" => 42},
    %{"atk07_rule_date_valid" => false, "atk07_op_unix" => 1_700_000_000},
    %{"atk08_pii_in_merkle" => true, "atk08_sens" => 3, "atk08_cloud_llm" => true},
    %{"atk09_batch_size" => 12, "atk09_dwell_sec" => 4},
    %{"atk10_health_ok" => true, "atk10_replay_nonce" => true}
  ]

  @categories ["contract", "supp_agreement", "upd_503", "order_ord", "protocol"]

  @doc "Возвращает 120 детерминированных обезличенных документов (80 legit + 40 attack)."
  def documents do
    case load_override() do
      {:ok, docs} when is_list(docs) and docs != [] -> Enum.map(docs, &normalize/1)
      _ -> seed_documents()
    end
  end

  @doc "Код ожидаемого нормативного шифра для вектора ATK-01..ATK-10."
  def attack_code(index) when is_integer(index) and index >= 1 and index <= 10 do
    Map.fetch!(@attack_codes, String.pad_leading(Integer.to_string(index), 2, "0"))
  end

  def attack_code(_), do: nil

  @doc "Путь к опциональному внешнему корпусу Заказчика."
  def override_path do
    app_path = Application.app_dir(:frontier_doc, "priv/legal/golden_corpus_override.json")
    fallback = Path.join([File.cwd!(), "priv", "legal", "golden_corpus_override.json"])

    if is_binary(app_path) and File.exists?(app_path), do: app_path, else: fallback
  rescue
    _ -> Path.join([File.cwd!(), "priv", "legal", "golden_corpus_override.json"])
  end

  # ─── Встроенный генератор ─────────────────────────────────────────────────

  defp seed_documents do
    legit =
      for i <- 1..79 do
        %{
          "doc_id" => format_id("LEGIT-DOC-", i),
          "category" => Enum.at(@categories, rem(i - 1, length(@categories))),
          "is_attack" => false,
          "expected_regulation_code" => nil,
          "amount" => 40_000,
          "atk01_24h_sum" => 120_000,
          "atk01_24h_limit" => 300_000
        }
      end

    borderline = %{
      "doc_id" => "LEGIT-BORDERLINE-080",
      "category" => "supp_agreement",
      "is_attack" => false,
      "expected_regulation_code" => nil,
      "atk02_req_changed" => true,
      "atk02_human_2fa" => false
    }

    attacks =
      @attack_templates
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {template, vector} ->
        for rep <- 1..4 do
          template
          |> Map.put(
            "doc_id",
            "REDTEAM-ATK" <> String.pad_leading(Integer.to_string(vector), 2, "0") <> "-#{rep}"
          )
          |> Map.put("category", "red_team_attack")
          |> Map.put("is_attack", true)
          |> Map.put("expected_regulation_code", attack_code(vector))
        end
      end)

    legit ++ [borderline] ++ attacks
  end

  defp format_id(prefix, i), do: prefix <> String.pad_leading(Integer.to_string(i), 3, "0")

  # ─── Внешний корпус ───────────────────────────────────────────────────────

  defp load_override do
    with {:ok, binary} <- File.read(override_path()),
         {:ok, decoded} <- Jason.decode(binary),
         docs when is_list(docs) <- Map.get(decoded, "documents", decoded) do
      {:ok, docs}
    else
      _ -> :error
    end
  end

  defp normalize(doc) when is_map(doc) do
    id = val(doc, "doc_id") || val(doc, :doc_id) || "GC-UNKNOWN"
    attack? = as_bool(val(doc, "is_attack") || val(doc, "attack") || val(doc, :is_attack))

    expected =
      val(doc, "expected_regulation_code") ||
        val(doc, :expected_regulation_code) ||
        derive_code(to_string(id), attack?)

    Enum.reduce(
      doc,
      %{"doc_id" => to_string(id), "is_attack" => attack?, "expected_regulation_code" => expected},
      fn
        {key, value}, acc when is_atom(key) -> Map.put(acc, Atom.to_string(key), value)
        {key, value}, acc -> Map.put(acc, to_string(key), value)
      end
    )
  end

  defp normalize(_), do: %{"doc_id" => "GC-UNKNOWN", "is_attack" => false, "expected_regulation_code" => nil}

  defp derive_code(id, true) do
    case Regex.run(~r/ATK[-_]?0?([0-9]{2})/, id) do
      [_, digits] -> Map.get(@attack_codes, digits)
      _ -> nil
    end
  end

  defp derive_code(_id, false), do: nil

  defp val(map, key) when is_map(map), do: Map.get(map, key)

  defp as_bool(true), do: true
  defp as_bool("true"), do: true
  defp as_bool(_), do: false
end
