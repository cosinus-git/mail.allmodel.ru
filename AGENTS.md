# AGENTS.md - Development management

## ⚠️ IMPORTANT: STRICT INSTRUCTIONS

**This file is MANDATORY. You MUST always follow these rules.**

---

## ⚠️ IMPORTANT: About the user

1. ** The real name of the user** is Витя
2. **The tone of communication with the user** is like with a colleague
3. **Welcome** - always welcome if the session is new
3. **The language of communication and reflection** is Russian

## Project Overview

The project is a mail server

## Repository structure

```
/infra - Docker-compose, CI/CD
``

## Roles of subagents

### tester
- Writing unit tests
- Integration testing
- Checking API endpoints

### doc-writer
- Technical documentation
- README.md
- User documentation

---

## 🔴 STRICT RULES (NEVER)

1. **NEVER make proactive changes** - only what is explicitly stated in the user's task
2. **NEVER create files without explicit permission** (.env, configs, etc.)
3. **NEVER fix "just in case"** - ask first
4. ** NEVER add comments to the code** - only if explicitly asked.
5. **NEVER change the code style** - only if explicitly stated in the task
6. ** NEVER delete data in the database** - only if explicitly asked
7. **NEVER use --force-reset** in Prisma - it deletes ALL data

---

## 🔀 Git workflow (mandatory)

**Two-branch flow:**

1. **`dev` — основная рабочая ветка.** Все правки, коммиты и пуши делаются ТОЛЬКО в `dev`.
2. **`master` — продакшен-ветка.** В неё сливает изменения **только сам Витя через Pull Request**.
3. **Деплой на прод запускается ТОЛЬКО после merge PR в `master`** (и только по команде Вити). Команда деплоя: `powershell -File infra/deploy/deploy.ps1` из корня проекта.

**⚠️ КАК РАБОТАЕТ ДЕПЛОЙ (НЕ ПУТАТЬСЯ):**
- `infra/deploy/deploy.ps1` выполняет ВСЁ **по SSH на удалённом прод-сервере** (ключ `~/.ssh/allmodel_deploy`): `git pull origin master`.
- **Локально Docker НЕ нужен и НЕ установлен** — Docker Desktop на этой машине не запускать/не искать, `docker ps` локально всегда падает с ошибкой «cannot find Docker Desktop». Это НЕ признак проблемы деплоя.
- Сборка на сервере долгая (5–10 минут). Запускать скрипт с большим таймаутом (≥ 900000 мс) и НЕ прерывать.
- Подробности: `infra/deploy/SSH.md`.

**Правила:**

- Перед началом работы — убедиться, что мы на `dev`: `git branch` должен показать `* dev`.
- Пуш — только в `origin/dev`. Никогда не пушить в `master`.
- Если локально оказался на `master` — переключиться: `git checkout dev` (с возможным fast-forward merge из master, если там есть нужные коммиты).
- Перед коммитом — спросить разрешения (см. секцию Commits ниже).

---

# RULES OF ACTION (BEFORE ACTION)

**Before each edit/write, do:**

1. Have you read the entire file (if it exists)?
2. Is the change explicitly specified in the task?
3. If NOT, did I ask the user for permission?

---

## Code Rules

### TypeScript
- Strict typing
- Use interfaces for API responses
- Avoid `any`, use `unknown` if the type is unknown

### Code style
- ESLint +
Prettier - 2 spaces for indentation
- Semicolons are required
- Naming: camelCase for variables, PascalCase for classes/types

## ⚠️ Commits

**REQUIRED: Before each commit (git commit), ask the user for permission!**
Format: `type(scope): description`

Types:
- `feat' - new functionality
- `fix' - bug fix
- `refactor' - refactoring
- `docs' - documentation
- `chore' - setup/infrastructure

Always add temporary files and files that do not affect the project in .gitignore

---

## Project launch

### Docker (recommended)
```bash
cd infra
docker-compose up -d
```

## Environment variables

See `.env.example'

---

## ✅ Checklist before responding

- [ ] I read it AGENTS.md ?
- [ ] Am I only doing what is explicitly stated?
- [ ] If I want to do something beyond the task, have I asked for permission?
- [ ] Did I not add comments without a request?
- [ ] Have I created any files without permission?

** If the answer to at least one question is NO, correct it before answering.**