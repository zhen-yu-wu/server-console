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

## 文章图片与迁移

网页编辑器支持选图、粘贴截图和向正文拖放图片。允许静态 JPEG、PNG 和 WebP，单张不超过 8 MiB、2000 万像素。上传后会校正方向、移除元数据、把长边缩到最多 3200 像素并重新编码。需要原图时请另行保留。

正文使用标准 Markdown 图片语法，路径为 `/media/<内容哈希>.<扩展名>`。可编辑方括号中的图片说明。图片按处理后的内容去重，存入 SQLite 的 images 表。文章保存时更新 post_images 引用。访客只能读取至少被一篇未删除、已公开发布的文章引用的图片。取消发布或删除文章不会物理删除图片，未引用的上传也会保留。

整站迁移使用 SQLite 在线备份功能备份 blog.sqlite3，恢复到新站的 BLOG_DATA_DIR，图片随库迁移。请勿在运行期间只复制主库而忽略 WAL。图片会增加数据库和备份大小。

单篇迁移时先保存文章，再点击“导出 ZIP”。article.md 是正文，media/ 存放上传的图片，metadata.json 保存标题、分类、摘要等信息。解压后保持正文与 media/ 的相对位置。外站图片仍使用原链接。导出包不包含未保存的编辑。

如使用反向代理，请为 /admin/images 预留至少 9 MiB 的请求体上限。升级前请更新 requirements.txt 中的依赖。
