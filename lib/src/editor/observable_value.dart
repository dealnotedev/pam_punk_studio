import 'dart:async';

/// A stream that also exposes its current value for synchronous reads.
///
/// Pair with `StreamBuilder(initialData: state.current, stream: state.changes)`.
abstract interface class StreamWithInitial<T> {
  T get current;
  Stream<T> get changes;
}

/// Adapted from the `ObservableValue` in `gi_mobile_app`.
final class ObservableValue<T> implements StreamWithInitial<T> {
  ObservableValue({required this._current});

  T _current;
  final _subject = StreamController<T>.broadcast();

  @override
  T get current => _current;

  @override
  Stream<T> get changes => _subject.stream;

  /// Replace the current value and notify listeners.
  void set(T value) {
    _current = value;
    _subject.add(value);
  }

  void dispose() => _subject.close();
}
