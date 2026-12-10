defmodule FrontierDoc.Stage1.Promotion do
  @moduledoc """
  Promotion Gate contract hook (`contracts/promotion_gate_v1.json`).

  Hard vetoes from legal (63-FZ/MChD 003), privacy (152-FZ DLP) and InfoSec
  (ACL isolation) cannot be overridden. AI never promotes autonomously: an
  explicit human owner sign-off with MChD 003 mandate is mandatory.
  """

  @validators %{
    "legal_63fz_mchd003" => true,
    "privacy_152fz_dlp" => true,
    "infosec_acl_isolation" => true,
    "s16_process_graph_integrity" => false,
    "t4_resource_quotas" => false
  }

  @allowed ["PASS", "WARN", "BLOCK"]

  @doc "Creates a request, evaluates verdicts and stores it."
  def create(principal, payload, state) do
    verdicts = normalize_verdicts(Map.get(payload, "verdicts") || %{})

    with :ok <- validate_verdicts(verdicts) do
      hard_veto = Enum.find(@validators, fn {validator, hard?} -> hard? and Map.get(verdicts, validator) == "BLOCK" end)
      missing = Enum.reject(Map.keys(@validators), &Map.has_key?(verdicts, &1))

      request_state =
        cond do
          hard_veto != nil -> "promotion_blocked"
          missing != [] -> "panel_review_in_progress"
          true -> "panel_passed_awaiting_human_signoff"
        end

      veto_id =
        case hard_veto do
          nil -> nil
          {id, _} -> id
        end

      request = %{
        request_id: "prom-" <> token_part(10),
        state: request_state,
        verdicts: verdicts,
        hard_veto: veto_id,
        human_signoff_required: true,
        human_signoff: nil,
        initiator: Map.get(principal, :user_id),
        group_id: Map.get(payload, "group_id"),
        snapshot: Map.get(payload, "snapshot", %{}),
        created_at: DateTime.utc_now() |> DateTime.to_iso8601()
      }

      {{:ok, request}, put_in(state.promotions[request.request_id], request)}
    else
      {:error, status, code} -> {{:error, status, code}, state}
    end
  end

  @doc "Applies an explicit human sign-off; AI principals are always refused."
  def signoff(principal, request_id, payload, state) do
    case Map.get(state.promotions, request_id) do
      nil ->
        {{:error, 404, "PROMOTION_REQUEST_NOT_FOUND"}, state}

      %{hard_veto: veto} when is_binary(veto) ->
        {{:error, 403, "PROMOTION_HARD_VETO:" <> veto}, state}

      %{state: "panel_review_in_progress"} ->
        {{:error, 422, "VALIDATORS_INCOMPLETE"}, state}

      %{state: "promoted_to_corporate_sed"} ->
        {{:error, 409, "PROMOTION_STATE_INVALID"}, state}

      %{state: "panel_passed_awaiting_human_signoff"} = request ->
        cond do
          Map.get(principal, :channel) != "csrf" or Map.get(principal, :delegated_by) != nil ->
            {{:error, 403, "AI_CANNOT_PROMOTE"}, state}

          not human_mandate?(payload, principal) ->
            {{:error, 403, "HUMAN_SIGNOFF_REQUIRED"}, state}

          true ->
            request =
              Map.merge(request, %{
                state: "promoted_to_corporate_sed",
                human_signoff: %{
                  signed_by: Map.get(principal, :user_id),
                  mchd_003: Map.get(payload, "mchd_003") || Map.get(payload, "mchd_003_fingerprint"),
                  signed_at: DateTime.utc_now() |> DateTime.to_iso8601()
                }
              })

            {{:ok, request}, put_in(state.promotions[request_id], request)}
        end

      _ ->
        {{:error, 409, "PROMOTION_STATE_INVALID"}, state}
    end
  end

  defp human_mandate?(payload, principal) do
    value = Map.get(payload, "mchd_003") || Map.get(payload, "mchd_003_fingerprint")
    (is_binary(value) and byte_size(value) > 0) or Map.get(principal, :mchd_003) == true
  end

  defp normalize_verdicts(verdicts) when is_map(verdicts) do
    Map.new(verdicts, fn {key, value} ->
      {to_string(key), if(is_binary(value), do: String.upcase(value), else: value)}
    end)
  end

  defp normalize_verdicts(_), do: %{}

  defp validate_verdicts(verdicts) do
    cond do
      Enum.any?(verdicts, fn {_id, verdict} -> verdict not in @allowed end) ->
        {:error, 422, "INVALID_VERDICT"}

      Enum.any?(Map.keys(verdicts), &(&1 not in Map.keys(@validators))) ->
        {:error, 422, "UNKNOWN_VALIDATOR"}

      true ->
        :ok
    end
  end

  defp token_part(bytes), do: :crypto.strong_rand_bytes(bytes) |> Base.url_encode64(padding: false)
end
