# Стенд Maximons smart-auto, 29 декабря 2026

Честный итог дня. Секреты и префиксы ключей здесь не публикуются. Цифры вендоров без собственного прогона не публикуются.

## Что собрано

Трёхслойный стенд: шлюз LiteLLM с 11 моделями ролями, роутер smart-auto с контрактными проверками до сети и Autonomy Test двух уровней. Разделение слоёв: provider_registry отвечает, какие ресурсы есть и какие роли им разрешены, maximon_graph отвечает, какое качество и независимость нужны роли, quota_state отвечает, что доступно сейчас, quota_events журнал intent и outcome, workunit switch_plan и handoff_state состояние задачи на границе хода.

## Результаты

Всего 119 проверок, все прошли.

- Валидатор контракта smartauto-validator: 76 из 76. Cross-file, temporal, semantic и WorkUnit инварианты, независимость verifier считается по реестру, candidate в cooldown блокируется, деньги без подтверждения владельца блокируются.
- Quality Autonomy Test: 12 из 12 задач, заложенные дефекты пойманы 4 из 4, false done ноль. Честно: 9 из 12 задач сделал облачный Groq, локально worker 2 и thinker 1. Это маршрутизация с облаком, не доказанная локальная автономность.
- Contract simulation: 6 из 6 классов. Long task resume по harness state из фактов, egress off, ready expiry и revoke, access revoke посреди workunit, privilege perimeter, health gate blocks. Каждый класс с критерием до прогона, позитивным и негативным сценарием.
- Router contract integration: 25 из 25 на mock шлюзе без внешней сети. Guard проверяет до сети политики, health gate, access grants, срок ready, privilege allowlist, режим шлюза, независимость verifier, quota state и switch plan. Контрактный блок не обходится fallback, в блокирующих случаях счётчик сетевых вызовов не рос. Пустой ответ не считается done.

## Шлюз и роли

LiteLLM на 127.0.0.1, 11 моделей ролей, ответили 10. claude-sonnet вернул 400, потому что ключ был не в формате API ключа, до правильного ключа роль убрать. Шлюз держать только на локальном адресе, засвеченные ключи перегенерировать, новые значения в файлы и чат не класть.

Роли по измерению: smart-auto основной исполнитель с облачным резервом, worker локальный code_short, thinker локальная ночная роль. Verifier и sentinel на модели 3B не допускаются: verifier поймал 2 из 4 заложенных дефектов с одним false done, sentinel не справился с классификацией. Ночная роль использует локально собранную модель qwen-night, она не предлагается для скачивания из библиотеки Ollama.

## Артефакты пакетов

- Контрактный Autonomy Test: maximons-contract-autonomy-test.zip, шесть классов, policies snapshot с хэшем, отчёты json и md, запуск двойным щелчком run_contract_test.bat.
- Интеграция контракта в router: maximons-router-contract-integration.zip, contract_guard.py и совместимый router.py, quota state и switch plan перед вызовом, тесты двойным щелчком run_tests.bat, отчёты router_contract_report json и md.
- Валидатор: smartauto-validator.js, 76 тестов, второй слой guard при доступном Node, без Node честно skipped_not_verified.

## Честные границы

Egress off пока симуляция по журналу стенда, не реальное сетевое измерение. Long task resume пока симуляция harness state. Local autonomy не verified. Ready checkpoint и harness files_changed и commands_run нужно заполнять реальными фактами. Профиль Lenovo probe 0.1.1 и microbenchmark на Lenovo и XPS 15 ещё pending, до этого граф preliminary.

Следующий шаг: реальные измерения вместо симуляций, сетевой egress, harness resume с реальным сбросом контекста, health gate на узле, access revoke с журналом, privilege allowlist, и физический профиль Lenovo с microbenchmark.
