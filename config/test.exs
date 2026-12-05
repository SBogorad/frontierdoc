import Config

config :frontier_doc, env: :test

# V54.3-01: тесты legacy-эндпоинтов работают в демо-режиме; проверка auth
# по умолчанию включается точечно в web_router_test.exs.
config :frontier_doc, allow_anonymous_api: true

# Герметичность (находка Zed №753 / Акт Эгиды №754): FRONTIER_STORAGE_DIR
# выставляется ДО старта приложения — mix test поднимает :frontier_doc раньше,
# чем читается test_helper.exs. StorageEngine.storage_dir/0 читает env в
# рантайме, поэтому конфиг задаёт уникальную temp-директорию на этот прогон.
# Каждый `mix test` получает чистое хранилище; рабочее priv/data/ не тронуто.
test_data_dir =
  Path.join(
    System.tmp_dir!(),
    "frontierdoc_test_data_#{System.unique_integer([:positive])}_#{System.os_time(:millisecond)}"
  )

File.mkdir_p!(test_data_dir)
System.put_env("FRONTIER_STORAGE_DIR", test_data_dir)

config :frontier_doc, test_data_dir: test_data_dir
