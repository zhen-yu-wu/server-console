import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/widgets.dart';

import '../../core/storage/record_controller.dart';
import '../connections/remembered_passwords.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import '../connections/ssh_credentials.dart';
import '../connections/ssh_dialogs.dart';
import 'blog_settings.dart';

class BlogSshAccess {
  const BlogSshAccess(this.profiles, this.ssh, this.passwords);

  final RecordController<ServerProfile> profiles;
  final SshClientService ssh;
  final RememberedPasswords passwords;

  ServerProfile? boundTarget(BlogSettings settings) {
    for (final profile in profiles.items) {
      if (profile.id == settings.sshServerId &&
          (settings.sshServerAddress == null ||
              profile.address == settings.sshServerAddress) &&
          (settings.sshUsername == null ||
              profile.username == settings.sshUsername)) {
        return profile;
      }
    }
    return null;
  }

  bool isAvailable(ServerProfile target) => profiles.items.any(
    (profile) =>
        profile.id == target.id &&
        profile.address == target.address &&
        profile.username == target.username,
  );

  Future<T> withClient<T>(
    BuildContext context,
    ServerProfile target,
    Future<T> Function(SSHClient) operation,
  ) async {
    Future<T> open(SshCredentials credentials, {bool remember = false}) {
      if (!context.mounted || !isAvailable(target)) {
        throw const SshConnectionException('博客服务器的配置已变化，请重新选择。');
      }
      return ssh.withClient(
        target,
        credentials,
        (client) async {
          final password = credentials.password;
          if (remember && password != null) {
            try {
              await passwords.save(target, password);
            } on Exception {
              // An unavailable vault does not prevent this SSH operation.
            }
          }
          return operation(client);
        },
        verifyHost: (type, fingerprint) async =>
            context.mounted && await confirmSshHost(context, type, fingerprint),
      );
    }

    String? saved;
    try {
      saved = await passwords.read(target);
    } on Exception {
      // The credentials dialog is available when the vault cannot be read.
    }
    if (saved != null) {
      try {
        return await open(SshCredentials.password(saved));
      } on SshConnectionException catch (error) {
        if (!error.authenticationRejected) rethrow;
      }
    }
    if (!context.mounted) {
      throw const SshConnectionException('已取消博客服务器连接。');
    }
    final login = await askSshCredentials(
      context,
      target,
      canRemember: true,
      retryPassword: saved != null,
    );
    if (login == null) throw const SshConnectionException('已取消博客服务器连接。');
    return open(login.credentials, remember: login.rememberPassword);
  }
}
