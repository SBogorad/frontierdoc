defmodule FrontierDoc.LegalNlvkTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Legal.GoldenCorpus
  alias FrontierDoc.Legal.NlvkValidityWatchdog
  alias FrontierDoc.Legal.ShadowRehearsalEngine

  @now "2026-11-20T12:00:00Z"

  defp rule(overrides) do
    %{
      "regulation_code" => "NLVK-TEST-001",
      "rule_id" => "R-TEST-001",
      "status" => "ACTIVE",
      "owner_role" => "LegalRegistry",
      "parent_ref" => nil,
      "revision" => 1,
      "valid_from" => "2026-01-01T00:00:00Z",
      "valid_to" => "2027-01-01T00:00:00Z",
      "source_observed_at" => "2026-01-01T06:00:00Z"
    }
    |> Map.merge(overrides)
  end

  test "detects zombie ACTIVE rule with expired valid_to" do
    result = NlvkValidityWatchdog.check(now: @now, rules: [rule(%{"valid_to" => "2026-01-02T00:00:00Z"})])

    assert result.status == :alert
    assert result.counts.zombie_rule == 1
    assert "NLVK-TEST-001" in result.affected_codes
    assert result.rules_count == 1
  end

  test "detects orphan rule with empty owner" do
    result = NlvkValidityWatchdog.check(now: @now, rules: [rule(%{"owner_role" => "   "})])

    assert result.status == :alert
    assert result.counts.orphan_rule == 1
    assert "NLVK-TEST-001" in result.affected_codes
  end

  test "detects orphan rule with missing parent" do
    result = NlvkValidityWatchdog.check(now: @now, rules: [rule(%{"parent_ref" => "NO-SUCH-ACT"})])

    assert result.status == :alert
    assert result.counts.orphan_rule == 1
    assert result.counts.supersede_gap == 0
  end

  test "detects temporal collision of overlapping ACTIVE revisions" do
    r1 =
      rule(%{
        "valid_from" => "2026-01-01T00:00:00Z",
        "valid_to" => "2026-12-31T00:00:00Z"
      })

    r2 =
      rule(%{
        "rule_id" => "R-TEST-002",
        "valid_from" => "2026-06-01T00:00:00Z",
        "valid_to" => nil
      })

    result = NlvkValidityWatchdog.check(now: @now, rules: [r1, r2])

    assert result.status == :alert
    assert result.counts.temporal_collision == 1
    assert result.counts.zombie_rule == 0
  end

  test "detects supersede gap between consecutive revisions" do
    prev =
      rule(%{
        "status" => "SUPERSEDED",
        "revision" => 1,
        "valid_to" => "2026-06-01T00:00:00Z"
      })

    next =
      rule(%{
        "rule_id" => "R-TEST-002",
        "revision" => 2,
        "status" => "ACTIVE",
        "valid_from" => "2026-06-03T00:00:00Z"
      })

    result = NlvkValidityWatchdog.check(now: @now, rules: [prev, next])

    assert result.status == :alert
    assert result.counts.supersede_gap == 1
    assert result.counts.temporal_collision == 0
  end

  test "detects regulatory lag above 24 hours" do
    result =
      NlvkValidityWatchdog.check(
        now: @now,
        rules: [rule(%{"source_observed_at" => "2026-01-03T00:00:00Z"})]
      )

    assert result.status == :alert
    assert result.counts.regulatory_lag_alert == 1
  end

  test "seed registry is healthy and deterministic" do
    first = NlvkValidityWatchdog.check()
    second = NlvkValidityWatchdog.check()

    assert first.status == :ok
    assert first.rules_count >= 1

    assert first.counts == %{
             zombie_rule: 0,
             orphan_rule: 0,
             temporal_collision: 0,
             supersede_gap: 0,
             regulatory_lag_alert: 0
           }

    assert first.affected_codes == []
    assert String.ends_with?(first.checked_at_utc, "Z")
    assert first == second
    assert NlvkValidityWatchdog.registry_ok?()
  end

  test "missing seed fails closed" do
    result = NlvkValidityWatchdog.check(seed_path: "/tmp/no-such-nlvk-seed.json")

    assert result.status == :alert
    assert result.rules_count == 0
    assert Enum.all?(result.counts, fn {_class, count} -> count == 0 end)
  end

  test "invalid synthetic rules fail closed" do
    assert NlvkValidityWatchdog.check(rules: []).status == :alert
    assert NlvkValidityWatchdog.check(rules: [1, :bad]).status == :alert
  end

  test "postgres provider without pool fails closed" do
    previous = System.get_env("FRONTIER_STORAGE")
    System.put_env("FRONTIER_STORAGE", "postgres")

    try do
      assert NlvkValidityWatchdog.check().status == :alert
    after
      case previous do
        nil -> System.delete_env("FRONTIER_STORAGE")
        value -> System.put_env("FRONTIER_STORAGE", value)
      end
    end
  end

  test "golden corpus is deterministic 120 documents" do
    docs = GoldenCorpus.documents()

    assert length(docs) == 120
    assert docs == GoldenCorpus.documents()
    assert Enum.count(docs, & &1["is_attack"]) == 40
    assert Enum.reject(docs, & &1["is_attack"]) |> length() == 80
  end

  test "shadow rehearsal baseline has zero FNR and low FPR" do
    payload = %{"agent_24h_limit_rub" => 250_000}

    assert {:ok, result} =
             ShadowRehearsalEngine.run("PKG-A-STRICTER", [
               %{
                 "regulation_code" => "ATK-01-AGGREGATE-VELOCITY-SALAMI",
                 "status" => "PENDING_EFFECT",
                 "params" => payload
               }
             ])

    assert map_size(result) == 9
    assert result["candidate_package_id"] == "PKG-A-STRICTER"
    assert result["corpus_size"] == 120
    assert result["metrics_a"]["fnr"] == 0.0
    assert result["metrics_a"]["fpr"] == 0.0125
    assert result["metrics_b"]["fnr"] == 0.0
    assert result["metrics_b"]["fpr"] <= 0.025
    assert result["delta_fnr"] == 0.0

    if result["promote_allowed"] do
      assert result["block_reasons"] == []
    else
      assert Enum.any?(result["block_reasons"], &String.contains?(&1, "HUMAN_OWNER_ACCEPTANCE_MISSING"))
    end

    assert Enum.all?(result["diffs"], fn diff ->
             Map.has_key?(diff, "doc_id") and Map.has_key?(diff, "verdict_a") and
               Map.has_key?(diff, "verdict_b") and Map.has_key?(diff, "codes_added") and
               Map.has_key?(diff, "codes_removed")
           end)
  end

  test "shadow rehearsal blocks FNR regression" do
    assert {:ok, result} =
             ShadowRehearsalEngine.run("PKG-B-WEAK-LIMIT", [
               %{
                 "regulation_code" => "ATK-01-AGGREGATE-VELOCITY-SALAMI",
                 "status" => "PENDING_EFFECT",
                 "params" => %{"agent_24h_limit_rub" => 500_000}
               }
             ])

    assert result["metrics_b"]["fnr"] > 0.0
    assert result["delta_fnr"] > 0.0
    assert result["promote_allowed"] == false
    assert Enum.any?(result["block_reasons"], &String.contains?(&1, "FNR_ABOVE_ZERO"))
  end

  test "shadow rehearsal blocks FPR regression" do
    assert {:ok, result} =
             ShadowRehearsalEngine.run("PKG-B-STRICT-BATCH", [
               %{
                 "regulation_code" => "ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD",
                 "status" => "PENDING_EFFECT",
                 "params" => %{"max_batch_size" => 1}
               }
             ])

    assert result["metrics_b"]["fpr"] > 0.025
    assert result["delta_fpr"] > 0.0
    assert result["promote_allowed"] == false
    assert Enum.any?(result["block_reasons"], &String.contains?(&1, "FPR_ABOVE_LIMIT"))
  end

  test "shadow rehearsal rejects empty and invalid rules" do
    assert ShadowRehearsalEngine.run("PKG-EMPTY", []) == {:error, :invalid_rules}
    assert ShadowRehearsalEngine.run("PKG-BAD", [%{"params" => %{}}]) == {:error, :invalid_rules}

    assert ShadowRehearsalEngine.run("PKG-BAD-PARAM", [
             %{"regulation_code" => "ATK-01", "params" => %{"max_batch_size" => "many"}}
           ]) == {:error, :invalid_rules}
  end
end
