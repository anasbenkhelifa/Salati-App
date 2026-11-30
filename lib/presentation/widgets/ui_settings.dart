import 'package:flutter/foundation.dart';

/// Tiny in-app signal: screens that cache display preferences (journal on/off,
/// sunrise row, …) listen to [changed] instead of polling SharedPreferences;
/// settings screens call [notifyChanged] after writing a preference.
class UiSettings {
  UiSettings._();

  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static void notifyChanged() => changed.value++;
}
