// lib/utils/last_result.dart
//
// The last answer a list screen worked out, kept until what it was worked out
// from changes. A rebuild that changed nothing (a play/pause, a progress tick)
// then costs no filtering or sorting.

import 'package:flutter/foundation.dart';

class LastResult<T> {
  List<Object?>? _items;
  List<Object?> _args = const [];
  late T _value;

  /// [work]'s answer for these [items] and [args].
  ///
  /// [items] are compared one by one by identity, against a private copy, so a
  /// list changed in place is noticed; [args] by equality. Everything [work]
  /// reads must be in one of the two, or be immutable inside an item.
  T of(Iterable<Object?> items, List<Object?> args, T Function() work) {
    final old = _items;
    if (old != null && listEquals(_args, args) && _same(old, items)) {
      return _value;
    }
    _value = work();
    _items = List<Object?>.of(items, growable: false);
    _args = args;
    return _value;
  }

  static bool _same(List<Object?> old, Iterable<Object?> items) {
    if (items.length != old.length) return false;
    var i = 0;
    for (final item in items) {
      if (!identical(item, old[i++])) return false;
    }
    return true;
  }
}
