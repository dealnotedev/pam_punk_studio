part of 'live_audio.dart';

/// Stopwatch uses the same monotonic counter across Dart isolates. Sending the
/// anchor with its running watch includes time spent waiting in the mailbox.
final class _Clock {
  _Clock(this.frame, this.rate, this.volume, bool prime)
    : elapsed = prime ? null : (Stopwatch()..start());

  final int frame;
  final double rate, volume;
  final Stopwatch? elapsed;
  int get current =>
      frame +
      ((elapsed?.elapsedMicroseconds ?? 0) * rate * 48000 / 1000000).round();
}

typedef _Init = ({
  SendPort reply,
  VideoInfo video,
  String ffmpeg,
  PcmOutput? output,
});

/// Keep only the newest command while the isolate starts. A seek or gain
/// change sends a small clock message, never the decoded source or cue data.
final class _Worker {
  _Worker(VideoInfo video, String ffmpeg, PcmOutput? output, this._onError) {
    final port = ReceivePort();
    port.listen((message) {
      if (message == null) {
        port.close();
        _closed.complete();
      } else if (message is SendPort) {
        _commands = message;
        if (_closing) {
          message.send(null);
        } else if (_clock != null) {
          message.send(_mixer);
          message.send(_clock);
        } else {
          _mixer = null;
        }
      } else if (!_closing && _clock != null) {
        debugPrint('Audio preview unavailable: $message');
        _onError();
      }
    });
    unawaited(
      _start((
        reply: port.sendPort,
        video: video,
        ffmpeg: ffmpeg,
        output: output,
      )),
    );
  }

  Future<void> _start(_Init init) async {
    try {
      await Isolate.spawn<_Init>(
        _playAudio,
        init,
        onError: init.reply,
        onExit: init.reply,
        debugName: 'Preview audio',
      );
    } catch (error) {
      init.reply.send(error.toString());
      init.reply.send(null);
    }
  }

  final VoidCallback _onError;
  final _closed = Completer<void>();
  SendPort? _commands;
  bool _closing = false;
  LiveAudioMixer? _mixer;
  _Clock? _clock;

  void update(
    LiveAudioMixer mixer,
    int frame,
    double rate,
    double volume,
    bool prime,
  ) {
    final clock = _clock;
    if (clock != null &&
        clock.elapsed != null &&
        !prime &&
        clock.rate == rate &&
        clock.volume == volume) {
      if ((clock.current - frame).abs() > 1920 * rate) {
        reset();
      } else if (clock.elapsed!.elapsedMilliseconds < 250) {
        return;
      }
    }
    if (_mixer != mixer) {
      _mixer = mixer;
      _commands?.send(mixer);
    }
    _clock = _Clock(frame, rate, volume, prime);
    _commands?.send(_clock);
  }

  void reset() {
    if (_clock == null) return;
    _clock = null;
    _commands?.send(false);
  }

  Future<void> close() {
    _closing = true;
    _commands?.send(null);
    return _closed.future;
  }
}

void _playAudio(_Init init) {
  final port = ReceivePort();
  final session = _Session(init);
  Future<void> close() {
    port.close();
    return session.dispose();
  }

  runZonedGuarded(
    () {
      port.listen((message) {
        switch (message) {
          case LiveAudioMixer mixer:
            session.mixer = mixer;
          case _Clock clock:
            session.update(clock);
          case false:
            session.reset();
          case null:
            unawaited(close());
        }
      });
      init.reply.send(port.sendPort);
    },
    (error, trace) {
      init.reply.send('$error\n$trace');
      unawaited(close());
    },
  );
}

/// All WinMM calls, pipe reads and mixing run here. The UI periodically
/// corrects the clock but a delayed Flutter frame cannot starve the device.
final class _Session {
  _Session(this.init) : _track = init.output ?? WindowsPcmOutput();

  final _Init init;
  final PcmOutput _track;
  final _cursor = SoundCursor();
  final _pages = LivePcm();
  final _samples = Int16List(WindowsPcmOutput.frames * 2);
  Future<void> _closing = Future.value();
  LinearPcm? _stream;
  late LiveAudioMixer mixer;
  _Clock? _clock;
  Timer? _timer;
  Stopwatch? _missingDevice;
  bool _warned = false;

  void update(_Clock clock) {
    if (_clock?.rate != clock.rate && _clock != null) reset();
    if (_missingDevice case final missing?) {
      // A headset can be reconnected during playback. Retry the Windows
      // endpoint before restarting a decoder or queueing any old samples.
      if (clock.elapsed == null || missing.elapsedMilliseconds < 1000) return;
      missing.reset();
      if (!_track.pump((_) => false)) return;
      _missingDevice = null;
    }
    _clock = clock;
    if (init.video.hasAudio) {
      if (mixer.linearStart case final start?) {
        _stream ??= LinearPcm(
          ffmpeg: init.ffmpeg,
          path: init.video.path,
          first: start + clock.frame,
          rate: clock.rate,
          previous: _closing,
        );
      } else {
        _pages.prepare(video: init.video, ffmpeg: init.ffmpeg);
        if (clock.elapsed == null) {
          _pages.request(
            mixer.lookAhead(
              clock.frame.toDouble(),
              clock.frame + clock.rate * 12000,
            ),
          );
        }
      }
    }
    if (clock.elapsed == null) return;
    _timer ??= Timer.periodic(const Duration(milliseconds: 8), (_) => _pump());
    _pump();
  }

  void _pump() {
    final clock = _clock!;
    final frame = clock.current;
    final rate = clock.rate;
    if (frame >= mixer.length) {
      reset();
      return;
    }
    final stream = _stream;
    if (!_warned && (_pages.failed || (stream?.failed ?? false))) {
      _warned = true;
      init.reply.send('Could not decode the recording audio');
    }
    final horizon = frame + rate * 12000;
    if (stream == null) {
      final source = _pages.hasAudio
          ? mixer.lookAhead(frame.toDouble(), horizon)
          : const <int>[];
      if (source.isNotEmpty) {
        _pages.request(source);
      } else if (!mixer.mix.overlaps(frame, horizon.ceil())) {
        // An isolated freeze or a silent gap never needs an audio device.
        return;
      }
    }
    final pending = _track.pendingFrames;
    if (pending == 0) _cursor.reset();
    if (_cursor.align(frame, rate, pending) && pending > 0) _track.reset();
    final gain = math.pow((clock.volume / 100).clamp(0, 1), 3).toDouble();
    if (!_track.pump((samples) {
      if (stream != null &&
          !stream.read(mixer.linearStart! + _cursor.next, _samples)) {
        // A hit scheduled on the first image still plays if the recording
        // needs more time to seek. Resume that track at the new cursor.
        final end = _cursor.next + samples.length ~/ 2 * rate;
        if (!mixer.mix.overlaps(_cursor.next.floor(), end.ceil())) return false;
        _samples.fillRange(0, _samples.length, 0);
      }
      final available = mixer.render(
        samples,
        frame: _cursor.next,
        rate: rate,
        volume: gain,
        read: _pages.read,
        linear: stream == null ? null : _samples,
      );
      if (available) _cursor.advance(samples.length ~/ 2);
      return available;
    })) {
      reset();
      _missingDevice = Stopwatch()..start();
      init.reply.send('Could not open the Windows audio output');
    }
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _clock = null;
    _missingDevice = null;
    _track.reset();
    _cursor.reset();
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      _closing = Future.wait([_closing, stream.close()]).then((_) {});
    }
  }

  Future<void> dispose() async {
    reset();
    _track.close();
    await Future.wait([_pages.clear(), _closing]);
  }
}
