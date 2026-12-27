# 博客服务

Flask、Waitress 和 SQLite。公开网站与管理后台共享文章、分类及账户数据，Flutter App 通过 `/api/v1` 读取和管理。

## 本地运行

在本目录创建虚拟环境并安装依赖：

```sh
python -m venv .venv
```

Windows 使用 `.venv/Scripts/python.exe`，Linux/macOS 使用 `.venv/bin/python`。以下以已激活虚拟环境为例：

```sh
python -m pip install -r requirements.txt
python app.py admin admin
python app.py serve
```

访问 http://127.0.0.1:8080/ 阅读文章，进入 /admin 管理内容。数据库默认位于 `data/blog.sqlite3`，首次启动自动初始化。

正式部署使用仓库根目录的 `deploy/` 脚本和手机 App 内置部署包，参见 [部署与维护](../docs/deployment.md)。旧版 Docker/Caddy 配置作为可选兼容配置保留。

支持公开/私密文章、草稿、删除、文章目录和独立 Markdown 主题。手机阅读主题在 App 内统一设置。
