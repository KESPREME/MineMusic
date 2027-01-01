import 'package:flutter/foundation.dart';

/// A restore was cut short and could not be finished or taken back: the next
/// start tries again. Until then the library is not written, or what is saved
/// now would be lost to that.
bool restoreUnfinished = false;

/// Counts restores. A page that keeps a stored choice in its own state listens
/// and reads it again.
final ValueNotifier<int> restoredData = ValueNotifier<int>(0);
