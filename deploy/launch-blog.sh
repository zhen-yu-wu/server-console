#!/bin/sh
set -eu
umask 077

root="$HOME/.personal-blog-native"
exec >> "$root/runtime/logs/blog.log" 2>&1
IFS= read -r release < "$root/runtime/state/current"
IFS= read -r port < "$release/port"
BLOG_DATA_DIR="$root/data/database"
if [ -f "$root/data/blog.sqlite3" ] && [ ! -f "$BLOG_DATA_DIR/blog.sqlite3" ]; then
    BLOG_DATA_DIR="$root/data"
fi
export BLOG_DATA_DIR
export BLOG_PUBLIC_ONLY=1
if [ -f "$release/admin-http-host" ]; then
    IFS= read -r BLOG_ADMIN_HTTP_HOST < "$release/admin-http-host"
    export BLOG_ADMIN_HTTP_HOST
fi
if [ -f "$root/operations/config/admin-https-host" ]; then
    IFS= read -r BLOG_ADMIN_HTTPS_HOST < "$root/operations/config/admin-https-host" ||
        [ -n "${BLOG_ADMIN_HTTPS_HOST:-}" ]
    export BLOG_ADMIN_HTTPS_HOST
fi
export PYTHONDONTWRITEBYTECODE=1
export TMPDIR="$root/work/tmp"
cd "$release"
exec "$release/venv/bin/python" "$release/app.py" serve --host 0.0.0.0 --port "$port"
