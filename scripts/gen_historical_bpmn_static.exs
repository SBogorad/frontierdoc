# scripts/gen_historical_bpmn_static.exs
#
# v66.5.0 (ТЗ №813, Контур 1): офлайн-выгрузка статического комплекта
# исторических схем BPMN 2.0 для автономной работы в APK-сборке.
#
#   mix run scripts/gen_historical_bpmn_static.exs          # запись
#   mix run scripts/gen_historical_bpmn_static.exs --check  # сверка без записи
#
# Выход:
#   priv/ui/bpmn/historical_catalog.json   — каталог (28 актов + 7 профилей)
#   priv/ui/bpmn/pszri_<N>.bpmn            — 28 схем указов
#   priv/ui/bpmn/profile_<id>.bpmn         — 7 сводных процессов профилей
#
# Детерминизм: содержимое — побайтово результат генератора
# FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder; повторный запуск даёт
# идентичные файлы, а `--check` падает (exit 1) при любом расхождении.

alias FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder, as: Builder

check? = "--check" in System.argv()
out_dir = Path.join([File.cwd!(), "priv", "ui", "bpmn"])
unless check?, do: File.mkdir_p!(out_dir)

catalog = Builder.catalog()

files =
  Enum.map(catalog.acts, fn act ->
    {:ok, built} = Builder.build(act.pszri_number)
    {act.bpmn_path, built.xml, built.sha256}
  end) ++
    Enum.map(catalog.profiles, fn prof ->
      {:ok, built} = Builder.build_profile(prof.profile_id)
      {prof.bpmn_path, built.xml, built.sha256}
    end)

catalog_json = Builder.catalog_json() <> "\n"
catalog_sha = :crypto.hash(:sha256, catalog_json) |> Base.encode16(case: :lower)

all = [{"historical_catalog.json", catalog_json, catalog_sha} | files]

if check? do
  mismatched =
    Enum.reject(all, fn {name, content, _sha} ->
      path = Path.join(out_dir, name)
      File.exists?(path) and File.read!(path) == content
    end)

  case mismatched do
    [] ->
      IO.puts(
        "HISTORICAL_BPMN_STATIC_CHECK_PASS files=#{length(all)} " <>
          "acts=#{catalog.count_acts} profiles=#{catalog.count_profiles}"
      )

    list ->
      names = Enum.map_join(list, ", ", &elem(&1, 0))
      IO.puts(:stderr, "HISTORICAL_BPMN_STATIC_CHECK_FAIL mismatched=#{names}")
      System.halt(1)
  end
else
  Enum.each(all, fn {name, content, _sha} ->
    File.write!(Path.join(out_dir, name), content)
  end)

  total = all |> Enum.map(fn {_n, c, _s} -> byte_size(c) end) |> Enum.sum()

  IO.puts(
    "HISTORICAL_BPMN_STATIC_WRITTEN dir=#{out_dir} files=#{length(all)} " <>
      "acts=#{catalog.count_acts} profiles=#{catalog.count_profiles} bytes=#{total} " <>
      "catalog_sha256=#{catalog_sha}"
  )
end
