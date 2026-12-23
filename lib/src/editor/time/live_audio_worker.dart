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
  bool playSource,
  String ffmpeg,
  PcmOutput? output,
});

/// One atomic edit. PCM is registered by buffer identity within the recording.
/// On a slider drag only the cue parameters change.
final class _MixUpdate {
  _MixUpdate(this.timing, this.cues, this.samples);

  final LiveAudioMixer? timing;
  final List<(int, CueParameters)> cues;
  final Map<int, TransferableTypedData> samples;
}

/// Keep only the newest command while the isolate starts. A cue edit sends
/// parameters independently of clock corrections and decoder lifecycle.
final class _Worker {
  _Worker(
    VideoInfo video,
    String ffmpeg,
    PcmOutput? output,
    this._onError,
    this._onSampleTransfer, {
    required bool playSource,
  }) {
    final port = ReceivePort();
    port.listen((message) {
      if (message == null) {
        port.close();
        _closed.complete();
        if (!_closing) _onError(AudioFailure.worker);
      } else if (message is SendPort) {
        _commands = message;
        if (_closing) {
          message.send(null);
        } else if (_clock != null) {
          _publishMix(includeTiming: true);
          message.send(_clock);
        } else {
          _mixer = null;
        }
      } else if (!_closing && message is AudioFailure) {
        if (_clock != null) _onError(message);
      } else if (!_closing) {
        // The exit notification reports a fatal failure exactly once, even
        // if the UI paused playback before receiving this diagnostic.
        debugPrint('Audio preview unavailable: $message');
      }
    });
    unawaited(
      _start((
        reply: port.sendPort,
        video: video,
        playSource: playSource,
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

  final ValueChanged<AudioFailure> _onError;
  final ValueChanged<int>? _onSampleTransfer;
  final _ids = Map<Int16List, int>.identity();
  int _nextId = 0;
  final _closed = Completer<void>();
  SendPort? _commands;
  bool _closing = false;
  LiveAudioMixer? _mixer;
  _Clock? _clock;

  void _publishMix({required bool includeTiming}) {
    final mixer = _mixer!;
    final samples = <int, TransferableTypedData>{};
    final cues = <(int, CueParameters)>[];
    for (final cue in mixer.mix.cues) {
      final pcm = cue.samples;
      final id = _ids.putIfAbsent(pcm, () {
        final id = _nextId++;
        samples[id] = TransferableTypedData.fromList([pcm]);
        _onSampleTransfer?.call(pcm.lengthInBytes);
        return id;
      });
      cues.add((id, cue.parameters));
    }
    // Keep muted samples available for immediate undo. When a new buffer
    // arrives, release older buffers that are no longer in the mix.
    if (samples.isNotEmpty) {
      final active = cues.map((c) => c.$1).toSet();
      _ids.removeWhere((_, id) => !active.contains(id));
    }
    _commands!.send(
      _MixUpdate(
        includeTiming
            ? LiveAudioMixer._withMix(mixer, AudioMix(const []))
            : null,
        cues,
        samples,
      ),
    );
  }

  void configure(LiveAudioMixer mixer) {
    if (_clock == null || _mixer == mixer) return;
    final previous = _mixer;
    _mixer = mixer;
    if (_commands != null) {
      _publishMix(
        includeTiming: previous == null || !previous._sameTiming(mixer),
      );
    }
  }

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
    _clock = _Clock(frame, rate, volume, prime);
    configure(mixer);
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
          case _MixUpdate mix:
            session.configure(mix);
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
  final _speed = <_AudioPass, LinearPcm>{};
  late LiveAudioMixer mixer;
  final _bank = <int, Int16List>{};
  _Clock? _clock;
  Timer? _timer;
  Stopwatch? _missingDevice;
  bool _warned = false;

  void configure(_MixUpdate update) {
    if (update.samples.isNotEmpty) {
      final active = update.cues.map((c) => c.$1).toSet();
      _bank.removeWhere((id, _) => !active.contains(id));
      for (final entry in update.samples.entries) {
        _bank[entry.key] = entry.value.materialize().asInt16List();
      }
    }
    mixer = LiveAudioMixer._withMix(
      update.timing ?? mixer,
      AudioMix([
        for (final (id, parameters) in update.cues)
          SoundCue.fromParameters(_bank[id]!, parameters),
      ], sourceMuted: !init.playSource),
    );
  }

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
    if (init.playSource) {
      if (mixer.linearStart case final start?) {
        _stream ??= LinearPcm(
          ffmpeg: init.ffmpeg,
          path: init.video.path,
          first: start + clock.frame,
          rate: clock.rate,
          videoDelay: init.video.videoDelay,
          previous: _closing,
        );
      } else {
        _pages.prepare(video: init.video, ffmpeg: init.ffmpeg);
        if (clock.elapsed == null) {
          _prepareEdits(clock.frame, clock.rate);
        }
      }
    }
    if (clock.elapsed == null) return;
    _timer ??= Timer.periodic(const Duration(milliseconds: 8), (_) => _pump());
    _pump();
  }

  // Warm the next quarter second before a pass boundary. Stream the same
  // filters used for export, with bounded buffers even for very long edits.
  bool _prepareEdits(int frame, double rate) {
    final horizon = frame + rate * 12000;
    final from = frame.toDouble();
    final source = mixer.lookAhead(from, horizon, rate: rate);
    final paged = _pages.hasAudio && source.isNotEmpty;
    if (paged) _pages.request(source);
    _speed.removeWhere((pass, stream) {
      if (pass.end > frame && pass.begin < horizon) return false;
      _closeStream(stream);
      return true;
    });
    for (final pass in mixer._audible(from, horizon)) {
      if (!pass.needsStream(rate)) continue;
      if (_speed.length >= 4) break;
      _speed[pass] ??= LinearPcm.speedEdit(
        ffmpeg: init.ffmpeg,
        path: init.video.path,
        pass: pass.clock,
        sourceStart: pass.first,
        videoDelay: init.video.videoDelay,
        position: frame,
        rate: rate,
        previous: _closing,
      );
    }
    return paged || _speed.isNotEmpty;
  }

  // A device block can span more than one edit. Leave the gaps for the
  // original PCM cache and never apply the speed change to these bytes twice.
  bool _readEdits(double frame, double rate, int count) {
    final until = frame + count * rate;
    for (final pass in mixer._audible(frame, until)) {
      if (!pass.needsStream(rate)) continue;
      final start = math.max(0, ((pass.begin - frame) / rate).ceil());
      final end = math.min(count, ((pass.end - frame) / rate).ceil());
      if (start >= end) continue;
      final target = Int16List.sublistView(_samples, start * 2, end * 2);
      if (_speed[pass]?.read(frame + start * rate, target) != true) {
        if (!mixer.mix.overlaps(frame.floor(), until.ceil())) return false;
        target.fillRange(0, target.length, 0);
      }
    }
    return true;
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
    if (!_warned &&
        (_pages.failed ||
            (stream?.failed ?? false) ||
            _speed.values.any((s) => s.failed))) {
      _warned = true;
      init.reply.send(AudioFailure.decode);
    }
    final pending = _track.pendingFrames;
    if (pending == 0) _cursor.reset();
    if (_cursor.align(frame, rate, pending) && pending > 0) _track.reset();
    if (stream == null &&
        !(init.playSource && _prepareEdits(_cursor.next.floor(), rate)) &&
        !mixer.mix.overlaps(frame, (frame + rate * 12000).ceil())) {
      // An isolated freeze or a silent gap never needs an audio device.
      return;
    }
    final gain = math.pow((clock.volume / 100).clamp(0, 1), 3).toDouble();
    if (!_track.pump((samples) {
      if (_speed.isNotEmpty &&
          !_readEdits(_cursor.next, rate, samples.length ~/ 2)) {
        return false;
      }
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
        speedSamples: _speed.isEmpty ? null : _samples,
      );
      if (available) _cursor.advance(samples.length ~/ 2);
      return available;
    })) {
      reset();
      _missingDevice = Stopwatch()..start();
      init.reply.send(AudioFailure.output);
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
    if (stream != null) _closeStream(stream);
    for (final edit in _speed.values) {
      _closeStream(edit);
    }
    _speed.clear();
  }

  void _closeStream(LinearPcm stream) {
    _closing = Future.wait([_closing, stream.close()]).then((_) {});
  }

  Future<void> dispose() async {
    reset();
    _track.close();
    await Future.wait([_pages.clear(), _closing]);
  }
}
