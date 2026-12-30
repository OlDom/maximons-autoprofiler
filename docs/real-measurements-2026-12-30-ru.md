# Реальные измерения и coordinator, 30 декабря 2026

Отчёт Олега принят с аудитом против базы. Синхронизированы contract guard, scarcity reservation, policies, router, smartauto-validator 76 из 76 и provider registry. Контрактные тесты пакета после добавления harness gate: 28 из 28.

Реальные измерения вместо симуляций: access_revoke_mid_workunit 4 из 4, privilege_perimeter 7 из 7, health_gate_blocks 6 из 6 на живых метриках Windows и GPU.

Long_task_resume: 60 реальных прогонов Ollama, три модели, сброс контекста 40 и 70 процентов, без state и с harness_state, пять повторов. qwen2.5:7b с harness_state прошла 10 из 10 strict, semantic score 1. Без state на 70 процентах strict admission ноль. Coder 3B и 7B в 40 из 40 оборачивали JSON в markdown: семантика со state идеальна, строгий допуск ноль без strip-парсера или format.

Политика: coordinator переведён с qwen2.5-coder:3b quality 2 на qwen2.5:7b quality 3, require_harness_state для long_task_resume, task mapping на coordinator, guard блокирует без harness_state до сети. В registry worker роль coordinator удалена, thinker добавлена, LiteLLM coordinator на 7b по отчёту Олега.

Аудит расхождения: в отчёте тесты sentinel true и worker false. В пакете allowed флаги sentinel false, verifier false, worker true, что соответствует замерам: sentinel и verifier на 3B не допущены, worker допущен. Переворот admission не принят без доказательства.

Остаток честно: egress_off реальными счётчиками сетевого интерфейса ОС pending, non_preemptible_roles и вычитание резерва из cap lease не реализованы, local и offline автономность не verified, Lenovo и третья машина pending.
