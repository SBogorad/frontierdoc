defmodule FrontierDoc.Security.V57TrustGuard do
  @moduledoc """
  Слой II (v57.0.0): Контур безопасности Dogfooding, WebRTC-сигналинга (Ed25519)
  и санитизации диагностики (Clean-Room, MIT, 0 внешних зависимостей).

  Реализует 5 обязательных инвариантов «Эгиды» из акта №162:
  1. Подпись и проверка SDP Offer/Answer ключом Ed25519 + проверка срока (anti-MITM / anti-replay).
  2. Честный индикатор шифрования (P2P E2EE vs SFU до узла vs SFU + SFrame).
  3. Белый список и очистка техлогов «Пульта самопроверки» (без токенов, IP и ПДн).
  4. Серверная метка авторства `author_kind` строго из проверенного Bearer-токена.
  5. Код безопасности контакта (6 цифр по паре публичных ключей Ed25519).
  """

  @allowed_diag_keys [
    :app_version,
    :screen,
    :offline_mode,
    :selftest_passed,
    :selftest_total,
    :error_code,
    :timestamp_utc
  ]

  @doc "Генерирует пару ключей Ed25519 (raw 32-байт pub/priv)."
  def generate_keypair do
    :crypto.generate_key(:eddsa, :ed25519)
  end

  @doc "Короткий 6-значный код сверки пары публичных ключей (не зависит от порядка участников)."
  def safety_code(pub_a, pub_b) when is_binary(pub_a) and is_binary(pub_b) do
    [first, second] = Enum.sort([pub_a, pub_b])
    <<num::unsigned-big-integer-size(32), _::binary>> = :crypto.hash(:sha256, first <> second)
    num |> rem(1_000_000) |> Integer.to_string() |> String.pad_leading(6, "0")
  end

  @doc "Каноническая строка подписи для SDP-конверта."
  def canonical_sdp_payload(envelope) when is_map(envelope) do
    [
      to_string(get_field(envelope, :room_id, "")),
      to_string(get_field(envelope, :sender_id, "")),
      to_string(get_field(envelope, :sdp_type, "")),
      to_string(get_field(envelope, :nonce, "")),
      to_string(get_field(envelope, :expires_at, 0)),
      to_string(get_field(envelope, :sdp, ""))
    ]
    |> Enum.join("\n")
  end

  @doc "Подписывает SDP-конверт приватным ключом Ed25519 (возвращает base64-подпись)."
  def sign_sdp_envelope(envelope, priv_key) when is_map(envelope) and is_binary(priv_key) do
    payload = canonical_sdp_payload(envelope)
    sig = :crypto.sign(:eddsa, :none, payload, [priv_key, :ed25519])
    Map.put(envelope, :signature_b64, Base.encode64(sig))
  end

  @doc "Проверяет подпись Ed25519 и срок действия SDP-конверта (Fail-Closed)."
  def verify_sdp_envelope(envelope, pub_key, now_unix \\ System.system_time(:second))
      when is_map(envelope) and is_binary(pub_key) do
    expires_at = get_field(envelope, :expires_at, 0)
    sig_b64 = get_field(envelope, :signature_b64, "")

    cond do
      not is_integer(expires_at) or expires_at < now_unix ->
        {:deny, :sdp_expired}

      sig_b64 == "" ->
        {:deny, :missing_signature}

      true ->
        case Base.decode64(to_string(sig_b64)) do
          {:ok, sig} ->
            payload = canonical_sdp_payload(envelope)

            if :crypto.verify(:eddsa, :none, payload, sig, [pub_key, :ed25519]) do
              {:allow, :sdp_verified}
            else
              {:deny, :invalid_sdp_signature}
            end

          :error ->
            {:deny, :malformed_signature}
        end
    end
  end

  @doc "Инвариант 2: честный бейдж шифрования звонка (запрещает заявлять E2EE для SFU без SFrame)."
  def transport_security_badge(mode, opts \\ %{}) do
    sframe = get_field(opts, :sframe_enabled, false) == true

    case to_string(mode) do
      "p2p_mesh" ->
        %{mode: "p2p_mesh", e2ee: true, label: "P2P E2EE (прямой канал)"}

      "sfu" when sframe ->
        %{mode: "sfu", e2ee: true, label: "SFU E2EE (SFrame)"}

      "sfu" ->
        %{mode: "sfu", e2ee: false, label: "SFU (шифрование до узла)"}

      _ ->
        %{mode: "unknown", e2ee: false, label: "Режим не подтверждён"}
    end
  end

  @doc "Инвариант 3: санитайзер техлогов для «Пульта самопроверки» (строгий белый список)."
  def sanitize_diagnostics(raw) when is_map(raw) do
    Enum.reduce(raw, %{}, fn {k, v}, acc ->
      atom_k = normalize_diag_key(k)

      if atom_k in @allowed_diag_keys do
        Map.put(acc, atom_k, scrub_value(v))
      else
        acc
      end
    end)
  end

  @doc "Инвариант 4: формирование комментария в Dogfooding-ветке строго по серверному токену."
  def build_comment_record(verified_auth, raw_params)
      when is_map(verified_auth) and is_map(raw_params) do
    role = to_string(get_field(verified_auth, :role, "viewer"))
    kind = if get_field(verified_auth, :actor_kind, :human) == :ai_agent, do: "ai_agent", else: "human"
    text = raw_params |> get_field(:text, "") |> to_string() |> String.trim() |> String.slice(0, 4000)

    if text == "" do
      {:error, :empty_comment}
    else
      {:ok,
       %{
         doc_id: to_string(get_field(raw_params, :doc_id, "")),
         author_role: role,
         author_kind: kind,
         text: text
       }}
    end
  end

  defp scrub_value(v) when is_binary(v) do
    v
    |> String.replace(~r/Bearer\s+[A-Za-z0-9._\-]+/i, "Bearer [REDACTED]")
    |> String.replace(~r/\b(?:\d{1,3}\.){3}\d{1,3}\b/, "[IP_REDACTED]")
    |> String.slice(0, 200)
  end

  defp scrub_value(v) when is_boolean(v) or is_integer(v) or is_float(v), do: v
  defp scrub_value(_), do: "[REDACTED]"

  defp normalize_diag_key(k) when is_atom(k), do: k

  defp normalize_diag_key(k) when is_binary(k) do
    case k do
      "app_version" -> :app_version
      "screen" -> :screen
      "offline_mode" -> :offline_mode
      "selftest_passed" -> :selftest_passed
      "selftest_total" -> :selftest_total
      "error_code" -> :error_code
      "timestamp_utc" -> :timestamp_utc
      _ -> :ignored
    end
  end

  defp normalize_diag_key(_), do: :ignored

  defp get_field(map, atom_key, default) do
    case Map.fetch(map, atom_key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(atom_key), default)
    end
  end
end
