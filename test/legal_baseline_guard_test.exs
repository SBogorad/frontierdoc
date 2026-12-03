defmodule FrontierDoc.LegalBaselineGuardTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.LegalBaselineGuard, as: Guard

  @corpus_paths [
    Path.expand("fixtures/parity_corpus.json", __DIR__),
    Path.expand("../parity_corpus.json", __DIR__)
  ]

  defp load_corpus! do
    path = Enum.find(@corpus_paths, &File.regular?/1) || raise("parity_corpus.json not found")
    path |> File.read!() |> :json.decode()
  end

  test "Q-02 / LB-08: NormOverrides является чистым частичным порядком без арифметики" do
    assert Guard.norm_overrides?(:rf63, :eidas)
    assert Guard.norm_overrides?(:rf152, :eidas)
    refute Guard.norm_overrides?(:eidas, :rf63)
    refute Guard.norm_overrides?(:eidas, :rf152)
    refute Guard.norm_overrides?(:rf63, :rf152)
    refute Guard.norm_overrides?(:rf152, :rf63)
  end

  test "E-LB-1 / LB-07: mk_sanitized_ledger_entry всегда удовлетворяет PiiContourValid" do
    entry = Guard.mk_sanitized_ledger_entry(42, "hash_token_abc", 1, "root_xyz")
    assert entry.raw_pii_in_merkle == false
    assert entry.pii_token_used == true
    assert {:ok, :valid} == Guard.pii_contour_valid(entry.raw_pii_in_merkle, entry.pii_token_used)
  end

  test "ADR-007 п. 2: все парные кейсы LegalBaseline (PC-13..PC-26) из parity_corpus.json проходят 1-в-1" do
    corpus = load_corpus!()

    lb_cases =
      corpus["cases"]
      |> Enum.filter(&Map.has_key?(&1, "predicate"))

    # v66.1.2 (№570, решение №567): корпус расширен PC-25/PC-26 — оба с
    # predicate, поэтому проверяем все 14 кейсов 1-в-1, а не только 12 базовых.
    assert length(lb_cases) == 14

    for case_item <- lb_cases do
      id = case_item["id"]
      pred = case_item["predicate"]
      inp = case_item["input"]
      exp = case_item["expected"]

      case pred do
        "SignatureAllowed" ->
          res = Guard.signature_allowed(inp["actor"], inp["mchd_evidence"], inp["mchd_revoked"])

          if exp["allowed"] do
            assert res == {:ok, :allowed}, "#{id}: ожидалось :allowed, получено #{inspect(res)}"
          else
            assert {:error, code} = res, "#{id}: ожидалась блокировка, получено #{inspect(res)}"
            assert code in exp["reason_codes"], "#{id}: код #{code} не совпал с #{inspect(exp["reason_codes"])}"
          end

        "AiMayEmit" ->
          res = Guard.ai_may_emit(inp["event_kind"])

          if exp["allowed"] do
            assert res == {:ok, :allowed}, "#{id}: ожидалось :allowed"
          else
            assert {:error, code} = res, "#{id}: ожидалась блокировка"
            assert code in exp["reason_codes"]
          end

        "ClosureAllowed" ->
          res =
            Guard.closure_allowed(
              inp["actor"],
              inp["event_kind"],
              inp["mchd_evidence"],
              inp["mchd_revoked"],
              inp["human_owner_acceptance"]
            )

          if exp["allowed"] do
            assert res == {:ok, :allowed}, "#{id}: ожидалось :allowed, получено #{inspect(res)}"
          else
            assert {:error, code} = res, "#{id}: ожидалась блокировка, получено #{inspect(res)}"
            assert code in exp["reason_codes"], "#{id}: код #{code} не совпал с #{inspect(exp["reason_codes"])}"
          end

        "PiiContourValid" ->
          if inp["action"] == "shred_pii_vault" do
            entry =
              Guard.mk_sanitized_ledger_entry(
                inp["entry_id"],
                inp["pii_token_hash"],
                inp["vault_epoch_id_before"],
                inp["merkle_root_before"]
              )

            state = %{
              entry: entry,
              vault: %{
                vault_epoch_id: inp["vault_epoch_id_before"],
                active_pii_records: inp["active_pii_records_before"]
              }
            }

            assert {:ok, after_state} = Guard.shred_pii_vault(state)
            assert after_state.entry.merkle_root == inp["merkle_root_before"]
            assert after_state.vault.active_pii_records == exp["active_pii_records_after"]
            assert after_state.vault.vault_epoch_id == exp["vault_epoch_id_after"]
          else
            res = Guard.pii_contour_valid(inp["raw_pii_in_merkle"], inp["pii_token_used"])
            assert {:error, code} = res, "#{id}: ожидалась блокировка открытых ПДн"
            assert code in exp["reason_codes"]
          end
      end
    end
  end
end
