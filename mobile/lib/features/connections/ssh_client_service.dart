import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../core/storage/record_store.dart';
import 'server_profile.dart';
import 'ssh_credentials.dart';

class SshConnectionException implements Exception {
  const SshConnectionException(
    this.message, {
    this.authenticationRejected = false,
  });

  final String message;
  final bool authenticationRejected;
}

class SshClientService {
  const SshClientService(this.store);

  final RecordStore store;
  static const _pins = 'ssh_host_keys';

  Future<T> withClient<T>(
    ServerProfile profile,
    SshCredentials credentials,
    Future<T> Function(SSHClient client) operation, {
    VerifySshHost? verifyHost,
  }) async {
    final key = '${profile.id}|${profile.address.toLowerCase()}';
    final pins = await store.readAll(_pins);
    String? expected;
    for (final pin in pins) {
      if (pin['key'] == key) expected = pin['fingerprint'] as String;
    }
    if (expected == null && verifyHost == null) {
      throw const SshConnectionException('请先连接服务器并核对 SSH 主机指纹。');
    }
    String? verified;
    String? verificationError;
    final identities = await _identities(credentials);
    SSHSocket? socket;
    SSHClient? client;
    try {
      socket = await SSHSocket.connect(
        profile.host,
        profile.port,
        timeout: const Duration(seconds: 8),
      );
      client = SSHClient(
        socket,
        username: profile.username,
        identities: identities,
        onPasswordRequest: credentials.password == null
            ? null
            : () => credentials.password,
        authTimeout: verifyHost == null
            ? const Duration(seconds: 12)
            : const Duration(minutes: 2),
        onVerifyHostKey: (type, bytes) async {
          final fingerprint = utf8.decode(bytes);
          if (expected != null && expected != fingerprint) {
            verificationError = '服务器主机指纹已变化。请先从可信渠道核验服务器身份。';
            return false;
          }
          if (expected == null &&
              (verifyHost == null || !await verifyHost(type, fingerprint))) {
            verificationError = '主机指纹未确认，连接已取消。';
            return false;
          }
          verified = fingerprint;
          return true;
        },
      );
      await client.authenticated.timeout(
        verifyHost == null
            ? const Duration(seconds: 12)
            : const Duration(minutes: 2),
      );
      if (expected == null && verified != null) {
        await store.put(_pins, key, {'key': key, 'fingerprint': verified});
      }
      return await operation(client);
    } on TimeoutException {
      throw const SshConnectionException('连接或读取超时，请检查服务器地址、SSH 端口和网络。');
    } on SocketException {
      throw const SshConnectionException('SSH 网络连接失败，请检查网络、防火墙和 SSH 服务。');
    } on SSHAuthFailError {
      throw SshConnectionException(
        verificationError ?? 'SSH 登录失败，请检查用户名、凭据和服务器允许的登录方式。',
        authenticationRejected: verificationError == null,
      );
    } on SSHError {
      throw SshConnectionException(
        verificationError ?? 'SSH 握手或会话失败，请检查服务器的 SSH 配置。',
      );
    } finally {
      if (client != null) {
        client.close();
      } else {
        socket?.destroy();
      }
    }
  }
}

Future<List<SSHKeyPair>?> _identities(SshCredentials credentials) async {
  final key = credentials.privateKey;
  if (key == null) return null;
  try {
    return await compute(_decodeKey, (key, credentials.passphrase));
  } catch (_) {
    throw const SshConnectionException('无法读取 SSH 私钥，请检查格式和私钥口令。');
  }
}

List<SSHKeyPair> _decodeKey((String, String?) input) =>
    SSHKeyPair.fromPem(input.$1, input.$2);
