import '../core/storage/record_controller.dart';
import '../core/storage/record_store.dart';
import 'app_module.dart';

enum ModuleOrder { home, navigation }

class MenuPreferences {
  const MenuPreferences({
    this.order = const [],
    this.navigationOrder = const [],
    this.hidden = const {},
  });

  factory MenuPreferences.fromJson(RecordJson json) => MenuPreferences(
    order: List<String>.from(json['order'] as List),
    navigationOrder: List<String>.from(
      (json['navigationOrder'] ?? json['order']) as List,
    ),
    hidden: Set<String>.from(json['hidden'] as List),
  );

  final List<String> order;
  final List<String> navigationOrder;
  final Set<String> hidden;

  RecordJson toJson() => {
    'order': order,
    'navigationOrder': navigationOrder,
    'hidden': hidden.toList(),
  };

  List<AppModule> arrange(
    List<AppModule> registered, {
    ModuleOrder sortBy = ModuleOrder.home,
  }) {
    final byId = {for (final module in registered) module.id: module};
    final ids = sortBy == ModuleOrder.home ? order : navigationOrder;
    return [
      for (final id in ids)
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
    ];
  }
}

class AppMenuController extends RecordController<MenuPreferences> {
  AppMenuController(RecordStore store)
    : super(
        store: store,
        collection: 'menu_preferences',
        decode: MenuPreferences.fromJson,
        encode: (value) => value.toJson(),
        idOf: (_) => 'main',
      );

  MenuPreferences get value =>
      items.isEmpty ? const MenuPreferences() : items.single;

  Future<void> setVisible(String id, bool visible) => save(
    MenuPreferences(
      order: value.order,
      navigationOrder: value.navigationOrder,
      hidden: {...value.hidden, if (!visible) id}
        ..removeWhere((entry) => visible && entry == id),
    ),
  );

  Future<void> move(
    List<AppModule> ordered,
    int index,
    int offset, {
    ModuleOrder sortBy = ModuleOrder.home,
  }) {
    final ids = [for (final module in ordered) module.id];
    final moved = ids.removeAt(index);
    ids.insert(index + offset, moved);
    return save(
      MenuPreferences(
        order: sortBy == ModuleOrder.home ? ids : value.order,
        navigationOrder: sortBy == ModuleOrder.navigation
            ? ids
            : value.navigationOrder,
        hidden: value.hidden,
      ),
    );
  }
}
