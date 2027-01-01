# API моделей Maximons, 1 января 2027

## Источник и лицензия

Лист моделей взят из 51bodila/all-uncensored-ai, data/models.json, коммит
77f01c8987b935f0e6c7610a37e429df10cd2852 от 28 декабря 2026, checked_at
каталога 2026-12-28T07:22:10Z. Репозиторий MIT, Copyright (c) 2026 51bodila,
копирование данных разрешено с сохранением уведомления, оно лежит в
catalog/THIRD_PARTY_NOTICES.md. MIT покрывает репозиторий и данные каталога,
а не веса моделей: у каждого варианта license unknown, пока карточка модели
не проверена отдельно. Скоры UGI и NatInt чужие, как опубликованы источником,
не наши замеры.

Импортёр catalog/import_catalog.py читает внешний каталог по ссылке или
локальный файл и пишет нормализованный снимок catalog/models.normalized.json
с source_url, source_sha256, checked_at и атрибуцией. Снимок можно не
публиковать и обновлять импортёром на машине пользователя.

## Нормализация

455 моделей, 1646 вариантов quant. Разделены model, variant, quant, runtime,
provider и budget. Сохранены pair и kind, maker и author, gguf_repo и hf_url
как provenance, uses, thinking, vision, untested. context_max и speed_tok_s
честно null: источник их не даёт, скорость доказывается только замером на
этой машине. Split GGUF сохраняется file_count и отклоняется для Ollama.

## API

Один контракт для человека и агента, api/maximons_api.py, только стандартная
библиотека Python, ничего не скачивает и не устанавливает:

python3 api/maximons_api.py pick --ram-gb 16 --vram-gb 4 --task code
python3 api/maximons_api.py pick --json --profile hardware_profile.json
python3 api/maximons_api.py rank --json --task think
python3 api/maximons_api.py fit --model orig-7b --json

Команды detect, fit, rank, pick, list. JSON контракт
maximons.detect_fit_rank_pick.v2. Detect считает бюджеты с резервом, fit
детерминирован и объясним: веса плюс оценка KV плюс буфер против бюджета,
диск, split отказ, placement gpu, partial_offload или cpu_ram. Rank это
перцентили NatInt и UGI внутри каталога, штраф квантования Q2 0.35 против
Q4 0.05, штраф untested и несовпадения задачи. Pick даёт primary, fallback,
safe, fast и cheap, человеку primary одной кнопкой, альтернативы по запросу.

Uncensored варианты не дефолт: без явного флага allow-uncensored они
исключены, с флагом помечены provenance и предупреждением, safe остаётся
original. Admission никогда не выдаётся железом или размером модели:
talk_only до proven_by.

## Интеграция

Одна кнопка сайта и подписанный bootstrap не меняются: bootstrap проверяет
подпись и хэш и запускает только probe, API это отдельный локальный шаг после
графа, веса не качает. Публикация этого пакета ждёт отдельного да Олега.

## Каталог перед тестами, 1 января 2027

Порядок кнопок обновлён по выбору Олега: граф железа и производные бюджеты
(VRAM, RAM, диск, контекст, резерв), проверка шлюза, каталог моделей,
развёртывание выбранного контура, тест автономности выбранного контура.
Тест доказывает выбор каталога, а не случайный preset.

Detect теперь отдаёт disk_budget_gb и context_budget_tokens рядом с
vram_budget_gb, ram_budget_gb и reserve_gb. Rank считает перцентили внутри
кандидатов, прошедших fit на этом бюджете, а не по всему каталогу:
score_parts несёт percentile_scope fit_candidates и число кандидатов.
Контракт поднят до maximons.detect_fit_rank_pick.v3. Остальное без
изменений: uncensored только явный флаг, штраф Q2, split GGUF отказ для
Ollama, KV cache оценка в fit, slow при офлоаде, license unknown честно,
provenance и checked_at у каждого pick, admission talk_only до proven_by.
