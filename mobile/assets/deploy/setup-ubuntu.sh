#!/bin/sh
set -eu
umask 077

mode=${1:---interactive}
case "$mode" in
    --interactive|--non-interactive) ;;
    *) echo '用法：sh setup-ubuntu.sh [--interactive|--non-interactive]' >&2; exit 2 ;;
esac

root="$HOME/.personal-blog-native"
for folder in "$root" \
    "$root/work" "$root/work/uploads" "$root/work/cache" "$root/work/cache/pip" "$root/work/tmp" \
    "$root/releases" "$root/releases/versions" \
    "$root/data" "$root/data/database" "$root/data/backups" "$root/data/backups/database" "$root/data/backups/systemd" \
    "$root/runtime" "$root/runtime/state" "$root/runtime/logs" \
    "$root/operations" "$root/operations/scripts" "$root/operations/systemd" "$root/operations/config"; do
    if [ -L "$folder" ]; then
        echo "部署目录不能是符号链接：$folder" >&2
        exit 1
    fi
    mkdir -p "$folder"
done
export TMPDIR="$root/work/tmp"

set --
command -v tar >/dev/null 2>&1 || set -- "$@" tar
command -v flock >/dev/null 2>&1 || set -- "$@" util-linux
[ -r /etc/ssl/certs/ca-certificates.crt ] || set -- "$@" ca-certificates
if ! command -v python3 >/dev/null 2>&1; then
    set -- "$@" python3 python3-venv
elif ! python3 -c 'import venv, ensurepip' >/dev/null 2>&1; then
    set -- "$@" python3-venv
fi

if [ "$#" -gt 0 ]; then
    echo "正在通过 Ubuntu APT 安装缺失依赖：$*"
    apt_install() {
        if [ "$(id -u)" -eq 0 ]; then
            apt-get "$@"
        elif [ "$mode" = --non-interactive ]; then
            sudo -n apt-get "$@"
        else
            sudo apt-get "$@"
        fi
    }

    if ! apt_install update || ! apt_install install -y --no-install-recommends "$@"; then
        printf '无法安装缺失的 Ubuntu 依赖。请让管理员运行 sudo apt-get update 和 sudo apt-get install %s，然后重试。\n' "$*" >&2
        exit 1
    fi
fi

python3 -c 'import sys, venv, ensurepip; sys.exit(sys.version_info < (3, 10))' ||
    { echo '博客需要 Python 3.10 或更新版本，并带有 venv 支持。' >&2; exit 1; }
command -v loginctl >/dev/null && command -v systemctl >/dev/null ||
    { echo '此 Ubuntu 服务器需要启用 systemd 用户服务。' >&2; exit 1; }

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ "$(loginctl show-user "$(id -u)" -p Linger --value)" != yes ]; then
    loginctl --no-ask-password enable-linger "$(id -u)" ||
        { echo '请让服务器管理员为当前 SSH 用户执行 sudo loginctl enable-linger <用户名>。' >&2; exit 1; }
fi
systemctl --user show-environment >/dev/null ||
    { echo '无法访问当前用户的 systemd 服务，请检查 SSH 会话配置后重试。' >&2; exit 1; }

copy=$(mktemp "$root/operations/scripts/.setup-ubuntu.XXXXXXXX")
cp "$0" "$copy"
mv "$copy" "$root/operations/scripts/setup-ubuntu.sh"
echo "Ubuntu 环境已就绪。博客目录：$root"
