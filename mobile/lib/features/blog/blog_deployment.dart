import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../connections/server_profile.dart';
import 'blog_api.dart';
import 'blog_settings.dart';
import 'blog_ssh_access.dart';

class BlogDeployment {
  const BlogDeployment(this.access, this.settings);

  final BlogSshAccess access;
  final BlogSettingsController settings;

  Future<void> deploy(
    BuildContext context,
    ServerProfile server,
    Uri address,
    void Function(String) report, {
    required bool allowHttpAdmin,
  }) async {
    if (address.scheme != 'http' || address.port < 1 || address.port > 65535) {
      throw ArgumentError('请输入有效的 HTTP 博客地址。');
    }
    final bundle = await rootBundle.load('assets/deploy/blog-ip.tar.gz');
    final environment = await rootBundle.load('assets/deploy/setup-ubuntu.sh');
    if (!context.mounted) return;
    await access.withClient(context, server, (client) async {
      report('正在创建博客专用目录');
      final staging = (await _run(client, r'''
set -eu
umask 077
root="$HOME/.personal-blog-native"
if [ -L "$root" ] || [ -L "$root/work" ] || [ -L "$root/work/uploads" ]; then
  echo '博客目录和上传目录必须位于当前用户的 home 中，且不能是符号链接。' >&2
  exit 1
fi
mkdir -p "$root/work/uploads"
mktemp -d "$root/work/uploads/upload.XXXXXXXX"
''')).trim();
      if (!RegExp(
        r'^/[^\r\n]*/\.personal-blog-native/work/uploads/upload\.[A-Za-z0-9]+$',
      ).hasMatch(staging)) {
        throw const FormatException('服务器返回了无法识别的上传路径。');
      }
      final upload = '$staging/blog.tar.gz';
      final script = '$staging/deploy.sh';
      final setup = '$staging/setup-ubuntu.sh';
      try {
        final sftp = await client.sftp().timeout(const Duration(seconds: 15));
        await _upload(sftp, setup, environment);
        report('正在检查 Ubuntu 环境并安装缺失的依赖');
        await _run(
          client,
          'sh ${_shellQuote(setup)} --non-interactive',
          timeout: const Duration(minutes: 8),
        );
        report('正在通过 SSH 上传博客部署包');
        await _upload(sftp, upload, bundle);
        report('正在安装 Python 依赖并启动博客；已有部署会先备份');
        await _run(
          client,
          'tar -xOzf ${_shellQuote(upload)} deploy-ip.sh > ${_shellQuote(script)} '
          '&& sh ${_shellQuote(script)} ${address.port} ${_shellQuote(upload)} '
          '${_shellQuote(allowHttpAdmin ? address.host : '')}',
          timeout: const Duration(minutes: 12),
        );
      } finally {
        try {
          await _run(
            client,
            'rm -f -- ${_shellQuote(upload)} ${_shellQuote(script)} ${_shellQuote(setup)}; '
            'rmdir -- ${_shellQuote(staging)}',
          );
        } on Exception {
          // A disconnected session cannot clean its temporary upload.
        }
      }
    });
    await connect(
      address,
      report,
      server: server,
      allowHttpAdmin: allowHttpAdmin,
    );
  }

  Future<void> connect(
    Uri address,
    void Function(String) report, {
    required ServerProfile server,
    required bool allowHttpAdmin,
  }) async {
    report('正在从手机验证公开文章接口');
    try {
      await BlogApi(address).feed();
    } on Object {
      throw BlogDeploymentConnectionError(address);
    }
    final config = BlogSettings(
      name: settings.value.name,
      markdownTheme: settings.value.markdownTheme,
      address: address,
      sshServerId: server.id,
      sshServerAddress: server.address,
      sshUsername: server.username,
      allowHttpAdmin: allowHttpAdmin,
    );
    await settings.save(config);
    if (!identical(settings.value, config)) {
      throw const FormatException('接口可访问，但保存博客地址失败，请重试连接。');
    }
  }
}

String _shellQuote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

Future<void> _upload(SftpClient sftp, String path, ByteData contents) async {
  final file = await sftp
      .open(
        path,
        mode:
            SftpFileOpenMode.write |
            SftpFileOpenMode.create |
            SftpFileOpenMode.exclusive,
      )
      .timeout(const Duration(seconds: 15));
  try {
    await file
        .writeBytes(
          contents.buffer.asUint8List(
            contents.offsetInBytes,
            contents.lengthInBytes,
          ),
        )
        .timeout(const Duration(minutes: 2));
  } finally {
    await file.close().timeout(const Duration(seconds: 5));
  }
}

class BlogDeploymentConnectionError implements Exception {
  const BlogDeploymentConnectionError(this.address);

  final Uri address;

  @override
  String toString() => '服务已启动，但手机无法访问 $address。请检查公网地址和端口，之后可仅重试连接。';
}

Future<String> _run(
  SSHClient client,
  String command, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final result = await client.runWithResult(command).timeout(timeout);
  final stdout = utf8.decode(result.stdout, allowMalformed: true);
  if (result.exitCode == 0 && result.exitSignal == null) return stdout;
  final output = utf8.decode(result.stderr, allowMalformed: true).trim();
  final detail = output.isEmpty ? stdout.trim() : output;
  throw FormatException(
    detail.isEmpty
        ? '服务器命令失败（退出码 ${result.exitCode ?? '未知'}）。'
        : detail.length > 3000
        ? detail.substring(detail.length - 3000)
        : detail,
  );
}
