defmodule FrontierDoc.WebRtcSignaling do
  @moduledoc """
  Слой II (v57.0.0): 100% свой лёгкий сигнальный сервер WebRTC P2P Mesh на Elixir/OTP
  (лицензия MIT, 0 сторонних медиа-библиотек, < 5 МБ RAM).

  Обязательные гарантии безопасности (согласовано с `V57TrustGuard` и SD-01..SD-04):
  - Жёсткий лимит P2P Mesh-комнаты: не более 5 участников (`@max_p2p_peers = 5`);
  - Каждый SDP Offer/Answer проверяется по Ed25519 и TTL через `V57TrustGuard.verify_sdp_envelope/3`;
  - Anti-replay кэш `seen_nonces` отклоняет повторную отправку старого SDP-конверта;
  - Честный бейдж шифрования (`V57TrustGuard.transport_security_badge("p2p_mesh")`) и 6-значный
    код сверки контактов (`V57TrustGuard.safety_code/2`);
  - Медиапоток (голос/видео) и DataChannel идут напрямую P2P, сервер их не видит и не хранит.

  SEC-RTC-01 (2026-12-10): `peer_id` и публичный ключ привязаны к server-side
  Subject. Повторный join с другим pubkey для того же peer_id — 403-эквивалент
  `{:error, :peer_identity_conflict}`; reconnect с тем же ключом разрешён.
  Relay проверяет, что отправитель SDP/ICE совпадает с привязкой, а HTTP-слой
  вызывает authenticated-варианты с Subject из Bearer-токана.
  """

  use GenServer

  alias FrontierDoc.Security.V57TrustGuard

  @max_p2p_peers 5
  @max_nonce_cache 4096

  # ---------------------------------------------------------------------------
  # Публичный API
  # ---------------------------------------------------------------------------

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Подключает участника (с его 32-байтным публичным ключом Ed25519) к комнате."
  def join_room(server \\ __MODULE__, room_id, peer_id, pub_key, subscriber_pid \\ self())
      when is_binary(pub_key) and is_pid(subscriber_pid) do
    join_room(server, room_id, peer_id, pub_key, subscriber_pid, to_string(peer_id))
  end

  @doc """
  Подключает участника с явной server-side идентичностью (`subject`).
  `peer_id` обязан совпадать с `subject` — клиент не может выбрать чужой peer_id.
  """
  def join_room(server, room_id, peer_id, pub_key, subscriber_pid, subject)
      when is_binary(pub_key) and is_pid(subscriber_pid) do
    peer_id = to_string(peer_id)
    subject = to_string(subject)

    if peer_id != subject do
      {:error, :peer_identity_mismatch}
    else
      GenServer.call(server, {:join_room, to_string(room_id), peer_id, pub_key, subscriber_pid, subject})
    end
  end

  @doc "Выход участника из комнаты."
  def leave_room(server \\ __MODULE__, room_id, peer_id) do
    GenServer.call(server, {:leave_room, to_string(room_id), to_string(peer_id)})
  end

  @doc """
  Проверяет подпись Ed25519, TTL и уникальность nonce у SDP-конверта через `V57TrustGuard`,
  после чего пересылает конверт целевому участнику `target_peer_id` (или всем пирам комнаты).
  """
  def relay_sdp(server \\ __MODULE__, envelope, target_peer_id \\ :broadcast, now_unix \\ nil)
      when is_map(envelope) do
    relay_sdp_authenticated(server, envelope, nil, target_peer_id, now_unix)
  end

  @doc "Relay SDP с привязкой отправителя к authenticated Subject."
  def relay_sdp_authenticated(server \\ __MODULE__, envelope, subject, target_peer_id \\ :broadcast, now_unix \\ nil)
      when is_map(envelope) do
    ts = now_unix || System.system_time(:second)
    GenServer.call(server, {:relay_sdp, envelope, normalize_subject(subject), target_peer_id, ts})
  end

  @doc "Пересылает ICE-кандидат от зарегистрированного участника комнаты."
  def relay_ice_candidate(server \\ __MODULE__, room_id, sender_id, target_peer_id, candidate)
      when is_map(candidate) do
    relay_ice_authenticated(server, room_id, sender_id, target_peer_id, candidate)
  end

  @doc "ICE relay с привязкой отправителя к authenticated Subject."
  def relay_ice_authenticated(server \\ __MODULE__, room_id, subject, target_peer_id, candidate)
      when is_map(candidate) do
    GenServer.call(
      server,
      {:relay_ice, to_string(room_id), normalize_subject(subject), to_string(target_peer_id), candidate}
    )
  end

  @doc "Возвращает состав комнаты, честный бейдж шифрования и коды сверки."
  def room_info(server \\ __MODULE__, room_id) do
    GenServer.call(server, {:room_info, to_string(room_id)})
  end

  # ---------------------------------------------------------------------------
  # GenServer Callbacks
  # ---------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    {:ok, %{rooms: %{}, seen_nonces: MapSet.new(), monitors: %{}}}
  end

  @impl true
  def handle_call({:join_room, room_id, peer_id, pub_key, pid, subject}, _from, state) do
    cond do
      room_id == "" or peer_id == "" ->
        {:reply, {:error, :invalid_peer}, state}

      byte_size(pub_key) != 32 ->
        {:reply, {:error, :invalid_public_key}, state}

      true ->
        peers = Map.get(state.rooms, room_id, %{})

        case Map.fetch(peers, peer_id) do
          {:ok, existing} when existing.pub_key != pub_key or existing.subject != subject ->
            {:reply, {:error, :peer_identity_conflict}, state}

          {:ok, existing} ->
            {new_state, reply} = reconnect_peer(existing, pid, room_id, peer_id, peers, state)
            {:reply, {:ok, reply}, new_state}

          :error ->
            if map_size(peers) >= @max_p2p_peers do
              {:reply, {:deny, :room_full}, state}
            else
              {new_state, reply} = add_peer(room_id, peer_id, pub_key, subject, pid, peers, state)
              {:reply, {:ok, reply}, new_state}
            end
        end
    end
  end

  @impl true
  def handle_call({:leave_room, room_id, peer_id}, _from, state) do
    {:reply, :ok, remove_peer(state, room_id, peer_id)}
  end

  @impl true
  def handle_call({:relay_sdp, envelope, subject, target_peer_id, now_unix}, _from, state) do
    room_id = envelope |> get_field(:room_id, "") |> to_string()
    claimed_sender = envelope |> get_field(:sender_id, "") |> to_string()
    nonce = envelope |> get_field(:nonce, "") |> to_string()
    sender_id = sender_from_claim(claimed_sender, subject)

    with :ok <- check_sender_claim(claimed_sender, subject),
         {:ok, peers} <- fetch_room(state, room_id),
         {:ok, sender} <- fetch_peer(peers, sender_id),
         :ok <- check_sender_binding(sender, subject),
         :ok <- check_nonce_fresh(state.seen_nonces, room_id, nonce),
         {:allow, :sdp_verified} <-
           V57TrustGuard.verify_sdp_envelope(envelope, sender.pub_key, now_unix) do
      delivered =
        peers
        |> Enum.filter(fn {pid_key, _} ->
          pid_key != sender_id and (target_peer_id == :broadcast or pid_key == to_string(target_peer_id))
        end)
        |> Enum.map(fn {pid_key, peer} ->
          send(peer.pid, {:webrtc_signal, :sdp, envelope})
          pid_key
        end)

      new_nonces = remember_nonce(state.seen_nonces, room_id, nonce)
      {:reply, {:ok, %{delivered_to: delivered, verified: true}}, %{state | seen_nonces: new_nonces}}
    else
      {:deny, reason} -> {:reply, {:deny, reason}, state}
      {:error, reason} -> {:reply, {:deny, reason}, state}
    end
  end

  @impl true
  def handle_call({:relay_ice, room_id, subject, target_peer_id, candidate}, _from, state) do
    sender_id = subject || ""

    with {:ok, peers} <- fetch_room(state, room_id),
         {:ok, sender} <- fetch_peer(peers, sender_id),
         :ok <- check_sender_binding(sender, subject),
         {:ok, target} <- fetch_peer(peers, target_peer_id) do
      send(
        target.pid,
        {:webrtc_signal, :ice_candidate, %{room_id: room_id, sender_id: sender_id, candidate: candidate}}
      )

      {:reply, {:ok, :relayed}, state}
    else
      {:deny, reason} -> {:reply, {:deny, reason}, state}
      {:error, reason} -> {:reply, {:deny, reason}, state}
    end
  end

  @impl true
  def handle_call({:room_info, room_id}, _from, state) do
    peers = Map.get(state.rooms, room_id, %{})

    info = %{
      room_id: room_id,
      peer_count: map_size(peers),
      peers: peers |> Map.keys() |> Enum.sort(),
      max_peers: @max_p2p_peers,
      security_badge: V57TrustGuard.transport_security_badge("p2p_mesh")
    }

    {:reply, info, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.monitors, ref) do
      {nil, _} ->
        {:noreply, state}

      {{room_id, peer_id}, rest_monitors} ->
        state = %{state | monitors: rest_monitors}

        updated =
          case Map.get(state.rooms, room_id, %{}) |> Map.fetch(peer_id) do
            {:ok, peer} when peer.mon_ref == ref -> remove_peer(state, room_id, peer_id)
            _ -> state
          end

        {:noreply, updated}
    end
  end

  # ---------------------------------------------------------------------------
  # Внутренние функции
  # ---------------------------------------------------------------------------

  defp add_peer(room_id, peer_id, pub_key, subject, pid, peers, state) do
    ref = Process.monitor(pid)
    peer_entry = %{peer_id: peer_id, subject: subject, pub_key: pub_key, pid: pid, mon_ref: ref}
    updated_peers = Map.put(peers, peer_id, peer_entry)

    Enum.each(updated_peers, fn {other_id, other} ->
      if other_id != peer_id do
        send(
          other.pid,
          {:webrtc_signal, :peer_joined,
           %{
             room_id: room_id,
             peer_id: peer_id,
             safety_code: V57TrustGuard.safety_code(pub_key, other.pub_key)
           }}
        )
      end
    end)

    new_state = %{
      state
      | rooms: Map.put(state.rooms, room_id, updated_peers),
        monitors: Map.put(state.monitors, ref, {room_id, peer_id})
    }

    safety_codes =
      updated_peers
      |> Enum.reject(fn {id, _} -> id == peer_id end)
      |> Map.new(fn {id, other} -> {id, V57TrustGuard.safety_code(pub_key, other.pub_key)} end)

    reply =
      %{
        room_id: room_id,
        peer_id: peer_id,
        peers: Map.keys(updated_peers) |> Enum.sort(),
        max_peers: @max_p2p_peers,
        security_badge: V57TrustGuard.transport_security_badge("p2p_mesh"),
        safety_codes: safety_codes
      }

    {new_state, reply}
  end

  # Законный reconnect с тем же ключом: заменяем pid и монитор, не меняя identity.
  defp reconnect_peer(existing, pid, room_id, peer_id, peers, state) do
    if existing.pid == pid do
      {state, peer_info(existing, room_id, peers)}
    else
      Process.demonitor(existing.mon_ref, [:flush])
      monitors = Map.delete(state.monitors, existing.mon_ref)
      ref = Process.monitor(pid)
      updated = %{existing | pid: pid, mon_ref: ref}

      new_state = %{
        state
        | rooms: Map.put(state.rooms, room_id, Map.put(peers, peer_id, updated)),
          monitors: Map.put(monitors, ref, {room_id, peer_id})
      }

      {new_state, peer_info(updated, room_id, peers)}
    end
  end

  defp peer_info(peer, room_id, peers) do
    %{
      room_id: room_id,
      peer_id: peer.peer_id,
      peers: Map.keys(peers) |> Enum.sort(),
      max_peers: @max_p2p_peers,
      security_badge: V57TrustGuard.transport_security_badge("p2p_mesh"),
      safety_codes:
        peers
        |> Enum.reject(fn {id, _} -> id == peer.peer_id end)
        |> Map.new(fn {id, other} -> {id, V57TrustGuard.safety_code(peer.pub_key, other.pub_key)} end)
    }
  end

  defp remove_peer(state, room_id, peer_id) do
    case Map.get(state.rooms, room_id) do
      nil ->
        state

      peers ->
        case Map.fetch(peers, peer_id) do
          {:ok, peer} ->
            state = %{state | monitors: Map.delete(state.monitors, peer.mon_ref)}
            updated_peers = Map.delete(peers, peer_id)

            Enum.each(updated_peers, fn {_id, other} ->
              send(other.pid, {:webrtc_signal, :peer_left, %{room_id: room_id, peer_id: peer_id}})
            end)

            updated_rooms =
              if map_size(updated_peers) == 0,
                do: Map.delete(state.rooms, room_id),
                else: Map.put(state.rooms, room_id, updated_peers)

            %{state | rooms: updated_rooms}

          :error ->
            state
        end
    end
  end

  defp fetch_room(state, room_id) do
    case Map.fetch(state.rooms, room_id) do
      {:ok, peers} -> {:ok, peers}
      :error -> {:error, :room_not_found}
    end
  end

  defp fetch_peer(peers, peer_id) do
    case Map.fetch(peers, peer_id) do
      {:ok, peer} -> {:ok, peer}
      :error -> {:error, :peer_not_in_room}
    end
  end

  defp check_sender_binding(_peer, nil), do: :ok

  defp check_sender_binding(peer, subject) when peer.subject == subject, do: :ok

  defp check_sender_binding(_peer, _subject), do: {:deny, :sender_identity_mismatch}

  defp sender_from_claim(claimed, nil), do: claimed
  defp sender_from_claim(_claimed, subject), do: subject

  defp check_sender_claim(_claimed, nil), do: :ok
  defp check_sender_claim(claimed, subject) when claimed == "" or claimed == subject, do: :ok
  defp check_sender_claim(_claimed, _subject), do: {:deny, :sender_identity_mismatch}

  defp check_nonce_fresh(_seen, _room_id, ""), do: {:deny, :missing_nonce}

  defp check_nonce_fresh(seen, room_id, nonce) do
    if MapSet.member?(seen, {room_id, nonce}), do: {:deny, :replay_nonce}, else: :ok
  end

  defp remember_nonce(seen, room_id, nonce) do
    base = if MapSet.size(seen) >= @max_nonce_cache, do: MapSet.new(), else: seen
    MapSet.put(base, {room_id, nonce})
  end

  defp normalize_subject(subject) when is_binary(subject) do
    value = String.trim(subject)
    if byte_size(value) > 0, do: value, else: nil
  end

  defp normalize_subject(_), do: nil

  defp get_field(map, atom_key, default) do
    case Map.fetch(map, atom_key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(atom_key), default)
    end
  end
end
