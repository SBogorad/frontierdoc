defmodule FrontierDoc.PotentialGuard do
  @moduledoc """
  Слой II (v56.0.0): Контур профиля потенциала сотрудника, снятия рутины
  и защиты от перегрузки (Clean-Room, MIT).

  Инварианты:
  1. Белый список полей профиля (Fail-Closed): чувствительные персональные данные
     (здоровье, возраст, семья, зарплата, контакты и т.п.) отбрасываются на входе.
  2. Жёсткий потолок загрузки (по умолчанию 85% смены): система не позволяет
     заваливать наиболее результативных специалистов сверх лимита.
  3. Защита окна фокуса: рутинные задачи не прерывают активный блок глубокой работы,
     а уходят в очередь авточерновиков / делегирования.
  4. Баланс справедливости по подразделению: выявление перекоса нагрузки (>1.35x медианы).
  """

  @allowed_profile_keys [
    :employee_id,
    :role,
    :skills,
    :growth_skills,
    :daily_capacity_min,
    :assigned_min,
    :routine_min,
    :focus_window_active,
    :max_load_ratio
  ]

  @default_max_load_ratio 0.85
  @default_fairness_skew_limit 1.35

  @doc "Оставляет в профиле только разрешённые рабочие поля (Fail-Closed)."
  def sanitize_profile(raw) when is_map(raw) do
    normalized =
      Enum.reduce(raw, %{}, fn {k, v}, acc ->
        atom_k = normalize_key(k)
        if atom_k in @allowed_profile_keys, do: Map.put(acc, atom_k, v), else: acc
      end)

    %{
      employee_id: Map.get(normalized, :employee_id, "unknown"),
      role: Map.get(normalized, :role, "specialist"),
      skills: normalize_list(Map.get(normalized, :skills, [])),
      growth_skills: normalize_list(Map.get(normalized, :growth_skills, [])),
      daily_capacity_min: max_int(Map.get(normalized, :daily_capacity_min, 480), 60),
      assigned_min: max_int(Map.get(normalized, :assigned_min, 0), 0),
      routine_min: max_int(Map.get(normalized, :routine_min, 0), 0),
      focus_window_active: Map.get(normalized, :focus_window_active, false) == true,
      max_load_ratio: clamp_ratio(Map.get(normalized, :max_load_ratio, @default_max_load_ratio))
    }
  end

  @doc "Проверяет допустимость назначения задачи сотруднику."
  def evaluate_assignment(raw_profile, raw_task) when is_map(raw_profile) and is_map(raw_task) do
    profile = sanitize_profile(raw_profile)
    duration = max_int(get_field(raw_task, :duration_min, 0), 0)
    category = to_string(get_field(raw_task, :category, "core"))
    urgent = get_field(raw_task, :urgent, false) == true

    cap_min = trunc(Float.floor(profile.daily_capacity_min * profile.max_load_ratio))
    projected_min = profile.assigned_min + duration
    projected_ratio = Float.round(projected_min / profile.daily_capacity_min, 4)

    cond do
      category == "routine" and profile.focus_window_active and not urgent ->
        {:deny, :focus_window_protected,
         %{
           reason: "Окно фокуса защищено: рутинная задача перенаправлена в очередь авточерновиков",
           suggested_action: :auto_draft_or_defer,
           projected_ratio: projected_ratio
         }}

      projected_min > cap_min ->
        {:deny, :overload_cap_exceeded,
         %{
           reason: "Превышен безопасный потолок загрузки смены",
           cap_min: cap_min,
           projected_min: projected_min,
           projected_ratio: projected_ratio,
           suggested_action: :rebalance_to_peer
         }}

      true ->
        {:allow,
         %{
           employee_id: profile.employee_id,
           remaining_safe_min: cap_min - projected_min,
           projected_ratio: projected_ratio
         }}
    end
  end

  @doc """
  Распределяет входящие задачи сотрудника на:
  - `focus_tasks`: до 3 приоритетных задач под сильные стороны и зону роста;
  - `routine_offload`: рутина, снятая на авточерновик / ассистента;
  - `deferred`: задачи, не помещающиеся в безопасный лимит смены.
  """
  def recommend_tasks(raw_profile, tasks) when is_map(raw_profile) and is_list(tasks) do
    profile = sanitize_profile(raw_profile)
    cap_min = trunc(Float.floor(profile.daily_capacity_min * profile.max_load_ratio))

    {routine_tasks, core_tasks} =
      Enum.split_with(tasks, fn t -> to_string(get_field(t, :category, "core")) == "routine" end)

    scored_core =
      core_tasks
      |> Enum.map(fn t -> {score_task(profile, t), t} end)
      |> Enum.sort_by(fn {score, _t} -> -score end)

    {focus_tasks, deferred, used_min} =
      Enum.reduce(scored_core, {[], [], profile.assigned_min}, fn {score, task}, {acc_f, acc_d, used} ->
        dur = max_int(get_field(task, :duration_min, 0), 0)

        if length(acc_f) < 3 and used + dur <= cap_min do
          enriched = Map.put(task, :potential_score, score)
          {acc_f ++ [enriched], acc_d, used + dur}
        else
          {acc_f, acc_d ++ [task], used}
        end
      end)

    saved_routine_min =
      Enum.reduce(routine_tasks, 0, fn t, acc -> acc + max_int(get_field(t, :duration_min, 0), 0) end)

    %{
      employee_id: profile.employee_id,
      focus_tasks: focus_tasks,
      routine_offload: routine_tasks,
      deferred: deferred,
      saved_routine_min: saved_routine_min,
      projected_assigned_min: used_min,
      safe_cap_min: cap_min
    }
  end

  @doc "Оценивает справедливость распределения нагрузки в подразделении."
  def check_team_fairness(raw_profiles, skew_limit \\ @default_fairness_skew_limit)
      when is_list(raw_profiles) do
    profiles = Enum.map(raw_profiles, &sanitize_profile/1)

    case profiles do
      [] ->
        %{status: :ok, median_ratio: 0.0, max_ratio: 0.0, overloaded_ids: [], skewed_ids: []}

      list ->
        ratios =
          Enum.map(list, fn p ->
            {p.employee_id, Float.round(p.assigned_min / p.daily_capacity_min, 4), p.max_load_ratio}
          end)

        sorted_vals = ratios |> Enum.map(&elem(&1, 1)) |> Enum.sort()
        median = compute_median(sorted_vals)
        max_val = List.last(sorted_vals)

        overloaded =
          ratios
          |> Enum.filter(fn {_id, r, cap} -> r > cap end)
          |> Enum.map(&elem(&1, 0))

        skewed =
          if median > 0.0 do
            ratios
            |> Enum.filter(fn {_id, r, _cap} -> r > Float.round(median * skew_limit, 4) end)
            |> Enum.map(&elem(&1, 0))
          else
            []
          end

        status = if overloaded == [] and skewed == [], do: :ok, else: :rebalance_required

        %{
          status: status,
          median_ratio: median,
          max_ratio: max_val,
          overloaded_ids: overloaded,
          skewed_ids: skewed
        }
    end
  end

  defp score_task(profile, task) do
    req_skills = normalize_list(get_field(task, :required_skills, []))
    impact = max_int(get_field(task, :impact, 1), 1)
    core_hits = Enum.count(req_skills, &(&1 in profile.skills))
    growth_hits = Enum.count(req_skills, &(&1 in profile.growth_skills))
    impact * 10 + core_hits * 25 + growth_hits * 15
  end

  defp compute_median(sorted) do
    n = length(sorted)
    mid = div(n, 2)

    if rem(n, 2) == 1 do
      Enum.at(sorted, mid)
    else
      Float.round((Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2.0, 4)
    end
  end

  defp normalize_key(k) when is_atom(k), do: k

  defp normalize_key(k) when is_binary(k) do
    case k do
      "employee_id" -> :employee_id
      "role" -> :role
      "skills" -> :skills
      "growth_skills" -> :growth_skills
      "daily_capacity_min" -> :daily_capacity_min
      "assigned_min" -> :assigned_min
      "routine_min" -> :routine_min
      "focus_window_active" -> :focus_window_active
      "max_load_ratio" -> :max_load_ratio
      _ -> :ignored
    end
  end

  defp normalize_key(_), do: :ignored

  defp get_field(map, atom_key, default) do
    case Map.fetch(map, atom_key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(atom_key), default)
    end
  end

  defp normalize_list(list) when is_list(list), do: Enum.map(list, &to_string/1)
  defp normalize_list(_), do: []

  defp max_int(v, floor_val) when is_integer(v), do: max(v, floor_val)
  defp max_int(v, floor_val) when is_float(v), do: max(trunc(v), floor_val)
  defp max_int(_, floor_val), do: floor_val

  defp clamp_ratio(r) when is_number(r) and r > 0.1 and r <= 1.0, do: r * 1.0
  defp clamp_ratio(_), do: @default_max_load_ratio
end
