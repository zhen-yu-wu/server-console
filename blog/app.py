import argparse
import hashlib
import json
import os
import re
import secrets
import sqlite3
import sys
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone
from functools import wraps
from getpass import getpass
from ipaddress import ip_address, ip_network
from pathlib import Path
from urllib.parse import urlsplit

from flask import (
    Flask, abort, flash, g, jsonify, redirect, render_template, request, session, url_for,
)
from flask.sessions import SecureCookieSessionInterface
from markdown_it import MarkdownIt
from markupsafe import Markup
from waitress import serve
from werkzeug.security import check_password_hash, generate_password_hash


ROOT = Path(__file__).resolve().parent
MARKDOWN = MarkdownIt("commonmark", {"html": False, "breaks": True}).enable("table")
MARKDOWN_THEMES = {"github": "GitHub", "vue": "Vue", "pixyll": "Pixyll"}
PAGE_SIZE = 8
LOGIN_WINDOW = 15 * 60
LOGIN_LIMIT = 10
LOGIN_TOTAL_LIMIT = 40
LOGIN_BODY_LIMIT = 64 * 1024
SESSION_TOKEN = re.compile(r'[A-Za-z0-9_-]{43}')
API_PREFIX = "/api/v1"
API_SESSION_LIFETIME = 12 * 60 * 60
CATEGORY_TONES = (
    "teal", "violet", "amber", "blue", "rose", "green",
    "rust", "indigo", "plum", "olive", "slate", "cyan",
)
SCHEMA = """
CREATE TABLE IF NOT EXISTS settings (
    name TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS admin (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    username TEXT NOT NULL,
    password_hash TEXT NOT NULL,
    session_version TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS posts (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    category TEXT NOT NULL,
    summary TEXT NOT NULL,
    body TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    published_at INTEGER,
    visibility TEXT NOT NULL DEFAULT 'public' CHECK (visibility IN ('public', 'private')),
    private_published_at INTEGER,
    deleted_at INTEGER,
    markdown_theme TEXT NOT NULL DEFAULT 'github' CHECK (markdown_theme IN ('github', 'vue', 'pixyll'))
);
CREATE INDEX IF NOT EXISTS posts_public ON posts(published_at DESC, id DESC);
CREATE TABLE IF NOT EXISTS category_colors (
    id INTEGER PRIMARY KEY,
    category TEXT NOT NULL UNIQUE
);
CREATE TABLE IF NOT EXISTS login_attempts (
    client TEXT PRIMARY KEY,
    expires_at INTEGER NOT NULL,
    attempts INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS web_sessions (
    token_hash TEXT PRIMARY KEY,
    admin_version TEXT NOT NULL,
    expires_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS api_sessions (
    token_hash TEXT PRIMARY KEY,
    admin_version TEXT NOT NULL,
    expires_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS api_creations (
    request_id TEXT PRIMARY KEY,
    post_id INTEGER NOT NULL REFERENCES posts(id)
);
"""


def create_app(config=None):
    app = Flask(__name__)
    app.config.from_mapping(
        DATABASE=Path(os.environ.get("BLOG_DATA_DIR", ROOT / "data")) / "blog.sqlite3",
        BLOG_NAME=os.environ.get("BLOG_NAME", "博客"),
        BLOG_DESCRIPTION=os.environ.get("BLOG_DESCRIPTION", "个人文章与随笔。"),
        SESSION_COOKIE_NAME="mountain_blog",
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_PATH="/",
        TRUST_PRIVATE_TLS_PROXY=os.environ.get("BLOG_HTTPS") == "1",
        SESSION_COOKIE_SAMESITE="Lax",
        SESSION_COOKIE_SECURE=os.environ.get("BLOG_HTTPS") == "1" or bool(os.environ.get("BLOG_ADMIN_HTTPS_HOST")),
        PERMANENT_SESSION_LIFETIME=timedelta(hours=12),
        SESSION_REFRESH_EACH_REQUEST=False,
        MAX_CONTENT_LENGTH=2 * 1024 * 1024,
        MAX_FORM_MEMORY_SIZE=2 * 1024 * 1024,
        PROXY_CLIENT_HEADER=os.environ.get("BLOG_PROXY_CLIENT_HEADER") == "1",
        PUBLIC_ONLY=os.environ.get("BLOG_PUBLIC_ONLY") == "1",
        ADMIN_HTTPS_HOST=os.environ.get("BLOG_ADMIN_HTTPS_HOST", ""),
        ADMIN_HTTP_HOST=os.environ.get("BLOG_ADMIN_HTTP_HOST", ""),
    )
    if config:
        app.config.update(config)

    database = Path(app.config["DATABASE"])
    database.parent.mkdir(parents=True, exist_ok=True)

    def connect():
        db = sqlite3.connect(database, timeout=10)
        db.row_factory = sqlite3.Row
        return db

    with closing(connect()) as db, db:
        db.execute("PRAGMA journal_mode = WAL")
        db.executescript(SCHEMA)
        db.execute("BEGIN IMMEDIATE")
        columns = {row["name"] for row in db.execute("PRAGMA table_info(posts)")}
        if "visibility" not in columns:
            db.execute("ALTER TABLE posts ADD COLUMN visibility TEXT NOT NULL DEFAULT 'public' CHECK (visibility IN ('public', 'private'))")
        if "private_published_at" not in columns:
            db.execute("ALTER TABLE posts ADD COLUMN private_published_at INTEGER")
        if "deleted_at" not in columns:
            db.execute("ALTER TABLE posts ADD COLUMN deleted_at INTEGER")
        if "markdown_theme" not in columns:
            db.execute("ALTER TABLE posts ADD COLUMN markdown_theme TEXT NOT NULL DEFAULT 'github' CHECK (markdown_theme IN ('github', 'vue', 'pixyll'))")
        db.execute(
            """INSERT OR IGNORE INTO category_colors (category)
               SELECT category FROM posts WHERE deleted_at IS NULL GROUP BY category ORDER BY min(id)"""
        )
        db.execute(
            "INSERT OR IGNORE INTO settings VALUES ('session_key', ?)",
            (secrets.token_hex(32),),
        )
        app.secret_key = db.execute(
            "SELECT value FROM settings WHERE name = 'session_key'"
        ).fetchone()["value"]

    def get_db():
        if "db" not in g:
            g.db = connect()
        return g.db

    @app.teardown_appcontext
    def close_db(_error):
        db = g.pop("db", None)
        if db is not None:
            db.close()

    @app.template_filter("date")
    def format_date(timestamp):
        return datetime.fromtimestamp(timestamp, timezone(timedelta(hours=8))).strftime("%Y.%m.%d")

    @app.template_filter("category_tone")
    def category_tone(category):
        if "category_colors" not in g:
            g.category_colors = {
                row["category"]: CATEGORY_TONES[(row["id"] - 1) % len(CATEGORY_TONES)]
                for row in get_db().execute("SELECT id, category FROM category_colors")
            }
        return g.category_colors.get(category, "slate")

    def csrf_token():
        if "_csrf" not in session:
            session["_csrf"] = secrets.token_urlsafe(32)
        return session["_csrf"]

    app.jinja_env.globals["csrf_token"] = csrf_token

    def request_host():
        try:
            return urlsplit(f"//{request.host}").hostname
        except ValueError:
            return None

    def parse_ip(value):
        try:
            address = ip_address(value)
        except ValueError:
            return None
        return getattr(address, "ipv4_mapped", None) or address

    def trusted_tls_proxy():
        peer = parse_ip(request.remote_addr)
        if peer is None or request.headers.get("X-Forwarded-Proto") != "https":
            return False
        host = app.config["ADMIN_HTTPS_HOST"].lower()
        if peer.is_loopback and host and request_host() == host:
            return True
        # The optional Caddy deployment only exposes the TLS proxy publicly.
        return (
            not app.config["PUBLIC_ONLY"]
            and app.config["TRUST_PRIVATE_TLS_PROXY"]
            and peer.is_private
        )

    def secure_admin_request():
        return request.is_secure or trusted_tls_proxy()

    def local_admin_request():
        peer = parse_ip(request.remote_addr)
        return (
            not app.config["PUBLIC_ONLY"]
            and peer is not None
            and peer.is_loopback
            and request_host() in ("localhost", "127.0.0.1", "::1")
        )

    def http_admin_request():
        host = app.config["ADMIN_HTTP_HOST"].lower()
        return bool(host) and request_host() == host and not secure_admin_request()

    class BlogSessionInterface(SecureCookieSessionInterface):
        def get_signing_serializer(self, flask_app):
            serializer = super().get_signing_serializer(flask_app)
            if serializer is not None and http_admin_request():
                serializer.salt += b"-http"
            return serializer

        def get_cookie_name(self, flask_app):
            name = super().get_cookie_name(flask_app)
            if secure_admin_request():
                return "__Host-" + name
            return name + "_http" if http_admin_request() else name

        def get_cookie_secure(self, flask_app):
            return not http_admin_request() and (
                secure_admin_request() or super().get_cookie_secure(flask_app)
            )

    app.session_interface = BlogSessionInterface()

    def web_admin_available():
        return secure_admin_request() or http_admin_request() or local_admin_request()

    @app.before_request
    def check_csrf():
        if request.path.startswith(("/admin", API_PREFIX + "/admin")) and not web_admin_available():
            abort(404)
        if request.endpoint in ("login", "api_login") and request.method == "POST":
            request.max_content_length = LOGIN_BODY_LIMIT
        if request.method == "POST" and not request.path.startswith(API_PREFIX + "/"):
            expected = session.get("_csrf")
            supplied = request.form.get("csrf_token", "")
            if not expected or not secrets.compare_digest(expected.encode(), supplied.encode()):
                abort(400, "表单已失效，请刷新页面后重试。")

    @app.after_request
    def response_headers(response):
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; img-src 'self' https:; object-src 'none'; "
            "base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
        )
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
        if response.status_code == 429:
            response.headers["Retry-After"] = str(LOGIN_WINDOW)
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
        if request.path.startswith(API_PREFIX + "/posts"):
            response.headers["Access-Control-Allow-Origin"] = "*"
            response.headers["Access-Control-Allow-Methods"] = "GET, OPTIONS"
        if request.path.startswith(("/admin", API_PREFIX + "/admin")):
            response.headers["Cache-Control"] = "no-store"
            response.headers["X-Robots-Tag"] = "noindex"
        elif request.endpoint in ("home", "article", "api_feed", "api_article"):
            response.headers["Cache-Control"] = "no-store"
            if request.endpoint in ("home", "article") and current_admin():
                response.headers["Cache-Control"] = "private, no-store"
                response.headers["X-Robots-Tag"] = "noindex"
        return response

    def session_digest(token, kind):
        protocol = "https" if secure_admin_request() else "http"
        return hashlib.sha256(f"{kind}:{protocol}:{token}".encode()).hexdigest()

    def current_admin():
        if "signed_in_admin" not in g:
            g.signed_in_admin = None
            token = session.get("web_token")
            if web_admin_available() and isinstance(token, str) and SESSION_TOKEN.fullmatch(token):
                g.signed_in_admin = get_db().execute(
                    """SELECT a.* FROM web_sessions AS s JOIN admin AS a
                       ON a.session_version = s.admin_version
                       WHERE s.token_hash = ? AND s.expires_at > ?""",
                    (session_digest(token, "web"), int(time.time())),
                ).fetchone()
            if g.signed_in_admin is None and (token or session.get("admin_version")):
                session.clear()
        return g.signed_in_admin

    def admin_required(view):
        @wraps(view)
        def guarded(*args, **kwargs):
            if not current_admin():
                return redirect(url_for("login"))
            return view(*args, **kwargs)
        return guarded

    def blog_details():
        if "blog_details" not in g:
            overrides = dict(get_db().execute(
                "SELECT name, value FROM settings WHERE name IN ('blog_name', 'blog_description')"
            ).fetchall())
            g.blog_details = {
                "blog_name": overrides.get("blog_name", app.config["BLOG_NAME"]),
                "blog_description": overrides.get("blog_description", app.config["BLOG_DESCRIPTION"]),
            }
        return g.blog_details

    @app.context_processor
    def web_admin_context():
        available = web_admin_available()
        return {
            **blog_details(),
            "markdown_themes": MARKDOWN_THEMES,
            "web_admin_available": available,
            "web_admin_signed_in": available and current_admin() is not None,
        }

    def public_posts(category, page, include_private=False):
        db = get_db()
        visibility = "(visibility = 'public' AND published_at IS NOT NULL)"
        if include_private:
            visibility += " OR (visibility = 'private' AND private_published_at IS NOT NULL)"
        where = f"WHERE deleted_at IS NULL AND ({visibility})"
        categories = db.execute(
            f"SELECT DISTINCT category FROM posts {where} ORDER BY category"
        ).fetchall()
        params = ()
        if category:
            where += " AND category = ?"
            params = (category,)
        total = db.execute(f"SELECT count(*) FROM posts {where}", params).fetchone()[0]
        pages = max(1, (total + PAGE_SIZE - 1) // PAGE_SIZE)
        page = min(page, pages)
        posts = db.execute(
            f"""SELECT id, title, category, summary, visibility, markdown_theme,
                       CASE visibility WHEN 'private' THEN private_published_at ELSE published_at END AS published_at
                FROM posts {where}
                ORDER BY published_at DESC, id DESC LIMIT ? OFFSET ?""",
            (*params, PAGE_SIZE, (page - 1) * PAGE_SIZE),
        ).fetchall()
        return posts, categories, page, pages

    @app.get("/")
    def home():
        category = request.args.get("category", "")[:30]
        page = max(1, request.args.get("page", 1, type=int))
        posts, categories, actual_page, pages = public_posts(category, page, include_private=current_admin() is not None)
        if actual_page != page:
            abort(404, "没有这一页文章。")
        return render_template("home.html", posts=posts, categories=categories, category=category,
                               page=page, pages=pages)

    def read_post(post_id, public=False):
        if post_id > 2**63 - 1:
            return None
        query = "SELECT * FROM posts WHERE id = ? AND deleted_at IS NULL"
        if public:
            query += " AND visibility = 'public' AND published_at IS NOT NULL"
        row = get_db().execute(query, (post_id,)).fetchone()
        if row is None:
            return None
        post = dict(row)
        post.pop("deleted_at", None)
        private_published_at = post.pop("private_published_at")
        if post["visibility"] == "private":
            post["published_at"] = private_published_at
        return post

    @app.get("/posts/<int:post_id>")
    def article(post_id):
        post = read_post(post_id, public=current_admin() is None)
        if post is None or post["published_at"] is None:
            abort(404, "这篇文章可能已移走或尚未发布。")
        return render_template("article.html", post=post, body=Markup(MARKDOWN.render(post["body"])))

    def get_admin():
        return get_db().execute("SELECT * FROM admin WHERE id = 1").fetchone()

    def login_client():
        peer = parse_ip(request.remote_addr)
        if app.config["PROXY_CLIENT_HEADER"] and trusted_tls_proxy():
            peer = parse_ip(request.headers.get("X-Blog-Client-IP")) or peer
        if peer is not None and peer.version == 6:
            return str(ip_network((peer, 64), strict=False))
        return str(peer) if peer is not None else "unknown"

    def verify_admin(admin, username, password):
        db = get_db()
        client = "ip:" + login_client()
        total = "administrator"
        now = int(time.time())
        with db:
            db.execute("BEGIN IMMEDIATE")
            db.execute("DELETE FROM login_attempts WHERE expires_at <= ?", (now,))
            counts = dict(db.execute(
                "SELECT client, attempts FROM login_attempts WHERE client IN (?, ?)",
                (client, total),
            ).fetchall())
            if counts.get(client, 0) >= LOGIN_LIMIT or counts.get(total, 0) >= LOGIN_TOTAL_LIMIT:
                return "尝试过多，请稍后再试。", 429
            db.executemany(
                """INSERT INTO login_attempts VALUES (?, ?, 1)
                   ON CONFLICT(client) DO UPDATE SET attempts = attempts + 1""",
                ((client, now + LOGIN_WINDOW), (total, now + LOGIN_WINDOW)),
            )

        username = username.strip()
        if check_password_hash(admin["password_hash"], password):
            if secrets.compare_digest(admin["username"].encode(), username.encode()):
                with db:
                    db.execute("DELETE FROM login_attempts WHERE client = ?", (client,))
                    db.execute(
                        "UPDATE login_attempts SET attempts = max(0, attempts - 1) WHERE client = ?",
                        (total,),
                    )
                return None, 200
        return "用户名或密码不正确。", 401

    @app.route("/admin/login", methods=["GET", "POST"])
    def login():
        if current_admin():
            return redirect(url_for("dashboard"))
        admin = get_admin()
        if request.method == "GET" or admin is None:
            return render_template("login.html", ready=admin is not None, insecure=http_admin_request())
        username = request.form.get("username", "")
        error, status = verify_admin(admin, username, request.form.get("password", ""))
        if error:
            return render_template(
                "login.html", ready=True, error=error, username=username[:64], insecure=http_admin_request(),
            ), status
        session.clear()
        session.permanent = True
        token = secrets.token_urlsafe(32)
        now = int(time.time())
        db = get_db()
        with db:
            db.execute("DELETE FROM web_sessions WHERE expires_at <= ?", (now,))
            db.execute(
                "INSERT INTO web_sessions VALUES (?, ?, ?)",
                (session_digest(token, "web"), admin["session_version"], now + API_SESSION_LIFETIME),
            )
        session["web_token"] = token
        return redirect(url_for("dashboard"), code=303)

    @app.post("/admin/logout")
    def logout():
        token = session.get("web_token")
        if isinstance(token, str) and SESSION_TOKEN.fullmatch(token):
            db = get_db()
            with db:
                db.execute("DELETE FROM web_sessions WHERE token_hash = ?", (session_digest(token, "web"),))
        session.clear()
        return redirect(url_for("home"), code=303)

    def managed_posts():
        return get_db().execute(
            """SELECT id, title, category, updated_at, visibility, markdown_theme,
                      CASE visibility WHEN 'private' THEN private_published_at ELSE published_at END AS published_at
               FROM posts WHERE deleted_at IS NULL
               ORDER BY updated_at DESC, id DESC"""
        ).fetchall()
    @app.get("/admin")
    @admin_required
    def dashboard():
        status = request.args.get("status", "")
        if status not in ("draft", "published"):
            status = ""
        posts = managed_posts()
        if status:
            posts = [post for post in posts if (post["published_at"] is not None) == (status == "published")]
        return render_template("dashboard.html", posts=posts, status=status)

    @app.route("/admin/site", methods=["GET", "POST"])
    @admin_required
    def site_settings():
        if request.method == "GET":
            return render_template("site_settings.html", values=blog_details())
        values = {key: request.form.get(key, "").strip() for key in ("blog_name", "blog_description")}
        if not values["blog_name"] or len(values["blog_name"]) > 60 or len(values["blog_description"]) > 240:
            return render_template(
                "site_settings.html", values=values, error="请填写 1～60 字的博客名称，简介最多 240 字。"
            ), 400
        db = get_db()
        with db:
            db.executemany(
                "INSERT INTO settings (name, value) VALUES (?, ?) ON CONFLICT(name) DO UPDATE SET value = excluded.value",
                values.items(),
            )
        flash("站点信息已保存。")
        return redirect(url_for("site_settings"), code=303)

    @app.route("/admin/new", methods=["GET", "POST"])
    @app.route("/admin/posts/<int:post_id>", methods=["GET", "POST"])
    @admin_required
    def editor(post_id=None):
        post = read_post(post_id) if post_id is not None else None
        if post_id is not None and post is None:
            abort(404, "找不到这篇文章。")

        if request.method == "GET":
            return render_template("editor.html", post=post, values=post or {})

        values, error = post_fields(request.form)
        action = request.form.get("action")
        if error:
            return render_template("editor.html", post=post, values=values, error=error), 400
        post_id = save_post(post_id, values, action)
        if action == "publish":
            saved_post = read_post(post_id)
            if saved_post is None:
                abort(404, "找不到这篇文章。")
            flash("私密文章已保存。" if saved_post["visibility"] == "private" else "文章已发布。")
        else:
            flash("草稿已保存。")
        return redirect(url_for("editor", post_id=post_id), code=303)

    @app.post("/admin/posts/<int:post_id>/delete")
    @admin_required
    def delete_article(post_id):
        delete_post(post_id)
        flash("文章已删除。")
        return redirect(url_for("dashboard"), code=303)

    @app.post("/admin/preview")
    @admin_required
    def preview():
        body = request.form.get("body", "")
        if len(body) > 100000:
            abort(413)
        return MARKDOWN.render(body)

    def post_fields(data):
        values = {}
        for field in ("title", "category", "summary", "body"):
            value = data.get(field, "")
            if not isinstance(value, str):
                return values, "文章内容格式有误。"
            values[field] = value.strip()
        values["category"] = values["category"] or "随笔"
        if "visibility" in data:
            visibility = data["visibility"]
            if visibility not in ("public", "private"):
                return values, "请选择有效的文章可见范围。"
            values["visibility"] = visibility
        if "markdown_theme" in data:
            theme = data["markdown_theme"]
            if not isinstance(theme, str) or theme not in MARKDOWN_THEMES:
                return values, "请选择有效的 Markdown 主题。"
            values["markdown_theme"] = theme
        action = data.get("action")
        if action not in ("draft", "publish"):
            return values, "请选择保存方式。"
        if not values["title"]:
            return values, "请输入标题。"
        if any(len(values[field]) > limit for field, limit in
               (("title", 120), ("category", 30), ("summary", 240), ("body", 100000))):
            return values, "请检查标题、分类、摘要和正文的字数。"
        if action == "publish" and not values["body"]:
            return values, "发布前请填写正文。"
        return values, None

    def save_post(post_id, values, action, request_id=None):
        db = get_db()
        now = int(time.time())
        fields = tuple(values[field] for field in ("title", "category", "summary", "body"))
        with db:
            db.execute("BEGIN IMMEDIATE")
            if request_id is not None:
                prior = db.execute(
                    "SELECT post_id FROM api_creations WHERE request_id = ?", (request_id,),
                ).fetchone()
                if prior is not None:
                    post_id = prior["post_id"]
            previous = read_post(post_id) if post_id is not None else None
            if post_id is not None and previous is None:
                abort(404, "找不到这篇文章。")
            visibility = values.get("visibility", previous["visibility"] if previous else "public")
            theme = values.get("markdown_theme", previous["markdown_theme"] if previous else "github")
            live_at = ((previous["published_at"] if previous else None) or now) if action == "publish" else None
            # Keep the public timestamp empty for private posts, including during older reads.
            public_at = live_at if visibility == "public" else None
            private_at = live_at if visibility == "private" else None
            if post_id is None:
                new = db.execute(
                    """INSERT INTO posts (title, category, summary, body, created_at, updated_at,
                                          visibility, published_at, private_published_at, markdown_theme)
                       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                    (*fields, now, now, visibility, public_at, private_at, theme),
                )
                post_id = new.lastrowid
                if request_id is not None:
                    db.execute("INSERT INTO api_creations VALUES (?, ?)", (request_id, post_id))
            else:
                db.execute(
                    """UPDATE posts SET title = ?, category = ?, summary = ?, body = ?, updated_at = ?,
                       visibility = ?, published_at = ?, private_published_at = ?, markdown_theme = ? WHERE id = ?""",
                    (*fields, now, visibility, public_at, private_at, theme, post_id),
                )
            db.execute(
                "INSERT OR IGNORE INTO category_colors (category) VALUES (?)",
                (values["category"],),
            )
        return post_id

    def delete_post(post_id):
        if post_id > 2**63 - 1:
            abort(404)
        db = get_db()
        now = int(time.time())
        with db:
            db.execute("BEGIN IMMEDIATE")
            post = db.execute("SELECT id, deleted_at FROM posts WHERE id = ?", (post_id,)).fetchone()
            if post is None:
                abort(404)
            if post["deleted_at"] is None:
                # Reserve the original ID and request mapping so old links or
                # delayed retries cannot refer to a newly created article.
                db.execute(
                    """UPDATE posts SET title = '', category = '', summary = '', body = '',
                       published_at = NULL, private_published_at = NULL, visibility = 'private',
                       updated_at = ?, deleted_at = ? WHERE id = ?""",
                    (now, now, post_id),
                )

    def api_payload():
        data = request.get_json(silent=True)
        return data if isinstance(data, dict) else {}

    def api_admin_required(view):
        @wraps(view)
        def guarded(*args, **kwargs):
            scheme, _, token = request.headers.get("Authorization", "").partition(" ")
            if scheme.lower() == "bearer" and SESSION_TOKEN.fullmatch(token):
                digest = session_digest(token, "api")
                found = get_db().execute(
                    """SELECT 1 FROM api_sessions AS s JOIN admin AS a
                       ON a.session_version = s.admin_version
                       WHERE s.token_hash = ? AND s.expires_at > ?""",
                    (digest, int(time.time())),
                ).fetchone()
                if found:
                    g.api_token_hash = digest
                    return view(*args, **kwargs)
            return jsonify(error="请重新登录管理员账号。"), 401
        return guarded

    @app.get(API_PREFIX + "/posts")
    def api_feed():
        category = request.args.get("category", "")[:30]
        page = max(1, request.args.get("page", 1, type=int))
        posts, categories, page, pages = public_posts(category, page)
        details = blog_details()
        return jsonify(api="mountain-blog-v1", name=details["blog_name"],
                       description=details["blog_description"],
                       posts=[dict(post, category_tone=category_tone(post["category"])) for post in posts],
                       categories=[item["category"] for item in categories], page=page, pages=pages)

    @app.get(API_PREFIX + "/posts/<int:post_id>")
    def api_article(post_id):
        post = read_post(post_id, public=True)
        if post is None:
            return jsonify(error="这篇文章尚未发布或已撤回。"), 404
        return jsonify(article_payload(post))

    def article_payload(post):
        details = dict(post)
        details["category_tone"] = category_tone(post["category"])
        details["markdown"] = details.pop("body")
        details["html"] = MARKDOWN.render(details["markdown"])
        return details

    @app.post(API_PREFIX + "/admin/login")
    def api_login():
        admin = get_admin()
        if admin is None:
            return jsonify(error="请先在博客服务器上初始化管理员账号。", code="admin_missing"), 503
        data = api_payload()
        username, password = data.get("username"), data.get("password")
        if not isinstance(username, str) or not isinstance(password, str):
            return jsonify(error="请填写管理员账号和密码。"), 400
        error, status = verify_admin(admin, username, password)
        if error:
            return jsonify(error=error), status
        token = secrets.token_urlsafe(32)
        now = int(time.time())
        db = get_db()
        with db:
            db.execute("DELETE FROM api_sessions WHERE expires_at <= ?", (now,))
            db.execute("INSERT INTO api_sessions VALUES (?, ?, ?)",
                       (session_digest(token, "api"), admin["session_version"],
                        now + API_SESSION_LIFETIME))
        return jsonify(token=token, username=admin["username"])

    @app.post(API_PREFIX + "/admin/logout")
    @api_admin_required
    def api_logout():
        db = get_db()
        with db:
            db.execute("DELETE FROM api_sessions WHERE token_hash = ?", (g.api_token_hash,))
        return "", 204

    @app.get(API_PREFIX + "/admin/posts")
    @api_admin_required
    def api_manage():
        return jsonify(posts=[dict(post) for post in managed_posts()])

    @app.get(API_PREFIX + "/admin/posts/<int:post_id>/read")
    @api_admin_required
    def api_read_admin_post(post_id):
        post = read_post(post_id)
        if post is None or post["published_at"] is None:
            abort(404)
        return jsonify(article_payload(post))

    @app.post(API_PREFIX + "/admin/posts/<int:post_id>/delete")
    @api_admin_required
    def api_delete_article(post_id):
        delete_post(post_id)
        return "", 204

    @app.post(API_PREFIX + "/admin/private-posts", defaults={"private_write": True})
    @app.post(API_PREFIX + "/admin/private-posts/<int:post_id>", defaults={"private_write": True})
    @app.post(API_PREFIX + "/admin/posts")
    @app.route(API_PREFIX + "/admin/posts/<int:post_id>", methods=["GET", "POST"])
    @api_admin_required
    def api_editor(post_id=None, private_write=False):
        post = read_post(post_id) if post_id is not None else None
        if post_id is not None and post is None:
            return jsonify(error="找不到这篇文章。"), 404
        if request.method == "GET":
            return jsonify(dict(post))
        data = api_payload()
        if private_write:
            data["visibility"] = "private"
        values, error = post_fields(data)
        if error:
            return jsonify(error=error), 400
        request_id = data.get("request_id") if post_id is None else None
        if request_id is not None and (
            not isinstance(request_id, str)
            or re.fullmatch(r"[a-zA-Z0-9_-]{20,64}", request_id) is None
        ):
            return jsonify(error="文章保存标识无效。"), 400
        saved = save_post(post_id, values, data["action"], request_id)
        saved_post = read_post(saved)
        if saved_post is None:
            return jsonify(error="找不到这篇文章。"), 404
        return jsonify(saved_post), 201 if post_id is None else 200

    @app.errorhandler(400)
    @app.errorhandler(404)
    @app.errorhandler(413)
    def error_page(error):
        messages = {400: ("请求有误", "请刷新页面后重试。"),
                    404: ("页面没有找到", "可以返回首页继续阅读。"),
                    413: ("内容过长", "请缩短内容后重试。")}
        title, message = messages[error.code]
        if request.path.startswith(API_PREFIX + "/"):
            return jsonify(error=title), error.code
        return render_template("error.html", title=title, message=message), error.code

    return app


def store_admin(database, username, password, create_only=False, reset_only=False):
    username = username.strip()
    if not 1 <= len(username) <= 64:
        raise SystemExit("用户名长度需为 1–64 个字符。")
    if len(password) < 6:
        raise SystemExit("密码至少需要 6 位。")
    password_hash = generate_password_hash(password)
    with closing(sqlite3.connect(database, timeout=10)) as db, db:
        if reset_only:
            db.execute("BEGIN IMMEDIATE")
            current = db.execute("SELECT username FROM admin WHERE id = 1").fetchone()
            if current is not None and current[0] != username:
                raise SystemExit("请输入已有的管理员账号，重置密码不会更改用户名。")
        if create_only:
            created = db.execute(
                "INSERT OR IGNORE INTO admin VALUES (1, ?, ?, ?)",
                (username, password_hash, secrets.token_hex(32)),
            )
            if created.rowcount != 1:
                raise SystemExit("管理员已存在，请使用原账号登录。")
            return
        db.execute(
            """INSERT INTO admin VALUES (1, ?, ?, ?)
               ON CONFLICT(id) DO UPDATE SET username = excluded.username,
               password_hash = excluded.password_hash, session_version = excluded.session_version""",
            (username, password_hash, secrets.token_hex(32)),
        )
        db.execute("DELETE FROM login_attempts")
        db.execute("DELETE FROM api_sessions")
        db.execute("DELETE FROM web_sessions")
    print("管理员账户已保存，可以访问 /admin 登录。")


def set_admin(database, username):
    password = getpass("管理员密码（至少 6 位）: ")
    if password != getpass("再次输入密码: "):
        raise SystemExit("两次输入的密码不同。")
    store_admin(database, username, password)


def main():
    parser = argparse.ArgumentParser(description="个人博客")
    subcommands = parser.add_subparsers(dest="command", required=True)
    server = subcommands.add_parser("serve", help="运行网站")
    server.add_argument("--host", default="127.0.0.1")
    server.add_argument("--port", type=int, default=8080)
    admin = subcommands.add_parser("admin", help="创建或重设管理员账号")
    admin.add_argument("username", nargs="?", default="admin")
    subcommands.add_parser("admin-init", help="从标准输入初始化管理员账号")
    subcommands.add_parser("admin-reset", help="从标准输入设置或重置管理员密码")
    args = parser.parse_args()
    app = create_app()
    if args.command == "admin":
        set_admin(app.config["DATABASE"], args.username)
    elif args.command in ("admin-init", "admin-reset"):
        try:
            payload = sys.stdin.buffer.read(app.config["MAX_CONTENT_LENGTH"] + 1)
            if len(payload) > app.config["MAX_CONTENT_LENGTH"]:
                raise ValueError()
            data = json.loads(payload)
            username, password = data["username"], data["password"]
            if not isinstance(username, str) or not isinstance(password, str):
                raise ValueError()
        except (ValueError, KeyError, TypeError):
            raise SystemExit("管理员账号数据无效。")
        store_admin(
            app.config["DATABASE"], username, password,
            create_only=args.command == "admin-init", reset_only=args.command == "admin-reset",
        )
    else:
        print(f"博客正在监听 http://{args.host}:{args.port}", flush=True)
        # Flask validates the physical peer and Host before honoring raw proxy headers.
        serve(
            app, host=args.host, port=args.port, max_request_body_size=2 * 1024 * 1024,
            clear_untrusted_proxy_headers=False,
        )


if __name__ == "__main__":
    main()
