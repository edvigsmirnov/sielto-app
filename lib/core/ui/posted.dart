import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The latest batch of messages for the shell to show.
class Posted<T> extends Notifier<List<T>> {
  @override
  List<T> build() => <T>[];

  void post(List<T> batch) => state = batch;
}
