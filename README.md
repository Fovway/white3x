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

### Быстрый запуск через GitHub API (рекомендуется)

Создайте [fine-grained personal access token](https://github.com/settings/personal-access-tokens/new) с доступом только к `white3x` и разрешением **Contents: Read-only**. Установите срок действия токена. Не публикуйте его и не добавляйте в команды открытым текстом.

На новом VPS выполните в Bash:

```bash
(
  umask 077
  read -rsp 'GitHub token: ' TOKEN; echo
  printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" | curl --config - -fsSL -H 'Accept: application/vnd.github.raw+json' 'https://api.github.com/repos/Fovway/white3x/contents/vk-cdn-setup.sh?ref=main' -o white3x.sh || exit 1
  unset TOKEN
  bash -n white3x.sh && sudo bash white3x.sh
)
```

Перед запуском от root проверьте скачанный код. При необходимости скачайте файл отдельно, не запуская последнюю строку с `sudo bash`. Токен вводится без отображения и не сохраняется в истории команд. Публичный хостинг и GitHub Actions не нужны.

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
