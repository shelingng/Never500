/// Serializes device registration and logout cleanup.
class PushRegistrationQueue {
  Future<void> _tail = Future<void>.value();
  int _generation = 0;
  int get generation => _generation;
  bool isCurrent(int generation) => generation == _generation;
  void invalidate() => _generation++;

  Future<void> run(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }
}
