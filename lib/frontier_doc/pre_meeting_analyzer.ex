defmodule FrontierDoc.PreMeetingAnalyzer do
  @moduledoc """
  Слой II (v58.0.0): Движок «Нулевого совещания» — автоматический предсовещательный
  обзор ранее выданных поручений (приоритет №1 пилота по итогам опроса коллег №168).

  Выполняет до начала встречи:
  1. Выявление просроченных поручений (`now_unix > due_unix` при незакрытом статусе).
  2. Выявление «вечно переносимых» поручений (`deferral_count >= 3`, PM-04).
  3. Анализ графа зависимостей `depends_on` (DFS): обнаружение циклов (тупиков) и
     расчёт критического пути (самой длинной цепочки незакрытых блокеров).
  4. Проверку перегрузки ответственных (`assigned_min > safe_cap_min` при потолке 85%,
     стыковка с `FrontierDoc.PotentialGuard`).
  5. Вынесение детерминированного вердикта:
     - `:zero_meeting_approved` — конфликтов 0, живое совещание отменяется с автопротоколом;
     - `:live_meeting_required` — сжатая повестка `agenda_items` строго из реальных блокеров
       + `auto_cleared_items` (пункты в графике, которые не тратят время встречи).

  Замороженный Слой I (32/109/33/93) не затрагивается. Clean-Room, MIT, 0 внешних зависимостей.
  """

  alias FrontierDoc.PotentialGuard

  @default_chronic_deferrals 3
  @default_min_per_item 7

  @doc """
  Выполняет полный предсовещательный анализ списка поручений `action_items` и профилей
  ответственных `raw_profiles`.
  """
  @spec analyze(list(map()), list(map()), keyword()) :: map()
  def analyze(action_items, raw_profiles \\ [], opts \\ [])
      when is_list(action_items) and is_list(raw_profiles) do
    now_unix = Keyword.get(opts, :now_unix, System.system_time(:second))
    chronic_limit = Keyword.get(opts, :chronic_deferral_limit, @default_chronic_deferrals)
    min_per_item = Keyword.get(opts, :min_per_item, @default_min_per_item)

    items = Enum.map(action_items, &normalize_item/1)
    profiles = Enum.map(raw_profiles, &sanitize_profile/1)
    profiles_by_id = Map.new(profiles, fn p -> {p.employee_id, p} end)

    overloaded_owner_ids =
      profiles
      |> Enum.filter(fn p -> p.assigned_min > safe_cap_min(p) end)
      |> Enum.map(& &1.employee_id)
      |> MapSet.new()

    cycles = detect_cycles(items)
    cycle_node_ids = cycles |> List.flatten() |> MapSet.new()
    critical_path = find_critical_path(items, cycle_node_ids)

    classified =
      Enum.map(items, fn item ->
        is_closed = item.status in [:done, :closed]

        overdue_sec =
          if not is_closed and item.due_unix > 0 and now_unix > item.due_unix, do: now_unix - item.due_unix, else: 0

        is_overdue = overdue_sec > 0
        is_chronic = not is_closed and item.deferral_count >= chronic_limit
        in_cycle = MapSet.member?(cycle_node_ids, item.item_id)
        owner_overloaded = not is_closed and MapSet.member?(overloaded_owner_ids, item.owner_id)

        reasons =
          []
          |> maybe_add(is_overdue, :overdue)
          |> maybe_add(is_chronic, :chronic_deferral)
          |> maybe_add(in_cycle, :dependency_cycle)
          |> maybe_add(owner_overloaded, :owner_overloaded)

        %{
          item_id: item.item_id,
          title: item.title,
          owner_id: item.owner_id,
          status: item.status,
          overdue_sec: overdue_sec,
          deferral_count: item.deferral_count,
          depends_on: item.depends_on,
          blocker_reasons: Enum.reverse(reasons),
          requires_live_discussion: reasons != [],
          owner_profile_known: Map.has_key?(profiles_by_id, item.owner_id)
        }
      end)

    {agenda_items, auto_cleared_items} =
      Enum.split_with(classified, & &1.requires_live_discussion)

    overdue_count = Enum.count(classified, &(:overdue in &1.blocker_reasons))
    chronic_count = Enum.count(classified, &(:chronic_deferral in &1.blocker_reasons))
    overloaded_count = Enum.count(classified, &(:owner_overloaded in &1.blocker_reasons))
    cycle_count = length(cycles)

    decision =
      if overdue_count == 0 and chronic_count == 0 and overloaded_count == 0 and cycle_count == 0 do
        :zero_meeting_approved
      else
        :live_meeting_required
      end

    total = length(classified)
    agenda_cnt = length(agenda_items)
    auto_cleared_cnt = length(auto_cleared_items)
    saved_min = auto_cleared_cnt * min_per_item

    %{
      decision: decision,
      decision_label: decision_label(decision),
      agenda_items: agenda_items,
      auto_cleared_items: auto_cleared_items,
      cycles: cycles,
      critical_path: critical_path,
      overloaded_owners: overloaded_owner_ids |> MapSet.to_list() |> Enum.sort(),
      metrics: %{
        total_items: total,
        agenda_count: agenda_cnt,
        auto_cleared_count: auto_cleared_cnt,
        conservation_ok: agenda_cnt + auto_cleared_cnt == total,
        overdue_count: overdue_count,
        chronic_deferral_count: chronic_count,
        cycle_count: cycle_count,
        overloaded_owner_items: overloaded_count,
        estimated_meeting_min_saved: saved_min
      }
    }
  end

  # ---------------------------------------------------------------------------
  # Поиск циклов в графе зависимостей (DFS 3-цветный)
  # ---------------------------------------------------------------------------

  defp detect_cycles(items) do
    adj = Map.new(items, fn it -> {it.item_id, it.depends_on} end)
    nodes = Map.keys(adj) |> Enum.sort()

    {_, cycles} =
      Enum.reduce(nodes, {%{}, []}, fn node, {colors, acc} ->
        if Map.get(colors, node, :white) == :white do
          dfs_cycle(node, adj, colors, [], acc)
        else
          {colors, acc}
        end
      end)

    cycles |> Enum.uniq() |> Enum.reverse()
  end

  defp dfs_cycle(node, adj, colors, path, cycles) do
    colors = Map.put(colors, node, :gray)
    neighbors = Map.get(adj, node, [])

    {colors, cycles} =
      Enum.reduce(neighbors, {colors, cycles}, fn next, {c_acc, cyc_acc} ->
        case Map.get(c_acc, next, :white) do
          :gray ->
            cycle = extract_cycle([node | path], next)
            {c_acc, [cycle | cyc_acc]}

          :white ->
            if Map.has_key?(adj, next) do
              dfs_cycle(next, adj, c_acc, [node | path], cyc_acc)
            else
              {c_acc, cyc_acc}
            end

          :black ->
            {c_acc, cyc_acc}
        end
      end)

    {Map.put(colors, node, :black), cycles}
  end

  defp extract_cycle(rev_path, target) do
    rev_path
    |> Enum.take_while(&(&1 != target))
    |> Kernel.++([target])
    |> Enum.reverse()
  end

  # ---------------------------------------------------------------------------
  # Критический путь (самая длинная цепочка незакрытых зависимых поручений)
  # ---------------------------------------------------------------------------

  defp find_critical_path(items, cycle_node_ids) do
    open_map =
      items
      |> Enum.reject(fn it -> it.status in [:done, :closed] or MapSet.member?(cycle_node_ids, it.item_id) end)
      |> Map.new(fn it -> {it.item_id, it} end)

    {best_path, _memo} =
      open_map
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce({[], %{}}, fn id, {best, memo} ->
        {path, new_memo} = longest_chain(id, open_map, memo)
        if length(path) > length(best), do: {path, new_memo}, else: {best, new_memo}
      end)

    best_path
  end

  defp longest_chain(id, open_map, memo) do
    case Map.fetch(memo, id) do
      {:ok, cached} ->
        {cached, memo}

      :error ->
        item = Map.fetch!(open_map, id)
        valid_deps = Enum.filter(item.depends_on, &Map.has_key?(open_map, &1))

        {best_sub, memo_after} =
          Enum.reduce(valid_deps, {[], memo}, fn dep, {best, m_acc} ->
            {sub, m2} = longest_chain(dep, open_map, m_acc)
            if length(sub) > length(best), do: {sub, m2}, else: {best, m2}
          end)

        full = best_sub ++ [id]
        {full, Map.put(memo_after, id, full)}
    end
  end

  # ---------------------------------------------------------------------------
  # Вспомогательные функции
  # ---------------------------------------------------------------------------

  defp decision_label(:zero_meeting_approved),
    do: "Нулевое совещание: конфликтов нет, живой созвон не требуется"

  defp decision_label(:live_meeting_required),
    do: "Требуется короткий живой разбор по выявленным блокерам"

  defp normalize_item(raw) do
    %{
      item_id: to_string(get_field(raw, :item_id, get_field(raw, :id, "item"))),
      title: to_string(get_field(raw, :title, "Поручение")),
      owner_id: to_string(get_field(raw, :owner_id, "unknown")),
      status: normalize_status(get_field(raw, :status, :open)),
      due_unix: to_int(get_field(raw, :due_unix, 0), 0),
      deferral_count: max(to_int(get_field(raw, :deferral_count, 0), 0), 0),
      depends_on: normalize_list(get_field(raw, :depends_on, []))
    }
  end

  defp normalize_status(:done), do: :done
  defp normalize_status("done"), do: :done
  defp normalize_status(:closed), do: :closed
  defp normalize_status("closed"), do: :closed
  defp normalize_status(_), do: :open

  defp sanitize_profile(raw) do
    if Code.ensure_loaded?(PotentialGuard) do
      PotentialGuard.sanitize_profile(raw)
    else
      %{
        employee_id: to_string(get_field(raw, :employee_id, "unknown")),
        daily_capacity_min: max(to_int(get_field(raw, :daily_capacity_min, 480), 480), 60),
        assigned_min: max(to_int(get_field(raw, :assigned_min, 0), 0), 0),
        max_load_ratio: clamp_ratio(get_field(raw, :max_load_ratio, 0.85))
      }
    end
  end

  defp safe_cap_min(p), do: trunc(Float.floor(p.daily_capacity_min * p.max_load_ratio))

  defp maybe_add(list, true, val), do: [val | list]
  defp maybe_add(list, false, _val), do: list

  defp get_field(map, atom_key, default) do
    case Map.fetch(map, atom_key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(atom_key), default)
    end
  end

  defp normalize_list(list) when is_list(list), do: Enum.map(list, &to_string/1)
  defp normalize_list(_), do: []

  defp to_int(v, _def) when is_integer(v), do: v
  defp to_int(v, _def) when is_float(v), do: trunc(v)
  defp to_int(_, def_val), do: def_val

  defp clamp_ratio(r) when is_number(r) and r > 0.1 and r <= 1.0, do: r * 1.0
  defp clamp_ratio(_), do: 0.85
end
