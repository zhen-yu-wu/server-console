import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import '../connections/ssh_credentials.dart';

class CommandResult {
  const CommandResult({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
    required this.exitSignal,
    required this.truncated,
    this.directory,
  });

  final String stdout;
  final String stderr;
  final int? exitCode;
  final String? exitSignal;
  final bool truncated;
  final String? directory;
}

abstract interface class ServerCommandRunner {
  Future<CommandResult> run(
    ServerProfile profile,
    SshCredentials credentials,
    String command, {
    String? directory,
  });
}

class SshCommandRunner implements ServerCommandRunner {
  const SshCommandRunner(this.ssh);

  final SshClientService ssh;

  @override
  Future<CommandResult> run(
    ServerProfile profile,
    SshCredentials credentials,
    String command, {
    String? directory,
  }) => ssh.withClient(profile, credentials, (client) async {
    const timeout = Duration(seconds: 30);
    final random = math.Random.secure();
    final token = base64UrlEncode(
      List.generate(16, (_) => random.nextInt(256)),
    );
    final submission =
        'sh -c ${_quote(_runScript)} sh '
        '${_quote(directory ?? '')} ${_quote(token)} ${_quote(command)}';
    try {
      final session = await client.execute(submission).timeout(timeout);
      try {
        final stdout = _OutputCapture();
        final stderr = _OutputCapture(tailCapacity: 8192);
        await Future.wait<void>([
          stdout.read(session.stdout),
          stderr.read(session.stderr),
          session.stdin.close().then<void>((_) {}),
          session.done,
        ], eagerError: true).timeout(timeout);
        final frame = stderr.readDirectory(token);
        return CommandResult(
          stdout: stdout.text,
          stderr: stderr.textBefore(frame?.offset),
          exitCode: session.exitCode,
          exitSignal: session.exitSignal?.signalName,
          truncated: stdout.truncated || stderr.isTruncated(frame?.offset),
          directory: frame?.directory,
        );
      } finally {
        session.close();
      }
    } on TimeoutException {
      throw const SshConnectionException('等待命令结果超时。请确认服务器上的执行状态后再重试。');
    }
  });
}

// Each SSH exec has a new shell. Keep its exit status and report the resulting
// directory on a duplicate of stderr, even if the command redirects fd 2.
const _runScript = r'''
if [ -n "$1" ]; then cd "$1" || exit "$?"; fi
_console_token=$2
exec 9>&2
trap '
  _console_status=$?
  trap - 0
  {
    printf "\000%s\000" "$_console_token"
    pwd -P
    printf "\000"
  } >&9
  exit "$_console_status"
' 0
eval "$3"
''';

String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

class _OutputCapture {
  _OutputCapture({int tailCapacity = 0}) : _tail = Uint8List(tailCapacity);

  static const _limit = 64 * 1024;
  final _bytes = BytesBuilder(copy: false);
  final Uint8List _tail;
  int _length = 0;
  int _tailLength = 0;

  Future<void> read(Stream<Uint8List> stream) async {
    await for (final chunk in stream) {
      _length += chunk.length;
      final count = math.min(chunk.length, _limit - _bytes.length);
      if (count > 0) _bytes.add(Uint8List.sublistView(chunk, 0, count));
      if (_tail.isEmpty) continue;
      final kept = math.min(chunk.length, _tail.length);
      final previous = math.min(_tailLength, _tail.length - kept);
      _tail.setRange(0, previous, _tail, _tailLength - previous);
      _tail.setRange(previous, previous + kept, chunk, chunk.length - kept);
      _tailLength = previous + kept;
    }
  }

  ({int offset, String? directory})? readDirectory(String token) {
    final suffix = latin1.decode(Uint8List.sublistView(_tail, 0, _tailLength));
    final marker = '\u0000$token\u0000';
    final start = suffix.lastIndexOf(marker);
    if (start < 0) return null;
    final begin = start + marker.length;
    final end = suffix.indexOf('\u0000', begin);
    final offset = _length - _tailLength + start;
    if (end < 0) return (offset: offset, directory: null);
    try {
      final path = utf8
          .decode(Uint8List.sublistView(_tail, begin, end))
          .replaceFirst(RegExp(r'\n$'), '');
      return (offset: offset, directory: path.startsWith('/') ? path : null);
    } on FormatException {
      return (offset: offset, directory: null);
    }
  }

  bool get truncated => isTruncated(null);
  String get text => textBefore(null);

  bool isTruncated(int? offset) => (offset ?? _length) > _limit;

  String textBefore(int? offset) {
    final data = _bytes.toBytes();
    final length = math.min(data.length, offset ?? data.length);
    return utf8.decode(
      Uint8List.sublistView(data, 0, length),
      allowMalformed: true,
    );
  }
}
