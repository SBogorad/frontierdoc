defmodule FrontierDoc.Governance.BusInvariants do
  @moduledoc """
  Formal Governance Bus Invariants (BUS-01..06) for FrontierDoc v66.1.1
  (Directive #567, Proposals #545, #553, #557, #562).

  Pure functional Elixir module (zero runtime I/O, zero external dependencies).
  All emitted audit records use canonical atom-key `siem_event_v1` strictly
  routed to `stream: :project_governance` (REF-09 physical isolation from the
  legal Merkle WAL and EvidenceBundle). Frozen Layer I (`src/`) untouched.
  """

  @timestamp_window_sec 60
  @recommended_nonce_ttl_sec 180

  @type trust_level :: :human_verified | :signed_key | :browser_unsigned
  @type event_kind :: :proposal | :question | :answer | :claim | :verdict | :acceptance | :decision
  @type verified_actor :: %{
          required(:actor_id) => String.t(),
          required(:trust_level) => trust_level(),
          required(:key_fingerprint) => String.t(),
          required(:bridge_only) => boolean()
        }
  @type gate_result :: %{
          required(:modules_checked) => non_neg_integer(),
          required(:modules_total) => non_neg_integer(),
          required(:exit_code) => integer(),
          required(:mutation_red_verified) => boolean(),
          required(:gate_bundle_sha256) => String.t()
        }
  @type bus_event :: %{
          required(:event_id) => String.t(),
          required(:kind) => event_kind(),
          required(:idempotency_key) => String.t(),
          optional(:subject_author_id) => String.t(),
          optional(:claim_paths) => [String.t()],
          optional(:base_state_hash) => String.t(),
          optional(:gate_result) => gate_result(),
          optional(:stream) => atom()
        }
  @type active_claim :: %{
          required(:actor_id) => String.t(),
          required(:path) => String.t(),
          required(:status) => :open | :released,
          required(:expires_at_utc) => integer()
        }
  @type mirror_snapshot :: %{
          required(:count) => non_neg_integer(),
          required(:merkle_root) => String.t(),
          required(:applied_delta_ids_canonical) => String.t()
        }
  @type auth_envelope :: %{
          required(:method) => String.t(),
          required(:path) => String.t(),
          required(:actor_id) => String.t(),
          required(:key_fingerprint) => String.t(),
          required(:timestamp_utc) => integer(),
          required(:nonce) => String.t(),
          required(:body_sha256) => String.t(),
          required(:signature_b64) => String.t()
        }
  @type key_record :: %{
          required(:actor_id) => String.t(),
          required(:role) => :owner | :local_agent | :bridge,
          required(:ed25519_pub_b64) => String.t(),
          required(:fingerprint_sha256) => String.t(),
          required(:status) => :active | :revoked,
          required(:expires_at_utc) => integer(),
          required(:bridge_only) => boolean()
        }
  @type key_registry :: {:ok, %{optional(String.t()) => key_record()}} | {:error, :unavailable | :malformed}
  @type invariant_result :: :ok | {:error, atom() | {atom(), map()}}

  @spec timestamp_window_sec() :: pos_integer()
  def timestamp_window_sec, do: @timestamp_window_sec

  @spec recommended_nonce_ttl_sec() :: pos_integer()
  def recommended_nonce_ttl_sec, do: @recommended_nonce_ttl_sec

  @spec canonical_signing_string(auth_envelope()) :: String.t()
  def canonical_signing_string(env) do
    Enum.join(
      [
        "v1",
        env.method,
        env.path,
        env.actor_id,
        Integer.to_string(env.timestamp_utc),
        env.nonce,
        env.body_sha256
      ],
      "\n"
    )
  end

  @spec compute_key_fingerprint(String.t()) :: {:ok, String.t()} | {:error, :invalid_public_key}
  def compute_key_fingerprint(ed25519_pub_b64) when is_binary(ed25519_pub_b64) do
    case Base.decode64(ed25519_pub_b64) do
      {:ok, raw} when byte_size(raw) == 32 ->
        {:ok, :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)}

      _ ->
        {:error, :invalid_public_key}
    end
  end

  def compute_key_fingerprint(_), do: {:error, :invalid_public_key}

  @doc "BUS-01: No-Self-Approval / Agentic SoD for :acceptance."
  @spec check_bus_01_sod(verified_actor(), bus_event()) :: invariant_result()
  def check_bus_01_sod(actor, %{kind: :acceptance} = event) do
    cond do
      actor.bridge_only ->
        {:error, :bridge_forbidden_for_acceptance}

      actor.trust_level not in [:signed_key, :human_verified] ->
        {:error, :insufficient_trust_level}

      not is_binary(Map.get(event, :subject_author_id)) or event.subject_author_id == "" ->
        {:error, :missing_subject_author}

      actor.actor_id == event.subject_author_id ->
        {:error, :mcp_sod_conflict}

      true ->
        :ok
    end
  end

  def check_bus_01_sod(_actor, _event), do: :ok

  @doc "BUS-02: Human-Only Decision (SIGNATORY_NOT_HUMAN for any agent or bridge)."
  @spec check_bus_02_human_decision(verified_actor(), bus_event()) :: invariant_result()
  def check_bus_02_human_decision(actor, %{kind: :decision}) do
    if actor.trust_level == :human_verified and not actor.bridge_only do
      :ok
    else
      {:error, :signatory_not_human}
    end
  end

  def check_bus_02_human_decision(_actor, _event), do: :ok

  @doc "BUS-03: Exclusive Active Claim + Optimistic Concurrency (409 STALE_STATE_CONFLICT)."
  @spec check_bus_03_exclusive_claim(bus_event(), [active_claim()], String.t(), integer()) :: invariant_result()
  def check_bus_03_exclusive_claim(%{kind: :claim} = event, active_claims, head_state_hash, now_utc) do
    base = Map.get(event, :base_state_hash)
    paths = Map.get(event, :claim_paths, [])
    actor_id = Map.get(event, :subject_author_id, "")

    cond do
      not is_binary(base) or base != head_state_hash ->
        {:error, :stale_state_conflict}

      not is_list(paths) or paths == [] ->
        {:error, :empty_claim_paths}

      Enum.any?(active_claims, fn c ->
        c.status == :open and now_utc < c.expires_at_utc and c.actor_id != actor_id and c.path in paths
      end) ->
        {:error, :stale_state_conflict}

      true ->
        :ok
    end
  end

  def check_bus_03_exclusive_claim(_event, _active_claims, _head_state_hash, _now_utc), do: :ok

  @doc "BUS-04: Gate-Backed Acceptance (checked == total > 0, exit 0, red mutation verified)."
  @spec check_bus_04_gate_backed_acceptance(bus_event()) :: invariant_result()
  def check_bus_04_gate_backed_acceptance(%{kind: :acceptance} = event) do
    case Map.get(event, :gate_result) do
      %{
        modules_checked: checked,
        modules_total: total,
        exit_code: 0,
        mutation_red_verified: true,
        gate_bundle_sha256: sha
      }
      when is_integer(checked) and is_integer(total) and total > 0 and checked == total and is_binary(sha) ->
        if Regex.match?(~r/^[0-9a-f]{64}$/, sha) do
          :ok
        else
          {:error, :engine_incomplete}
        end

      _ ->
        {:error, :engine_incomplete}
    end
  end

  def check_bus_04_gate_backed_acceptance(_event), do: :ok

  @doc "BUS-05: Mirror Reconciliation between App DB and Drive sync_index.json."
  @spec check_bus_05_mirror_reconcile(mirror_snapshot(), mirror_snapshot()) :: invariant_result()
  def check_bus_05_mirror_reconcile(app, drive) do
    if app.count == drive.count and
         app.merkle_root == drive.merkle_root and
         app.applied_delta_ids_canonical == drive.applied_delta_ids_canonical do
      :ok
    else
      {:error,
       {:mirror_drift_incident,
        %{
          app_count: app.count,
          drive_count: drive.count,
          merkle_match: app.merkle_root == drive.merkle_root,
          delta_match: app.applied_delta_ids_canonical == drive.applied_delta_ids_canonical
        }}}
    end
  end

  @doc """
  BUS-06: AuthBusVerifier cryptographic envelope validation (Hermes #562 + Archimedes #557).
  Strict order:
    1. X-Timestamp (+/- 60s) BEFORE key registry lookup (prevents key-existence oracle).
    2. X-Nonce uniqueness (anti-replay).
    3. Key registry availability (fail-closed 503 :key_registry_unavailable).
    4. Key status == :active and now < expires_at_utc.
    5. Computed SHA-256(raw_ed25519_pub) == record.fingerprint_sha256 == header X-Key-Fingerprint.
    6. Ed25519 signature verification over canonical string.
    7. bridge_only == true forces :browser_unsigned (never trusts JSON trust_level).
  """
  @spec check_bus_06_auth_envelope(auth_envelope(), key_registry(), integer(), MapSet.t(String.t())) ::
          {:ok, verified_actor()} | {:error, atom()}
  def check_bus_06_auth_envelope(env, key_registry, now_utc, seen_nonces) do
    with :ok <- check_timestamp_first(env.timestamp_utc, now_utc),
         :ok <- check_nonce_fresh(env.nonce, seen_nonces),
         {:ok, keys_map} <- unwrap_registry(key_registry),
         {:ok, record} <- fetch_active_key(keys_map, env.actor_id, now_utc),
         {:ok, raw_pub, computed_fp} <- verify_key_fingerprint_binding(record, env.key_fingerprint),
         :ok <- verify_ed25519_signature(env, raw_pub) do
      trust =
        cond do
          record.bridge_only -> :browser_unsigned
          record.role == :owner -> :human_verified
          true -> :signed_key
        end

      {:ok,
       %{
         actor_id: record.actor_id,
         trust_level: trust,
         key_fingerprint: computed_fp,
         bridge_only: record.bridge_only
       }}
    end
  end

  @doc "Runs BUS-01..04 on an already-verified actor and event (fail-closed)."
  @spec evaluate_event(verified_actor(), bus_event(), [active_claim()], String.t(), integer()) ::
          {:ok, map()} | {:error, atom()}
  def evaluate_event(actor, event, active_claims, head_state_hash, now_utc) do
    with :ok <- check_stream_isolation(event),
         :ok <- check_bus_01_sod(actor, event),
         :ok <- check_bus_02_human_decision(actor, event),
         :ok <- check_bus_03_exclusive_claim(event, active_claims, head_state_hash, now_utc),
         :ok <- check_bus_04_gate_backed_acceptance(event) do
      {:ok, to_siem_event(actor, event, :allowed, nil)}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Builds canonical atom-key siem_event_v1 strictly in :project_governance stream (REF-09)."
  @spec to_siem_event(verified_actor(), bus_event(), :allowed | :denied, atom() | nil) :: map()
  def to_siem_event(actor, event, verdict, reason) do
    %{
      schema: :siem_event_v1,
      subtype: :interop_event_v1,
      stream: :project_governance,
      event_id: event.event_id,
      kind: event.kind,
      actor_id: actor.actor_id,
      verified_trust_level: actor.trust_level,
      key_fingerprint: actor.key_fingerprint,
      idempotency_key: event.idempotency_key,
      verdict: verdict,
      reason: reason
    }
  end

  defp check_stream_isolation(%{stream: stream}) when stream != :project_governance,
    do: {:error, :invalid_governance_stream}

  defp check_stream_isolation(_), do: :ok

  defp check_timestamp_first(ts, now_utc) when is_integer(ts) and abs(now_utc - ts) <= @timestamp_window_sec,
    do: :ok

  defp check_timestamp_first(_, _), do: {:error, :timestamp_out_of_window}

  defp check_nonce_fresh(nonce, seen_nonces) when is_binary(nonce) and byte_size(nonce) >= 8 do
    if MapSet.member?(seen_nonces, nonce), do: {:error, :replay_nonce_detected}, else: :ok
  end

  defp check_nonce_fresh(_, _), do: {:error, :invalid_nonce}

  defp unwrap_registry({:ok, map}) when is_map(map), do: {:ok, map}
  defp unwrap_registry(_), do: {:error, :key_registry_unavailable}

  defp fetch_active_key(keys_map, actor_id, now_utc) do
    case Map.get(keys_map, actor_id) do
      %{status: :active, expires_at_utc: exp} = rec when now_utc < exp -> {:ok, rec}
      %{status: :revoked} -> {:error, :key_revoked}
      %{expires_at_utc: _} -> {:error, :key_expired}
      _ -> {:error, :unknown_actor_key}
    end
  end

  defp verify_key_fingerprint_binding(record, header_fp) do
    with {:ok, raw_pub} <- Base.decode64(record.ed25519_pub_b64),
         true <- byte_size(raw_pub) == 32,
         computed <- :crypto.hash(:sha256, raw_pub) |> Base.encode16(case: :lower),
         true <- computed == record.fingerprint_sha256 and computed == header_fp do
      {:ok, raw_pub, computed}
    else
      _ -> {:error, :key_fingerprint_mismatch}
    end
  end

  defp verify_ed25519_signature(env, raw_pub) do
    canonical = canonical_signing_string(env)

    with {:ok, sig} <- Base.decode64(env.signature_b64),
         true <- byte_size(sig) == 64,
         true <- :crypto.verify(:eddsa, :none, canonical, sig, [raw_pub, :ed25519]) do
      :ok
    else
      _ -> {:error, :invalid_signature}
    end
  end
end
