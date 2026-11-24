import Config

# Режим выполнения без зависимости от модуля Mix (он недоступен в релизе).
config :frontier_doc, env: if(config_env() == :test, do: :test, else: :runtime)

if config_env() == :test do
  import_config "test.exs"
end
