defmodule FrontierDoc.AgentExchange do
  @moduledoc """
  FrontierDoc v63.0.0 — Layer II Agent Exchange Protocol (M1..M8).

  Implements Letter 33 (A2A-V54-AGENT-EXCHANGE-PROTOCOL), unified contract
  `agent_exchange_v1` (rev. 2, Docs #252/#255-#260/#274), Initiative `agent_policy`
  binding (Doc #270), and Judgment Shield (Doc #251 Section 4).

  Lifecycle:
    DRAFT -> SENT -> DELIVERED -> READ -> ACCEPTED | REJECTED -> ARCHIVED
    (+ RECONSIDERATION_REQUEST returning to review with ATK-05 heterogeneous reviewer).

  Fail-closed codes: PRT-F01 .. PRT-F06.
  """

  @schema_version "agent_exchange_v1"
  @default_low_confidence_threshold 0.70
  @low_confidence_floor 0.50

  @valid_mechanisms ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8"]
  @valid_states ["DRAFT", "SENT", "DELIVERED", "READ", "ACCEPTED", "REJECTED", "ARCHIVED"]
  @valid_roles ["human_owner", "agent", "information_system", "process_graph", "exchange_coordinator"]

  @agent_allowed_artifacts [
    "DATA_PACKAGE",
    "PROMPT_PROJECTION",
    "TECHNICAL_VERDICT",
    "AGENT_RECOMMENDATION",
    "EXECUTOR_MATCH",
    "EXPORT_MANIFEST",
    "COMMAND_REQUEST"
  ]

  @autonomous_m8_commands MapSet.new([
                            "draft_order",
                            "classify_t1",
                            "simulate_monte_carlo",
                            "detect_collisions",
                            "dare_audit_preview"
                          ])

  @transitions %{
    "DRAFT" => ["SENT"],
    "SENT" => ["DELIVERED"],
    "DELIVERED" => ["READ"],
    "READ" => ["ACCEPTED", "REJECTED"],
    "ACCEPTED" => ["ARCHIVED"],
    "REJECTED" => ["ARCHIVED", "SENT"],
    "ARCHIVED" => []
  }

  @raw_pii_patterns [
    ~r/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/,
    ~r/(?<!\d)(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}(?!\d)/,
    ~r/\b\d{3}-\d{3}-\d{3}\s?\d{2}\b/
  ]

  @doc """
  Computes deterministic `idempotency_key = sha256(thread_id | sender.actor_id | causation_id | artifact_type | payload_hash)`
  (Doc #260 AX-07).
  """
  def compute_idempotency_key(thread_id, sender_actor_id, causation_id, artifact_type, payload) do
    payload_hash = sha256_term(payload)
    raw = Enum.join([thread_id, sender_actor_id, causation_id || "", artifact_type, payload_hash], "|")
    :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
  end

  @doc """
  Creates and validates a new `agent_exchange_v1` envelope in state `DRAFT`.
  Enforces PRT-F01..PRT-F06 fail-closed rules before entering the exchange pipeline.
  """
  def create_envelope(attrs, opts \\ []) when is_map(attrs) do
    mechanism = Map.get(attrs, :mechanism, "M7")
    artifact_type = Map.get(attrs, :artifact_type, "AGENT_RECOMMENDATION")
    signatory_kind = Map.get(attrs, :signatory_kind, "agent")
    legal_effect = Map.get(attrs, :legal_effect, false)
    mchd_ref = Map.get(attrs, :mchd_ref)
    sender = Map.get(attrs, :sender, %{})
    recipients = Map.get(attrs, :recipients, [])
    reviewer = Map.get(attrs, :reviewer)
    coordinator_id = Map.get(attrs, :coordinator_id)
    pii_tokens = Map.get(attrs, :pii_tokens, [])
    risk_level = Map.get(attrs, :risk_level, "low")
    cross_agency = Map.get(attrs, :cross_agency, false)
    payload = Map.get(attrs, :payload, %{})
    thread_id = Map.get(attrs, :thread_id) || "thr-" <> random_hex(6)
    causation_id = Map.get(attrs, :causation_id)
    confidence = Map.get(attrs, :confidence, 0.85)

    threshold =
      max(Keyword.get(opts, :low_confidence_threshold, @default_low_confidence_threshold), @low_confidence_floor)

    shadow_mode = Keyword.get(opts, :m8_shadow_mode, true)
    mandate_active? = Keyword.get(opts, :mandate_active?, true)
    tabel_rank_ok? = Keyword.get(opts, :tabel_rank_ok?, true)
    initiative_policy = Map.get(attrs, :initiative_agent_policy)

    with :ok <- validate_mechanism(mechanism),
         :ok <- validate_sender_role(sender),
         :ok <- check_prt_f01(artifact_type, signatory_kind, legal_effect, mchd_ref, tabel_rank_ok?),
         {:ok, degraded_atk05} <- check_prt_f02(sender, reviewer, risk_level),
         :ok <- check_prt_f03(mechanism, mandate_active?, sender, attrs),
         :ok <- check_prt_f04(mechanism, pii_tokens, risk_level, cross_agency, coordinator_id, recipients, payload),
         :ok <- check_prt_f05(mechanism, attrs),
         :ok <- check_prt_f06(mechanism, attrs, confidence, threshold, shadow_mode),
         :ok <- check_initiative_policy(artifact_type, initiative_policy) do
      idem_key =
        compute_idempotency_key(
          thread_id,
          Map.get(sender, :actor_id, "unknown"),
          causation_id,
          artifact_type,
          payload
        )

      envelope = %{
        schema_version: @schema_version,
        envelope_id: Map.get(attrs, :envelope_id) || "env-" <> random_hex(8),
        thread_id: thread_id,
        in_reply_to: Map.get(attrs, :in_reply_to),
        reconsideration_of: Map.get(attrs, :reconsideration_of),
        causation_id: causation_id,
        idempotency_key: idem_key,
        mechanism: mechanism,
        state: "DRAFT",
        created_at: Map.get(attrs, :created_at, DateTime.utc_now() |> DateTime.to_iso8601()),
        graph_snapshot_hash: Map.get(attrs, :graph_snapshot_hash),
        sender: sender,
        recipients: Enum.map(recipients, &Map.put(&1, :no_redistribution, true)),
        coordinator_id: coordinator_id,
        reviewer: reviewer,
        degraded_atk05: degraded_atk05,
        artifact_type: artifact_type,
        signatory_kind: signatory_kind,
        legal_effect: legal_effect,
        mchd_ref: mchd_ref,
        nav_badge: "NAV-02-02",
        confidence: confidence,
        facts: Map.get(attrs, :facts, []),
        assumptions: Map.get(attrs, :assumptions, []),
        unknowns: Map.get(attrs, :unknowns, []),
        risk_level: risk_level,
        requires_human_acceptance: Map.get(attrs, :requires_human_acceptance, risk_level == "high"),
        pii_tokens: pii_tokens,
        rollback_token: Map.get(attrs, :rollback_token),
        delivered_is_not_executed: true,
        payload: payload,
        audit_hash: nil
      }

      {:ok, envelope}
    end
  end

  @doc """
  Transitions an envelope state following `DRAFT -> SENT -> DELIVERED -> READ -> ACCEPTED | REJECTED -> ARCHIVED`.
  Fail-closed WAL rule (AX-08): transitioning `SENT -> DELIVERED` MUST persist `audit_hash`
  via `wal_writer_fn` BEFORE confirming delivery; if WAL fails, envelope stays in `SENT`.
  """
  def transition(envelope, next_state, opts \\ []) do
    allowed = Map.get(@transitions, envelope.state, [])

    cond do
      next_state not in @valid_states ->
        {:error, :INVALID_STATE}

      next_state not in allowed ->
        {:error, :INVALID_STATE_TRANSITION}

      envelope.state == "SENT" and next_state == "DELIVERED" ->
        wal_fn = Keyword.get(opts, :wal_writer_fn, fn env -> {:ok, sha256_term(env)} end)

        case wal_fn.(envelope) do
          {:ok, audit_hash} when is_binary(audit_hash) and byte_size(audit_hash) > 0 ->
            {:ok, %{envelope | state: "DELIVERED", audit_hash: audit_hash}}

          {:error, reason} ->
            {:error, :WAL_UNAVAILABLE_STAY_SENT, reason, envelope}

          _ ->
            {:error, :WAL_UNAVAILABLE_STAY_SENT, :invalid_wal_response, envelope}
        end

      true ->
        {:ok, %{envelope | state: next_state}}
    end
  end

  @doc """
  Deduplicates delivery by `idempotency_key` against an existing set/list of keys (AX-07).
  """
  def deliver_idempotent(envelope, seen_keys, opts \\ []) do
    if MapSet.member?(seen_keys, envelope.idempotency_key) do
      {:duplicate, envelope, seen_keys}
    else
      with {:ok, delivered} <- transition(envelope, "DELIVERED", opts) do
        {:ok, delivered, MapSet.put(seen_keys, envelope.idempotency_key)}
      end
    end
  end

  @doc """
  Issues a `RECONSIDERATION_REQUEST` (M7) referencing a prior `REJECTED` envelope.
  """
  def request_reconsideration(rejected_envelope, attrs, opts \\ []) do
    if rejected_envelope.state != "REJECTED" do
      {:error, :RECONSIDERATION_ONLY_FROM_REJECTED}
    else
      merged =
        attrs
        |> Map.put(:mechanism, "M7")
        |> Map.put(:thread_id, rejected_envelope.thread_id)
        |> Map.put(:in_reply_to, rejected_envelope.envelope_id)
        |> Map.put(:reconsideration_of, rejected_envelope.envelope_id)

      create_envelope(merged, opts)
    end
  end

  # --- Fail-closed PRT-F01 .. PRT-F06 checks ---

  defp validate_mechanism(m) when m in @valid_mechanisms, do: :ok
  defp validate_mechanism(_), do: {:error, :PRT_F05, :UNKNOWN_MECHANISM}

  defp validate_sender_role(%{role: role}) when role in @valid_roles, do: :ok
  defp validate_sender_role(_), do: {:error, :PRT_F05, :INVALID_SENDER_ROLE}

  # PRT-F01: SIGNATORY_NOT_HUMAN & INSUFFICIENT_TABEL_RANK
  defp check_prt_f01("RESOLUTION_SIGNED", signatory_kind, _legal, _mchd, _rank_ok)
       when signatory_kind != "human_owner" do
    {:error, :PRT_F01, :SIGNATORY_NOT_HUMAN}
  end

  defp check_prt_f01(_art, "agent", true, _mchd, _rank_ok) do
    {:error, :PRT_F01, :SIGNATORY_NOT_HUMAN}
  end

  defp check_prt_f01(_art, "human_owner", true, mchd_ref, _rank_ok)
       when not is_binary(mchd_ref) or byte_size(mchd_ref) == 0 do
    {:error, :PRT_F01, :MISSING_MCHD_REF}
  end

  defp check_prt_f01(_art, "human_owner", true, _mchd_ref, false) do
    {:error, :PRT_F01, :INSUFFICIENT_TABEL_RANK}
  end

  defp check_prt_f01(art, "agent", false, _mchd, _rank_ok) do
    if art in @agent_allowed_artifacts do
      :ok
    else
      {:error, :PRT_F01, :SIGNATORY_NOT_HUMAN}
    end
  end

  defp check_prt_f01(_, _, _, _, _), do: :ok

  # PRT-F02: 4-factor ATK-05 / ATK-09 heterogeneous reviewer check (Doc #255/#256/#260 AX-06)
  defp check_prt_f02(_sender, nil, _risk), do: {:ok, false}

  defp check_prt_f02(sender, reviewer, risk_level) when is_map(reviewer) do
    same_actor = Map.get(reviewer, :actor_id) != nil and Map.get(reviewer, :actor_id) == Map.get(sender, :actor_id)

    same_mandate =
      Map.get(reviewer, :mandate_id) != nil and Map.get(reviewer, :mandate_id) == Map.get(sender, :mandate_id)

    same_key =
      Map.get(reviewer, :key_fingerprint) != nil and
        Map.get(reviewer, :key_fingerprint) == Map.get(sender, :key_fingerprint)

    r_fam = Map.get(reviewer, :model_family)
    s_fam = Map.get(sender, :model_family)
    same_family = is_binary(r_fam) and is_binary(s_fam) and r_fam == s_fam
    unknown_family = is_nil(r_fam) or r_fam == ""

    cond do
      same_actor or same_mandate or same_key or same_family ->
        {:error, :PRT_F02, :CONFLICT_OF_INTEREST}

      unknown_family and risk_level == "high" ->
        {:error, :PRT_F02, :CONFLICT_OF_INTEREST_DEGRADED_HIGH_RISK}

      unknown_family ->
        {:ok, true}

      true ->
        {:ok, false}
    end
  end

  # PRT-F03: MANDATE_REVOKED (KILL_SWITCH) or M5 self-assignment
  defp check_prt_f03(_mech, false, _sender, _attrs) do
    {:error, :PRT_F03, :MANDATE_REVOKED_KILL_SWITCH}
  end

  defp check_prt_f03("M5", true, sender, attrs) do
    assigned = Map.get(attrs, :assigned_executor_id)

    if is_binary(assigned) and assigned == Map.get(sender, :actor_id) do
      {:error, :PRT_F03, :SELF_ASSIGNMENT_FORBIDDEN}
    else
      :ok
    end
  end

  defp check_prt_f03(_, true, _, _), do: :ok

  # PRT-F04: need-to-know, raw PII, unconditional exchange_coordinator for pii_token / high-risk / cross-agency
  defp check_prt_f04(mechanism, pii_tokens, risk_level, cross_agency, coordinator_id, recipients, payload) do
    text = inspect(payload)
    has_raw_pii = Enum.any?(@raw_pii_patterns, &Regex.match?(&1, text))
    needs_coordinator = pii_tokens != [] or risk_level == "high" or cross_agency
    redistribution_attempt = Enum.any?(recipients, &(Map.get(&1, :allow_redistribution) == true))

    cond do
      has_raw_pii ->
        {:error, :PRT_F04, :RAW_PII_DETECTED}

      redistribution_attempt ->
        {:error, :PRT_F04, :NEED_TO_KNOW_REDISTRIBUTION_FORBIDDEN}

      mechanism == "M6" and needs_coordinator and (not is_binary(coordinator_id) or coordinator_id == "") ->
        {:error, :PRT_F04, :COORDINATOR_REQUIRED}

      true ->
        :ok
    end
  end

  # PRT-F05: provenance (M1), Judgment Shield facts+assumptions+confidence (M3), rollback_token (M4)
  defp check_prt_f05("M1", attrs) do
    if is_map(Map.get(attrs, :provenance)) and map_size(Map.get(attrs, :provenance)) > 0 do
      :ok
    else
      {:error, :PRT_F05, :MISSING_PROVENANCE}
    end
  end

  defp check_prt_f05("M3", attrs) do
    has_conf = is_number(Map.get(attrs, :confidence))
    has_assumptions = is_list(Map.get(attrs, :assumptions))
    has_facts = is_list(Map.get(attrs, :facts))

    if has_conf and has_assumptions and has_facts do
      :ok
    else
      {:error, :PRT_F05, :JUDGMENT_SHIELD_INCOMPLETE}
    end
  end

  defp check_prt_f05("M4", attrs) do
    token = Map.get(attrs, :rollback_token)

    if is_binary(token) and byte_size(token) > 0 do
      :ok
    else
      {:error, :PRT_F05, :MISSING_ROLLBACK_TOKEN}
    end
  end

  defp check_prt_f05(_, _), do: :ok

  # PRT-F06: M8 high-risk / low-confidence / unclassified command requires human_owner acceptance
  defp check_prt_f06("M4", attrs, _conf, _thr, _shadow) do
    if Map.get(attrs, :human_accepted_by) do
      :ok
    else
      {:error, :PRT_F06, :HUMAN_ACCEPTANCE_REQUIRED}
    end
  end

  defp check_prt_f06("M8", attrs, confidence, threshold, shadow_mode) do
    cmd = Map.get(attrs, :command_name, "")
    human_ok = is_binary(Map.get(attrs, :human_accepted_by))
    is_low_risk_cmd = MapSet.member?(@autonomous_m8_commands, cmd)
    low_conf = not is_number(confidence) or confidence < threshold
    risk_level = Map.get(attrs, :risk_level, "high")

    cond do
      shadow_mode and Map.get(attrs, :execute_live, false) == true ->
        {:error, :PRT_F06, :M8_SHADOW_MODE_ACTIVE}

      (not is_low_risk_cmd or low_conf or risk_level == "high") and not human_ok ->
        {:error, :PRT_F06, :HUMAN_ACCEPTANCE_REQUIRED}

      true ->
        :ok
    end
  end

  defp check_prt_f06(_, _, _, _, _), do: :ok

  # Initiative agent_policy binding (Doc #270 + Zed #274 Section 3.2)
  defp check_initiative_policy(_art, nil), do: :ok

  defp check_initiative_policy("AGENT_RECOMMENDATION", %{allow_approval: false}),
    do: {:error, :PRT_F06, :INITIATIVE_APPROVAL_AGENT_DISABLED}

  defp check_initiative_policy(art, %{allow_execution: false})
       when art in ["TECHNICAL_VERDICT", "DATA_PACKAGE", "PROMPT_PROJECTION", "COMMAND_REQUEST"],
       do: {:error, :PRT_F06, :INITIATIVE_EXECUTION_AGENT_DISABLED}

  defp check_initiative_policy(_, _), do: :ok

  defp sha256_term(term) do
    :crypto.hash(:sha256, :erlang.term_to_binary(term))
    |> Base.encode16(case: :lower)
  end

  defp random_hex(n) do
    :crypto.strong_rand_bytes(n) |> Base.encode16(case: :lower)
  end
end
