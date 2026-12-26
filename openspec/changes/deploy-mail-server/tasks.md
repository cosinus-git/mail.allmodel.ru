## 1. Подготовка конфигурации Mailu

- [x] 1.1 Создать директорию `infra/mailserver/` для docker-compose и конфигов Mailu
- [x] 1.2 Сгенерировать `docker-compose.yml` для Mailu на основе официального шаблона (Postfix/Dovecot/Nginx/SnappyMail/Rspamd) + фиксация сети `192.168.203.0/24` (обязательна для backend-auth Mailu)
- [x] 1.3 Настроить `mailu.env` с параметрами: домены (allmodel.ru, aikona.me), поддомен (mail.allmodel.ru), TLS (Let's Encrypt), БД (SQLite), антиспам (Rspamd), антивирус (отключён)
- [x] 1.4 Настроить `nginx.conf` для проксирования веб-интерфейса (mail.allmodel.ru)
- [x] 1.5 Создать `docker-compose.override.yml` для ограничения ресурсов (mem_limit: 512M, restart: always)

## 2. Скрипт деплоя и подготовка сервера

- [x] 2.1 Создать `infra/deploy/mailserver-deploy.ps1` — SSH-деплой на 137.22.146.47 (scp конфигов + docker compose up -d)
- [x] 2.2 Создать `infra/deploy/mailserver-bootstrap.ps1` — первичная настройка сервера (создание директорий, проверка Docker, настройка firewall — открыть порты 25, 143, 993, 80, 443)
- [x] 2.3 Проверить доступность сервера по SSH и установку Docker (Docker 29.9.3, Compose v5.7.0)

## 3. Развёртывание контейнера

- [x] 3.1 Загрузить конфиги на сервер 137.22.146.47 (scp)
- [x] 3.2 Запустить docker compose up -d (7 контейнеров)
- [x] 3.3 Проверить статус всех сервисов (nginx front, postfix, dovecot, snappymail, rspamd, admin, redis) — все healthy
- [x] 3.4 Создать первого администратора (admin@allmodel.ru, global admin) — через CLI `flask mailu admin`
- [x] 3.5 Проверить веб-интерфейс: mail.allmodel.ru → /admin и /webmail отвечают 200; интерфейс отдаёт `lang="ru"` при Accept-Language: ru (русская локализация активна)

## 4. Настройка DNS и TLS

- [x] 4.1 A-запись mail.allmodel.ru → 137.22.146.47 (задана пользователем, проверена)
- [x] 4.2 MX-запись для allmodel.ru → mail.allmodel.ru (задана, проверена)
- [x] 4.3 MX для aikona.me — перенаправлен на **mail.allmodel.ru** (пользователь, через панель DNS). Почта для @aikona.me доставляется на тот же сервер.
- [x] 4.4 DKIM-ключи сгенерированы для обоих доменов (admin config-import `dkim_key: -generate-`) и **опубликованы в DNS** (записи на NS-cluster adminvps). Подписи исходящих проверены криптографически против опубликованных ключей (dkimpy) для обоих доменов — PASS. Осталось дождаться распространения (резолверы доедают негативный кэш).
- [x] 4.5 SPF-записи для allmodel.ru и aikona.me (заданы пользователем: `v=spf1 ip4:137.22.146.47 a mx ~all`, проверены)
- [x] 4.6 DMARC — записи `_dmarc.{allmodel.ru,aikona.me}` опубликованы в DNS (`p=quarantine; rua=mailto:admin@allmodel.ru; ruf=...; adkim=s; aspf=s`), видны на NS-cluster + частично на публичных резолверах. Распространение в процессе.
- [x] 4.7 TLS-сертификат Let's Encrypt для mail.allmodel.ru выпущен host-certbot (действует до 2027-02-02); почтовые порты используют его через TLS_FLAVOR=mail
- [x] 4.8 Доставка на внешние сервисы (Gmail/Yandex) — пользователь подтвердил: отправка работает

## 5. Создание почтовых ящиков и тестирование

- [x] 5.1 Создать почтовый ящик admin@allmodel.ru (с правами глобального администратора)
- [x] 5.2 Автоответчик/пересылка — опционально, не настраивалось (готовится через админ-панель)
- [x] 5.3 Проверена отправка/приём через SMTP(S) и IMAP(S): admin@allmodel.ru ↔ test@aikona.me в обе стороны, кириллица OK
- [x] 5.4 Проверено подключение IMAP по 993 с AUTH (аналог Thunderbird/Outlook); реальные клиенты — сделает пользователь

## 6. Бэкап и мониторинг

- [x] 6.1 Cron-бэкап установлен: `/opt/mailserver/backup-mailu.sh` (rsync /opt/mailserver/* и /etc/letsencrypt → /backup/mailu), ежедневно 03:30, ротация 14 дней
- [x] 6.2 Мониторинг установлен: `/opt/mailserver/monitor-mailu.sh` — порты 25/143/587/993, https://mail.allmodel.ru, состояние контейнеров, каждые 15 мин (cron). Внешний мониторинг (UptimeRobot и т.п.) — опционально, см. SSH.md.
- [x] 6.3 Оповещение при заполнении диска >90% (disk-инспекция в monitor-mailu.sh + письмо на admin@allmodel.ru)

## 7. Финальная проверка

- [x] 7.1 Репутация IP: чисто по zen.spamhaus, spamcop, sorbs, barracuda, uceprotect, abuse.ch, backscatterer (DNSBL-проверка)
- [x] 7.2 Внешняя доставка — пользователь проверил: всё работает (Gmail/Yandex/mail-tester)
- [x] 7.3 Тест отправки allmodel.ru → aikona.me и обратно — пройден
- [x] 7.4 Потребление RAM в простое ~510 МиБ суммарно (в пределах лимита 512M на контейнер)
- [x] 7.5 Auto-restart: при падении процесса внутри контейнера front поднимается за ~2 c (restart: always)