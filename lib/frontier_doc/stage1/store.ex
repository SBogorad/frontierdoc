defmodule FrontierDoc.Stage1.Store do
  @moduledoc """
  In-memory Stage 1 state (ADR-012): users, cookie sessions, Bearer tokens,
  groups, preview tokens, promotion requests and assistant documents.

  Named GenServer under the application supervisor, so HTTP handlers work in
  production and in ExUnit without per-test setup hooks. Test isolation uses
  `reset/0`, which never touches other contours' state.
  """

  use GenServer

  @bearer_ttl_sec 3600
  @session_ttl_sec 8 * 3600

  def start_link(_opts), do: GenServer.start_link(__MODULE__, empty(), name: __MODULE__)

  @impl true
  def init(_opts), do: {:ok, empty()}

  defp empty do
    %{
      users: %{},
      logins: %{},
      sessions: %{},
      bearers: %{},
      invites: %{},
      groups: %{},
      previews: %{},
      promotions: %{},
      documents: %{},
      audit: [],
      audit_seq: 0
    }
  end

  @doc "Resets only Stage 1 state (used by isolated ExUnit tests)."
  def reset, do: GenServer.call(__MODULE__, :reset)

  # ── users / sessions ────────────────────────────────────────────────

  @doc "Registers a user with a salted password digest."
  def register(attrs) do
    GenServer.call(__MODULE__, {:register, attrs})
  end

  @doc "Public self-registration never accepts privileged fields from the client."
  def register_public(attrs) do
    sanitized =
      attrs
      |> Map.drop(["user_id", :user_id, "role", :role, "membership_epoch", :membership_epoch])
      |> Map.put("role", "member")

    register(sanitized)
  end

  @doc "Reads a user by id."
  def user(user_id), do: GenServer.call(__MODULE__, {:user, user_id})

  @doc "Looks up a user by login (case-insensitive)."
  def user_by_login(login), do: GenServer.call(__MODULE__, {:user_by_login, login})

  @doc "Verifies credentials without creating a session."
  def verify_login(login, password), do: GenServer.call(__MODULE__, {:verify_login, login, password})

  @doc "Creates a cookie session with its CSRF token."
  def create_session(user_id), do: GenServer.call(__MODULE__, {:create_session, user_id})

  @doc "Reads a live session; expired sessions are deleted and reported absent."
  def session(session_id), do: GenServer.call(__MODULE__, {:session, session_id})

  @doc "Deletes a cookie session."
  def delete_session(session_id), do: GenServer.call(__MODULE__, {:delete_session, session_id})

  @doc """
  Issues a Bearer token with TTL. A delegated agent token carries the
  initiator id and an explicit ceiling rank; escalation above the initiator
  is refused at issue time (strict delegation ceiling).
  """
  def issue_bearer(user_id, delegated_by \\ nil, ceiling_rank \\ nil) do
    GenServer.call(__MODULE__, {:issue_bearer, user_id, delegated_by, ceiling_rank})
  end

  @doc "Reads a live Bearer identity; expired tokens are deleted."
  def bearer(token), do: GenServer.call(__MODULE__, {:bearer, token})

  @doc "Revokes a Bearer token."
  def delete_bearer(token), do: GenServer.call(__MODULE__, {:delete_bearer, token})

  @doc "Expires a Bearer token immediately (TTL regression control)."
  def expire_bearer(token), do: GenServer.call(__MODULE__, {:expire_bearer, token})

  @doc "Stores an invite code bound to a group and a role."
  def put_invite(code, attrs), do: GenServer.call(__MODULE__, {:put_invite, code, attrs})

  @doc "Reads an invite code."
  def invite(code), do: GenServer.call(__MODULE__, {:invite, code})

  @doc "Accepts an invite by adding the user to its group and bumping epochs."
  def accept_invite(code, user_id), do: GenServer.call(__MODULE__, {:accept_invite, code, user_id})

  # ── groups / commands ───────────────────────────────────────────────

  @doc "Executes a unified group command atomically."
  def execute(command, principal, payload), do: GenServer.call(__MODULE__, {:execute, command, principal, payload})

  @doc "Reads one group."
  def group(group_id), do: GenServer.call(__MODULE__, {:group, group_id})

  @doc "Seeds a group fixture for ACL tests."
  def put_group(group_id, attrs) do
    GenServer.call(__MODULE__, {:put_group, group_id, attrs})
  end

  @doc "Lists groups (used by /api/auth/me)."
  def groups, do: GenServer.call(__MODULE__, :groups)

  @doc "Returns audit events in emission order."
  def audit, do: GenServer.call(__MODULE__, :audit)

  # ── preview generator (single server-side source) ──────────────────

  @doc """
  The ONLY generator of `preview_diff_token` + `preview_diff_sha256`.
  Both POST /api/cms/commands/preview and POST /api/cms/ai-admin/plan call it.
  """
  def generate_preview(actor_id, commands, source) do
    GenServer.call(__MODULE__, {:generate_preview, actor_id, commands, source})
  end

  @doc "Reads a preview record."
  def preview(token), do: GenServer.call(__MODULE__, {:preview, token})

  # ── promotion gate ──────────────────────────────────────────────────

  @doc "Creates a promotion request and evaluates all validator verdicts."
  def create_promotion(principal, payload), do: GenServer.call(__MODULE__, {:create_promotion, principal, payload})

  @doc "Reads a promotion request."
  def promotion(request_id), do: GenServer.call(__MODULE__, {:promotion, request_id})

  @doc "Human owner sign-off (63-FZ / MChD 003) after hard vetoes pass."
  def sign_promotion(principal, request_id, payload) do
    GenServer.call(__MODULE__, {:sign_promotion, principal, request_id, payload})
  end

  # ── assistant documents ─────────────────────────────────────────────

  @doc "Seeds a document for assistant ACL tests."
  def put_doc(doc), do: GenServer.call(__MODULE__, {:put_doc, doc})

  @doc "All documents; the AI gateway filters them BEFORE prompt assembly."
  def documents, do: GenServer.call(__MODULE__, :documents)

  @doc "Snapshot for pre-retrieval ACL filtering by the AI gateway."
  def assistant_state, do: GenServer.call(__MODULE__, :assistant_state)

  # ── GenServer callbacks ─────────────────────────────────────────────

  @impl true
  def handle_call(:reset, _from, _state), do: {:reply, :ok, empty()}

  def handle_call({:register, attrs}, _from, state) do
    login = normalize_login(Map.get(attrs, "login") || Map.get(attrs, :login))

    cond do
      not is_binary(login) or byte_size(login) < 3 ->
        {:reply, {:error, 422, "INVALID_LOGIN"}, state}

      byte_size(to_string(Map.get(attrs, "password") || Map.get(attrs, :password) || "")) < 8 ->
        {:reply, {:error, 422, "INVALID_PASSWORD"}, state}

      Map.has_key?(state.logins, login) ->
        {:reply, {:error, 409, "USER_ALREADY_EXISTS"}, state}

      true ->
        user_id = Map.get(attrs, "user_id") || Map.get(attrs, :user_id) || "usr-" <> token_part(12)
        user = %{
          user_id: user_id,
          login: login,
          email: Map.get(attrs, "email") || Map.get(attrs, :email) || login,
          display_name: Map.get(attrs, "display_name") || Map.get(attrs, :display_name) || login,
          role: normalize_role(Map.get(attrs, "role") || Map.get(attrs, :role) || "member"),
          salt: token_part(16),
          password_digest: nil,
          membership_epoch: 1,
          created_at: now_sec()
        }

        user = %{user | password_digest: digest(user.salt, to_string(Map.get(attrs, "password") || Map.get(attrs, :password)))}
        state = put_in(state.users[user_id], user) |> put_in([:logins, login], user_id)
        {:reply, {:ok, public_user(user)}, state}
    end
  end

  def handle_call({:user, user_id}, _from, state), do: {:reply, Map.get(state.users, user_id), state}

  def handle_call({:user_by_login, login}, _from, state) do
    {:reply, Map.get(state.users, Map.get(state.logins, normalize_login(login))), state}
  end

  def handle_call({:verify_login, login, password}, _from, state) do
    result =
      case Map.get(state.users, Map.get(state.logins, normalize_login(login))) do
        %{password_digest: digest_value, salt: salt} = user ->
          if digest_value == digest(salt, to_string(password || "")), do: {:ok, public_user(user)}, else: {:error, 401, "INVALID_CREDENTIALS"}

        nil ->
          {:error, 401, "INVALID_CREDENTIALS"}
      end

    {:reply, result, state}
  end

  def handle_call({:create_session, user_id}, _from, state) do
    case Map.get(state.users, user_id) do
      nil ->
        {:reply, {:error, 404, "USER_NOT_FOUND"}, state}

      user ->
        session = %{
          id: token_part(24),
          user_id: user_id,
          csrf_token: token_part(24),
          membership_epoch: user.membership_epoch,
          expires_at: now_sec() + @session_ttl_sec
        }

        state = put_in(state.sessions[session.id], session)
        {:reply, {:ok, session}, state}
    end
  end

  def handle_call({:session, session_id}, _from, state) do
    now = now_sec()

    case Map.get(state.sessions, session_id) do
      nil ->
        {:reply, nil, state}

      %{expires_at: expires} = session when expires > now ->
        {:reply, session, state}

      _session ->
        {:reply, nil, update_in(state.sessions, &Map.delete(&1, session_id))}
    end
  end

  def handle_call({:delete_session, session_id}, _from, state) do
    {:reply, :ok, update_in(state.sessions, &Map.delete(&1, session_id))}
  end

  def handle_call({:issue_bearer, user_id, delegated_by, ceiling_rank}, _from, state) do
    case Map.get(state.users, user_id) do
      nil ->
        {:reply, {:error, 404, "USER_NOT_FOUND"}, state}

      user ->
        initiator_rank = rank_of(Map.get(Map.get(state.users, delegated_by || user_id) || user, :role))
        target_rank = rank_of(user.role)
        effective_ceiling = min(target_rank, ceiling_rank || target_rank)

        if effective_ceiling > initiator_rank do
          {:reply, {:error, 403, "DELEGATION_ESCALATION_FORBIDDEN"}, state}
        else
          bearer = %{
            token: token_part(32),
            user_id: user_id,
            delegated_by: delegated_by,
            ceiling_rank: effective_ceiling,
            membership_epoch: user.membership_epoch,
            issued_at: now_sec(),
            expires_at: now_sec() + @bearer_ttl_sec
          }

          state = put_in(state.bearers[bearer.token], bearer)
          {:reply, {:ok, bearer}, state}
        end
    end
  end

  def handle_call({:bearer, token}, _from, state) do
    now = now_sec()

    case Map.get(state.bearers, token) do
      nil ->
        {:reply, nil, state}

      %{expires_at: expires} = bearer when expires > now ->
        {:reply, bearer, state}

      _bearer ->
        {:reply, nil, update_in(state.bearers, &Map.delete(&1, token))}
    end
  end

  def handle_call({:delete_bearer, token}, _from, state) do
    {:reply, :ok, update_in(state.bearers, &Map.delete(&1, token))}
  end

  def handle_call({:expire_bearer, token}, _from, state) do
    {:reply, :ok, update_in(state.bearers[token][:expires_at], fn _ -> now_sec() - 1 end)}
  end

  def handle_call({:put_invite, code, attrs}, _from, state) do
    {:reply, :ok, put_in(state.invites[code], attrs)}
  end

  def handle_call({:invite, code}, _from, state), do: {:reply, Map.get(state.invites, code), state}

  def handle_call({:accept_invite, code, user_id}, _from, state) do
    case Map.get(state.invites, code) do
      nil ->
        {:reply, {:error, 404, "INVITE_NOT_FOUND"}, state}

      %{group_id: group_id, role: role} ->
        state = put_in(state.groups[group_id].members[user_id], normalize_role(role))
        state = bump_user_epoch_state(state, user_id)
        state = update_in(state.groups[group_id].membership_epoch, &(&1 + 1))
        {:reply, {:ok, group_id}, state}
    end
  end

  def handle_call({:execute, command, principal, payload}, _from, state) do
    reply =
      case FrontierDoc.Stage1.Groups.apply(command, principal, payload, state) do
        {:ok, state, data, audit} ->
          {:ok, data, audit, state}

        {:error, status, code} ->
          {:error, status, code, state}
      end

    case reply do
      {:ok, data, audit, state} ->
        seq = state.audit_seq + 1
        audit = Map.put(audit, :merkle_audit_seq, seq)
        {:reply, {:ok, data, audit}, %{state | audit_seq: seq, audit: state.audit ++ [audit]}}

      {:error, status, code, state} ->
        {:reply, {:error, status, code}, state}
    end
  end

  def handle_call({:group, group_id}, _from, state), do: {:reply, Map.get(state.groups, group_id), state}

  def handle_call({:put_group, group_id, attrs}, _from, state) do
    group = Map.merge(%{id: group_id, members: %{}, archived: false, membership_epoch: 1}, attrs)
    {:reply, group, put_in(state.groups[group_id], group)}
  end

  def handle_call(:groups, _from, state), do: {:reply, Map.values(state.groups), state}

  def handle_call(:audit, _from, state), do: {:reply, state.audit, state}

  def handle_call({:generate_preview, actor_id, commands, source}, _from, state) do
    record = FrontierDoc.Stage1.Preview.generate(actor_id, commands, source)
    {:reply, record, put_in(state.previews[record.token], record)}
  end

  def handle_call({:preview, token}, _from, state), do: {:reply, Map.get(state.previews, token), state}

  def handle_call({:create_promotion, principal, payload}, _from, state) do
    {result, state} = FrontierDoc.Stage1.Promotion.create(principal, payload, state)
    {:reply, result, state}
  end

  def handle_call({:promotion, request_id}, _from, state), do: {:reply, Map.get(state.promotions, request_id), state}

  def handle_call({:sign_promotion, principal, request_id, payload}, _from, state) do
    {result, state} = FrontierDoc.Stage1.Promotion.signoff(principal, request_id, payload, state)
    {:reply, result, state}
  end

  def handle_call({:put_doc, doc}, _from, state) do
    {:reply, doc, put_in(state.documents[Map.get(doc, "doc_id") || Map.get(doc, :doc_id)], doc)}
  end

  def handle_call(:documents, _from, state), do: {:reply, Map.values(state.documents), state}

  def handle_call(:assistant_state, _from, state) do
    {:reply, %{users: state.users, groups: state.groups, documents: Map.values(state.documents)}, state}
  end

  # ── shared helpers ──────────────────────────────────────────────────

  defp bump_user_epoch_state(state, user_id) do
    case Map.get(state.users, user_id) do
      nil -> state
      user -> put_in(state.users[user_id].membership_epoch, user.membership_epoch + 1)
    end
  end

  @doc "Canonical role rank from contracts/cms_group_command_api_v1.json."
  def rank_of(role) when role in [nil, "", "anonymous"], do: 0

  def rank_of(role) when is_atom(role), do: rank_of(to_string(role))

  def rank_of(role) when is_binary(role) do
    case String.downcase(role) do
      "viewer" -> 1
      "student" -> 2
      "member" -> 2
      "editor" -> 3
      "group_admin" -> 4
      "admin" -> 4
      "owner" -> 5
      _ -> 0
    end
  end

  def rank_of(_), do: 0

  @doc "Normalizes admin/group_admin aliases."
  def normalize_role(role) when is_binary(role) do
    case String.downcase(role) do
      "admin" -> "group_admin"
      other -> other
    end
  end

  def normalize_role(role) when is_atom(role), do: normalize_role(to_string(role))
  def normalize_role(_), do: "viewer"

  defp normalize_login(login) when is_binary(login), do: String.trim(login) |> String.downcase()
  defp normalize_login(_), do: nil

  defp digest(salt, password), do: :crypto.hash(:sha256, salt <> password) |> Base.encode16(case: :lower)

  defp token_part(bytes), do: :crypto.strong_rand_bytes(bytes) |> Base.url_encode64(padding: false)

  defp now_sec, do: System.system_time(:second)

  defp public_user(user), do: Map.take(user, [:user_id, :login, :email, :display_name, :role, :membership_epoch])
end
