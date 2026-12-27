#!/bin/sh
set -eu
umask 077

port=$1
http_admin_host=${3:-}
case "$port" in ''|*[!0-9]*) exit 2 ;; esac
[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || exit 2
root="$HOME/.personal-blog-native"
units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
service=server-console-blog.service
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

state="$root/runtime/state"
database="$root/data/database/blog.sqlite3"
if [ -f "$root/data/blog.sqlite3" ] && [ ! -f "$database" ]; then
    database="$root/data/blog.sqlite3"
fi
if [ ! -d "$state" ]; then
    echo '请先运行 setup-ubuntu.sh 初始化部署目录。' >&2
    exit 1
fi
export TMPDIR="$root/work/tmp"
export PIP_CACHE_DIR="$root/work/cache/pip"
export PYTHONDONTWRITEBYTECODE=1
exec 9>"$state/deploy.lock"
flock -n 9 || { echo '已有博客部署正在进行。' >&2; exit 1; }

activate() {
    printf '%s\n' "$1" > "$state/current.tmp"
    mv "$state/current.tmp" "$state/current"
}

previous=''
if [ -f "$state/current" ]; then
    IFS= read -r previous < "$state/current"
elif [ -f "$root/current" ]; then
    IFS= read -r previous < "$root/current"
fi
if [ -f "$state/current" ] || [ -f "$root/current" ]; then
    [ -n "$previous" ] && [ -f "$previous/app.py" ] && [ -f "$previous/port" ] ||
        { echo '无法识别上次部署的版本，已保留原服务。' >&2; exit 1; }
    if [ ! -f "$state/current" ]; then activate "$previous"; fi
fi

if [ -z "$previous" ] || ! grep -Fxq "$port" "$previous/port" ||
    ! systemctl --user is-active --quiet "$service"; then
    python3 - "$port" <<'PY'
import socket
import sys

with socket.socket() as sock:
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind(("0.0.0.0", int(sys.argv[1])))
    except OSError as error:
        sys.exit(f"无法监听端口 {sys.argv[1]}：{error}")
PY
fi

release=$(mktemp -d "$root/releases/versions/release.XXXXXXXX")
tar -xzf "$2" -C "$release"
if [ -n "$http_admin_host" ]; then
    printf '%s\n' "$http_admin_host" > "$release/admin-http-host"
fi
printf '%s\n' "$port" > "$release/port"

echo '正在创建 Python 虚拟环境并安装依赖。'
python3 -m venv "$release/venv"
"$release/venv/bin/python" -m pip --disable-pip-version-check --no-input install -r "$release/requirements.txt"

if [ -n "$previous" ]; then
    echo '正在备份博客数据库。'
    backup=$(mktemp "$root/data/backups/database/blog.XXXXXXXX")
    if python3 - "$database" "$backup" <<'PY'
import sqlite3
import sys
from contextlib import closing
from pathlib import Path

source_url = Path(sys.argv[1]).as_uri() + "?mode=ro"
with closing(sqlite3.connect(source_url, uri=True)) as source, closing(sqlite3.connect(sys.argv[2])) as target:
    source.backup(target)
PY
    then
        mv "$backup" "$backup.sqlite3"
    else
        rm -f "$backup"
        echo '数据库备份失败，已保留当前版本。' >&2
        exit 1
    fi
fi

cp "$release/launch-blog.sh" "$root/operations/scripts/launch-blog.sh.tmp"
mv "$root/operations/scripts/launch-blog.sh.tmp" "$root/operations/scripts/launch-blog.sh"
unit="$root/operations/systemd/$service"
cp "$release/$service" "$unit.tmp"
mv "$unit.tmp" "$unit"

legacy=''
entry="$units/$service"
legacy_unit() {
    if [ -L "$entry" ]; then
        [ "$(readlink -f "$entry")" = "$(readlink -f "$root/services/$service")" ]
    else
        grep -Fxq 'ExecStart=/bin/sh "%h/.personal-blog-native/launch.sh"' "$entry"
    fi
}
if [ -e "$entry" ] || [ -L "$entry" ]; then
    if [ "$(readlink -f "$entry")" != "$(readlink -f "$unit")" ]; then
        legacy_unit ||
            { echo '存在同名的自定义 systemd 服务，已停止以保留原配置。' >&2; exit 1; }
        legacy=$(mktemp "$root/data/backups/systemd/service.XXXXXXXX")
        mv "$entry" "$legacy"
    fi
fi
if ! systemctl --user link "$unit"; then
    if [ -n "$legacy" ]; then mv "$legacy" "$entry"; fi
    exit 1
fi
systemctl --user daemon-reload

wait_for_api() {
    python3 - "$port" <<'PY'
import json
import sys
import time
import urllib.request

url = f"http://127.0.0.1:{int(sys.argv[1])}/api/v1/posts"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
for _ in range(30):
    try:
        with opener.open(url, timeout=1) as response:
            if json.load(response).get("api") == "mountain-blog-v1":
                sys.exit(0)
    except (OSError, ValueError):
        pass
    time.sleep(0.5)
sys.exit("本机博客接口未就绪。")
PY
}

echo '正在启动博客并检查接口。'
activate "$release"
if systemctl --user restart "$service" &&
    wait_for_api &&
    systemctl --user is-active --quiet "$service" &&
    systemctl --user --force enable "$unit"; then
    exit 0
fi

if [ -f "$root/runtime/logs/blog.log" ]; then tail -n 30 "$root/runtime/logs/blog.log" >&2; fi
if [ -n "$previous" ]; then
    activate "$previous"
    systemctl --user restart "$service" || :
else
    systemctl --user stop "$service" || :
    rm -f "$state/current"
fi
exit 1
