# Настройка FRONTIER_STORAGE_DIR происходит в config/test.exs — ДО старта
# приложения (mix test поднимает :frontier_doc раньше, чем этот файл).
# Здесь только старт ExUnit и уборка temp-директории после прогона.

ExUnit.start(
  exclude: [
    # Живой PostgreSQL требует DATABASE_URL и применённой миграции; точечный
    # прогон с FRONTIER_STORAGE=postgres. В обычном hermetic-контуре не runner.
    postgres: true
  ]
)

System.at_exit(fn _status ->
  case Application.get_env(:frontier_doc, :test_data_dir) do
    nil ->
      :ok

    dir ->
      System.delete_env("FRONTIER_STORAGE_DIR")

      case File.rm_rf(dir) do
        {:ok, _} -> :ok
        {:error, reason, path} -> IO.warn("не удалил test data #{path}: #{inspect(reason)}")
      end
  end
end)
