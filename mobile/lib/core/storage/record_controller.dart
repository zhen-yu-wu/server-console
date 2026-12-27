import 'package:flutter/foundation.dart';

import 'record_store.dart';

class RecordController<T> extends ChangeNotifier {
  RecordController({
    required this._store,
    required this._collection,
    required this._decode,
    required this._encode,
    required this._idOf,
  });

  final RecordStore _store;
  final String _collection;
  final T Function(RecordJson) _decode;
  final RecordJson Function(T) _encode;
  final String Function(T) _idOf;

  List<T> _items = const [];
  List<T> get items => _items;
  bool busy = false;
  bool loaded = false;
  bool failed = false;
  bool _disposed = false;

  Future<void> load() => _run(() async {
    final records = await _store.readAll(_collection);
    _items = List.unmodifiable(records.map(_decode));
    loaded = true;
  });

  Future<void> save(T item) => _run(() async {
    final id = _idOf(item);
    await _store.put(_collection, id, _encode(item));
    _items = List.unmodifiable([
      for (final old in _items)
        if (_idOf(old) != id) old,
      item,
    ]);
  });

  Future<void> remove(T item) => _run(() async {
    final id = _idOf(item);
    await _store.remove(_collection, id);
    _items = List.unmodifiable(_items.where((old) => _idOf(old) != id));
  });

  Future<void> _run(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    failed = false;
    notifyListeners();
    try {
      await action();
    } catch (error, stack) {
      failed = true;
      debugPrint('Local storage operation failed: $error\n$stack');
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
