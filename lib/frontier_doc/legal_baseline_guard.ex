defmodule FrontierDoc.LegalBaselineGuard do
  @moduledoc """
  Исполняемый модуль Слоя II, реализующий предикаты формальной спецификации
  `formal/LegalBaselineInvariants.lean` (LB-01..LB-10, E-LB-1..E-LB-4).

  Назначение:
  - связывает формальную спецификацию модели с исполняемым кодом Elixir (ADR-007 п. 2);
  - не затрагивает замороженный Слой I (32 модуля Gleam, 109 шифров, 33 теоремы, 93/93 мутаций);
  - не является юридическим заключением и не заменяет сертифицированные СКЗИ.
  """

  @type actor :: :human | :ai_agent | String.t()
  @type event_kind :: :recommendation_drafted | :resolution_signed | :resolution_closed | String.t()
  @type norm_order :: :eidas | :rf63 | :rf152

  @doc """
  Чистый частичный порядок модельного приоритета норм (Q-02 / LB-08):
  63-ФЗ и 152-ФЗ приоритетнее eIDAS и несравнимы между собой (применяются совместно).
  """
  @spec norm_overrides?(norm_order(), norm_order()) :: boolean()
  def norm_overrides?(:rf63, :eidas), do: true
  def norm_overrides?(:rf152, :eidas), do: true
  def norm_overrides?(_, _), do: false

  @doc """
  Проверка доказательного свидетельства МЧД 003 (Q-04 / E-LB-2).
  """
  @spec mchd_evidence_valid?(map() | nil) :: {:ok, :valid} | {:error, String.t()}
  def mchd_evidence_valid?(%{"type" => "unverifiedClaim"}), do: {:error, "MCHD_EVIDENCE_UNVERIFIED"}
  def mchd_evidence_valid?(%{type: :unverified_claim}), do: {:error, "MCHD_EVIDENCE_UNVERIFIED"}

  def mchd_evidence_valid?(%{"type" => "cprrVerified", "ttl_sec" => ttl, "sig_ok" => true})
      when is_integer(ttl) and ttl > 0 do
    {:ok, :valid}
  end

  def mchd_evidence_valid?(%{type: :cprr_verified, ttl_sec: ttl, sig_ok: true})
      when is_integer(ttl) and ttl > 0 do
    {:ok, :valid}
  end

  def mchd_evidence_valid?(_), do: {:error, "MCHD_EVIDENCE_INVALID"}

  @doc """
  Предикат `SignatureAllowed` (LB-01, LB-02, LB-02b, LB-02c, LB-02d):
  подпись разрешена только человеку с подтверждённой валидной и неотозванной МЧД 003.
  """
  @spec signature_allowed(actor(), map() | nil, boolean()) :: {:ok, :allowed} | {:error, String.t()}
  def signature_allowed(actor, mchd_evidence, mchd_revoked) do
    cond do
      normalize_actor(actor) != :human ->
        {:error, "SIGNATORY_NOT_HUMAN"}

      mchd_revoked == true ->
        {:error, "ATK-06-KILL-SWITCH-CIRCUIT-BREAKER"}

      mchd_revoked != false ->
        {:error, "MCHD_EVIDENCE_INVALID"}

      true ->
        case mchd_evidence_valid?(mchd_evidence) do
          {:ok, :valid} -> {:ok, :allowed}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc """
  Предикат `AiMayEmit` (LB-03, LB-04):
  ИИ-агент может породить только черновик рекомендации (`recommendationDrafted`).
  """
  @spec ai_may_emit(event_kind()) :: {:ok, :allowed} | {:error, String.t()}
  def ai_may_emit(kind) do
    if normalize_event_kind(kind) == :recommendation_drafted do
      {:ok, :allowed}
    else
      {:error, "AI_FORBIDDEN_RESOLUTION_EVENT"}
    end
  end

  @doc """
  Предикат `LegalEffectAllowed` (LB-05, LB-06):
  юридический эффект возникает только при человеческой подписи и событии `resolutionSigned`.
  """
  @spec legal_effect_allowed(actor(), event_kind(), map() | nil, boolean()) ::
          {:ok, :allowed} | {:error, String.t()}
  def legal_effect_allowed(actor, kind, mchd_evidence, mchd_revoked) do
    with {:ok, :allowed} <- signature_allowed(actor, mchd_evidence, mchd_revoked) do
      if normalize_event_kind(kind) == :resolution_signed do
        {:ok, :allowed}
      else
        {:error, "INVALID_SIGNATURE_EVENT"}
      end
    end
  end

  @doc """
  Предикат `ClosureAllowed` (E-LB-3 / LB-05b, LB-05c, LB-06b):
  закрытие резолюции (`resolutionClosed`) разрешено только человеку с валидной неотозванной
  МЧД 003 и при наличии верифицированного подтверждения владельца (`signedByHumanOwner`).
  """
  @spec closure_allowed(actor(), event_kind(), map() | nil, boolean(), map() | nil) ::
          {:ok, :allowed} | {:error, String.t()}
  def closure_allowed(actor, kind, mchd_evidence, mchd_revoked, human_owner_acceptance) do
    with {:ok, :allowed} <- signature_allowed(actor, mchd_evidence, mchd_revoked) do
      cond do
        normalize_event_kind(kind) != :resolution_closed ->
          {:error, "INVALID_CLOSURE_EVENT"}

        human_owner_accepted?(human_owner_acceptance) ->
          {:ok, :allowed}

        true ->
          {:error, "HUMAN_OWNER_ACCEPTANCE_MISSING"}
      end
    end
  end

  @doc """
  Предикат `PiiContourValid` (E-LB-1 / LB-07):
  открытые ПДн не попадают в неизменяемую цепочку Меркла, используется `pii_token`.
  """
  @spec pii_contour_valid(boolean(), boolean()) :: {:ok, :valid} | {:error, String.t()}
  def pii_contour_valid(false, true), do: {:ok, :valid}
  def pii_contour_valid(_, _), do: {:error, "ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING"}

  @doc """
  Канонический конструктор санитизированной записи журнала Меркла (`mkSanitizedLedgerEntry`, E-LB-1).
  """
  @spec mk_sanitized_ledger_entry(integer(), String.t(), pos_integer(), String.t()) :: map()
  def mk_sanitized_ledger_entry(entry_id, pii_token_hash, vault_epoch_id, merkle_root) do
    %{
      entry_id: entry_id,
      pii_token_hash: pii_token_hash,
      vault_epoch_id: vault_epoch_id,
      merkle_root: merkle_root,
      raw_pii_in_merkle: false,
      pii_token_used: true
    }
  end

  @doc """
  Криптошредирование по ст. 21 152-ФЗ (`shredPiiVault`, LB-10):
  обнуляет активные ПДн во внешнем хранилище `edms_pii_vault` и увеличивает `vault_epoch_id`,
  не изменяя `merkle_root` неизменяемой записи журнала.
  """
  @spec shred_pii_vault(map()) :: {:ok, map()} | {:error, String.t()}
  def shred_pii_vault(%{entry: entry, vault: vault}) do
    with {:ok, :valid} <- pii_contour_valid(entry.raw_pii_in_merkle, entry.pii_token_used) do
      updated = %{
        entry: entry,
        vault: %{
          vault_epoch_id: vault.vault_epoch_id + 1,
          active_pii_records: 0
        }
      }

      {:ok, updated}
    end
  end

  defp human_owner_accepted?(%{
         "type" => "signedByHumanOwner",
         "owner_sig_present" => true,
         "detached_attestation_ok" => true
       }),
       do: true

  defp human_owner_accepted?(%{
         type: :signed_by_human_owner,
         owner_sig_present: true,
         detached_attestation_ok: true
       }),
       do: true

  defp human_owner_accepted?(_), do: false

  defp normalize_actor(:human), do: :human
  defp normalize_actor("human"), do: :human
  defp normalize_actor(:ai_agent), do: :ai_agent
  defp normalize_actor("aiAgent"), do: :ai_agent
  defp normalize_actor("ai_agent"), do: :ai_agent
  defp normalize_actor(_), do: :unknown

  defp normalize_event_kind(:recommendation_drafted), do: :recommendation_drafted
  defp normalize_event_kind("recommendationDrafted"), do: :recommendation_drafted
  defp normalize_event_kind(:resolution_signed), do: :resolution_signed
  defp normalize_event_kind("resolutionSigned"), do: :resolution_signed
  defp normalize_event_kind(:resolution_closed), do: :resolution_closed
  defp normalize_event_kind("resolutionClosed"), do: :resolution_closed
  defp normalize_event_kind(_), do: :unknown
end
