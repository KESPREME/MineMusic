import 'package:flutter/foundation.dart';

/// What a build read from a provider, kept to tell whether the next build would
/// read something different.
///
/// Used as the result of a `select`, which compares with `==`, so a build can
/// watch exactly the fields it reads without watching the whole provider.
///
/// Lists compare item by item, by identity; sets by content. Identity on
/// purpose: the provider hands out unmodifiable copies and fills some sets in
/// place, so the copy is what has to be compared, and a `Track`'s own `==` leaves
/// out the album id and the explicit flag. Over-reporting costs one rebuild;
/// under-reporting would leave a stale row on screen.
@immutable
class ReadSignature {
  const ReadSignature(this.parts);

  /// Each part is a [List] or a [Set] of what was read (copied, so a change made
  /// in place is still seen), or a single value.
  final List<Object?> parts;

  @override
  bool operator ==(Object other) {
    if (other is! ReadSignature || other.parts.length != parts.length) {
      return false;
    }
    for (var i = 0; i < parts.length; i++) {
      final a = parts[i];
      final b = other.parts[i];
      if (a is List && b is List) {
        if (a.length != b.length) return false;
        for (var j = 0; j < a.length; j++) {
          if (!identical(a[j], b[j])) return false;
        }
      } else if (a is Set && b is Set) {
        if (a.length != b.length || !a.containsAll(b)) return false;
      } else if (a != b) {
        return false;
      }
    }
    return true;
  }

  // Lengths only: equal reads can hold different copies of the same items.
  @override
  int get hashCode => Object.hashAll([
        for (final p in parts)
          p is List || p is Set ? (p as Iterable).length : p,
      ]);
}
