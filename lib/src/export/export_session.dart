import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../media/audio_mix.dart';
import '../media/time_plan.dart';
import '../media/timeline_thumbnails.dart';
import '../media/video_engine.dart';
import '../media/video_effects.dart';
import '../media/video_overlay.dart';
import 'encoding_plan.dart';
import 'frame_interpolation.dart';

enum ExportStatus { ready, running, cancelling, cancelled, succeeded, failed }

typedef _StartEncoding = EncodeTask Function(void Function(EncodeProgress));
typedef EncodingFrameReader = Future<Uint8List?> Function(
  int attempt,
  ThumbnailCancellation cancellation,
);

/// Owns one export from preparation through publication or cancellation.
final class ExportSession extends ChangeNotifier {
  ExportSession({
    required String sourceName,
    required ExportPlan plan,
    required EncodeTask Function(void Function(EncodeProgress)) startEncoding,
    Future<void> Function()? prepare,
    EncodingFrameReader? readFrame,
  }) : this._(
         sourceName: sourceName,
         plan: plan,
         resolveEncoding: (_) => startEncoding,
         prepare: prepare,
         readFrame: readFrame,
       );

  ExportSession._({
    required this.sourceName,
    required this.plan,
    required this._resolveEncoding,
    required this._prepare,
    required this.readFrame,
  });

  factory ExportSession.forClip({
    required VideoEngine engine,
    required VideoInfo video,
    required Duration start,
    required Duration end,
    required ExportPlan plan,
    required Directory outputDirectory,
    List<VideoOverlay> overlays = const [],
    TimePlan? timing,
    FrameInterpolation interpolation = FrameInterpolation.repeat,
    VideoEffects? effects,
    AudioMix? audio,
    Future<void> Function()? prepare,
  }) {
    final sourceName = File(video.path).uri.pathSegments.last;
    final frameOffset = math.Random().nextDouble();
    return ExportSession._(
      sourceName: sourceName,
      plan: plan,
      prepare: prepare,
      readFrame: plan.isAudioOnly
          ? null
          : (attempt, cancellation) => engine.encodingFrame(
              video: video,
              start: start,
              end: end,
              plan: plan,
              frameOffset: frameOffset,
              attempt: attempt,
              cancellation: cancellation,
            ),
      resolveEncoding: (onStage) async {
        final path = await _nextOutputPath(
          outputDirectory,
          sourceName,
          start,
          end,
          plan.extension,
        );
        return (report) => engine.encode(
          video: video,
          start: start,
          end: end,
          outputPath: path,
          overlays: overlays,
          timing: timing,
          interpolation: interpolation,
          effects: effects,
          audio: audio,
          plan: plan,
          onStage: onStage,
          onProgress: report,
        );
      },
    );
  }

  final String sourceName;
  final ExportPlan plan;
  final EncodingFrameReader? readFrame;
  final FutureOr<_StartEncoding> Function(ValueChanged<EncodeStage>)
  _resolveEncoding;
  final Future<void> Function()? _prepare;
  final _completed = Completer<void>();

  EncodeTask? _task;
  ExportStatus _status = ExportStatus.ready;
  ExportStatus get status => _status;
  EncodeStage _stage = EncodeStage.preparing;
  EncodeStage get stage => _stage;
  EncodeProgress? _progress;
  EncodeProgress? get progress => _progress;

  // Software fallback resets the attempt counter. A decoder restart can
  // also reset the work done without changing the encoder's attempt number.
  int _frameAttempt = 1;
  int get frameAttempt => _frameAttempt;

  File? _output;
  File? get output => _output;
  bool _canSendToPhone = false;
  bool get canSendToPhone => _canSendToPhone;
  Object? _error;
  Object? get error => _error;

  /// Completes after the result is available and the encoder has cleaned up.
  Future<void> start() {
    if (_status == ExportStatus.ready) {
      _status = ExportStatus.running;
      notifyListeners();
      unawaited(_run());
    }
    return _completed.future;
  }

  /// Requests cancellation and waits for any active encoder to finish cleanup.
  Future<void> cancel() {
    if (_status == ExportStatus.ready) {
      _finish(ExportStatus.cancelled);
    } else if (_status == ExportStatus.running) {
      _status = ExportStatus.cancelling;
      _task?.cancel();
      notifyListeners();
    }
    return _completed.future;
  }

  Future<void> _run() async {
    ExportStatus outcome;
    try {
      _checkCancelled();
      await _prepare?.call();
      _checkCancelled();
      final startEncoding = await _resolveEncoding(_setStage);
      _checkCancelled();
      final task = _task = startEncoding(_report);
      if (_status == ExportStatus.cancelling) task.cancel();
      final output = await task.result;
      // Cancellation during encoder cleanup must still prevent publication.
      _checkCancelled();
      final canSend =
          plan.canSendToPhone &&
          (plan.sizeLimitBytes <= phoneMaxBytes ||
              await _fitsPhoneLimit(output));
      _checkCancelled();
      _output = output;
      _canSendToPhone = canSend;
      outcome = ExportStatus.succeeded;
    } on EncodeCancelled {
      outcome = ExportStatus.cancelled;
    } catch (error) {
      if (_status == ExportStatus.cancelling) {
        outcome = ExportStatus.cancelled;
      } else {
        _error = error;
        outcome = ExportStatus.failed;
      }
    }
    _task = null;
    _finish(outcome);
  }

  // A larger Discord preset can still produce a small enough file to send.
  static Future<bool> _fitsPhoneLimit(File output) async {
    try {
      final bytes = await output.length();
      return bytes > 0 && bytes <= phoneMaxBytes;
    } on FileSystemException {
      // Keep the successful local export available if its size is unknown.
      return false;
    }
  }

  void _checkCancelled() {
    if (_status == ExportStatus.cancelling) throw const EncodeCancelled();
  }

  void _setStage(EncodeStage stage) {
    if (_status != ExportStatus.running || _stage == stage) return;
    _stage = stage;
    notifyListeners();
  }

  void _report(EncodeProgress progress) {
    if (_status != ExportStatus.running) return;
    final previous = _progress;
    if (previous == null) {
      _frameAttempt = progress.attempt;
    } else if (previous.attempt != progress.attempt ||
        (previous.plan ?? plan).encoder != (progress.plan ?? plan).encoder ||
        progress.attemptFraction < previous.attemptFraction) {
      _frameAttempt++;
    }
    _stage = EncodeStage.encoding;
    _progress = progress;
    notifyListeners();
  }

  void _finish(ExportStatus status) {
    _status = status;
    _completed.complete();
    notifyListeners();
  }

  static Future<String> _nextOutputPath(
    Directory directory,
    String filename,
    Duration start,
    Duration end,
    String extension,
  ) async {
    final dot = filename.lastIndexOf('.');
    final stem = (dot > 0 ? filename.substring(0, dot) : filename).replaceAll(
      RegExp(r'[. ]+$'),
      '',
    );
    final prefix = stem.characters.take(90).toString();
    final base =
        '${prefix.isEmpty ? 'clip' : prefix} - ${start.inMilliseconds}-${end.inMilliseconds}';
    final separator = Platform.pathSeparator;
    var output = '${directory.path}$separator$base.$extension';
    var suffix = 2;
    while (await FileSystemEntity.type(output, followLinks: false) !=
        FileSystemEntityType.notFound) {
      output = '${directory.path}$separator$base (${suffix++}).$extension';
    }
    return output;
  }
}
