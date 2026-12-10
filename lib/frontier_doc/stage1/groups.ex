defmodule FrontierDoc.Stage1.Groups do
  @moduledoc """
  Pure policy for the five unified CMS commands of `cms_group_command_api_v1`.

  Web UI (httpOnly cookie + CSRF) and the AI admin agent (Bearer) share this
  single module: same fields, RBAC, preview/human confirmation and audit shape.
  """

  alias FrontierDoc.Stage1.Preview

  @commands ["create_group", "add_member", "remove_member", "set_role", "archive_group"]
  @critical ["remove_member", "set_role", "archive_group"]
  @kinds ["project", "training", "project_team", "training_group"]
  @min_rank %{
    "create_group" => 2,
    "add_member" => 4,
    "remove_member" => 4,
    "set_role" => 4,
    "archive_group" => 5
  }

  @doc "Allowlist of unified CMS commands used for preview validation."
  def supported_commands, do: @commands

  @doc "Canonical payload used for preview binding and single-use verification."
  def canonical(payload) when is_map(payload) do
    command = canon_value(value(payload, "command"))
    base = %{"command" => command}

    case command do
      "create_group" ->
        base
        |> put("title", canon_value(value(payload, "title", "group_name")))
        |> put("group_kind", canon_value(value(payload, "group_kind", "kind")))

      "add_member" ->
        base
        |> put("group_id", canon_value(value(payload, "group_id")))
        |> put("target_user_id", canon_value(value(payload, "target_user_id", "member_id")))
        |> put("role", canon_value(value(payload, "role")))

      "remove_member" ->
        base
        |> put("group_id", canon_value(value(payload, "group_id")))
        |> put("target_user_id", canon_value(value(payload, "target_user_id", "member_id")))
        |> put("reason", canon_value(value(payload, "reason")))

      "set_role" ->
        base
        |> put("group_id", canon_value(value(payload, "group_id")))
        |> put("target_user_id", canon_value(value(payload, "target_user_id", "member_id")))
        |> put("new_role", canon_value(value(payload, "new_role", "role")))

      "archive_group" ->
        base
        |> put("group_id", canon_value(value(payload, "group_id")))
        |> put("reason", canon_value(value(payload, "reason")))

      _ ->
        base
    end
  end

  def canonical(_), do: %{"command" => ""}

  @doc "True for commands requiring server preview plus human confirmation."
  def critical?(payload) when is_map(payload), do: to_string(value(payload, "command")) in @critical
  def critical?(_), do: false

  @doc "Applies a unified command and returns the updated full state."
  def apply(command, principal, payload, state) do
    command = to_string(command || "")

    with :ok <- check_command(command),
         {:ok, normalized} <- normalize(command, payload),
         :ok <- check_rank(command, principal),
         :ok <- check_group(normalized, principal, state),
         executable = Map.merge(normalized, preview_fields(payload)),
         {:ok, preview_state} <- check_preview(command, executable, principal, state),
         {:ok, final_state} <- check_target(command, normalized, principal, preview_state) do
      commit(command, executable, principal, final_state)
    end
  end

  defp preview_fields(payload) do
    Map.take(stringify(payload), ["preview_diff_token", "preview_diff_sha256", "human_confirmed_by", "confirmed_by_human"])
  end

  defp check_command(command) do
    cond do
      command in ["delete_group", "delete_document"] -> {:error, 405, "PHYSICAL_DELETE_FORBIDDEN"}
      command == "force_document_status" -> {:error, 403, "WORKFLOW_STATUS_OVERRIDE_FORBIDDEN"}
      command == "ai_sign_document" -> {:error, 403, "AI_ESIGNATURE_FORBIDDEN"}
      command not in @commands -> {:error, 400, "UNSUPPORTED_COMMAND"}
      true -> :ok
    end
  end

  defp normalize("create_group", payload) do
    title = value(payload, "title", "group_name")
    kind = value(payload, "group_kind", "kind")

    cond do
      blank?(title) -> {:error, 422, "FIELD_REQUIRED:title"}
      kind not in @kinds -> {:error, 422, "INVALID_GROUP_KIND"}
      true -> {:ok, %{"command" => "create_group", "title" => title, "group_kind" => kind}}
    end
  end

  defp normalize("add_member", payload) do
    role = normalize_role(value(payload, "role"))

    with :ok <- required(payload, ["group_id", "target_user_id"]),
         :ok <- valid_role?(role) do
      {:ok,
       %{
         "command" => "add_member",
         "group_id" => value(payload, "group_id"),
         "target_user_id" => value(payload, "target_user_id", "member_id"),
         "role" => role
       }}
    end
  end

  defp normalize("remove_member", payload) do
    with :ok <- required(payload, ["group_id", "target_user_id", "reason"]),
         :ok <- check_human(payload) do
      {:ok,
       %{
         "command" => "remove_member",
         "group_id" => value(payload, "group_id"),
         "target_user_id" => value(payload, "target_user_id", "member_id"),
         "reason" => value(payload, "reason")
       }}
    end
  end

  defp normalize("set_role", payload) do
    new_role = normalize_role(value(payload, "new_role", "role"))

    with :ok <- required(payload, ["group_id", "target_user_id"]),
         :ok <- valid_role?(new_role),
         :ok <- check_human(payload) do
      {:ok,
       %{
         "command" => "set_role",
         "group_id" => value(payload, "group_id"),
         "target_user_id" => value(payload, "target_user_id", "member_id"),
         "new_role" => new_role
       }}
    end
  end

  defp normalize("archive_group", payload) do
    with :ok <- required(payload, ["group_id", "reason"]),
         :ok <- check_human(payload) do
      {:ok,
       %{
         "command" => "archive_group",
         "group_id" => value(payload, "group_id"),
         "reason" => value(payload, "reason")
       }}
    end
  end

  defp check_human(payload) do
    confirmed? =
      not blank?(value(payload, "human_confirmed_by")) or
        truthy(value(payload, "confirmed_by_human")) or
        truthy(value(payload, "human_confirmed"))

    if confirmed?, do: :ok, else: {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}
  end

  defp check_rank(command, principal) do
    if effective_rank(principal) >= Map.fetch!(@min_rank, command),
      do: :ok,
      else: {:error, 403, "RBAC_ROLE_INSUFFICIENT"}
  end

  defp check_group(%{"command" => "create_group"}, _principal, _state), do: :ok

  defp check_group(%{"group_id" => group_id} = payload, principal, state) do
    case Map.get(state.groups, group_id) do
      nil -> {:error, 404, "GROUP_NOT_FOUND"}
      %{archived: true} -> {:error, 403, "GROUP_ARCHIVED_READONLY"}
      %{members: members} ->
        command = to_string(Map.get(payload, "command") || "")
        required = Map.get(@min_rank, command, 0)

        case Map.get(members, principal.user_id) do
          nil -> {:error, 403, "GROUP_MEMBERSHIP_REQUIRED"}
          role ->
            if rank_of(role) >= required,
              do: :ok,
              else: {:error, 403, "GROUP_ROLE_INSUFFICIENT"}
        end
    end
  end

  defp check_target("create_group", _payload, _principal, state), do: {:ok, state}

  defp check_target("add_member", %{"role" => role}, principal, state) do
    if rank_of(role) <= effective_rank(principal),
      do: {:ok, state},
      else: {:error, 403, "DELEGATION_ESCALATION_FORBIDDEN"}
  end

  defp check_target("set_role", %{"new_role" => new_role, "target_user_id" => target, "group_id" => group_id}, principal, state) do
    group = Map.get(state.groups, group_id)
    target_rank = rank_of(Map.get(group.members, target))
    owners = Enum.count(group.members, fn {_id, role} -> rank_of(role) == 5 end)

    cond do
      not Map.has_key?(group.members, target) -> {:error, 404, "MEMBER_NOT_FOUND"}
      rank_of(new_role) > effective_rank(principal) -> {:error, 403, "DELEGATION_ESCALATION_FORBIDDEN"}
      target_rank == 5 and rank_of(new_role) < 5 and owners <= 1 -> {:error, 409, "SOLE_OWNER_PROTECTED"}
      true -> {:ok, state}
    end
  end

  defp check_target("remove_member", %{"target_user_id" => target, "group_id" => group_id}, principal, state) do
    group = Map.get(state.groups, group_id)
    target_rank = rank_of(Map.get(group.members, target))
    owners = Enum.count(group.members, fn {_id, role} -> rank_of(role) == 5 end)

    cond do
      not Map.has_key?(group.members, target) -> {:error, 404, "MEMBER_NOT_FOUND"}
      target_rank >= effective_rank(principal) and effective_rank(principal) < 5 ->
        {:error, 403, "DELEGATION_ESCALATION_FORBIDDEN"}

      target_rank == 5 and owners <= 1 -> {:error, 409, "SOLE_OWNER_PROTECTED"}
      true -> {:ok, state}
    end
  end

  defp check_target("archive_group", %{"group_id" => group_id}, principal, state) do
    group = Map.get(state.groups, group_id)

    if effective_rank(principal) == 5 or rank_of(Map.get(group.members, principal.user_id)) == 5 do
      {:ok, state}
    else
      {:error, 403, "RBAC_ROLE_INSUFFICIENT"}
    end
  end

  defp check_preview(command, payload, principal, state) do
    if command in @critical do
      token = value(payload, "preview_diff_token")

      cond do
        blank?(token) ->
          {:error, 412, "PREVIEW_TOKEN_REQUIRED"}

        true ->
          case Preview.consume(
                 Map.get(state.previews, token),
                 principal.user_id,
                 value(payload, "preview_diff_sha256"),
                 payload
               ) do
            {:ok, record} -> {:ok, put_in(state.previews[token], record)}
            {:error, status, code} -> {:error, status, code}
          end
      end
    else
      {:ok, state}
    end
  end

  defp commit("create_group", payload, principal, state) do
    group_id = "grp-" <> token_part(10)

    group = %{
      id: group_id,
      title: payload["title"],
      group_kind: payload["group_kind"],
      members: %{principal.user_id => "owner"},
      archived: false,
      membership_epoch: 1
    }

    data = %{group_id: group_id, title: group.title, group_kind: group.group_kind, status: "active"}
    {:ok, put_in(state.groups[group_id], group), data, audit("cms.group.created", principal, group_id, payload)}
  end

  defp commit("add_member", %{"group_id" => group_id, "target_user_id" => target, "role" => role} = payload, principal, state) do
    state = put_in(state.groups[group_id].members[target], role)
    state = ensure_user(state, target)
    state = bump_user_epoch(state, target)
    state = bump_group_epoch(state, group_id)

    data = %{group_id: group_id, target_user_id: target, role: role, status: "active"}
    {:ok, state, data, audit("cms.member.added", principal, group_id, payload)}
  end

  defp commit("remove_member", %{"group_id" => group_id, "target_user_id" => target} = payload, principal, state) do
    state = update_in(state.groups[group_id].members, &Map.delete(&1, target))
    state = bump_user_epoch(state, target)
    state = bump_group_epoch(state, group_id)

    data = %{group_id: group_id, target_user_id: target, status: "removed"}
    {:ok, state, data, audit("cms.member.removed", principal, group_id, payload)}
  end

  defp commit("set_role", %{"group_id" => group_id, "target_user_id" => target, "new_role" => new_role} = payload, principal, state) do
    state = put_in(state.groups[group_id].members[target], new_role)
    state = bump_user_epoch(state, target)
    state = bump_group_epoch(state, group_id)

    data = %{group_id: group_id, target_user_id: target, role: new_role, status: "active"}
    {:ok, state, data, audit("cms.member.role_updated", principal, group_id, payload)}
  end

  defp commit("archive_group", %{"group_id" => group_id} = payload, principal, state) do
    members = state.groups[group_id].members
    state = put_in(state.groups[group_id].archived, true)
    state = Enum.reduce(Map.keys(members), state, &bump_user_epoch(&2, &1))
    state = bump_group_epoch(state, group_id)

    data = %{group_id: group_id, status: "archived", reason: payload["reason"]}
    {:ok, state, data, audit("cms.group.archived", principal, group_id, payload)}
  end

  defp audit(event, principal, group_id, payload) do
    %{
      audit_id: "audit-" <> token_part(8),
      timestamp_utc: DateTime.utc_now() |> DateTime.to_iso8601(),
      command: event,
      channel: to_string(Map.get(principal, :channel) || "unknown"),
      actor_id: Map.get(principal, :user_id),
      delegated_by_user_id: Map.get(principal, :delegated_by),
      group_id: group_id,
      preview_diff_sha256: value(payload, "preview_diff_sha256"),
      human_confirmed_by: human_confirmer(payload, principal),
      outcome: "applied"
    }
  end

  defp human_confirmer(payload, principal) do
    case value(payload, "human_confirmed_by") do
      nil -> if truthy(value(payload, "confirmed_by_human")), do: Map.get(principal, :user_id), else: nil
      value -> value
    end
  end

  defp ensure_user(state, user_id) do
    if Map.has_key?(state.users, user_id) do
      state
    else
      put_in(state.users[user_id], %{
        user_id: user_id,
        login: user_id,
        email: user_id,
        display_name: user_id,
        role: "member",
        membership_epoch: 0
      })
    end
  end

  defp bump_user_epoch(state, user_id) do
    case Map.get(state.users, user_id) do
      nil -> state
      user -> put_in(state.users[user_id].membership_epoch, user.membership_epoch + 1)
    end
  end

  defp bump_group_epoch(state, group_id) do
    case Map.get(state.groups, group_id) do
      nil -> state
      group -> put_in(state.groups[group_id].membership_epoch, group.membership_epoch + 1)
    end
  end

  defp effective_rank(principal) do
    min(rank_of(Map.get(principal, :role)), Map.get(principal, :ceiling_rank) || 5)
  end

  defp rank_of(role) when is_atom(role), do: rank_of(to_string(role))

  defp rank_of(role) when is_binary(role) do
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

  defp rank_of(_), do: 0

  defp normalize_role(role) when is_binary(role) do
    case String.downcase(role) do
      "admin" -> "group_admin"
      other -> other
    end
  end

  defp normalize_role(_), do: ""

  defp valid_role?(role) do
    if rank_of(role) > 0, do: :ok, else: {:error, 422, "INVALID_ROLE"}
  end

  defp required(payload, keys) do
    Enum.find_value(keys, :ok, fn key ->
      if blank?(value(payload, key)), do: {:error, 422, "FIELD_REQUIRED:" <> key}, else: nil
    end)
  end

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(nil), do: true
  defp blank?(_), do: false

  defp truthy(true), do: true
  defp truthy("true"), do: true
  defp truthy("1"), do: true
  defp truthy(1), do: true
  defp truthy(_), do: false

  defp put(map, _key, nil), do: map
  defp put(map, key, value), do: Map.put(map, key, value)

  defp canon_value(nil), do: nil
  defp canon_value(value) when is_binary(value), do: value
  defp canon_value(value), do: to_string(value)

  defp value(payload, key) when is_map(payload), do: Map.get(stringify(payload), to_string(key))
  defp value(_, _), do: nil

  defp value(payload, key, fallback) do
    map = if is_map(payload), do: stringify(payload), else: %{}
    Map.get(map, to_string(key)) || Map.get(map, to_string(fallback))
  end

  defp stringify(payload) do
    Map.new(payload, fn {key, val} -> {to_string(key), val} end)
  end

  defp token_part(bytes), do: :crypto.strong_rand_bytes(bytes) |> Base.url_encode64(padding: false)
end
