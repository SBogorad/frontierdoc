defmodule FrontierDoc.WorkloadBalancer do
  @moduledoc """
  Слой II (v56.0.0): Математический балансировщик очереди задач по подразделению
  с защитой от перегрузки (<= 85%), устранением перекоса (<= 1.35x медианы),
  сохранением суммарной нагрузки и защитой от «вечных очередей» (priority aging).

  Опирается на контракт `FrontierDoc.PotentialGuard` («Эгида», №153) и
  формальную спецификацию `formal/WorkloadBalanceInvariants.lean` (WB-01..WB-08).
  Замороженный Слой I не затрагивается. Clean-Room, MIT.
  """

  alias FrontierDoc.PotentialGuard

  @default_max_focus_tasks 3
  @default_skew_limit 1.35
  @default_max_rebalance_steps 64

  @doc "Безопасный потолок загрузки смены в минутах (1-в-1 с PotentialGuard)."
  @spec safe_cap_min(map()) :: non_neg_integer()
  def safe_cap_min(profile) when is_map(profile) do
    p = sanitize(profile)
    trunc(Float.floor(p.daily_capacity_min * p.max_load_ratio))
  end

  @doc """
  Эффективный приоритет задачи с механизмом старения (WB-06: отсутствие «вечных очередей»):
  `impact * 10 + wait_ticks * 5 + urgent_bonus`.
  """
  @spec effective_priority(map()) :: non_neg_integer()
  def effective_priority(task) when is_map(task) do
    impact = max_int(get_field(task, :impact, 1), 1)
    wait_ticks = max_int(get_field(task, :wait_ticks, 0), 0)
    urgent_bonus = if get_field(task, :urgent, false) == true, do: 50, else: 0
    impact * 10 + wait_ticks * 5 + urgent_bonus
  end

  @doc """
  Детерминированно распределяет входящую очередь задач между сотрудниками подразделения:
  - несрочная рутина выносится в `routine_offload` (подсчитывается `saved_routine_min`);
  - основные задачи сортируются по `effective_priority` (защита от «вечных очередей»);
  - каждая задача назначается сотруднику с минимальной прогнозируемой загрузкой и лучшим
    совпадением `skills` / `growth_skills` строго в пределах `safe_cap_min` (`<= 85%`) и
    лимита `max_focus_tasks` (по умолчанию 3 задачи дня);
  - задачи, не помещающиеся без перегрузки, уходят в `unassigned` (дефицит пропускной способности).
  """
  @spec balance_queue(list(map()), list(map()), keyword()) :: map()
  def balance_queue(raw_profiles, tasks, opts \\ [])
      when is_list(raw_profiles) and is_list(tasks) do
    max_focus = Keyword.get(opts, :max_focus_tasks, @default_max_focus_tasks)
    skew_limit = Keyword.get(opts, :skew_limit, @default_skew_limit)

    profiles = Enum.map(raw_profiles, &sanitize/1)
    fairness_before = team_fairness(profiles, skew_limit)

    {routine_offload, actionable_tasks} =
      Enum.split_with(tasks, fn t ->
        to_string(get_field(t, :category, "core")) == "routine" and
          get_field(t, :urgent, false) != true
      end)

    saved_routine_min =
      Enum.reduce(routine_offload, 0, fn t, acc -> acc + max_int(get_field(t, :duration_min, 0), 0) end)

    ordered_tasks =
      actionable_tasks
      |> Enum.with_index()
      |> Enum.sort_by(fn {t, idx} -> {-effective_priority(t), idx} end)
      |> Enum.map(&elem(&1, 0))

    initial_state =
      Enum.map(profiles, fn p ->
        %{
          profile: p,
          safe_cap: safe_cap_min(p),
          assigned_count: 0,
          assigned_tasks: []
        }
      end)

    {final_state, assignments, unassigned} =
      Enum.reduce(ordered_tasks, {initial_state, [], []}, fn task, {state_acc, asgn_acc, unasgn_acc} ->
        dur = max_int(get_field(task, :duration_min, 0), 0)

        case pick_best_candidate(state_acc, task, dur, max_focus) do
          nil ->
            {state_acc, asgn_acc, unasgn_acc ++ [task]}

          best_id ->
            updated_state =
              Enum.map(state_acc, fn slot ->
                if slot.profile.employee_id == best_id do
                  updated_prof = %{slot.profile | assigned_min: slot.profile.assigned_min + dur}

                  %{
                    slot
                    | profile: updated_prof,
                      assigned_count: slot.assigned_count + 1,
                      assigned_tasks: slot.assigned_tasks ++ [task]
                  }
                else
                  slot
                end
              end)

            record = %{
              task_id: get_field(task, :task_id, get_field(task, :id, "task")),
              employee_id: best_id,
              duration_min: dur,
              effective_priority: effective_priority(task)
            }

            {updated_state, asgn_acc ++ [record], unasgn_acc}
        end
      end)

    profiles_after = Enum.map(final_state, & &1.profile)
    fairness_after = team_fairness(profiles_after, skew_limit)

    total_before = Enum.reduce(profiles, 0, fn p, acc -> acc + p.assigned_min end)
    total_after = Enum.reduce(profiles_after, 0, fn p, acc -> acc + p.assigned_min end)
    assigned_delta = Enum.reduce(assignments, 0, fn a, acc -> acc + a.duration_min end)

    %{
      assignments: assignments,
      profiles_after: profiles_after,
      routine_offload: routine_offload,
      unassigned: unassigned,
      fairness_before: fairness_before,
      fairness_after: fairness_after,
      metrics: %{
        total_assigned_min_before: total_before,
        total_assigned_min_after: total_after,
        assigned_delta_min: assigned_delta,
        conservation_ok: total_before + assigned_delta == total_after,
        saved_routine_min: saved_routine_min,
        overloaded_count_after: length(fairness_after.overloaded_ids)
      }
    }
  end

  @doc """
  Перебалансирует уже назначенные задачи между сотрудниками подразделения, перенося задачи
  от перегруженных/перекошенных сотрудников к недогруженным коллегам с сохранением
  суммарной нагрузки (WB-03) и гарантированным завершением за конечное число шагов (WB-07).
  """
  @spec rebalance_team(list(map()), map(), keyword()) :: map()
  def rebalance_team(raw_profiles, tasks_by_employee, opts \\ [])
      when is_list(raw_profiles) and is_map(tasks_by_employee) do
    skew_limit = Keyword.get(opts, :skew_limit, @default_skew_limit)
    max_steps = Keyword.get(opts, :max_steps, @default_max_rebalance_steps)

    profiles = Enum.map(raw_profiles, &sanitize/1)
    total_before = Enum.reduce(profiles, 0, fn p, acc -> acc + p.assigned_min end)
    fairness_before = team_fairness(profiles, skew_limit)

    {final_profiles, final_map, transfers} =
      do_rebalance_loop(profiles, tasks_by_employee, skew_limit, max_steps, [])

    total_after = Enum.reduce(final_profiles, 0, fn p, acc -> acc + p.assigned_min end)
    fairness_after = team_fairness(final_profiles, skew_limit)

    %{
      profiles_after: final_profiles,
      tasks_by_employee_after: final_map,
      transfers: Enum.reverse(transfers),
      fairness_before: fairness_before,
      fairness_after: fairness_after,
      metrics: %{
        total_assigned_min_before: total_before,
        total_assigned_min_after: total_after,
        conservation_ok: total_before == total_after,
        steps_used: length(transfers)
      }
    }
  end

  defp do_rebalance_loop(profiles, tasks_map, _skew_limit, 0, transfers),
    do: {profiles, tasks_map, transfers}

  defp do_rebalance_loop(profiles, tasks_map, skew_limit, steps_left, transfers) do
    fairness = team_fairness(profiles, skew_limit)

    if fairness.status == :ok do
      {profiles, tasks_map, transfers}
    else
      donor_ids = Enum.uniq(fairness.overloaded_ids ++ fairness.skewed_ids)

      case find_valid_transfer(profiles, tasks_map, donor_ids, skew_limit) do
        nil ->
          {profiles, tasks_map, transfers}

        {donor_id, receiver_id, task, dur} ->
          updated_profiles =
            Enum.map(profiles, fn p ->
              cond do
                p.employee_id == donor_id -> %{p | assigned_min: max(p.assigned_min - dur, 0)}
                p.employee_id == receiver_id -> %{p | assigned_min: p.assigned_min + dur}
                true -> p
              end
            end)

          donor_tasks = Map.get(tasks_map, donor_id, []) |> List.delete(task)
          receiver_tasks = Map.get(tasks_map, receiver_id, []) ++ [task]

          updated_map =
            tasks_map
            |> Map.put(donor_id, donor_tasks)
            |> Map.put(receiver_id, receiver_tasks)

          transfer_rec = %{
            from_employee_id: donor_id,
            to_employee_id: receiver_id,
            task_id: get_field(task, :task_id, get_field(task, :id, "task")),
            duration_min: dur
          }

          do_rebalance_loop(updated_profiles, updated_map, skew_limit, steps_left - 1, [
            transfer_rec | transfers
          ])
      end
    end
  end

  defp find_valid_transfer(profiles, tasks_map, donor_ids, skew_limit) do
    donors =
      profiles
      |> Enum.filter(&(&1.employee_id in donor_ids))
      |> Enum.sort_by(fn p -> -(p.assigned_min / p.daily_capacity_min) end)

    # Выбираем перенос, который ближе всего к справедливому состоянию (WB-05),
    # а не просто первый «перекошенный» получатель. Это устраняет ложное застревание,
    # когда оба переноса уходят самому свободному сотруднику и перекос сохраняется.
    candidates =
      Enum.flat_map(donors, fn donor ->
        donor_tasks =
          Map.get(tasks_map, donor.employee_id, [])
          |> Enum.filter(fn t -> max_int(get_field(t, :duration_min, 0), 0) > 0 end)
          |> Enum.sort_by(fn t -> max_int(get_field(t, :duration_min, 0), 0) end)

        Enum.flat_map(donor_tasks, fn task ->
          dur = max_int(get_field(task, :duration_min, 0), 0)

          if dur > donor.assigned_min do
            []
          else
            Enum.flat_map(profiles, fn recv ->
              cap_r = safe_cap_min(recv)
              gap_before = abs(donor.assigned_min - recv.assigned_min)
              gap_after = abs(donor.assigned_min - dur - (recv.assigned_min + dur))

              if recv.employee_id != donor.employee_id and
                   recv.assigned_min + dur <= cap_r and
                   gap_after < gap_before do
                [{donor.employee_id, recv.employee_id, task, dur}]
              else
                []
              end
            end)
          end
        end)
      end)

    case candidates do
      [] ->
        nil

      _ ->
        Enum.min_by(candidates, fn {donor_id, recv_id, _task, dur} ->
          donor = Enum.find(profiles, &(&1.employee_id == donor_id))
          recv = Enum.find(profiles, &(&1.employee_id == recv_id))

          after_profiles =
            Enum.map(profiles, fn p ->
              cond do
                p.employee_id == donor_id -> %{p | assigned_min: p.assigned_min - dur}
                p.employee_id == recv_id -> %{p | assigned_min: p.assigned_min + dur}
                true -> p
              end
            end)

          fair = team_fairness(after_profiles, skew_limit)
          violation_count = length(fair.overloaded_ids) + length(fair.skewed_ids)
          gap_after = abs(donor.assigned_min - dur - (recv.assigned_min + dur))
          {violation_count, gap_after, recv_id, donor_id}
        end)
    end
  end

  defp pick_best_candidate(slots, task, dur, max_focus) do
    category = to_string(get_field(task, :category, "core"))
    urgent = get_field(task, :urgent, false) == true
    req_skills = normalize_list(get_field(task, :required_skills, []))

    eligible =
      slots
      |> Enum.filter(fn slot ->
        p = slot.profile
        focus_blocked = category == "routine" and p.focus_window_active and not urgent
        not focus_blocked and slot.assigned_count < max_focus and p.assigned_min + dur <= slot.safe_cap
      end)

    case eligible do
      [] ->
        nil

      candidates ->
        best =
          Enum.min_by(candidates, fn slot ->
            p = slot.profile
            projected_ratio = (p.assigned_min + dur) / p.daily_capacity_min
            core_hits = Enum.count(req_skills, &(&1 in p.skills))
            growth_hits = Enum.count(req_skills, &(&1 in p.growth_skills))
            skill_bonus = core_hits * 25 + growth_hits * 15
            # Балансируем по наименьшей загрузке, при близости — отдаём приоритет совпадению навыков
            {Float.round(projected_ratio - skill_bonus * 0.002, 6), p.assigned_min, p.employee_id}
          end)

        best.profile.employee_id
    end
  end

  defp sanitize(raw) do
    if Code.ensure_loaded?(PotentialGuard) do
      PotentialGuard.sanitize_profile(raw)
    else
      %{
        employee_id: to_string(get_field(raw, :employee_id, "unknown")),
        role: to_string(get_field(raw, :role, "specialist")),
        skills: normalize_list(get_field(raw, :skills, [])),
        growth_skills: normalize_list(get_field(raw, :growth_skills, [])),
        daily_capacity_min: max_int(get_field(raw, :daily_capacity_min, 480), 60),
        assigned_min: max_int(get_field(raw, :assigned_min, 0), 0),
        routine_min: max_int(get_field(raw, :routine_min, 0), 0),
        focus_window_active: get_field(raw, :focus_window_active, false) == true,
        max_load_ratio: clamp_ratio(get_field(raw, :max_load_ratio, 0.85))
      }
    end
  end

  defp team_fairness(profiles, skew_limit) do
    if Code.ensure_loaded?(PotentialGuard) do
      PotentialGuard.check_team_fairness(profiles, skew_limit)
    else
      ratios =
        Enum.map(profiles, fn p ->
          {p.employee_id, Float.round(p.assigned_min / p.daily_capacity_min, 4), p.max_load_ratio}
        end)

      sorted = ratios |> Enum.map(&elem(&1, 1)) |> Enum.sort()
      n = length(sorted)

      median =
        cond do
          n == 0 -> 0.0
          rem(n, 2) == 1 -> Enum.at(sorted, div(n, 2))
          true -> Float.round((Enum.at(sorted, div(n, 2) - 1) + Enum.at(sorted, div(n, 2))) / 2.0, 4)
        end

      overloaded = for {id, r, cap} <- ratios, r > cap, do: id
      skewed = if median > 0.0, do: (for {id, r, _} <- ratios, r > Float.round(median * skew_limit, 4), do: id), else: []

      %{
        status: if(overloaded == [] and skewed == [], do: :ok, else: :rebalance_required),
        median_ratio: median,
        max_ratio: List.last(sorted) || 0.0,
        overloaded_ids: overloaded,
        skewed_ids: skewed
      }
    end
  end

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
  defp clamp_ratio(_), do: 0.85
end
