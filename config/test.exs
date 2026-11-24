import Config

config :frontier_doc, env: :test

# V54.3-01: тесты legacy-эндпоинтов работают в демо-режиме; проверка auth
# по умолчанию включается точечно в web_router_test.exs.
config :frontier_doc, allow_anonymous_api: true
