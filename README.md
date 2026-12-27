# Server Console · 服务器控制台

面向 Linux 服务器的 Flutter 原生 Android 应用，支持 SSH 管理、服务器监控、个人计划与自托管博客。

## 项目结构

```text
server-console/
├── mobile/                Flutter Android App
│   ├── lib/
│   │   ├── app/            应用壳、模块注册与全局设置
│   │   ├── core/           存储与共享界面组件
│   │   └── features/       服务器、SSH、计划、博客等功能模块
│   ├── android/           Android 工程
│   ├── assets/deploy/     App 内置博客部署包
│   └── test/              Flutter 测试
├── blog/                  Flask 博客服务
│   ├── app.py             API、路由、认证、数据库逻辑
│   ├── templates/         公开网站与管理后台模板
│   └── static/            样式、脚本和静态资源
├── deploy/                Ubuntu 部署、打包和 systemd 配置
└── docs/                  部署和维护说明
```

## 功能

- 通过 SSH 连接 Linux 服务器，查看 CPU、内存、磁盘、GPU 与 Slurm 任务。
- 原生命令面板、计划日历、分类标签、完成记录和最近删除。
- 自托管博客，支持响应式浏览器页面、原生手机阅读、草稿、私密文章、Markdown 主题和离线缓存。
- 模块化菜单与首页卡片，全局外观设置。

## 本地开发

安装 Flutter（Dart 3.14 兼容）及 Android 工具链。从仓库根目录执行：

```sh
python deploy/build_bundle.py
cd mobile
flutter pub get
flutter test
flutter run
```

构建 APK：`flutter build apk --debug`。输出位于 `mobile/build/app/outputs/flutter-apk/`。

博客服务可独立开发和预览，见 [blog/README.md](blog/README.md)。
使用手机经 SSH 部署到 Ubuntu，无需 Docker 或域名，见 [部署与维护](docs/deployment.md)。

## 修改博客后更新 App

从根目录运行 `python deploy/build_bundle.py`，重新生成 `mobile/assets/deploy/blog-ip.tar.gz` 和环境脚本，然后构建 App。部署包随源码提交，确保克隆仓库后 App 可以直接构建；部署脚本和博客服务源码是其来源。

服务器配置、登录凭据、数据库、构建产物和本机 SDK 配置不属于版本控制。首次运行时由用户自行配置服务器和博客账号。
