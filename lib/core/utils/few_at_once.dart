import 'dart:async';

/// Runs requests a few at a time, each with a time limit.
class FewAtOnce {
  FewAtOnce(this.limit, {this.timeout = const Duration(seconds: 15)});

  final int limit;
  final Duration timeout;

  int _running = 0;
  final _waiting = <Completer<void>>[];

  Future<T> call<T>(Future<T> Function() request) async {
    if (_running >= limit) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _running++;
    }
    try {
      return await request().timeout(timeout);
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeAt(0).complete();
      }
    }
  }
}
