import 'dart:async';

class CancellationToken {
  final Completer<void> _cancelled = Completer<void>();

  Future<void> get whenCancelled => _cancelled.future;

  bool get isCancelled => _cancelled.isCompleted;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

class OperationCancelledException implements Exception {
  const OperationCancelledException();
}

Future<T> waitForOperation<T>(Future<T> operation, CancellationToken? token) {
  if (token == null) return operation;
  return Future.any([
    operation,
    token.whenCancelled.then<T>(
      (_) => throw const OperationCancelledException(),
    ),
  ]);
}
