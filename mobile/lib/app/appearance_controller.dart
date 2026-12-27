import 'package:material_ui/material_ui.dart';

import '../core/storage/record_controller.dart';
import '../core/storage/record_store.dart';

class AppearanceController extends RecordController<ThemeMode> {
  AppearanceController(RecordStore store)
    : super(
        store: store,
        collection: 'appearance',
        decode: (record) =>
            ThemeMode.values.asNameMap()[record['themeMode']] ??
            ThemeMode.system,
        encode: (mode) => {'themeMode': mode.name},
        idOf: (_) => 'main',
      );

  ThemeMode get value => items.isEmpty ? ThemeMode.system : items.single;
}
