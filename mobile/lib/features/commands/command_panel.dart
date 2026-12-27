import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import 'ssh_command_runner.dart';

class CommandPanel extends StatefulWidget {
  const CommandPanel({super.key, required this.target, required this.execute});

  final ServerProfile target;
  final Future<CommandResult> Function(String command, {String? directory})
  execute;

  @override
  State<CommandPanel> createState() => _CommandPanelState();
}

class _CommandPanelState extends State<CommandPanel> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _outputScroll = ScrollController();
  String? _directory;
  bool _readingDirectory = true;
  String? _submitted;
  CommandResult? _result;
  String? _error;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readDirectory());
  }

  Future<void> _readDirectory() async {
    String? path;
    try {
      final result = await widget.execute('pwd -P');
      path = result.directory;
    } catch (_) {
      // A failed initial probe leaves manual command execution available.
    }
    if (!mounted) return;
    setState(() {
      _directory = path;
      _readingDirectory = false;
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _outputScroll.dispose();
    super.dispose();
  }

  Future<void> run() async {
    final command = _input.text;
    if (_running || _readingDirectory || command.trim().isEmpty) return;
    _inputFocus.requestFocus();
    _input.clear();
    if (_outputScroll.hasClients) _outputScroll.jumpTo(0);
    setState(() {
      _running = true;
      _submitted = command;
      _result = null;
      _error = null;
    });
    try {
      final result = await widget.execute(command, directory: _directory);
      if (mounted) {
        setState(() {
          _result = result;
          _directory = result.directory ?? _directory;
        });
      }
    } on SshConnectionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能取得命令结果。请确认服务器上的执行状态。');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final error = _error;
    final submitted = _submitted;
    final directory = _directory;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SSH 命令'),
            Text(
              '${widget.target.username}@${widget.target.address}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.muted),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 17,
                        color: context.muted,
                      ),
                      const SizedBox(width: 8),
                      Text('当前目录', style: TextStyle(color: context.muted)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Tooltip(
                          message: directory ?? '',
                          child: Text(
                            directory ?? (_readingDirectory ? '读取中…' : '未知'),
                            style: const TextStyle(fontFamily: 'monospace'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: context.rule),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _outputScroll,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (submitted == null)
                          Text(
                            '命令输出会显示在这里。',
                            style: TextStyle(color: context.muted),
                          )
                        else ...[
                          SelectableText(
                            '> $submitted',
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_running) const LinearProgressIndicator(),
                        if (error != null)
                          Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (result != null) _CommandOutput(result: result),
                      ],
                    ),
                  ),
                ),
                Divider(height: 1, color: context.rule),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _inputFocus,
                          minLines: 1,
                          maxLines: 3,
                          textInputAction: TextInputAction.send,
                          onEditingComplete: run,
                          autocorrect: false,
                          // Android maps disabled suggestions to a password field.
                          enableIMEPersonalizedLearning: false,
                          style: const TextStyle(fontFamily: 'monospace'),
                          decoration: const InputDecoration(
                            hintText: '输入命令',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ListenableBuilder(
                        listenable: _input,
                        builder: (context, _) => FilledButton(
                          onPressed:
                              _running ||
                                  _readingDirectory ||
                                  _input.text.trim().isEmpty
                              ? null
                              : run,
                          child: const Text('执行'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommandOutput extends StatelessWidget {
  const _CommandOutput({required this.result});

  final CommandResult result;

  Future<void> _copyOutput(BuildContext context) async {
    final stdout = result.stdout;
    final stderr = result.stderr;
    final separator =
        stdout.isNotEmpty && stderr.isNotEmpty && !stdout.endsWith('\n')
        ? '\n'
        : '';
    var message = '已复制输出';
    try {
      await Clipboard.setData(ClipboardData(text: '$stdout$separator$stderr'));
    } on PlatformException {
      message = '无法复制输出';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          switch ((result.exitSignal, result.exitCode)) {
            (final signal?, _) => '结束信号 $signal',
            (_, final code?) => '退出码 $code',
            _ => '服务器未返回退出码',
          },
          trailing: IconButton(
            tooltip: '复制输出',
            icon: const Icon(Icons.content_copy_rounded, size: 18),
            onPressed: result.stdout.isEmpty && result.stderr.isEmpty
                ? null
                : () => _copyOutput(context),
          ),
        ),
        Divider(height: 1, color: context.rule),
        if (result.stdout.isNotEmpty)
          _OutputStream(label: '标准输出', value: result.stdout),
        if (result.stderr.isNotEmpty)
          _OutputStream(label: '标准错误', value: result.stderr),
        if (result.stdout.isEmpty && result.stderr.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('无输出', style: TextStyle(color: context.muted)),
          ),
        if (result.truncated)
          Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('部分输出已截断。', style: TextStyle(color: context.muted)),
          ),
      ],
    ),
  );
}

class _OutputStream extends StatefulWidget {
  const _OutputStream({required this.label, required this.value});

  final String label;
  final String value;

  @override
  State<_OutputStream> createState() => _OutputStreamState();
}

class _OutputStreamState extends State<_OutputStream> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label, style: TextStyle(color: context.muted)),
        const SizedBox(height: 4),
        SelectionArea(
          child: Scrollbar(
            controller: _scroll,
            thumbVisibility: true,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                widget.value,
                softWrap: false,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
