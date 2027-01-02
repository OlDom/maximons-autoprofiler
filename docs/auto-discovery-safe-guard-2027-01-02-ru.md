# Auto-discovery и Safe Shell Guard, 2 января 2027

Взято из OmniLocal только: auto-discovery локальных движков, Safe Shell Guard,
модульные SKILL.md / AGENTS.md / hooks. Не взято: доменные агенты, App Factory,
Pro-маркетинг, облачный центр.

## Auto-discovery

Проверка шлюза ищет движки только на loopback по умолчанию: Ollama
127.0.0.1:11434, LM Studio 127.0.0.1:1234, vLLM 127.0.0.1:8000,
llama.cpp 127.0.0.1:8080 и OpenAI-совместимые /v1/models на этих портах.
Удалённый адрес проверяется только при явном параметре пользователя.
Ничего не устанавливается, ключи и токены не читаются и не отправляются.
Отчёт: какой движок отвечает, версия если отдаётся, список моделей.
Отвечающий движок не доказательство качества и не допуск; допуск даёт
proven_by на этой машине.

## Safe Shell Guard

Deploy и контур прогоняют каждую внешнюю или shell-подобную команду через
белый список до выполнения. Проходят только названные команды: winget install
Ollama.Ollama и Python.Python.3.12, ollama pull только публичных preset
qwen2.5:7b и qwen2.5-coder:3b, ollama serve/list, локальные инструменты
контура. Разрушительные команды, цепочки через ; & |, закодированные
нагрузки и pipe-to-shell блокируются и пишутся в safe_guard_journal.jsonl.
Пороги admission и proven_by не изменены.

## Skills

skills/SKILL.md, AGENTS.md и hooks.json: модульные файлы без тяжёлого стека,
guard подключён как pre_tool hook.
