import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../commands/ssh_command_runner.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import '../connections/ssh_credentials.dart';
import 'ssh_status_reader.dart';
import 'status_source.dart';

class ServerConnectionController extends ChangeNotifier {
  ServerConnectionController(this.reader);

  final ServerStatusReader reader;
  ServerSnapshot? snapshot;
  ServerProfile? selected;
  String? error;
  bool authenticationRejected = false;
  bool busy = false;
  SshCredentials? _credentials;
  int _generation = 0;

  ServerProfile? get connectedTarget =>
      !busy && snapshot != null && _credentials != null ? selected : null;

  Future<void> connect(
    ServerProfile profile,
    SshCredentials credentials,
    VerifySshHost verifyHost,
  ) async {
    if (busy) return;
    snapshot = null;
    selected = profile;
    _credentials = credentials;
    await _read(verifyHost);
  }

  Future<void> refresh() => _read((_, _) async => false);

  Future<CommandResult> runCommand(
    ServerCommandRunner runner,
    ServerProfile target,
    String command, {
    String? directory,
  }) async {
    return runner.run(
      target,
      _activeCredentials(target),
      command,
      directory: directory,
    );
  }

  Future<T> withActiveClient<T>(
    ServerProfile target,
    SshClientService service,
    Future<T> Function(SSHClient) operation,
  ) => service.withClient(target, _activeCredentials(target), operation);

  SshCredentials _activeCredentials(ServerProfile target) {
    final credentials = _credentials;
    if (connectedTarget != target || credentials == null) {
      throw const SshConnectionException('当前服务器已断开，请重新连接后再执行。');
    }
    return credentials;
  }

  void clear() {
    _generation++;
    busy = false;
    selected = null;
    snapshot = null;
    error = null;
    authenticationRejected = false;
    _credentials = null;
    notifyListeners();
  }

  void syncProfiles(List<ServerProfile> profiles) {
    final active = selected;
    if (active == null) return;
    for (final profile in profiles) {
      if (profile.id != active.id ||
          profile.address != active.address ||
          profile.username != active.username ||
          profile.name != active.name) {
        continue;
      }
      if (profile.monitor.matches(active.monitor)) return;
      if (snapshot == null) {
        clear();
        return;
      }
      _generation++;
      selected = profile;
      busy = false;
      unawaited(refresh());
      return;
    }
    clear();
  }

  Future<void> _read(VerifySshHost verifyHost) async {
    final profile = selected;
    final credentials = _credentials;
    if (busy || profile == null || credentials == null) return;
    final generation = _generation;
    busy = true;
    error = null;
    authenticationRejected = false;
    notifyListeners();
    try {
      final result = await reader.read(profile, credentials, (
        type,
        fingerprint,
      ) async {
        return generation == _generation &&
            await verifyHost(type, fingerprint) &&
            generation == _generation;
      });
      if (generation == _generation) snapshot = result;
    } on StatusReadException catch (failure) {
      if (generation == _generation) {
        error = failure.message;
        authenticationRejected = failure.authenticationRejected;
      }
    } catch (_) {
      if (generation == _generation) error = '读取服务器状态失败，请重试。';
    } finally {
      if (generation == _generation) {
        if (snapshot == null) _credentials = null;
        busy = false;
        notifyListeners();
      }
    }
  }
}
