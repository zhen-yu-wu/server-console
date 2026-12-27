# 博客部署与维护

## 手机部署

通过 `deploy/build_bundle.py` 将现有博客服务打成 Flutter 的内置部署包。打开「博客 → ⋯ → 部署博客」，从已保存的服务器里选择博客的部署目标。确认名称和 IP 后，在部署页填写公网 HTTP 地址和端口，默认端口为 8080。服务启动并从手机验证接口后，地址和部署目标会保存到博客设置，方便后续更新。

手机会先在 SSH 用户的博客目录里运行 `deploy/setup-ubuntu.sh`，然后再上传部署包。脚本检查 Python 3.10+、venv、tar 和 flock，按需通过 Ubuntu APT 安装缺失依赖。如果 APT 需要交互式 sudo 密码，可在 Ubuntu 的交互式 SSH 终端中运行 `sh setup-ubuntu.sh`，再从手机重试。首次部署需要能下载 Python 依赖。

部署在 SSH 账号自己的虚拟环境中运行 Flask / Waitress，由 `server-console-blog.service` 管理。环境脚本会尝试为用户开启 linger。服务器禁止自行开启时，由管理员执行 `sudo loginctl enable-linger <SSH用户名>`。

```text
~/.personal-blog-native/
├── operations/
│   ├── scripts/             Ubuntu 环境配置脚本和服务启动脚本
│   ├── systemd/             systemd 服务文件
│   └── config/              HTTPS 后台的可选主机配置
├── releases/
│   └── versions/            发布版本，每版带有独立的 Python 虚拟环境
├── data/
│   ├── database/            新部署的 SQLite 文章数据库
│   └── backups/
│       ├── database/        更新前的数据库快照
│       └── systemd/         从旧目录转移的服务配置备份
├── runtime/
│   ├── logs/                博客日志
│   └── state/               运行版本指针和部署锁
└── work/
    ├── uploads/             SSH 上传暂存，完成后清理
    ├── cache/pip/           Python 依赖缓存
    └── tmp/                 安装和运行的临时文件
```

systemd 在用户的标准配置路径创建服务链接，实际服务文件保存在博客目录。Ubuntu 的 APT 软件包和 linger 记录由系统维护。升级旧目录时，原有 SQLite 数据库和历史发布版本留在原路径，新的备份、日志和版本写入分级目录。

通过手机更新同一项目会先备份 SQLite 数据库。启动或健康检查失败时会尝试恢复上个版本。公网端口需允许手机访问。原有部署的文章需要显式迁移，旧服务仍占用端口时可先为新部署选另一个端口。

## 登录、编辑和密码重置

在「博客设置」填写 HTTP 或 HTTPS 后台网址，例如 `http://公网IP:8080/admin` 或 `https://blog.example.com/admin`。之后可在 App 的「管理后台」打开网页登录，也可以在 App 内登录、编辑和发布。管理员密码的首次设置和重置只通过 SSH 访问博客绑定的服务器，重置不会改用户名。「服务器」页当前查看的机器与博客部署目标独立。

若要通过公网 IP 和端口使用 HTTP 后台，在「部署博客」中开启「允许 HTTP 后台登录」并部署新版。服务只在部署时填写的主机地址上开放 HTTP 后台。HTTP 不加密登录数据，公网管理建议使用 HTTPS。网页和 App 登录共用尝试次数限制，且 HTTPS 和 HTTP 的登录会话分开。新版部署会要求现有后台会话重新登录一次。

手机部署的博客默认通过公网 HTTP 展示已发布文章。若已有 HTTPS 反向代理，可让它转发到博客的 `127.0.0.1:端口`，保留原始 Host 并将 `X-Forwarded-Proto` 覆盖为 `https`。在 `operations/config/admin-https-host` 填写 HTTPS 地址的主机名或 IP，不带协议、端口或路径，重启博客服务，再将 HTTPS 网址填入 App。服务仅信任来自本机且匹配该主机名的 HTTPS 代理请求。此部署包不配置反向代理或申请证书。

发布文章后，已登录的管理员可以从文章页直接进入编辑器。桌面编辑器并排显示 Markdown 和预览，手机与平板使用切换按钮。

### 公开与私密文章

网页和手机 App 的文章编辑器共用「公开 / 私密」设置。私密发布后的文章只在管理员登录的网页和 App 文章管理里可读，访客接口不会提供这些内容。手机上的私密阅读不会保存离线正文。文章曾经公开时，已到达其他设备的旧副本仍受这些设备自身的缓存控制。安卓 App 只有连接支持私密文章的博客服务后，才能保存私密文章。
