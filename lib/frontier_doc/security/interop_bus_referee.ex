defmodule FrontierDoc.Security.InteropBusReferee do
  @moduledoc """
  Fail-closed governance referee for `interop_event_v1` (synced with Directive #567).
  Strictly isolated on `:project_governance` stream — zero Layer I (`src/`) touches.

  Closes Oma #553 / #564 and Hermes #562:
  - NO public bypass wrapper reading `trust_level` from untrusted event maps.
  - Only `%VerifiedActor{}` constructed via `verify_actor/1` is accepted.
  - Checks `X-Timestamp` (±60s) BEFORE key registry lookup.
  - Enforces BUS-06 (`sha256(ed25519_pub_b64) == fingerprint_sha256`) and fail-closed `KeyRegistryUnavailable`.
  - Forces `bridge_only: true` actors (`orca-bridge`) to `:browser_unsigned`.
  - Enforces REF-05..09, BUS-04 (`STALE_STATE_CONFLICT`), and independent `objection_author_id != proposal_author_id`.
  """

  defmodule VerifiedActor do
    @moduledoc "Server-verified actor identity; never trust client-supplied trust_level."
    @enforce_keys [:actor_id, :trust_level, :key_fingerprint, :bridge_only]
    defstruct [:actor_id, :trust_level, :key_fingerprint, :bridge_only]

    @type t :: %__MODULE__{
            actor_id: String.t(),
            trust_level: :signed_key | :browser_unsigned | :human_verified,
            key_fingerprint: String.t() | nil,
            bridge_only: boolean()
          }
  end

  @type verdict :: {:ok, :accepted} | {:error, [String.t()]}
  @sha256_regex ~r/^[a-f0-9]{64}$/

  @spec verify_actor(map()) :: {:ok, VerifiedActor.t()} | {:error, atom()}
  def verify_actor(ctx) when is_map(ctx) do
    now_ts = Map.get(ctx, :now_unix_sec, 0)
    req_ts = Map.get(ctx, :request_unix_sec, -999_999)

    cond do
      # Hermes #562: check X-Timestamp (±60s) BEFORE reading key registry
      not is_integer(now_ts) or not is_integer(req_ts) or abs(now_ts - req_ts) > 60 ->
        {:error, :timestamp_out_of_window}

      Map.get(ctx, :key_registry_available) != true ->
        {:error, :key_registry_unavailable}

      Map.get(ctx, :nonce_replayed) == true ->
        {:error, :nonce_replayed}

      true ->
        resolve_verified_actor(ctx)
    end
  end

  defp resolve_verified_actor(ctx) do
    actor_id = Map.get(ctx, :actor_id)
    sig_valid = Map.get(ctx, :signature_valid) == true
    pub_b64 = Map.get(ctx, :ed25519_pub_b64)
    declared_fp = Map.get(ctx, :fingerprint_sha256)
    status = Map.get(ctx, :key_status, "revoked")
    role = Map.get(ctx, :key_role, "cloud")
    bridge_only = Map.get(ctx, :bridge_only) == true

    cond do
      not is_binary(actor_id) or byte_size(actor_id) < 2 ->
        {:error, :invalid_actor_id}

      not sig_valid ->
        {:ok,
         %VerifiedActor{
           actor_id: actor_id,
           trust_level: :browser_unsigned,
           key_fingerprint: nil,
           bridge_only: bridge_only
         }}

      status != "active" ->
        {:error, :key_revoked_or_inactive}

      not valid_bus06_fingerprint?(pub_b64, declared_fp) ->
        {:error, :bus06_fingerprint_mismatch}

      bridge_only ->
        {:ok,
         %VerifiedActor{
           actor_id: actor_id,
           trust_level: :browser_unsigned,
           key_fingerprint: declared_fp,
           bridge_only: true
         }}

      role == "owner" ->
        {:ok,
         %VerifiedActor{
           actor_id: actor_id,
           trust_level: :human_verified,
           key_fingerprint: declared_fp,
           bridge_only: false
         }}

      true ->
        {:ok,
         %VerifiedActor{actor_id: actor_id, trust_level: :signed_key, key_fingerprint: declared_fp, bridge_only: false}}
    end
  end

  @doc """
  BUS-06: единый канон с `AuthBusVerifier.check_fingerprint/1` — SHA-256 от
  ДЕКОДИРОВАННЫХ байт ed25519 pubkey, а не от base64-строки (замечание Orca №607).
  """
  @spec valid_bus06_fingerprint?(String.t(), String.t()) :: boolean()
  def valid_bus06_fingerprint?(pub_b64, declared_fp)
      when is_binary(pub_b64) and is_binary(declared_fp) do
    case Base.decode64(pub_b64) do
      {:ok, pub} ->
        computed = :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower)
        computed == String.downcase(declared_fp)

      :error ->
        false
    end
  end

  def valid_bus06_fingerprint?(_, _), do: false

  @spec validate_event(map(), VerifiedActor.t(), map(), String.t()) :: verdict()
  def validate_event(event, %VerifiedActor{} = verified, active_claims, current_head_hash)
      when is_map(event) and is_map(active_claims) and is_binary(current_head_hash) do
    []
    |> check_no_client_trust_level(event)
    |> check_actor_identity(event, verified)
    |> check_stream(event)
    |> check_base_state_hash(event, current_head_hash)
    |> check_decision_human_only(event, verified)
    |> check_claim_exclusivity(event, verified, active_claims)
    |> check_acceptance(event, verified)
    |> case do
      [] -> {:ok, :accepted}
      errors -> {:error, Enum.reverse(errors)}
    end
  end

  @spec validate_decision_card(map()) :: verdict()
  def validate_decision_card(card) when is_map(card) do
    errors = []
    obj = card[:strongest_objection] || card["strongest_objection"]
    prop_author = card[:proposal_author_id] || card["proposal_author_id"]
    obj_author = card[:objection_author_id] || card["objection_author_id"]

    errors =
      if is_binary(obj) and String.length(String.trim(obj)) >= 10,
        do: errors,
        else: ["MISSING_STRONGEST_OBJECTION" | errors]

    errors =
      if is_binary(prop_author) and is_binary(obj_author) and prop_author != obj_author,
        do: errors,
        else: ["SELF_AUTHORED_OR_MISSING_OBJECTION_AUTHOR" | errors]

    opts = card[:options] || card["options"] || []
    errors = if is_list(opts) and length(opts) in 2..4, do: errors, else: ["BAD_OPTIONS_COUNT" | errors]

    default_act = card[:default_safe_action] || card["default_safe_action"]
    errors = if default_act == "reject", do: errors, else: ["UNSAFE_DEFAULT_ACTION" | errors]

    case errors do
      [] -> {:ok, :accepted}
      _ -> {:error, Enum.reverse(errors)}
    end
  end

  defp check_no_client_trust_level(errors, event) do
    if Map.has_key?(event, :trust_level) or Map.has_key?(event, "trust_level") do
      ["FORBIDDEN_CLIENT_TRUST_LEVEL" | errors]
    else
      errors
    end
  end

  defp check_actor_identity(errors, event, %VerifiedActor{actor_id: v_id, bridge_only: bridge_only}) do
    ev_actor = Map.get(event, :actor_id)

    cond do
      ev_actor == v_id -> errors
      bridge_only and ev_actor == "orca-bridge" -> errors
      true -> ["ACTOR_IDENTITY_MISMATCH" | errors]
    end
  end

  defp check_stream(errors, event) do
    if Map.get(event, :stream) == :project_governance,
      do: errors,
      else: ["REF-09:GOVERNANCE_STREAM_ISOLATION_VIOLATION" | errors]
  end

  defp check_base_state_hash(errors, event, current_head_hash) do
    if Map.get(event, :base_state_hash) == current_head_hash,
      do: errors,
      else: ["BUS-04:STALE_STATE_CONFLICT" | errors]
  end

  defp check_decision_human_only(errors, %{kind: :decision}, %VerifiedActor{trust_level: :human_verified}),
    do: errors

  defp check_decision_human_only(errors, %{kind: :decision}, _verified),
    do: ["REF-07:SIGNATORY_NOT_HUMAN" | errors]

  defp check_decision_human_only(errors, _, _), do: errors

  defp check_claim_exclusivity(
         errors,
         %{kind: :claim, payload: %{path: path}},
         %VerifiedActor{actor_id: actor},
         active_claims
       )
       when is_binary(path) and byte_size(path) > 0 do
    case Map.get(active_claims, path) do
      nil -> errors
      ^actor -> errors
      _other -> ["REF-06:CLAIM_PATH_CONFLICT" | errors]
    end
  end

  defp check_claim_exclusivity(errors, %{kind: :claim}, _verified, _active_claims),
    do: ["REF-06:CLAIM_PATH_MISSING" | errors]

  defp check_claim_exclusivity(errors, _, _, _), do: errors

  @doc """
  MaybeSent (Синхрон v1.4, №601/#609): отправка с неопределённым исходом.

  Ключевой инвариант: при неизвестном результате доставки повтор запрещён,
  пока не выполнена сверка по идемпотентному ключу. Иначе агент создаёт
  дубль решения — ровно тот класс, что ловит ATK-05.
  """
  @spec maybe_sent(String.t()) :: map()
  def maybe_sent(idempotency_key) when is_binary(idempotency_key) do
    %{
      idempotency_key: idempotency_key,
      status: :uncertain,
      retry_allowed: false,
      code: "MAYBE_SENT_AWAIT_IDEMPOTENCY_RECONCILIATION"
    }
  end

  @doc "Сверка MaybeSent: подтверждённая отправка либо безопасный повтор."
  @spec reconcile_maybe_sent(map(), :confirmed_sent | :confirmed_not_sent) :: map()
  def reconcile_maybe_sent(%{status: :uncertain} = record, :confirmed_sent),
    do: %{record | status: :committed, retry_allowed: false}

  def reconcile_maybe_sent(%{status: :uncertain} = record, :confirmed_not_sent),
    do: %{record | status: :reconciled_safe_to_retry, retry_allowed: true}

  defp check_acceptance(errors, %{kind: :acceptance, payload: payload}, %VerifiedActor{
         actor_id: approver,
         trust_level: trust
       })
       when is_map(payload) do
    errors =
      if Map.get(payload, :author_id) == approver,
        do: ["REF-05:NO_SELF_APPROVAL" | errors],
        else: errors

    errors =
      if trust in [:signed_key, :human_verified],
        do: errors,
        else: ["REF-08:UNTRUSTED_ACCEPTANCE_ACTOR" | errors]

    # REF-10 (№599/№609): приёмка, затрагивающая formal/, требует пройденного
    # аудита тавтологий. Иначе «зелёная» теорема-тавтология протаскивает приёмку.
    errors =
      if Map.get(payload, :touches_formal) == true and Map.get(payload, :tautology_audit_passed) != true do
        ["REF-10:FORMAL_TAUTOLOGY_AUDIT_REQUIRED" | errors]
      else
        errors
      end

    hash = Map.get(payload, :gate_output_sha256, "")
    checked = Map.get(payload, :checked, 0)
    total = Map.get(payload, :total, 0)

    if is_binary(hash) and Regex.match?(@sha256_regex, hash) and
         is_integer(checked) and is_integer(total) and total > 0 and checked == total do
      errors
    else
      ["REF-08:INVALID_OR_INCOMPLETE_GATE_PROOF" | errors]
    end
  end

  defp check_acceptance(errors, %{kind: :acceptance}, _),
    do: ["REF-08:ACCEPTANCE_PAYLOAD_MISSING" | errors]

  defp check_acceptance(errors, _, _), do: errors
end
