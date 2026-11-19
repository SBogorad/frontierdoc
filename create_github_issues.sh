#!/usr/bin/env bash
set -euo pipefail

REPO_NAME="${1:-frontier-doc-cursus-publicus}"

if [ ! -d .git ]; then
  git init -b main
  git add .
  git commit -m "Initial commit: FrontierDoc (Gleam 1.x + Elixir + Digital Employees)"
fi

if ! git remote get-url origin >/dev/null 2>&1; then
  gh repo create "$REPO_NAME" --public --source=. --remote=origin --push
else
  git push -u origin main
fi

gh label create "track:ci-harness" --color "0E8A16" --description "Инфраструктура GitHub Actions и Quality Gates" --force
gh label create "track:gleam-core" --color "FFAFF3" --description "Строго типизированное ядро правил на Gleam" --force
gh label create "track:elixir-actor" --color "6E40C9" --description "Оркестрация, роли и рассылка по подразделениям" --force
gh label create "track:digital-employees" --color "D93F0B" --description "Цифровые сотрудники (референт, контролёр, аналитик)" --force
gh label create "track:web-ui" --color "1D76DB" --description "Веб-пульт Bandit/Plug, роли и табло карантина" --force

gh issue create \
  --title "Issue #1: Монорепозиторий Elixir + Gleam (BEAM) и конвейер GitHub Actions CI" \
  --label "track:ci-harness" \
  --body "Настроить совместную сборку Gleam 1.6.3 и Elixir 1.18.2 на OTP 27.2, единый \`mise.toml\` и проверки \`gleam test\` + \`mix test\` в \`.github/workflows/ci.yml\`."

gh issue create \
  --title "Issue #2: Доменные типы Cursus Publicus, ж/д документов и субъектов ActorKind на Gleam" \
  --label "track:gleam-core" \
  --body "Описать в \`organization.gleam\` и \`railway_doc.gleam\` подразделения Рима и 4 провинций, разделение \`HumanOfficial\` / \`DigitalEmployee(supervisor_role, auto_sign_limit)\`, срок мандата \`expires_at_unix\` и 3 типа ж/д документов (UIC 406, COTIF CIM/RID, IRS 30301)."

gh issue create \
  --title "Issue #3: Детерминированный Фронтир верификации на Gleam (DryRunPrecheck и LiveDispatch)" \
  --label "track:gleam-core" \
  --body "Реализовать в \`dispatch_frontier.gleam\` проверку UIC 406 (<=85%, >=4 мин), COTIF CIM/RID (ось <=22.5 т, код ООН), эффективного лимита субъекта и правило \`AI-GOV-FRONTIER\` (запрет автономной рассылки приказов UIC 406 цифровым сотрудником без подписи человека)."

gh issue create \
  --title "Issue #4: Шлюз FrontierGate на Elixir и каноническая SHA-256 подпись документа" \
  --label "track:elixir-actor" \
  --body "Реализовать \`FrontierDoc.Pipeline.FrontierGate\` с функциями \`precheck_draft/2\` и \`verify_and_sign/2\`, а также каноническим SHA-256 хешированием через \`:erlang.term_to_binary/1\` по полному содержимому документа и мандата."

gh issue create \
  --title "Issue #5: Цифровые сотрудники СЭД (AgentWorker и LlmClient) с циклом самоисправления" \
  --label "track:digital-employees" \
  --body "Реализовать цифрового референта Центра (превращение свободного поручения в черновик и автоисправление нарушений по кодам \`NormativeRef\` за 1–3 итерации предпроверки Gleam), цифровых контролёров входящих провинций и аналитика карантина."

gh issue create \
  --title "Issue #6: Веб-пульт Bandit/Plug с поручениями цифровому референту и ревью провинций" \
  --label "track:web-ui" \
  --body "Расширить \`FrontierDoc.Web.Router\` эндпоинтом \`POST /api/agent/draft\`, блоком поручений цифровому референту с визуализацией трассы самоисправления, переключателем субъекта подписи и выводом заключений контролёров в карточках провинций."

gh issue create \
  --title "Issue #7: Интеграционные тесты инвариантов ИИ-агентов, канонического хеша и демо-сидер" \
  --label "track:ci-harness" \
  --body "Покрыть тестами (\`gleam test\` и \`mix test\`) запрет автоподписи UIC 406 агентом, цикл самоисправления референта, чувствительность SHA-256 к изменениям полей документа и наполнить \`SeedDemo\` 4 показательными сценариями."

echo "Репозиторий $REPO_NAME и 7 задач GitHub Issues успешно созданы!"
