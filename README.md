# white3x

Интерактивный скрипт подготовки VPS с Nginx для подключения 3x-ui (VLESS XHTTP) через VK Cloud CDN.

## 1. Требования

- Ubuntu или Debian с systemd; доступ root или sudo.
- Установленная 3x-ui (скрипт не устанавливает панель).
- Два разных домена: домен VPS с A-записью на его IPv4 и домен CDN, для которого позже создаётся CNAME.
- TCP 443 должен быть доступен извне. Для обычного выпуска сертификата Let's Encrypt нужен также TCP 80; при невозможности доступен ручной DNS-выпуск.
- Для первого запуска рекомендуется отдельный тестовый сервер. Скрипт поддерживает обычный Nginx и известную конфигурацию 3X-UI KIT.

## 2. Загрузка на сервер

Репозиторий приватный. Обычный анонимный wget/curl не сработает.

### Вариант A — напрямую через GitHub (SSH deploy key)

Подключитесь к VPS по SSH и выполните под тем пользователем, от которого будете скачивать репозиторий:

```bash
sudo apt update && sudo apt install -y git openssh-client
mkdir -p ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -t ed25519 -f ~/.ssh/white3x_deploy -C white3x-deploy
cat ~/.ssh/white3x_deploy.pub
```

В GitHub откройте [Settings → Deploy keys](https://github.com/Fovway/white3x/settings/keys), нажмите **Add deploy key**, вставьте публичный ключ и сохраните. **Allow write access** не включайте. Приватный ключ никому не передавайте. При первом подключении SSH проверьте отпечаток ключа GitHub по [официальной документации](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).

```bash
GIT_SSH_COMMAND="ssh -i $HOME/.ssh/white3x_deploy -o IdentitiesOnly=yes" git clone git@github.com:Fovway/white3x.git
cd white3x
sudo bash vk-cdn-setup.sh
```

Если ключ с таким именем уже существует, не перезаписывайте его без необходимости.

### Вариант B — скачать файл и передать через SCP

Откройте [vk-cdn-setup.sh](https://github.com/Fovway/white3x/blob/main/vk-cdn-setup.sh) под своим аккаунтом GitHub, скачайте файл через Download raw file. На локальном компьютере из каталога с файлом выполните (замените IP_СЕРВЕРА на адрес VPS):

```bash
scp vk-cdn-setup.sh root@IP_СЕРВЕРА:/root/
ssh root@IP_СЕРВЕРА
bash /root/vk-cdn-setup.sh
```

## 3. Первоначальная настройка

В меню выберите `1`. Введите домен VPS, домен CDN, локальный порт Inbound (по умолчанию `9001`) и путь XHTTP (по умолчанию `/xhttp`). Сначала создайте A-запись домена VPS; порт выбирайте так, чтобы не заменить действующий Inbound.

Скрипт предложит установить необходимые пакеты, создаст резервную копию Nginx, настроит сертификат источника и проксирование. После подготовки он выведет инструкции с введёнными доменами для создания Inbound и Host в 3x-ui, а также ресурса и DNS-записи в VK Cloud. Эти действия в панелях выполняются вручную.

## 4. Меню и команды

| Пункт | Назначение | Команда без меню |
| --- | --- | --- |
| 1 | Подготовка VPS | `sudo bash vk-cdn-setup.sh --setup` |
| 2 | Инструкция для 3x-ui и VK Cloud | `bash vk-cdn-setup.sh --guide` |
| 3 | Проверка DNS, HTTPS и XHTTP | `sudo bash vk-cdn-setup.sh --check` |
| 4 | Ручной выпуск сертификата CDN через DNS | `sudo bash vk-cdn-setup.sh --cdn-cert` |
| 0 | Выход | — |

Справка: `bash vk-cdn-setup.sh --help`.

После настройки CDN выберите пункт 3, а затем импортируйте клиентский конфиг Host с TLS в VPN-клиент. HTTP 200 на корне и HTTP 400 с x-padding на обычном запросе XHTTP подтверждают прохождение HTTP-запросов, но не полноценную работу туннеля.

## 5. Обновление скрипта

Если репозиторий был клонирован через deploy key, выполните из его каталога:

```bash
GIT_SSH_COMMAND="ssh -i $HOME/.ssh/white3x_deploy -o IdentitiesOnly=yes" git pull --ff-only
bash -n vk-cdn-setup.sh
sudo bash vk-cdn-setup.sh
```

Обновление файлов через git pull само по себе не меняет конфигурацию сервера. Повторный запуск подготовки меняет настройки Nginx, поэтому сначала проверьте изменения.

## Важно

- Не публикуйте приватные ключи, сертификатные ключи и клиентские UUID.
- Ручной сертификат CDN нужно продлевать и загружать в VK Cloud самостоятельно.
- Учитывайте правила и стоимость трафика CDN.
- Скрипт пока не прошёл полный тест установки на реальном VPS.

## 6. Автоматическая публикация установщика через GitHub Actions

Workflow [Publish white3x installer](.github/workflows/publish.yml) запускается при изменении `vk-cdn-setup.sh` или самого workflow в `main`, а также вручную. Он проверяет Bash, копирует только скрипт через SSH, сверяет SHA-256 и атомарно заменяет опубликованный файл. Репозиторий остаётся приватным; опубликованный скрипт будет общедоступным.

### Подготовка веб-сервера (один раз)

На сервере, который будет раздавать установщик, создайте отдельного пользователя без sudo и каталог для публикации:

```bash
sudo useradd -m -s /bin/bash white3x-deploy
sudo install -d -m 0755 -o white3x-deploy -g white3x-deploy /var/www/white3x
sudo install -d -m 0700 -o white3x-deploy -g white3x-deploy /home/white3x-deploy/.ssh
```

Если пользователь уже существует, пропустите `useradd` и проверьте его домашний каталог.

На доверенном компьютере создайте отдельный ключ для GitHub Actions (без пароля, не перезаписывайте существующие ключи):

```bash
ssh-keygen -t ed25519 -N '' -f ~/.ssh/white3x_publish -C white3x-actions
cat ~/.ssh/white3x_publish.pub
```

На веб-сервере добавьте публичный ключ в `/home/white3x-deploy/.ssh/authorized_keys` отдельной строкой с префиксом `restrict `, затем выставьте права:

```bash
sudoedit /home/white3x-deploy/.ssh/authorized_keys
sudo chown white3x-deploy:white3x-deploy /home/white3x-deploy/.ssh/authorized_keys
sudo chmod 600 /home/white3x-deploy/.ssh/authorized_keys
```

### Настройка GitHub

Откройте [Settings → Secrets and variables → Actions](https://github.com/Fovway/white3x/settings/secrets/actions). В **Repository secrets** добавьте:

| Secret | Значение |
| --- | --- |
| `DEPLOY_HOST` | IP или DNS-имя веб-сервера |
| `DEPLOY_USER` | `white3x-deploy` |
| `DEPLOY_SSH_KEY` | Содержимое приватного ключа `~/.ssh/white3x_publish` |
| `DEPLOY_KNOWN_HOSTS` | Проверенная строка known_hosts для веб-сервера |

Для `DEPLOY_KNOWN_HOSTS` получите публичный ключ SSH-сервера через доверенное подключение (`sudo cat /etc/ssh/ssh_host_ed25519_key.pub`). Используйте строку вида `ИМЯ_ИЛИ_IP ssh-ed25519 КЛЮЧ` с фактическим ключом сервера. Для нестандартного порта формат `[ИМЯ_ИЛИ_IP]:ПОРТ ssh-ed25519 КЛЮЧ`. Не отключайте проверку ключа хоста. Приватный ключ публикации вставляйте только в GitHub Secret.

В **Variables** при необходимости задайте `DEPLOY_PORT` (по умолчанию `22`) и `DEPLOY_PATH` (по умолчанию `/var/www/white3x/white3x.sh`). Каталог должен уже существовать и быть доступен на запись пользователю публикации. Имя публикуемого файла — `white3x.sh`.

### HTTPS и запуск

Настройте свой публичный HTTPS-домен для раздачи файла. Например, в существующий HTTPS-блок `server` Nginx для `install.vline-secure.online` можно добавить:

```nginx
location = /white3x.sh {
    alias /var/www/white3x/white3x.sh;
    default_type text/plain;
    add_header Cache-Control "no-cache";
}
```

Если выбран другой путь публикации, измените `alias`. DNS и TLS для этого домена нужно настроить отдельно. Проверьте конфигурацию `sudo nginx -t` и только затем выполните `sudo systemctl reload nginx`.

Откройте [Actions](https://github.com/Fovway/white3x/actions), выберите **Publish white3x installer → Run workflow → main**. До заполнения секретов публикация завершится ошибкой.

Когда workflow успешно завершится и публичный HTTPS-адрес будет настроен, установка на другом VPS:

```bash
curl -fsSL https://install.vline-secure.online/white3x.sh -o white3x.sh && bash -n white3x.sh && sudo bash white3x.sh
```

Перед запуском от root рекомендуется проверить скачанный код. Замените пример домена фактическим адресом раздачи. Workflow не устанавливает Nginx на веб-сервер и не создаёт DNS или сертификаты.
