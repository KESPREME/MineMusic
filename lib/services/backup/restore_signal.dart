import 'package:flutter/foundation.dart';

/// Counts restores. A page that keeps a stored choice in its own state listens
/// and reads it again.
final ValueNotifier<int> restoredData = ValueNotifier<int>(0);
