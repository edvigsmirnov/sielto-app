import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/core/ui/posted.dart';

/// Titles of the payments that lost the period chosen for them.
final NotifierProvider<Posted<String>, List<String>> releasedPinsProvider =
    NotifierProvider<Posted<String>, List<String>>(Posted<String>.new);
