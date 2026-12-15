#!/usr/bin/env bash
# Vline Secure — настройка HTTPS-источника VK Cloud CDN для 3x-ui.
# Ubuntu/Debian; обычный Nginx или известная схема 3X-UI KIT (kit-stream.conf).
set -Eeuo pipefail
umask 077

say() { printf '\n%s\n' "$*"; }
die() { printf '\nОШИБКА: %s\n' "$*" >&2; exit 1; }
ask() { local prompt=$1 default=${2:-} v; read -r -p "$prompt${default:+ [$default]}: " v; printf '%s' "${v:-$default}"; }
yesno() { local v; read -r -p "$1 [y/N]: " v; [[ ${v,,} == y || ${v,,} == yes || ${v,,} == да ]]; }
domain() { local v=${1,,}; [[ ${#v} -le 253 && $v =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
port_ok() { [[ $1 =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1024 && 10#$1 <= 65535 )); }
path_ok() { [[ $1 =~ ^/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+/?$ ]]; }
root_only() { [[ $EUID == 0 ]] || die 'Запустите через sudo bash.'; }
listen() { ss -H -ltnp "sport = :$1"; }
check_cert() { local f=$1 n=$2; [[ -s $f ]] && openssl x509 -in "$f" -noout -checkend 86400 >/dev/null 2>&1 && openssl x509 -in "$f" -noout -checkhost "$n" | grep -Fq 'does match certificate'; }

inputs() {
    ORIGIN=$(ask 'Домен VPS (A-запись, без https://)')
    ORIGIN=${ORIGIN,,}; domain "$ORIGIN" || die 'Некорректный домен VPS.'
    CDN=$(ask 'Публичный домен CDN (CNAME)' "${ORIGIN%%.*}-vk.${ORIGIN#*.}")
    CDN=${CDN,,}; domain "$CDN" || die 'Некорректный домен CDN.'
    [[ $ORIGIN != "$CDN" ]] || die 'Домены должны различаться.'
    PORT=$(ask 'Локальный порт Inbound 3x-ui' 9001); port_ok "$PORT" || die 'Некорректный порт.'; PORT=$((10#$PORT))
    XPATH=$(ask 'Путь XHTTP' /xhttp); path_ok "$XPATH" || die 'Некорректный путь (буквы, цифры, дефис, подчёркивание, /).'
    XPATH=${XPATH%/}
}

guide() {
cat <<EOF

========== 3x-ui: входящее подключение ==========
Создайте отдельный Inbound, не заменяя рабочие подключения.
  Название                  VK CDN
  Протокол                  VLESS
  Listen IP                 127.0.0.1
  Порт                      $PORT
  Decryption                none
  Flow                      пусто
  Transport                 XHTTP
  Host                      пусто
  Path                      $XPATH
  Mode                      packet-up
  Uplink HTTP Method        GET
  Uplink Data Placement     header
  Session ID Placement      header (как в рабочей схеме)
  XPaddingBytes             100-1000
  Security                  none
  Accept Proxy Protocol     выключено
  Sockopt                   выключено
Создайте клиента, UUID генерируется панелью. Проверьте, что клиентское
приложение поддерживает эти параметры XHTTP и наследует их из Inbound.
Не публикуйте локальный порт $PORT наружу. Для ACME и CDN должны
быть доступны извне TCP 80 и 443 (проверьте firewall VPS и хостинга).

========== VK Cloud: создание CDN-ресурса ==========
1. CDN → CDN-ресурсы → Создать ресурс.
   Доступ конечным пользователям: включить
   Протокол до источника: HTTPS
   Источник: один источник, $ORIGIN (без порта и пути)
   Персональный домен: $CDN
   Изменение заголовка Host: Кастомный
   Значение Host: $ORIGIN
   Шифрование: Let's Encrypt
2. Вкладка «Информация» → «Настройка DNS».
   Скопируйте технический адрес cl-....service.cdn.msk.vkcs.cloud.
   В своей DNS-панели создайте CNAME $CDN → этот адрес.
   При Cloudflare — DNS only (серое облако).
   Не удаляйте A-запись $ORIGIN, она нужна источнику.
3. Кэширование CDN и браузера: выключить на выделенном ресурсе.
   Не включать игнорирование параметров запроса / Set-Cookie.
   Дополнительные заголовки не требуются. GET и HEAD должны проходить.
4. Сохраните изменения. Проверьте статус сертификата и HTTPS.
   Если сертификат не устанавливается, проверьте CNAME, затем обратитесь
   в поддержку. В меню скрипта есть ручной DNS-выпуск сертификата CDN.
   Установить его нужно вручную в VK Cloud; ручной сертификат не продлевается автоматически.

========== 3x-ui: Хосты (Hosts) ==========
Создать хост, привязать к Inbound VK CDN:
   Адрес: $CDN
   Порт: 443
   Security: TLS (не наследовать none)
   SNI: $CDN
   Host header: $CDN
   Path: $XPATH
   Fingerprint: chrome
   ALPN: h2, http/1.1
   Allow insecure: выключено
Используйте клиентский конфиг этого хоста с TLS, не локальный конфиг Inbound.

========== Проверки ==========
  curl -v --max-time 10 https://$ORIGIN/
  curl -v --max-time 10 https://$ORIGIN$XPATH/
  curl -v --max-time 10 https://$CDN/
  curl -v --max-time 10 https://$CDN$XPATH/
Корень: HTTP 200 и OK либо существующая страница KIT. Обычный запрос XHTTP: обычно 400 с x-padding.
Это не проверка полноценного VPN. Импортируйте конфиг в клиент и проверьте
реальный трафик. Не отключайте проверку TLS. При чередовании HTTP 200 и
TLS-ошибок на CDN не переделывайте работающий origin: проверяйте CDN.
Учитывайте правила VK Cloud и тарификацию трафика.
EOF
}

install_deps() {
    local pkgs=() item cmd pkg
    for item in nginx:nginx certbot:certbot dig:dnsutils curl:curl openssl:openssl python3:python3 ss:iproute2; do
        cmd=${item%%:*}; pkg=${item#*:}; command -v "$cmd" >/dev/null || pkgs+=("$pkg")
    done
    if ((${#pkgs[@]})); then
        say "Будут установлены: ${pkgs[*]}"
        yesno 'Установить недостающие пакеты через apt?' || die 'Отменено.'
        apt-get update; apt-get install -y "${pkgs[@]}"
    fi
}

# Изменяем только два управляемых vhost-файла и, в режиме KIT, одну строку map.
# Бэкап всей конфигурации сохраняется отдельно; при сбое откатываются эти файлы.
TX=0
rollback() {
    local rc=$? f rel
    if (( TX )); then
        trap - EXIT INT TERM
        set +e
        printf '\nНастройка прервана (код %s); восстанавливаем конфигурацию Nginx.\n' "$rc" >&2
        for f in "${TOUCH[@]}"; do
            rel=${f#/etc/nginx/}
            if [[ -e "$BACKUP/$rel" || -L "$BACKUP/$rel" ]]; then
                rm -f -- "$f"; cp -a -- "$BACKUP/$rel" "$f"
            else rm -f -- "$f"; fi
        done
        if nginx -t; then systemctl reload nginx || printf 'Не удалось перечитать Nginx; проверьте systemctl status nginx.\n' >&2; fi
        printf 'Полная копия: %s\n' "$BACKUP" >&2
        # Выпущенные сертификаты и установленные пакеты не удаляем.
    fi
    exit "$rc"
}

probe() {
    local url=$1 hdr body status rc=0
    hdr=$(mktemp); body=$(mktemp)
    status=$(curl --silent --show-error --connect-timeout 5 --max-time 10 -D "$hdr" -o "$body" -w '%{http_code}' "$url") || rc=$?
    printf '\n%s → HTTP %s (curl %s)\n' "$url" "${status:-000}" "$rc"
    grep -iE '^(x-padding|x-node|server):' "$hdr" | cut -c1-160 || true
    if [[ $status == 200 && $(wc -c < "$body") -le 80 ]]; then cat "$body"; printf '\n'; fi
    rm -f -- "$hdr" "$body"
    return "$rc"
}

inspect_inbound() {
    local db=/etc/x-ui/x-ui.db
    [[ -r $db ]] || { say 'База 3x-ui не найдена: Inbound проверьте в панели.'; return 0; }
    python3 - "$db" "$PORT" "$XPATH" <<'PYDB' || say 'Не удалось прочитать настройки Inbound; проверьте в панели.'
import sys,sqlite3,json
from pathlib import Path
p, port, path=sys.argv[1:]; db=sqlite3.connect(Path(p).as_uri()+"?mode=ro",uri=True)
rows=db.execute("SELECT enable,listen,protocol,stream_settings FROM inbounds WHERE port=?",(int(port),)).fetchall()
if not rows:
    print("Inbound на этом порту пока не создан."); sys.exit(0)
for enabled, listen, proto, raw in rows:
    s=json.loads(raw or '{}'); x=s.get('xhttpSettings') or {}; extra=x.get('extra') or {}
    if not isinstance(extra,dict): extra={}
    x={**x,**extra}; sock=s.get('sockopt') or {}
    checks=[('Включён',bool(enabled)),('Listen IP',listen=='127.0.0.1'),('VLESS',proto=='vless'),('XHTTP',s.get('network')=='xhttp'),('Security none',s.get('security','none')=='none'),('Path',str(x.get('path','')).rstrip('/')==path),('packet-up',x.get('mode')=='packet-up'),('GET',x.get('uplinkHTTPMethod')=='GET'),('Uplink Data Placement header',x.get('uplinkDataPlacement')=='header'),('Session ID Placement header',x.get('sessionIDPlacement')=='header'),('Accept Proxy Protocol выключен',not sock.get('acceptProxyProtocol',False))]
    for key,ok in checks: print(('OK    ' if ok else 'ПРОВЕРЬТЕ  ')+key)
PYDB
}

# Поддержка существующей заглушки 3X-UI KIT без изменения SNI и REALITY.
kit_cover() {
    python3 - "$@" <<'PYKIT'
import pathlib, re, sys
mode, filename, name, port, path = sys.argv[1:]
p = pathlib.Path(filename)
if p.is_symlink() or not p.is_file():
    sys.exit('KIT: ожидается обычный файл конфигурации.')
t = p.read_text()
if '3X-UI KIT' not in t:
    sys.exit('KIT: неизвестный формат файла.')
# Поддерживаем только известный формат KIT: server и его закрывающая
# скобка в начале строки, вложенные location имеют отступы.
blocks = list(re.finditer(r'(?ms)^server[ \t]*\{[ \t]*\n(.*?)^\}[ \t]*(?=\n|$)', t))
matches = []
for m in blocks:
    names = re.findall(r'(?m)^[ \t]*server_name[ \t]+([^;]+);', m[1])
    if any(name in n.split() for n in names):
        matches.append((m, names))
if not matches:
    if mode == 'inspect': sys.exit(0)
    sys.exit('KIT: заглушка не найдена.')
if len(matches) != 1:
    sys.exit('KIT: найдено несколько подходящих server.')
m, names = matches[0]
if names != [name]:
    sys.exit('KIT: server_name должен содержать только указанный домен.')
block = m[1]
listeners = re.findall(r'(?m)^[ \t]*listen[ \t]+([^;]+);', block)
if len(listeners) != 1:
    sys.exit('KIT: ожидался единственный локальный HTTPS-listen.')
lm = re.fullmatch(r'127\.0\.0\.1:(\d+)\s+ssl(?:\s+http2)?', listeners[0].strip())
if not lm:
    sys.exit('KIT: неподдерживаемый listener заглушки (ожидается HTTPS без PROXY protocol).')
inner = lm[1]
if int(inner) == int(port):
    sys.exit('KIT: порт Inbound совпадает с портом заглушки.')
cert = re.findall(r'(?m)^[ \t]*ssl_certificate[ \t]+(/[^;\s]+);', block)
key = re.findall(r'(?m)^[ \t]*ssl_certificate_key[ \t]+(/[^;\s]+);', block)
if len(cert) != 1 or len(key) != 1:
    sys.exit('KIT: не найден единственный сертификат и ключ заглушки.')
begin = '    # BEGIN white3x managed location'
end = '    # END white3x managed location'
managed = re.compile(r'(?ms)^'+re.escape(begin)+r'\n.*?^'+re.escape(end)+r'\n')
old = managed.findall(block)
if len(old) > 1 or block.count(begin) != len(old) or block.count(end) != len(old):
    sys.exit('KIT: повреждены маркеры white3x.')
clean = managed.sub('', block)
# Не заменяем чужие location и не перехватываем существующие маршруты.
for loc in re.findall(r'(?m)^[ \t]*location[ \t]+([^{\n]+)\{', clean):
    loc = loc.strip()
    if loc == '/':
        continue
    parts = loc.split()
    if len(parts) == 1 or (len(parts) == 2 and parts[0] in ('=', '^~')):
        other = parts[-1]
        if other.startswith('@'):
            continue
        if not other.startswith('/') or path.startswith(other) or other.startswith(path):
            sys.exit('KIT: конфликт существующего location: '+loc)
    else:
        sys.exit('KIT: нестандартный location, требуется ручная проверка: '+loc)
if mode == 'inspect':
    print(inner, cert[0], key[0], sep='\n')
    sys.exit(0)
if mode != 'write':
    sys.exit('KIT: неизвестная операция.')
if not re.fullmatch(r'[0-9]+',port) or not re.fullmatch(r'/[A-Za-z0-9_/-]+',path):
    sys.exit('KIT: неверный порт или путь.')
snippet = f'''{begin}
    location {path} {{
        proxy_pass http://127.0.0.1:{port};
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        add_header Cache-Control "no-store" always;
    }}
{end}
'''
# Оставляем весь исходный server, listener, сертификат и location /.
p.write_text(t[:m.start(1)] + clean + snippet + t[m.end(1):])
PYKIT
}

prepare_kit_cover() {
    local kit=$1 inner=$2 cert=$3 key=$4 local_listener before direct after direct_after
    check_cert "$cert" "$ORIGIN" && [[ -s $key ]] || die 'Сертификат KIT отсутствует, истекает или не подходит домену. Обновите его средствами KIT.'
    [[ -n $(listen "$inner") ]] || die "Заглушка KIT не слушает порт $inner."
    local_listener=$(listen "$PORT")
    if [[ -n $local_listener ]]; then
        grep -Eq "127\.0\.0\.1:$PORT[[:space:]]" <<< "$local_listener" && ! grep -vE "127\.0\.0\.1:$PORT[[:space:]].*xray" <<< "$local_listener" | grep -q . || die "Порт $PORT занят другим процессом или открыт наружу: $local_listener"
        yesno 'Это именно отдельный Inbound VK CDN?' || die 'Выберите другой порт.'
    fi
    # Проверяем текущий HTTPS до изменений: публичный listener и сама
    # заглушка должны возвращать одинаковую страницу с валидным TLS.
    before=$(curl --noproxy '*' -fsS --max-time 10 --resolve "$ORIGIN:443:127.0.0.1" "https://$ORIGIN/" | sha256sum) || die 'Текущая HTTPS-заглушка через 443 недоступна. Маршрут REALITY не изменён.'
    direct=$(curl --noproxy '*' -fsS --max-time 10 --connect-to "$ORIGIN:443:127.0.0.1:$inner" "https://$ORIGIN/" | sha256sum) || die 'Локальная HTTPS-заглушка KIT недоступна.'
    [[ $before == "$direct" ]] || die 'На 443 открывается другая страница. Не меняем SNI/REALITY автоматически.'
    say "Используем существующую заглушку KIT: $ORIGIN, порт $inner и сертификат $cert. Маршруты SNI не изменяются."
    yesno "Добавить обработчик $XPATH в существующий server KIT?" || die 'Отменено.'
    BACKUP=$(mktemp -d /root/vline-nginx-backup.XXXXXXXX)
    cp -a /etc/nginx/. "$BACKUP/"
    TOUCH=("$kit")
    TX=1; trap rollback EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
    kit_cover write "$kit" "$ORIGIN" "$PORT" "$XPATH" || die 'Не удалось добавить location KIT.'
    nginx -t; systemctl reload nginx
    after=$(curl --noproxy '*' -fsS --max-time 10 --resolve "$ORIGIN:443:127.0.0.1" "https://$ORIGIN/" | sha256sum) || die 'HTTPS-проверка после изменения не прошла.'
    direct_after=$(curl --noproxy '*' -fsS --max-time 10 --connect-to "$ORIGIN:443:127.0.0.1:$inner" "https://$ORIGIN/" | sha256sum) || die 'Локальная HTTPS-проверка после изменения не прошла.'
    [[ $before == "$after" && $direct == "$direct_after" ]] || die 'Содержимое заглушки изменилось.'
    TX=0; trap - EXIT INT TERM
    say "Заглушка сохранена. Резервная копия: $BACKUP"
    say 'Повторный запуск 3X-UI KIT может перезаписать kit.conf. Тогда снова запустите white3x. Продление исходного сертификата остаётся за KIT.'
    inspect_inbound
    if [[ -n $(listen "$PORT") ]]; then
        probe "http://127.0.0.1:$PORT$XPATH/" || true
        probe "https://$ORIGIN$XPATH/" || true
    else say 'Inbound ещё не запущен. Создайте его по инструкции ниже.'; fi
    guide
    say 'Настройка Nginx завершена. Работу REALITY и CDN проверьте клиентом.'
}

prepare() {
    root_only; inputs
    say 'Проверяем систему.'
    [[ -f /etc/debian_version ]] && command -v apt-get >/dev/null && command -v systemctl >/dev/null || die 'Поддерживаются Ubuntu/Debian с systemd.'
    install_deps
    local ip dns_ips layout direct443 cfg stream inner=0 nginx_dump existing http80 cert method f
    ip=$(ask 'Публичный IPv4 этого VPS')
    python3 - "$ip" <<'PY' || die 'Некорректный IPv4.'
import ipaddress,sys
assert ipaddress.IPv4Address(sys.argv[1]).is_global
PY
    dns_ips=$(dig @1.1.1.1 +time=3 +tries=2 +short A "$ORIGIN" | grep -E '^([0-9]+\.){3}[0-9]+$' || true)
    [[ $dns_ips == "$ip" ]] || die "DNS $ORIGIN должен возвращать только $ip. Сейчас: ${dns_ips:-нет записи}. Создайте/исправьте A-запись и повторите."
    if [[ -n $(dig @1.1.1.1 +time=3 +tries=1 +short AAAA "$ORIGIN") ]]; then
        say 'У домена есть AAAA. Убедитесь, что IPv6 ведёт на этот же сервер и HTTPS/ACME доступны.'
        yesno 'IPv6 проверен, продолжить?' || die 'Отменено. Исправьте AAAA или удалите лишнюю запись.'
    fi
    nginx -t || die 'Исходная конфигурация Nginx уже содержит ошибки.'
    nginx_dump=$(nginx -T 2>&1)
    [[ $nginx_dump == *'include /etc/nginx/conf.d/*.conf;'* ]] || die 'Не найден стандартный include conf.d/*.conf. Нужна ручная настройка.'
    systemctl is-active --quiet nginx || systemctl start nginx
    existing=$(listen 443)
    stream=/etc/nginx/kit-stream.conf
    layout=direct
    if [[ $nginx_dump == *"# configuration file $stream:"* ]]; then
        layout=kit
        [[ -f $stream && ! -L $stream ]] || die 'Необычный kit-stream.conf.'
        grep -Eq '^[[:space:]]*proxy_protocol[[:space:]]+on;' "$stream" || die 'KIT использует неизвестную схему PROXY protocol.'
        grep -Eq '^[[:space:]]*ssl_preread[[:space:]]+on;' "$stream" || die 'KIT не использует ssl_preread.'
        local kit=/etc/nginx/conf.d/kit.conf cover_info
        if [[ -f $kit && $nginx_dump == *"# configuration file $kit:"* ]]; then
            cover_info=$(kit_cover inspect "$kit" "$ORIGIN" "$PORT" "$XPATH") || die 'Не удалось безопасно использовать существующую заглушку KIT.'
            if [[ -n $cover_info ]]; then
                local -a cover
                mapfile -t cover <<< "$cover_info"
                [[ ${#cover[@]} == 3 ]] || die 'Неверные параметры заглушки KIT.'
                # Не допускаем второй server_name в других конфигурациях.
                python3 - "$ORIGIN" "$kit" 3<<<"$nginx_dump" <<'PYCONFLICT' || die 'Домен также используется в другой конфигурации Nginx.'
import os,re,sys
name,kit=sys.argv[1:]; current=''
for line in os.fdopen(3):
    m=re.match(r'# configuration file (.*):\s*$',line)
    if m: current=m[1]; continue
    if current==kit: continue
    m=re.search(r'^\s*server_name\s+([^;]+);',line)
    if m and name in m[1].split():
        sys.exit('Конфликт: '+current)
PYCONFLICT
                prepare_kit_cover "$kit" "${cover[0]}" "${cover[1]}" "${cover[2]}"
                return
            fi
        fi
        inner=$(ask 'Внутренний HTTPS-порт Nginx (KIT)' 10447); port_ok "$inner" || die 'Некорректный порт.'; inner=$((10#$inner))
        [[ $inner != "$PORT" ]] || die 'Порты Nginx и Xray должны различаться.'
    elif grep -Eq '^[[:space:]]*stream[[:space:]]*\{' <<< "$nginx_dump"; then
        die 'Обнаружена нестандартная stream-конфигурация; скрипт не будет менять её.'
    fi
    if [[ -n $existing ]] && grep -v '"nginx"' <<< "$existing" | grep -q .; then die "Порт 443 занят не только Nginx: $existing"; fi
    cfg="/etc/nginx/conf.d/vline-vk-${ORIGIN}.conf"
    http80="/etc/nginx/conf.d/vline-acme-${ORIGIN}.conf"
    for f in "$cfg" "$http80"; do
        if [[ -e $f || -L $f ]]; then
            [[ -f $f && ! -L $f ]] && grep -Fxq '# Managed by vline-vk-cdn-setup' "$f" || die "Не перезаписываем чужой файл: $f"
        fi
    done
    # Не создаём второй виртуальный хост с тем же точным именем.
    python3 - "$ORIGIN" "$cfg" "$http80" 3<<<"$nginx_dump" <<'PY' || die 'Найден конфликт server_name. Существующий виртуальный хост нужно настроить вручную.'
import sys,re,os
name, *allowed=sys.argv[1:]; current=''
for line in os.fdopen(3):
    m=re.match(r'# configuration file (.*):\s*$',line)
    if m: current=m[1]; continue
    if current in allowed: continue
    m=re.search(r'^\s*server_name\s+([^;]+);',line)
    if m and name in [x.strip('"\'') for x in m[1].split()]:
        print('Конфликт:',current,file=sys.stderr); sys.exit(1)
PY
    if [[ $layout == kit && -n $(listen "$inner") ]]; then
        [[ -f $cfg ]] && grep -Eq "listen 127\\.0\\.0\\.1:$inner ssl proxy_protocol;" "$cfg" || die "Внутренний порт $inner уже занят."
    fi
    local local_listener
    local_listener=$(listen "$PORT")
    if [[ -n $local_listener ]]; then
        grep -Eq "127\\.0\\.0\\.1:$PORT[[:space:]]" <<< "$local_listener" && ! grep -vE "127\\.0\\.0\\.1:$PORT[[:space:]].*xray" <<< "$local_listener" | grep -q . || die "Порт $PORT занят другим процессом или открыт наружу: $local_listener"
        say "Порт $PORT уже слушает Xray. Используйте его только если это нужный Inbound, а не другое подключение."
        yesno 'Это именно Inbound VK CDN?' || die 'Выберите другой порт.'
    fi
    if [[ $layout == kit ]] && grep -Eq "^[[:space:]]*[^#[:space:]][^;]*[[:space:]]127\\.0\\.0\\.1:$PORT;" "$stream"; then
        say "Внимание: KIT уже направляет один из SNI на порт $PORT. Скрипт не удаляет этот маршрут. Убедитесь, что порт не используется рабочим REALITY."
        yesno 'Вы подтверждаете, что этот порт можно использовать для CDN?' || die 'Отменено.'
    fi
    say "Схема: $layout; $ORIGIN → 127.0.0.1:$PORT; путь $XPATH; CDN $CDN."
    yesno 'Создать резервную копию и настроить Nginx?' || die 'Отменено.'
    BACKUP=$(mktemp -d /root/vline-nginx-backup.XXXXXXXX)
    cp -a /etc/nginx/. "$BACKUP/"
    TOUCH=("$cfg" "$http80"); [[ $layout != kit ]] || TOUCH+=("$stream")
    TX=1; trap rollback EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
    cert="/etc/letsencrypt/live/$ORIGIN"
    if check_cert "$cert/fullchain.pem" "$ORIGIN" && [[ -s $cert/privkey.pem ]]; then
        say 'Используем существующий сертификат источника.'
    else
        local p80; p80=$(listen 80)
        if [[ -z $p80 ]]; then
            say 'Выпуск сертификата standalone (порт 80 должен быть открыт извне).'
            certbot certonly --standalone --cert-name "$ORIGIN" -d "$ORIGIN"
        elif ! grep -v '"nginx"' <<< "$p80" | grep -q .; then
            say 'Порт 80 обслуживает Nginx. Настраиваем webroot для ACME и автопродления.'
            mkdir -p /var/www/vline-acme/.well-known/acme-challenge
            chmod 755 /var/www/vline-acme /var/www/vline-acme/.well-known /var/www/vline-acme/.well-known/acme-challenge
            local ipv6_http=""
            if grep -q . /proc/net/if_inet6 2>/dev/null; then ipv6_http="listen [::]:80;"; fi
            cat > "$http80" <<EOF
# Managed by vline-vk-cdn-setup
server {
    listen 80;
    $ipv6_http
    server_name $ORIGIN;
    location ^~ /.well-known/acme-challenge/ { root /var/www/vline-acme; }
    location / { return 200 "OK"; }
}
EOF
            nginx -t; systemctl reload nginx
            certbot certonly --webroot -w /var/www/vline-acme --cert-name "$ORIGIN" -d "$ORIGIN"
        else
            say 'Порт 80 занят сторонним процессом. Используем ручную DNS-проверку. Автопродления не будет.'
            yesno 'Продолжить с ручным DNS-выпуском?' || die 'Отменено.'
            certbot certonly --manual --preferred-challenges dns --cert-name "$ORIGIN" -d "$ORIGIN"
        fi
    fi
    check_cert "$cert/fullchain.pem" "$ORIGIN" && [[ -s $cert/privkey.pem ]] || die 'Нет подходящего сертификата или ключа.'
    local listen_lines ver
    ver=$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
    if [[ $layout == kit ]]; then
        listen_lines="listen 127.0.0.1:$inner ssl proxy_protocol;"
        python3 - "$stream" "$ORIGIN" "$inner" <<'PY'
import sys,re,pathlib
p=pathlib.Path(sys.argv[1]); name=sys.argv[2]; port=sys.argv[3]; t=p.read_text()
pat=r'(?m)^([ \t]*)map\s+\$ssl_preread_server_name\s+\$kit_upstream\s*\{[^\n]*\n([\s\S]*?)^[ \t]*\}'
matches=list(re.finditer(pat,t))
if len(matches)!=1: sys.exit('Не найден единственный map KIT, безопасная правка невозможна.')
m=matches[0]; block=m[2]; route=re.compile(r'(?m)^\s*'+re.escape(name)+r'\s+([^;]+);[^\n]*$')
r=list(route.finditer(block))
if r:
    if len(r)!=1 or r[0][1].strip()!=f'127.0.0.1:{port}': sys.exit('Домен уже направлен на другой upstream, не изменяем.')
else:
    pos=m.start(2); t=t[:pos]+m[1]+f'    {name} 127.0.0.1:{port};\n'+t[pos:]; p.write_text(t)
PY
    else
        listen_lines=$'listen 443 ssl;\n    listen [::]:443 ssl;'
        # Не требуем IPv6, если ядро отключило его полностью.
        grep -q . /proc/net/if_inet6 2>/dev/null || listen_lines='listen 443 ssl;'
    fi
    local http2_line='http2 on;'
    if [[ $(printf '%s\n' 1.25.1 "$ver" | sort -V | head -1) != 1.25.1 ]]; then
        listen_lines=${listen_lines// ssl/ ssl http2}; http2_line=''
    fi
    cat > "$cfg" <<EOF
# Managed by vline-vk-cdn-setup
server {
    $listen_lines
    $http2_line
    server_name $ORIGIN;
    ssl_certificate $cert/fullchain.pem;
    ssl_certificate_key $cert/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    large_client_header_buffers 8 16k;
    location $XPATH {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        add_header Cache-Control "no-store" always;
    }
    location / { default_type text/plain; return 200 "OK"; }
}
EOF
    nginx -t; systemctl reload nginx
    local answer
    answer=$(curl --noproxy '*' --silent --show-error --fail --max-time 10 --resolve "$ORIGIN:443:127.0.0.1" "https://$ORIGIN/") || die 'Локальная HTTPS-проверка не прошла.'
    [[ $answer == OK ]] || die 'Получен неожиданный ответ от HTTPS-источника.'
    TX=0; trap - EXIT INT TERM
    say "Nginx настроен. Резервная копия: $BACKUP"
    if [[ $layout == kit ]]; then say 'Внимание: повторный запуск 3X-UI KIT может перезаписать kit-stream.conf.'; fi
    # Хук перечитывает TLS-файлы после успешного обновления сертификата.
    local hook=/etc/letsencrypt/renewal-hooks/deploy/90-vline-nginx-reload
    mkdir -p "$(dirname "$hook")"
    if [[ ! -e $hook && ! -L $hook ]]; then
        printf '%s\n' '#!/bin/sh' 'nginx -t && systemctl reload nginx' > "$hook"; chmod 755 "$hook"
    else say "Существующий хук оставлен без изменений: $hook"; fi
    systemctl enable --now certbot.timer || say 'Не удалось включить certbot.timer. Проверьте автоматическое продление вручную.'
    inspect_inbound
    if [[ -n $(listen "$PORT") ]]; then
        probe "http://127.0.0.1:$PORT$XPATH/" || true
        probe "https://$ORIGIN$XPATH/" || true
    else say "Inbound ещё не запущен. Создайте его по инструкции ниже."; fi
    guide
    say 'Готова серверная часть Nginx. CDN и полноценный VPN требуют отдельной проверки.'
}

cdn_cert() {
    root_only
    command -v certbot >/dev/null && command -v dig >/dev/null || die 'Сначала установите certbot и dnsutils (или выполните подготовку сервера).'
    local d; d=$(ask 'Домен CDN для сертификата'); d=${d,,}; domain "$d" || die 'Некорректный домен.'
    say "Создайте TXT _acme-challenge.$d со значением, которое покажет Certbot."
    say "В другом SSH-окне проверьте: dig @1.1.1.1 +short TXT _acme-challenge.$d"
    say 'Нажимайте Enter в Certbot только после появления нового TXT. CNAME CDN не удаляйте.'
    certbot certonly --manual --preferred-challenges dns --cert-name "$d" -d "$d"
    say "Сертификат: /etc/letsencrypt/live/$d/fullchain.pem"
    say "Приватный ключ: /etc/letsencrypt/live/$d/privkey.pem"
    say 'Загрузите оба файла в VK Cloud и назначьте сертификат ресурсу. Ключ не публикуйте. Продление ручное.'
}

check_all() {
    inputs
    command -v curl >/dev/null && command -v dig >/dev/null || die 'Установите curl и dnsutils.'
    say 'DNS источника:'; dig +short A "$ORIGIN"
    say 'CNAME CDN:'; dig +short CNAME "$CDN"
    if command -v python3 >/dev/null; then inspect_inbound; fi
    probe "http://127.0.0.1:$PORT$XPATH/" || true
    probe "https://$ORIGIN/" || true
    probe "https://$ORIGIN$XPATH/" || true
    probe "https://$CDN/" || true
    probe "https://$CDN$XPATH/" || true
    local i code success=0
    say 'Пять отдельных HTTPS-подключений к CDN:'
    for i in {1..5}; do
        code=$(curl -sS --connect-timeout 5 --max-time 8 -o /dev/null -w '%{http_code}' "https://$CDN/") || true
        printf '%s: HTTP %s\n' "$i" "${code:-000}"
        if [[ $code == 200 ]]; then success=$((success+1)); fi
    done
    say "Успешные HTTP 200: $success из 5. Это проверка HTTPS, не самого VPN."
}

case "${1:-}" in
    --setup) prepare;;
    --guide) inputs; guide;;
    --check) check_all;;
    --cdn-cert) cdn_cert;;
    --help|-h) echo 'bash vk-cdn-setup.sh [--setup | --guide | --check | --cdn-cert]';;
    '')
        printf '\nVLINE SECURE / VK CDN\n1. Подготовить сервер\n2. Показать инструкцию для 3x-ui и VK Cloud\n3. Проверить подключение\n4. Выпустить сертификат CDN вручную (DNS)\n0. Выход\n'
        read -r -p 'Выберите пункт: ' choice
        case "$choice" in 1) prepare;; 2) inputs; guide;; 3) check_all;; 4) cdn_cert;; 0) exit 0;; *) die 'Неизвестный пункт.';; esac;;
    *) die 'Неизвестный аргумент. Используйте --help.';;
esac
