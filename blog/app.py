import argparse
import calendar
import hashlib
import io
import json
import os
import re
import secrets
import sqlite3
import sys
import tempfile
import time
import zipfile
from contextlib import closing
from datetime import datetime, timedelta, timezone
from functools import lru_cache, wraps
from getpass import getpass
from ipaddress import ip_address, ip_network
from pathlib import Path
from urllib.parse import urlsplit

from flask import (
    Flask, abort, flash, g, jsonify, redirect, render_template, request, send_file, session, url_for,
)
from flask.sessions import SecureCookieSessionInterface
from markdown_it import MarkdownIt
from markupsafe import Markup
from PIL import Image, ImageOps
from waitress import serve
from werkzeug.datastructures import MultiDict
from werkzeug.security import check_password_hash, generate_password_hash


ROOT = Path(__file__).resolve().parent
MARKDOWN = MarkdownIt("commonmark", {"html": False, "breaks": True}).enable("table")
MOMENT_MD = MarkdownIt("commonmark", {"html": False, "breaks": True}).disable("image")
MARKDOWN_THEMES = {"github": "GitHub", "vue": "Blue Ice", "pixyll": "Shittori"}
PAGE_SIZE = 8
BLOG_TZ = timezone(timedelta(hours=8))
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
CREATE TABLE IF NOT EXISTS editor_backups (
    token TEXT PRIMARY KEY,
    post_id INTEGER REFERENCES posts(id),
    revision INTEGER NOT NULL,
    content TEXT NOT NULL,
    saved_at INTEGER NOT NULL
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
CREATE TABLE IF NOT EXISTS images (
    name TEXT PRIMARY KEY,
    data BLOB NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS milestones (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    day TEXT NOT NULL,
    title TEXT NOT NULL,
    note TEXT NOT NULL,
    private INTEGER NOT NULL CHECK (private IN (0, 1))
);
CREATE TABLE IF NOT EXISTS moments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    body TEXT NOT NULL,
    tag TEXT NOT NULL,
    private INTEGER NOT NULL,
    pinned INTEGER NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS moment_order ON moments(pinned, created_at, id);
CREATE TABLE IF NOT EXISTS moment_images (
    moment_id INTEGER NOT NULL REFERENCES moments(id),
    position INTEGER NOT NULL,
    name TEXT NOT NULL REFERENCES images(name),
    PRIMARY KEY (moment_id, position)
);
CREATE INDEX IF NOT EXISTS moment_photo ON moment_images(name, moment_id);
CREATE TABLE IF NOT EXISTS post_images (
    post_id INTEGER NOT NULL REFERENCES posts(id),
    name TEXT NOT NULL REFERENCES images(name),
    PRIMARY KEY (post_id, name)
);
CREATE INDEX IF NOT EXISTS image_posts ON post_images(name, post_id);
CREATE TABLE IF NOT EXISTS post_categories (
    post_id INTEGER NOT NULL REFERENCES posts(id),
    name TEXT NOT NULL,
    PRIMARY KEY (post_id, name)
);
CREATE INDEX IF NOT EXISTS category_posts ON post_categories(name, post_id);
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


IMAGE_LIMIT = 8 * 1024 * 1024
UPLOAD_LIMIT = IMAGE_LIMIT + 128 * 1024
MEDIA_PATH = re.compile(r"/media/([a-f0-9]{64}\.(?:jpg|png|webp))")


def normalize_image(stream):
    """Decode only supported still images and discard embedded metadata."""
    with Image.open(stream, formats=("JPEG", "PNG", "WEBP")) as source:
        if source.width * source.height > 20_000_000 or getattr(source, "is_animated", False):
            raise ValueError
        fmt = source.format
        source.load()
        image = ImageOps.exif_transpose(source)
        if image.mode in ("P", "PA") or "transparency" in image.info:
            image = image.convert("RGBA")
        if image.mode not in ("RGB", "RGBA", "L", "LA") or fmt == "JPEG":
            image = image.convert("RGB")
        image.thumbnail((3200, 3200), Image.Resampling.LANCZOS)
        image.info.clear()
        out = io.BytesIO()
        image.save(out, format=fmt, quality=90)
        data = out.getvalue()
        if len(data) > IMAGE_LIMIT:
            raise ValueError
        ext = {"JPEG": "jpg", "PNG": "png", "WEBP": "webp"}[fmt]
        return hashlib.sha256(data).hexdigest() + "." + ext, data


@lru_cache(maxsize=64)
def reading_minutes(markdown):
    """Estimate from rendered text, allowing extra time for pictures and code."""
    # Tenths of a second: 300 CJK characters or 200 words per minute.
    ticks = 0
    for block in MARKDOWN.parse(markdown):
        if block.type in ("fence", "code_block"):
            ticks += 30 * sum(bool(line.strip()) for line in block.content.splitlines())
        for token in block.children or ():
            if token.type == "image":
                ticks += 100
            elif token.type in ("text", "code_inline"):
                words, characters = re.subn(r"[\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]", " ", token.content)
                ticks += 2 * characters + 3 * len(re.findall(r"\w+", words))
    return max(1, (ticks + 599) // 600)


def article_images(markdown):
    if "/media/" not in markdown:
        return set()
    names = set()
    for block in MARKDOWN.parse(markdown):
        for token in block.children or ():
            if token.type == "image":
                match = MEDIA_PATH.fullmatch(token.attrGet("src") or "")
                if match:
                    names.add(match[1])
    return names


def split_date_query(query):
    """Extract one standalone publication date and keep the remaining search text."""
    for token in re.finditer(r"\S+", query):
        raw = token.group()
        if re.fullmatch(r"[0-9]{4}年(?:[0-9]{1,2}月(?:[0-9]{1,2}日?)?)?", raw):
            raw = raw.rstrip("年月日").replace("年", "-").replace("月", "-")
        if not re.fullmatch(r"[0-9]{4}(?:[-./][0-9]{1,2}){0,2}", raw):
            continue
        parts = [int(n) for n in re.split(r"[-./]", raw)]
        try:
            start = datetime(*(parts + [1] * (3 - len(parts))), tzinfo=BLOG_TZ)
        except ValueError:
            continue
        days = 1
        if len(parts) == 1:
            days = 366 if calendar.isleap(start.year) else 365
        elif len(parts) == 2:
            days = calendar.monthrange(start.year, start.month)[1]
        lower = int(start.timestamp())
        text = (query[:token.start()] + query[token.end():].lstrip()).strip()
        return text, (lower, lower + days * 86400)
    return query, None


DEFAULT_ABOUT = """我在这里写文章，也记录自己是怎样学会一件事的。

有些问题，第一次遇到时要翻很多资料才能解决。把走过的弯路、试过的方法和最后的答案写下来，下一次再碰到，就有迹可循。

文章留给值得展开的问题，动态用来记下随手的发现。偶尔翻一翻时间线，也能看见自己从哪里出发，又走到了哪里。"""


def category_names(text):
    return list(dict.fromkeys(part.strip() for part in re.split(r"[,，、]", text) if part.strip())) or ["随笔"]


def category_input(text):
    """Quote existing names so spaces survive editing."""
    if not text:
        return ""
    return "，".join('"' + name.replace('"', '""') + '"' if re.search(r'[\s"]', name) else name
                    for name in category_names(text))


def parse_category_input(text):
    # Stored labels remain comma-separated. Only editor input splits on spaces.
    parts = re.findall(r'"((?:[^",，、]|"")*)"|([^\s,，、]+)', text)
    names = [(quoted.replace('""', '"') or plain).strip() for quoted, plain in parts]
    return list(dict.fromkeys(name for name in names if name)) or ["随笔"]


def index_categories(db, post_id, text):
    # Keep the original text field usable by existing editors and API clients.
    names = category_names(text)
    db.execute("DELETE FROM post_categories WHERE post_id = ?", (post_id,))
    db.executemany("INSERT INTO post_categories VALUES (?, ?)", ((post_id, name) for name in names))
    db.executemany("INSERT OR IGNORE INTO category_colors(category) VALUES (?)", ((name,) for name in names))


def create_app(config=None):
    app = Flask(__name__)
    app.add_template_filter(reading_minutes, "reading_minutes")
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
        for row in db.execute(
            """SELECT id, category FROM posts WHERE deleted_at IS NULL
               AND NOT EXISTS (SELECT 1 FROM post_categories WHERE post_id = posts.id)
               ORDER BY id"""
        ).fetchall():
            index_categories(db, row["id"], row["category"])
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
        return datetime.fromtimestamp(timestamp, BLOG_TZ).strftime("%Y.%m.%d")

    app.add_template_filter(category_names, "categories")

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
        if request.endpoint == "upload_image":
            if not current_admin():
                abort(403)
            request.max_content_length = UPLOAD_LIMIT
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
        elif request.endpoint in ("home", "moments", "timeline", "about", "article", "api_feed", "api_article"):
            response.headers["Cache-Control"] = "no-store"
            if request.endpoint in ("home", "moments", "timeline", "about", "article") and current_admin():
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

    def public_posts(category, page, include_private=False, query="", include_body=False):
        db = get_db()
        visibility = "(visibility = 'public' AND published_at IS NOT NULL)"
        if include_private:
            visibility += " OR (visibility = 'private' AND private_published_at IS NOT NULL)"
        where = f"WHERE deleted_at IS NULL AND ({visibility})"
        categories = db.execute(
            f"""SELECT DISTINCT pc.name AS category FROM posts
                JOIN post_categories pc ON pc.post_id = posts.id {where} ORDER BY pc.name"""
        ).fetchall()
        params = ()
        if category:
            where += " AND id IN (SELECT post_id FROM post_categories WHERE name = ?)"
            params = (category,)
        query, publication_range = split_date_query(query)
        if publication_range:
            where += """ AND (CASE visibility WHEN 'private' THEN private_published_at
                              ELSE published_at END) BETWEEN ? AND ?"""
            lower, upper = publication_range
            params += (lower, upper - 1)
        if query:
            # Literal substring search, including punctuation such as % and _.
            where += """ AND (instr(lower(title), lower(?)) > 0
                          OR instr(lower(category), lower(?)) > 0
                          OR instr(lower(summary), lower(?)) > 0
                          OR instr(lower(body), lower(?)) > 0)"""
            params += (query,) * 4
        total = db.execute(f"SELECT count(*) FROM posts {where}", params).fetchone()[0]
        pages = max(1, (total + PAGE_SIZE - 1) // PAGE_SIZE)
        page = min(page, pages)
        posts = db.execute(
            f"""SELECT id, title, category, summary, visibility, markdown_theme,
                       {"body," if include_body else ""}
                       CASE visibility WHEN 'private' THEN private_published_at ELSE published_at END AS published_at
                FROM posts {where}
                ORDER BY published_at DESC, id DESC LIMIT ? OFFSET ?""",
            (*params, PAGE_SIZE, (page - 1) * PAGE_SIZE),
        ).fetchall()
        return posts, categories, page, pages

    def about_text():
        row = get_db().execute("SELECT value FROM settings WHERE name='about_me'").fetchone()
        return row["value"] if row else DEFAULT_ABOUT

    @app.get("/about")
    def about():
        db = get_db()
        published = "deleted_at IS NULL AND visibility='public' AND published_at IS NOT NULL"
        topics = db.execute(
            f"""SELECT pc.name, count(*) AS total FROM post_categories pc JOIN posts p ON p.id=pc.post_id
                WHERE {published} GROUP BY pc.name ORDER BY total DESC, pc.name"""
        ).fetchall()
        recent = db.execute(
            f"SELECT id,title,published_at FROM posts WHERE {published} ORDER BY published_at DESC,id DESC LIMIT 5"
        ).fetchall()
        events = db.execute(
            "SELECT id,day,title FROM milestones WHERE private=0 ORDER BY day DESC,id DESC LIMIT 5"
        ).fetchall()
        total = db.execute(f"SELECT count(*) FROM posts WHERE {published}").fetchone()[0]
        return render_template("about.html", intro=Markup(MARKDOWN.render(about_text())),
                               topics=topics, recent=recent, events=events, total=total)

    @app.get("/")
    def home():
        category = request.args.get("category", "")[:30]
        page = max(1, request.args.get("page", 1, type=int))
        query = request.args.get("q", "").strip()[:100]
        posts, categories, actual_page, pages = public_posts(
            category, page, include_private=current_admin() is not None, query=query, include_body=True,
        )
        if actual_page != page:
            abort(404, "没有这一页文章。")
        return render_template("home.html", query=query, posts=posts, categories=categories, category=category,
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
        backups = get_db().execute(
            "SELECT token, post_id, content, saved_at FROM editor_backups ORDER BY saved_at DESC"
        ).fetchall()
        pending = [dict(token=row["token"], post_id=row["post_id"], saved_at=row["saved_at"],
                        title=json.loads(row["content"])["title"].strip() or "未命名文章") for row in backups]
        return render_template("dashboard.html", posts=posts, status=status, backups=pending)

    @app.route("/admin/site", methods=["GET", "POST"])
    @admin_required
    def site_settings():
        if request.method == "GET":
            return render_template("site_settings.html", values={**blog_details(), "about_me": about_text()})
        values = {key: request.form.get(key, "").strip() for key in ("blog_name", "blog_description")}
        values["about_me"] = request.form.get("about_me", about_text()).strip()
        if len(values["about_me"]) > 20000:
            return render_template("site_settings.html", values=values, error="About Me 最多 20000 字。"), 400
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

    @app.post("/admin/editor-backup")
    @admin_required
    def editor_backup():
        form = request.form
        token = form.get("backup_token", "")
        revision = form.get("revision", type=int)
        post_id = form.get("post_id", type=int)
        if not SESSION_TOKEN.fullmatch(token) or revision is None or not 0 <= revision < 2**63 - 1:
            abort(400)
        db = get_db()
        with db:
            db.execute("BEGIN IMMEDIATE")
            if post_id is not None and read_post(post_id) is None:
                abort(404)
            current = db.execute("SELECT post_id,revision FROM editor_backups WHERE token=?", (token,)).fetchone()
            if (current and current["post_id"] != post_id) or revision != (current["revision"] if current else 0):
                return jsonify(error="备份已在其他窗口更改，请先复制当前内容。"), 409
            if form.get("discard") == "1":
                db.execute("DELETE FROM editor_backups WHERE token=?", (token,))
                return jsonify(revision=0)
            fields = {name: form.get(name, "") for name in
                      ("title", "category", "summary", "body", "visibility", "markdown_theme")}
            if (fields["visibility"] not in ("private", "public")
                    or fields["markdown_theme"] not in MARKDOWN_THEMES
                    or any(len(fields[k]) > n for k,n in
                           (("title",120), ("body",100000), ("summary",240), ("category",640)))):
                abort(400)
            db.execute(
                """INSERT INTO editor_backups VALUES (?,?,?,?,?)
                   ON CONFLICT(token) DO UPDATE SET revision=excluded.revision,
                       content=excluded.content, saved_at=excluded.saved_at""",
                (token, post_id, revision + 1, json.dumps(fields, ensure_ascii=False), int(time.time())),
            )
        return jsonify(revision=revision + 1)

    @app.route("/admin/new", methods=["GET", "POST"])
    @app.route("/admin/posts/<int:post_id>", methods=["GET", "POST"])
    @admin_required
    def editor(post_id=None):
        post = read_post(post_id) if post_id is not None else None
        if post_id is not None and post is None:
            abort(404, "找不到这篇文章。")

        choices = [row[0] for row in get_db().execute(
            "SELECT name FROM post_categories GROUP BY name ORDER BY count(*) DESC, name LIMIT 20"
        )]
        token = request.form.get("backup_token") or request.args.get("resume", "")
        if token and not SESSION_TOKEN.fullmatch(token):
            abort(400)
        backup = get_db().execute(
            "SELECT * FROM editor_backups WHERE token=? AND post_id IS ?", (token, post_id)
        ).fetchone()
        options = dict(post=post, choices=choices, backup_token=token or secrets.token_urlsafe(32),
                       revision=backup["revision"] if backup else 0)
        if request.method == "GET":
            values = dict(post, category=category_input(post["category"])) if post else {}
            if backup:
                values.update(json.loads(backup["content"]))
            return render_template("editor.html", values=values, recovered=bool(backup), **options)

        values, error = post_fields(request.form)
        action = request.form.get("action")
        if error:
            return render_template("editor.html", values=values, error=error, **options), 400
        post_id = save_post(post_id, values, action, backup_token=token,
                            backup_revision=request.form.get("revision", type=int))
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

    @app.post("/admin/images")
    @admin_required
    def upload_image():
        upload = request.files.get("image")
        if not upload or upload.stream.seek(0, io.SEEK_END) > IMAGE_LIMIT:
            return jsonify(error="请选择不超过 8 MB 的图片。"), 400
        upload.stream.seek(0)
        return store_image(upload.stream)

    def store_image(stream):
        try:
            name, data = normalize_image(stream)
        except (ValueError, OSError, SyntaxError, Image.DecompressionBombError):
            return jsonify(error="请使用有效的静态 JPG、PNG 或 WebP，最多 2000 万像素。"), 400
        db = get_db()
        with db:
            db.execute("INSERT OR IGNORE INTO images(name, data, created_at) VALUES (?, ?, ?)",
                       (name, data, int(time.time())))
        return jsonify(url=url_for("media_image", name=name))

    @app.get("/timeline")
    def timeline():
        kind = request.args.get("kind", "all")
        if kind not in ("all", "article", "moment", "milestone"):
            abort(404)
        entries = timeline_entries(kind, current_admin() is not None)
        years = {}
        for entry in entries:
            date = entry["date"]
            year = years.setdefault(date.year, {"article": 0, "moment": 0, "milestone": 0, "months": {}})
            year[entry["kind"]] += 1
            year["months"].setdefault(date.month, []).append(entry)
        return render_template("timeline.html", years=years, kind=kind,
                               today=datetime.now(BLOG_TZ).date().isoformat())

    def timeline_entries(kind, admin, mobile=False):
        db = get_db()
        entries = []
        if kind in ("all", "article"):
            for row in db.execute("""
                SELECT id, title, category, visibility = 'private' AS private,
                       CASE visibility WHEN 'private' THEN private_published_at ELSE published_at END AS stamp
                FROM posts WHERE deleted_at IS NULL AND (
                    (visibility = 'public' AND published_at IS NOT NULL) OR
                    (? AND visibility = 'private' AND private_published_at IS NOT NULL))
            """, (admin,)):
                entries.append(dict(row, kind="article", href=url_for("article", post_id=row["id"])))
        if kind in ("all", "moment"):
            # Use feed order only to locate a moment, never to sort the archive.
            moments_by_id = {}
            rows = db.execute("""
                SELECT id, body, tag, private, pinned, created_at AS stamp FROM moments
                WHERE private = 0 OR ? ORDER BY pinned DESC, created_at DESC, id DESC
            """, (admin,))
            for index, row in enumerate(rows):
                key = row["id"]
                page = index // PAGE_SIZE + 1
                href = url_for("moments", page=page if page > 1 else None, _anchor=f"moment-{key}")
                tokens = MOMENT_MD.parseInline(row["body"])[0].children or []
                title = "".join(" " if t.type.endswith("break") else t.content for t in tokens).strip()
                item = dict(id=key, kind="moment", stamp=row["stamp"], private=row["private"],
                            title=title or "图片动态", category=row["tag"], photos=[], href=href)
                if mobile:
                    item["pinned"] = row["pinned"]
                    if admin:
                        item["body"] = row["body"]
                moments_by_id[key] = item
                entries.append(item)
            for image in db.execute("""
                SELECT moment_id, name FROM moment_images WHERE position < ? ORDER BY moment_id, position
            """, (9 if mobile else 3,)):
                if image["moment_id"] in moments_by_id:
                    moments_by_id[image["moment_id"]]["photos"].append(image["name"])

        for entry in entries:
            entry["date"] = datetime.fromtimestamp(entry["stamp"], BLOG_TZ)
        if kind in ("all", "milestone"):
            for row in db.execute("SELECT * FROM milestones WHERE private = 0 OR ?", (admin,)):
                day = datetime.fromisoformat(row["day"]).replace(tzinfo=BLOG_TZ)
                entries.append(dict(row, kind="milestone", date=day))

        entries.sort(key=lambda e: (e["date"], e["id"], e["kind"]), reverse=True)
        return entries

    @app.post("/admin/milestones")
    @admin_required
    def save_milestone():
        return write_milestone(request.form)

    def write_milestone(form):
        key = form.get("id", "")
        if key and not re.fullmatch(r"[1-9][0-9]{0,17}", key):
            abort(400)
        action = form.get("action")
        db = get_db()
        with db:
            if action == "delete" and key:
                if not db.execute("DELETE FROM milestones WHERE id=?", (key,)).rowcount:
                    abort(404)
                key = None
            elif action == "save":
                title = form.get("title", "").strip()
                note = form.get("note", "").strip()
                day = form.get("day", "")
                try:
                    parsed = datetime.strptime(day, "%Y-%m-%d")
                except ValueError:
                    abort(400, "请选择有效的日期。")
                if not title or len(title) > 100 or len(note) > 2000:
                    abort(400, "标题为 1 至 100 字，说明最多 2000 字。")
                values = (parsed.date().isoformat(), title, note, int("private" in form))
                if key:
                    if not db.execute(
                        "UPDATE milestones SET day=?, title=?, note=?, private=? WHERE id=?",
                        (*values, key),
                    ).rowcount:
                        abort(404)
                else:
                    key = db.execute(
                        "INSERT INTO milestones(day, title, note, private) VALUES(?,?,?,?)", values,
                    ).lastrowid
            else:
                abort(400)
        return redirect(url_for("timeline", kind=None if form.get("kind") == "all" else "milestone",
                                _anchor=f"milestone-{key}" if key else None), code=303)


    @app.get("/moments")
    def moments():
        db = get_db()
        tag = request.args.get("tag", "").strip()
        page = min(1000000, max(1, request.args.get("page", 1, type=int)))
        rows = db.execute(
            """SELECT * FROM moments WHERE (private = 0 OR ?) AND (? = '' OR tag = ?)
               ORDER BY pinned DESC, created_at DESC, id DESC LIMIT ? OFFSET ?""",
            (current_admin() is not None, tag, tag, PAGE_SIZE + 1, (page - 1) * PAGE_SIZE),
        ).fetchall()
        today = datetime.now(BLOG_TZ).date()
        items = []
        for row in rows[:PAGE_SIZE]:
            stamp = datetime.fromtimestamp(row["created_at"], BLOG_TZ)
            days = (today - stamp.date()).days
            label = {0: "今天", 1: "昨天"}.get(days, stamp.strftime(
                "%m月%d日" if stamp.year == today.year else "%Y.%m.%d"))
            photos = db.execute(
                "SELECT name FROM moment_images WHERE moment_id = ? ORDER BY position", (row["id"],)
            )
            items.append(dict(row, stamp=stamp, label=label, photos=[p["name"] for p in photos],
                              html=Markup(MOMENT_MD.renderInline(row["body"]))))
        return render_template("moments.html", items=items, tag=tag,
                               next_page=page + 1 if len(rows) > PAGE_SIZE else None)

    @app.post("/admin/moments")
    @admin_required
    def save_moment():
        return write_moment(request.form)

    def write_moment(form):
        db = get_db()
        key = form.get("id", "")
        if key and (not key.isascii() or not key.isdigit() or len(key) > 18):
            abort(400)
        with db:
            db.execute("BEGIN IMMEDIATE")
            if key and not db.execute("SELECT 1 FROM moments WHERE id = ?", (key,)).fetchone():
                abort(404)
            action = form.get("action")
            if action in ("pin", "unpin"):
                if not key:
                    abort(400)
                db.execute("UPDATE moments SET pinned=? WHERE id=?", (int(action == "pin"), key))
                return redirect(url_for("moments"))
            if key:
                db.execute("DELETE FROM moment_images WHERE moment_id = ?", (key,))
            if action == "delete":
                db.execute("DELETE FROM moments WHERE id = ?", (key,))
            else:
                body = form.get("body", "").strip()
                tag = form.get("tag", "").strip().lstrip("#")
                photos = form.getlist("photo")
                if (not body and not photos) or len(photos) > 9 or len(body) > 3000 or len(tag) > 24:
                    abort(400, "请填写内容或添加图片，最多 3000 字、9 张图片。")
                values = (body, tag, int("private" in form), int("pinned" in form))
                if key:
                    db.execute("UPDATE moments SET body=?, tag=?, private=?, pinned=? WHERE id=?",
                               (*values, key))
                else:
                    key = db.execute(
                        "INSERT INTO moments(body,tag,private,pinned,created_at) VALUES(?,?,?,?,?)",
                        (*values, int(time.time())),
                    ).lastrowid
                for index, name in enumerate(photos):
                    if not db.execute("SELECT 1 FROM images WHERE name=?", (name,)).fetchone():
                        abort(400, "图片不存在，请重新上传。")
                    db.execute("INSERT INTO moment_images VALUES(?,?,?)", (key, index, name))
        return redirect(url_for("moments"))


    @app.get("/media/<name>")
    def media_image(name):
        db = get_db()
        if not current_admin() and not db.execute(
            """SELECT 1 FROM post_images i JOIN posts p ON p.id = i.post_id
               WHERE i.name = ? AND p.deleted_at IS NULL AND p.visibility = 'public'
                 AND p.published_at IS NOT NULL
               UNION ALL SELECT 1 FROM moment_images i JOIN moments m ON m.id = i.moment_id
               WHERE i.name = ? AND m.private = 0 LIMIT 1""", (name, name),
        ).fetchone():
            abort(404)
        return image_response(name)

    def image_response(name):
        row = get_db().execute("SELECT data FROM images WHERE name = ?", (name,)).fetchone()
        if not row:
            abort(404)
        response = send_file(io.BytesIO(row["data"]), download_name=name)
        response.headers["Cache-Control"] = "private, no-store"
        return response

    @app.get("/admin/posts/<int:post_id>/export")
    @admin_required
    def export_article(post_id):
        return export_zip(post_id)

    def export_zip(post_id):
        post = read_post(post_id)
        if not post:
            abort(404)
        markdown = post.pop("body")
        output = tempfile.SpooledTemporaryFile(max_size=IMAGE_LIMIT)
        try:
            with zipfile.ZipFile(output, "w") as archive:
                for name in sorted(article_images(markdown)):
                    row = get_db().execute("SELECT data FROM images WHERE name = ?", (name,)).fetchone()
                    if not row:
                        abort(409, "文章引用的图片缺失，请检查后重新导出。")
                    archive.writestr("media/" + name, row["data"])
                    markdown = markdown.replace("/media/" + name, "media/" + name)
                archive.writestr("article.md", markdown)
                archive.writestr("metadata.json", json.dumps(post, ensure_ascii=False, indent=2))
            output.seek(0)
            return send_file(output, mimetype="application/zip", as_attachment=True,
                             download_name=f"article-{post_id}.zip")
        except Exception:
            output.close()
            raise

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
        names = parse_category_input(values["category"])
        if len(names) > 10 or any(len(name) > 30 for name in names):
            return values, "每篇文章最多 10 个分类，每个分类最多 30 字。"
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
               (("title", 120), ("summary", 240), ("body", 100000))):
            return values, "请检查标题、分类、摘要和正文的字数。"
        if action == "publish" and not values["body"]:
            return values, "发布前请填写正文。"
        values["category"] = "，".join(names)
        return values, None

    def save_post(post_id, values, action, request_id=None, backup_token=None, backup_revision=None):
        db = get_db()
        now = int(time.time())
        images = article_images(values["body"])
        fields = tuple(values[field] for field in ("title", "category", "summary", "body"))
        with db:
            db.execute("BEGIN IMMEDIATE")
            if backup_token:
                db.execute("DELETE FROM editor_backups WHERE token=? AND post_id IS ? AND revision=?",
                           (backup_token, post_id, backup_revision))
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
            db.execute("DELETE FROM post_images WHERE post_id = ?", (post_id,))
            db.executemany(
                "INSERT INTO post_images(post_id, name) SELECT ?, name FROM images WHERE name = ?",
                ((post_id, name) for name in images),
            )
            index_categories(db, post_id, values["category"])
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
                db.execute("DELETE FROM post_categories WHERE post_id = ?", (post_id,))
                db.execute("DELETE FROM editor_backups WHERE post_id=?", (post_id,))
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

    def mobile_timeline(admin):
        entries = timeline_entries("all", admin, mobile=True)
        for item in entries:
            item["date"] = item["date"].isoformat()
            item.pop("href", None)
        result = jsonify(entries=entries)
        result.headers["Cache-Control"] = "private, no-store"
        return result

    @app.get(API_PREFIX + "/timeline")
    def api_timeline():
        return mobile_timeline(False)

    @app.route(API_PREFIX + "/admin/timeline", methods=["GET", "POST"])
    @api_admin_required
    def api_admin_timeline():
        if request.method == "GET":
            return mobile_timeline(True)
        data = api_payload()
        photos = data.pop("photo", [])
        kind = data.pop("kind", None)
        if (kind not in ("moment", "milestone") or data.get("action") not in ("save", "delete")
                or not all(isinstance(value, str) for value in data.values())
                or not isinstance(photos, list) or not all(isinstance(name, str) for name in photos)):
            abort(400)
        form = MultiDict(data)
        form.setlist("photo", photos)
        if kind == "moment":
            write_moment(form)
        else:
            write_milestone(form)
        return jsonify(saved=True)

    @app.post(API_PREFIX + "/admin/preview")
    @api_admin_required
    def api_preview():
        body = api_payload().get("body")
        if not isinstance(body, str) or len(body) > 100000:
            return jsonify(error="正文格式或长度无效。"), 400
        return jsonify(html=MARKDOWN.render(body), reading_minutes=reading_minutes(body))

    @app.post(API_PREFIX + "/admin/images")
    @api_admin_required
    def api_upload_image():
        request.max_content_length = IMAGE_LIMIT
        return store_image(io.BytesIO(request.get_data(cache=False)))

    @app.get(API_PREFIX + "/admin/images/<name>")
    @api_admin_required
    def api_image(name):
        return image_response(name)

    @app.get(API_PREFIX + "/admin/posts/<int:post_id>/export")
    @api_admin_required
    def api_export(post_id):
        return export_zip(post_id)

    def add_categories(item):
        item["categories"] = category_names(item["category"])
        item["category_tones"] = [category_tone(name) for name in item["categories"]]
        item["category_tone"] = item["category_tones"][0]

    @app.get(API_PREFIX + "/posts")
    def api_feed():
        category = request.args.get("category", "")[:30]
        page = max(1, request.args.get("page", 1, type=int))
        query = request.args.get("q", "").strip()[:100]
        posts, categories, page, pages = public_posts(category, page, query=query, include_body=True)
        items = []
        for row in posts:
            item = dict(row)
            item["reading_minutes"] = reading_minutes(item.pop("body"))
            add_categories(item)
            items.append(item)
        details = blog_details()
        return jsonify(api="mountain-blog-v1", name=details["blog_name"],
                       description=details["blog_description"],
                       posts=items, query=query,
                       categories=[item["category"] for item in categories], page=page, pages=pages)

    @app.get(API_PREFIX + "/posts/<int:post_id>")
    def api_article(post_id):
        post = read_post(post_id, public=True)
        if post is None:
            return jsonify(error="这篇文章尚未发布或已撤回。"), 404
        # Include the content itself: multiple edits can share a timestamp.
        revision = hashlib.sha256(json.dumps(post, sort_keys=True).encode()).hexdigest()
        if request.if_none_match.contains_weak(revision):
            response = app.response_class(status=304)
        else:
            response = jsonify(article_payload(post))
        response.set_etag(revision)
        return response

    def article_payload(post):
        details = dict(post)
        add_categories(details)
        details["markdown"] = details.pop("body")
        details["reading_minutes"] = reading_minutes(details["markdown"])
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
            return jsonify(dict(post, category_input=category_input(post["category"])))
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
            app, host=args.host, port=args.port, max_request_body_size=UPLOAD_LIMIT,
            clear_untrusted_proxy_headers=False,
        )


if __name__ == "__main__":
    main()
