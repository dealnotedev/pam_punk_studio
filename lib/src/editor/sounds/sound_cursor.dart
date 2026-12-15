/// Advance in output samples while tracking the device's remaining buffer.
/// A stale video timestamp must never replay the start of a sound cue.
final class SoundCursor {
  double next = 0;
  double _rate = 0;

  bool align(int position, double rate, int queuedFrames) {
    final drift = next - queuedFrames * rate - position;
    // Two 20 ms periods allow for scheduling jitter and coarse driver clocks.
    if (_rate != rate || drift.abs() > 1920 * rate) {
      _rate = rate;
      next = position.toDouble();
      return true;
    }
    return false;
  }

  void reset() => _rate = 0;
  void advance(int frames) => next += frames * _rate;
}
