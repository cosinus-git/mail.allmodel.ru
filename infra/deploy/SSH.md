# SSH-доступ к прод-серверу

## Сервер

- **Host:** 137.22.146.47
- **Port:** 22
- **User:** root
- **Auth:** только по SSH-ключу
- **OS:** Ubuntu 26.04 LTS

Старый сервер `93.189.231.180` выведен из строя и не используется.

## Ключ

- Приватный: `C:\Users\user\.ssh\allmodel_deploy` (ed25519, no passphrase)
- Публичный лежит в репо: `infra/deploy/allmodel_deploy.pub` (для справки)
- Публичный добавлен в `/root/.ssh/authorized_keys` на сервере
- **НЕ коммитим** — приватный ключ в `.gitignore`

Если ключ потерян — генерируется заново:
```powershell
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\allmodel_deploy" -N '""'
```
Затем новый `pub` добавить на сервер через консоль хостера.

Ключ для `git` на сервере (доступа к приватному репозиторию):
- Приватный: `/root/.ssh/github_deploy` (создаётся `bootstrap.ps1`)
- Публичный: `/root/.ssh/github_deploy.pub` — добавить в GitHub → Settings → SSH and GPG keys
- `/root/.ssh/config` направляет `github.com` на этот ключ

## Что развёрнуто

| Контейнер | Сервис | Порты |
|---|---|---|
| `allmodel_postgres` | PostgreSQL 16 | `5432:5432` (наружу) |
| `allmodel_redis` | Redis 7 | только внутренняя сеть |
| `allmodel_backend` | Fastify, Node 20 | `127.0.0.1:3001` |
| `allmodel_frontend` | Next.js, Node 20 | `127.0.0.1:3000` |
| `allmodel_pgadmin` | pgAdmin 4 | `127.0.0.1:5050` |

- Обратный прокси: nginx на хосте + Let's Encrypt (`certbot.timer`, автопродление)
- Firewall: ufw, разрешены 22/80/443/5432 и почтовые 25/143/587/993
- Каталог проекта: `/allmodel`, окружение — `/allmodel/infra/.env`
- Данные: named volumes `postgres_data`, `redis_data`, `uploads_data`, `pgadmin_data`

## DNS

| Запись | Адрес | Назначение |
|---|---|---|
| `allmodel.ru` | 137.22.146.47 | сайт |
| `www.allmodel.ru` | 137.22.146.47 | сайт |
| `aikona.me` | 137.22.146.47 | заглушка под будущий сайт |
| `www.aikona.me` | 137.22.146.47 | заглушка под будущий сайт |
| `pgadmin.aikona.me` | 137.22.146.47 | pgAdmin (веб) + адрес БД |
| `mail.allmodel.ru` | 137.22.146.47 | почтовый сервер (Mailu): веб-интерфейс + A-запись для MX |

## pgAdmin

- URL: `https://pgadmin.aikona.me` (без порта)
- Логин: `admin@allmodel.ru`, пароль — `PGADMIN_DEFAULT_PASSWORD` в `infra/deploy/.env`
- После входа: **Add New Server** → Host `postgres`, Port `5432`, Maintenance DB `allmodel`, Username `allmodel_admin`, пароль — `POSTGRES_ADMIN_PASSWORD`
- Контейнер слушает только `127.0.0.1:5050`, наружу выходит через nginx
- Данные pgAdmin — volume `pgadmin_data`

Прямой TCP-доступ к PostgreSQL снаружи (`pgadmin.aikona.me:5432`) **заблокирован на стороне хостинга**: порт опубликован и слушается, но входящие пакеты не доходят (проверено: 8080/9090 открываются, 5432 — нет). Если нужен прямой доступ из клиента — открыть 5432 в панели хостера. До этого — только через pgAdmin.

## Первое развёртывание

1. Подготовка хоста:
   ```powershell
   pwsh -File infra/deploy/bootstrap.ps1
   ```
   Скрипт идемпотентен: ставит Docker, ufw, nginx, certbot, swap 4 ГБ, сертификаты Минцифры, создаёт `/allmodel` и GitHub-ключ.

2. Добавить `/root/.ssh/github_deploy.pub` в GitHub (Settings → SSH and GPG keys).

3. Проверить доступ к репозиторию:
   ```powershell
   pwsh -File infra/deploy/remote.ps1 -Command "ssh -T git@github.com"
   ```

4. Задеплоить приложение:
   ```powershell
   pwsh -File infra/deploy/deploy.ps1
   ```

5. Инициализировать схему БД (обязательно на **чистой** БД — история миграций начинается с пустого `initial`, таблицы создаются через `db push`, затем все миграции помечаются применёнными):
   ```powershell
   pwsh -File infra/deploy/remote.ps1 -Command "cd /allmodel/infra && docker compose stop backend"
   pwsh -File infra/deploy/remote.ps1 -Command "docker exec allmodel_postgres psql -U allmodel -d allmodel -c 'DROP SCHEMA allmodel CASCADE; CREATE SCHEMA allmodel;'"
   pwsh -File infra/deploy/remote.ps1 -Command "cd /allmodel/infra && docker compose run --rm --no-deps backend npx prisma db push --skip-generate"
   pwsh -File infra/deploy/remote.ps1 -Command "cd /allmodel/infra && docker compose run --rm --no-deps backend sh -c 'for d in prisma/migrations/*/; do npx prisma migrate resolve --applied `$(basename `$d) || exit 1; done'"
   pwsh -File infra/deploy/remote.ps1 -Command "cd /allmodel/infra && docker compose up -d backend"
   ```
   Проверка: `docker exec allmodel_backend npx prisma migrate status` → «Database schema is up to date!».

6. Наполнить БД (один раз, **только с подтверждения**):
   ```powershell
   pwsh -File infra/deploy/remote.ps1 -Command "docker exec allmodel_backend npx tsx prisma/seed.ts"
   pwsh -File infra/deploy/remote.ps1 -Command "docker exec allmodel_backend npx tsx prisma/create-admin.ts"
   ```

7. Включить конфиг nginx и выпустить сертификаты (после переключения DNS):
   ```powershell
   pwsh -File infra/deploy/remote.ps1 -Command "cp /allmodel/infra/nginx-allmodel.conf /etc/nginx/sites-available/allmodel && ln -sf /etc/nginx/sites-available/allmodel /etc/nginx/sites-enabled/allmodel && rm -f /etc/nginx/sites-enabled/default && nginx -t && systemctl reload nginx"
   pwsh -File infra/deploy/remote.ps1 -Command "certbot certonly --webroot -w /var/www/certbot --cert-name allmodel.ru -d allmodel.ru -d www.allmodel.ru -n --agree-tos -m noreply@allmodel.ru --deploy-hook 'systemctl reload nginx'"
   pwsh -File infra/deploy/remote.ps1 -Command "certbot certonly --webroot -w /var/www/certbot --cert-name aikona.me -d aikona.me -d www.aikona.me -d pgadmin.aikona.me -n --agree-tos -m noreply@allmodel.ru --deploy-hook 'systemctl reload nginx'"
   pwsh -File infra/deploy/remote.ps1 -Command "systemctl enable --now certbot.timer"
   ```

Файлы миграций `20260921190000_add_endpoint_kind` и `20261028120000_enhance_library_presets_chat_integration` переименованы: раньше у них был битый timestamp, из-за чего на чистой БД они выполнялись раньше `initial` и падали. У `20260701203614_initial/migration.sql` убран UTF-8 BOM.

## Деплой

```powershell
pwsh -File infra/deploy/deploy.ps1
```

Скрипт: `git pull --ff-only origin master` (на сервере) → копирование `infra/deploy/.env` через `scp` в `/allmodel/infra/.env` → `docker compose up -d --build` в `/allmodel/infra`.

Первый запуск на пустом сервере: `git clone git@github.com:cosinus-git/allmodel.ru.git /allmodel` выполняется автоматически, если `/allmodel/.git` ещё нет.

## Почтовый сервер (Mailu)

- Стек: **Mailu** (nginx front + Postfix/Dovecot + Rspamd + SnappyMail + admin), каталог `/opt/mailserver`
- Веб-интерфейс: `https://mail.allmodel.ru` (webmail) и `/admin` (админ-панель) — раздаёт **хост-nginx** (прокси на `127.0.0.1:8080`), TLS — host-certbot, как у остальных доменов
- Почтовые порты обслуживает фронт Mailu напрямую: `25` (SMTP/STARTTLS), `143` (IMAP), `587` (Submission/STARTTLS), `993` (IMAPS). POP3/465 не используются
- TLS почтовых протоколов — тот же сертификат `mail.allmodel.ru`, смонтирован с хоста (`/etc/letsencrypt` → `/certs`, `TLS_FLAVOR=mail`). При продлении certbot обновляет symlink — фронт Mailu подхватывает без рестарта
- БД: SQLite (встроенная). Антивирус и WebDAV отключены (лимит RAM)
- КОНФИГУРАЦИЯ В РЕПО: `infra/mailserver/` (docker-compose.yml, mailu.env, docker-compose.override.yml) и `infra/nginx-allmodel.conf` (vhost mail.allmodel.ru)

Первое развёртывание:

1. Подготовить сервер (идемпотентно):
   ```powershell
   pwsh -File infra/deploy/mailserver-bootstrap.ps1
   ```
2. Добавить DNS A-запись `mail.allmodel.ru → 137.22.146.47` (до выпуска сертификата).
3. Задеплоить (синхронизирует конфиги, выпускает сертификат, обновляет nginx, поднимает стек):
   ```powershell
   pwsh -File infra/deploy/mailserver-deploy.ps1
   ```
4. Проверка: `docker compose ps` в `/opt/mailserver`; сервисы `front, redis, imap, smtp, antispam, admin, webmail`.
5. Создать первого администратора через `https://mail.allmodel.ru/admin` (или автоматически через `INITIAL_ADMIN_*` в mailu.env), затем добавить домен `aikona.me` в админ-панели → Создать DKIM-ключ → внести DNS-записи (см. задачи 4.x).

### Операции Mailu (cron / бэкап / мониторинг)

- Каталог: `/opt/mailserver` (конфиги + данные `mail/`, `data/`, `dkim/`, `filter/`, `webmail/`, `redis/`)
- Бэкап: `/opt/mailserver/backup-mailu.sh` — rsync данных + `/etc/letsencrypt` → `/backup/mailu`, ротация 14 дней. Cron ежедневно в 03:30 (`/etc/cron.d/mailu`, лог `/var/log/mailu-backup.log`). Проверка: `docker ps` нет — смотреть `ls -la /backup/mailu && du -sh /backup/mailu`
- Мониторинг: `/opt/mailserver/monitor-mailu.sh` — порты 25/143/587/993, https://mail.allmodel.ru, состояние 7 контейнеров, диск `/` >90%. Cron каждые 15 мин, лог `/var/log/mailu-monitor.log`. При проблеме шлёт письмо на `admin@allmodel.ru` через `test@aikona.me` (креды в `/root/.mailnotify`, mode 600)
- Ручная проверка: `cd /opt/mailserver && docker compose ps` — все сервисы `healthy`/`Up`
- Логи: `docker compose logs --tail=100 <front|imap|smtp|admin|antispam>`
- Рестарт стека: `cd /opt/mailserver && docker compose restart` (данные на bind-mount хост-директорий, не теряются). Полное пересоздание — `down` затем `up -d` (сохраняет данные)
- Авто-рестарт: `restart: always` — контейнер поднимается за ~2 c при падении процесса (проверено `kill -9 1` в front). Учтите: `docker kill`/`docker stop` считается ручной остановкой и авто-рестарт не срабатывает — это штатное поведение Docker
- Webmail (SnappyMail 2.19.4 на PHP 8.1, образ `mailu/snappymail:master` 2022-го): PHP 8.1 ругается на неявный float→int в `Actions.php` (`usleep`), а `display_errors=STDOUT` заставлял эту ошибку ломать SSO-логин (белый экран «Deprecated… headers already sent»). Фикс — `infra/mailserver/webmail.ini`, смонтирован как `/etc/php81/conf.d/zz-mailu.ini:ro`: `error_reporting = E_ALL & ~E_DEPRECATED`, `display_errors=Off`. Реальные ошибки пишутся в `docker logs webmail`. Новее указанного образа у Mailu нет — при обновлении образа проверить, что ini-маунт остался валиден
- Webmail → фронт: фронт (`TLS_FLAVOR=mail`) на внутренних портах `10143` (IMAP) и `10025` (SMTP) разрешает аутентификацию **только после STARTTLS** («Plaintext authentication not allowed without SSL/TLS»). Штатный шаблон образа ставит `imap_secure/smtp_secure = "None"` → вход из webmail падал, SSO зацикливался (`sso.php → index.php?sso&hash → ./ → …`, браузер: «страница недоступна»). Фикс — `infra/mailserver/webmail-default.ini`, смонтирован как `/defaults/default.ini:ro`: `imap_secure/smtp_secure = "TLS"` (в терминах SnappyMail `"TLS"` = STARTTLS; `"SSL"` = implicit TLS). При старте контейнера `start.py` рендерит из шаблона `/data/_data_/_default_/domains/default.ini`. Проверка: `docker compose exec webmail cat /data/_data_/_default_/domains/default.ini` — должно быть `"TLS"`
- **2024.11.04: миграция на unified `webmail:2024.06.67`**. Вместо отдельного `snappymail:master` (2.19.4, PHP 8.1, 2022) — единый образ с **Roundcube 1.6.20 + SnappyMail 2.38.2** на PHP 8.3.36+ (патч PHP2Shell CVE-2026-109618/619). Переключено на `WEBMAIL=roundcube`. Старые фикс-маунты убраны. Добавлены кастомные шаблон/стиль страницы логина в стиле allmodel.ru (`overrides/admin/templates/base_sso.html` + `overrides/admin/static/custom.css`). Логин-страница по-прежнему админка Mailu (Flask/AdminLTE), но со стилем allmodel.ru (тёмная/светлая тема, логотип allmodel.ru).

### Сеть Mailu (важно!)

- Docker-сеть Mailu закреплена как **bridge `192.168.203.0/24`** — это дефолт `SUBNET` Mailu. Она задана **двумя** местами: `networks.default.ipam.config.subnet` в `docker-compose.yml` и `SUBNET=192.168.203.0/24` в `mailu.env`. Менять только вместе!
- Почему: бэкенд-аутентификация (dovecot `allow_real_nets` в passdb, cyrus-SASL, постфикс-карты через podop) жёстко завязана на этот CIDR. Если сеть не совпадает — IMAP/SMTP-авторизация падает («auth failed»), хотя web/SMTP-AUTH-прокси работает
- IP-адреса контейнеров после создания: front=.2, antispam=.3, redis=.4, imap=.5, smtp=.6, admin=.7, webmail=.8

### Учётные данные Mailu

- Админ: `admin@allmodel.ru` (global admin), пароль — в секретах/парольном менеджере проекта (не в репо)
- Тестовый ящик: `test@aikona.me` (используется и для алертов мониторинга, креды в `/root/.mailnotify`)
- **`infra/mailserver/mailu.env` содержит реальный `SECRET_KEY`** — файл в репо локально, но НЕ должен попадать в git-историю/форки. Серверная копия `/opt/mailserver/mailu.env` — авторитетная
- Список DNS-записей для публикации сохранён на сервере: `/opt/mailserver/cron/dns-records.txt`

## Бэкапы БД

```powershell
pwsh -File infra/deploy/db.ps1 -Action backup
pwsh -File infra/deploy/db.ps1 -Action restore -File /var/backups/allmodel/<dump>
pwsh -File infra/deploy/db.ps1 -Action restore -File <dump> -TargetDatabase allmodel_restore_test
```

Дампы: `/var/backups/allmodel`, хранятся 7 последних. Ежедневный бэкап:
```cron
0 3 * * * cd /allmodel && pwsh -File infra/deploy/db.ps1 -Action backup
```
На сервере PowerShell нет, поэтому cron-строка запускает `docker exec` напрямую:
```cron
0 3 * * * mkdir -p /var/backups/allmodel && docker exec allmodel_postgres pg_dump -U allmodel -d allmodel -Fc > /var/backups/allmodel/allmodel_$(date +\%Y\%m\%d-\%H\%M\%S).dump && ls -1t /var/backups/allmodel/*.dump | tail -n +8 | xargs -r rm -f
```

## Сертификаты Минцифры

- Хост: `/usr/local/share/ca-certificates/mintsifry/` → `update-ca-certificates`
- Backend: `/app/tbank-ca-bundle.pem` + `NODE_EXTRA_CA_CERTS` (собирается в `backend/Dockerfile`)
- Источник: каталог `certs/` в репозитории; GOST-файлы хранятся в DER и конвертируются при установке
- Обновление: обновить `certs/`, выполнить `bootstrap.ps1` и `deploy.ps1`

Проверка:
```powershell
pwsh -File infra/deploy/remote.ps1 -Command "ls /usr/local/share/ca-certificates/mintsifry && openssl verify -CApath /etc/ssl/certs /usr/local/share/ca-certificates/mintsifry/russian_trusted_root_ca.crt"
pwsh -File infra/deploy/remote.ps1 -Command "docker exec allmodel_backend sh -c 'echo \$NODE_EXTRA_CA_CERTS && wget -qO- https://securepay.tinkoff.ru/ >/dev/null && echo tbank_tls_ok'"
```

## Часто используемые команды

```bash
# Статусы контейнеров
docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'

# Логи backend
docker logs --tail 100 -f allmodel_backend

# Внутрь backend
docker exec -it allmodel_backend sh

# Рестарт
cd /allmodel/infra && docker compose restart backend
cd /allmodel/infra && docker compose up -d --build backend

# БД
docker exec -it allmodel_postgres psql -U allmodel -d allmodel -c 'SELECT count(*) FROM allmodel."Users";'

# Nginx
nginx -t && systemctl reload nginx

# Сертификат
certbot certificates
certbot renew --dry-run
systemctl status certbot.timer

# Порты
ss -tlnp | grep -E ':80|:443|:3000|:3001|:5432|:6379'
```

## Безопасность

- Password auth отключён, root — только по ключу
- PostgreSQL: длинные пароли, `scram-sha-256`, отдельная роль для админ-доступа (`allmodel_admin`, пароль в `infra/deploy/.env`). Порт 5432 опубликован, но входящий трафик блокирует хостинг — рабочий доступ извне через pgAdmin (`https://pgadmin.aikona.me`)
- Redis и порты приложения наружу не публикуются (привязка к `127.0.0.1`)
- Приватные ключи, `.env`, дампы — **никогда** в репо
- ufw не фильтрует опубликованные порты Docker, поэтому ограничения задаются bind-адресом в compose
