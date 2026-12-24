import 'package:flutter/foundation.dart' show immutable;

import '../../media/speed_curve.dart';

/// Default spans are measured on the original recording.
enum TimeKind {
  slowMotion('Slow Motion', 1250),
  speedUp('Speed Up', 2000),
  speedRamp('Speed Ramp', 1800),
  freezeFrame('Freeze & Skip', 500),
  pause('Pause', 0),
  reverse('Reverse', 1200),
  replay('Replay', 900),
  boomerang('Boomerang', 650),
  stutter('Stutter', 120);

  const TimeKind(this.label, this._milliseconds);
  final String label;
  final int _milliseconds;

  /// Only speed changes allow a trim handle inside their footage.
  bool get isSpeedChange => switch (this) {
    slowMotion || speedUp || speedRamp => true,
    pause || freezeFrame || reverse || replay || boomerang || stutter => false,
  };

  bool get holdsFrame => this == pause || this == freezeFrame;

  bool get supportsPreservePitch => this == slowMotion || this == speedUp;

  // Source ranges are half-open. Reserve only the insertion timestamp
  // for a pause, regardless of its visible duration on the result ruler.
  Duration get duration => this == pause
      ? const Duration(microseconds: 1)
      : Duration(milliseconds: _milliseconds);
}

/// A non-overlapping change to playback of a source interval.
@immutable
final class TimeEdit {
  const TimeEdit({
    required this.kind,
    this.speed = 1,
    double? endSpeed,
    this.curve = SpeedCurve.linear,
    this.slowCurve = SlowMotionCurve.constant,
    this.hold = const Duration(seconds: 1),
    this.repeats = 2,
    this.muteAudio = false,
    this.preservePitch = true,
  }) : endSpeed = endSpeed ?? speed;

  factory TimeEdit.defaults(TimeKind kind) => switch (kind) {
    TimeKind.slowMotion => TimeEdit(kind: kind, speed: .5),
    TimeKind.speedUp => TimeEdit(kind: kind, speed: 2),
    TimeKind.speedRamp => TimeEdit(kind: kind, speed: .5, endSpeed: 2),
    TimeKind.stutter => TimeEdit(kind: kind, repeats: 4),
    _ => TimeEdit(kind: kind),
  };

  static const minSpeed = .125;
  static const maxSpeed = 8.0;
  static const minRepeats = 2;
  static const maxRepeats = 8;
  static const minHold = Duration(milliseconds: 50);
  static const maxHold = Duration(seconds: 10);

  final TimeKind kind;
  final double speed, endSpeed;
  final SpeedCurve curve;
  final SlowMotionCurve slowCurve;
  final Duration hold;

  /// Includes the first play of a replay or stutter.
  final int repeats;

  /// Affects the original recording only. Sound FX have their own mute flag.
  final bool muteAudio;

  /// Keep the original audio's pitch during Slow Motion and Speed Up.
  final bool preservePitch;

  bool get hasVariableSpeed =>
      kind == TimeKind.speedRamp || slowCurve != SlowMotionCurve.constant;

  int get passCount => switch (kind) {
    TimeKind.boomerang => 3,
    TimeKind.replay || TimeKind.stutter => repeats,
    _ => 1,
  };

  bool get isValid =>
      (kind == TimeKind.speedRamp || curve == SpeedCurve.linear) &&
      (slowCurve == SlowMotionCurve.constant ||
          kind == TimeKind.slowMotion && speed <= 1) &&
      speed >= minSpeed &&
      speed <= maxSpeed &&
      endSpeed >= minSpeed &&
      endSpeed <= maxSpeed &&
      repeats >= minRepeats &&
      repeats <= maxRepeats &&
      hold >= minHold &&
      hold <= maxHold;

  /// Signed playback speed at a normalized position on the output clock.
  double speedAt(double progress, {Duration? input}) {
    final t = progress.clamp(0.0, 1.0);
    return switch (kind) {
      TimeKind.slowMotion => slowCurve.speedAt(t, speed),
      TimeKind.speedUp => speed,
      TimeKind.speedRamp => curve.speedAt(t, speed, endSpeed),
      TimeKind.freezeFrame => 0,
      TimeKind.pause =>
        outputDuration(input ?? kind.duration) * t < hold ? 0 : 1,
      TimeKind.reverse => -1,
      TimeKind.boomerang => t >= 1 / 3 && t < 2 / 3 ? -1 : 1,
      TimeKind.replay || TimeKind.stutter => 1,
    };
  }

  /// Recording progress for a speed change on the normalized video clock.
  double sourceFraction(double t) => switch (kind) {
    TimeKind.slowMotion => slowCurve.sourceFraction(t, speed),
    TimeKind.speedRamp => curve.sourceFraction(t, speed, endSpeed),
    _ => t,
  };

  /// A ramp plays the recording at the mean speed of its curve.
  /// A freeze replaces the selected span, while a pause holds its first
  /// frame before playing the entire span.
  Duration outputDuration(Duration input) {
    if (input <= Duration.zero) return Duration.zero;
    return switch (kind) {
      TimeKind.slowMotion => Duration(
        microseconds: (input.inMicroseconds / slowCurve.meanSpeed(speed))
            .round(),
      ),
      TimeKind.speedUp => Duration(
        microseconds: (input.inMicroseconds / speed).round(),
      ),
      TimeKind.speedRamp => Duration(
        microseconds: (input.inMicroseconds / curve.meanSpeed(speed, endSpeed))
            .round(),
      ),
      TimeKind.freezeFrame => hold,
      TimeKind.pause => hold + input,
      TimeKind.reverse => input,
      TimeKind.boomerang ||
      TimeKind.replay ||
      TimeKind.stutter => input * passCount,
    };
  }

  /// Invert a proportional speed or repeat edit within [available]. Stop
  /// at the last recording microsecond that does not add an output frame.
  Duration inputForOutput(Duration desired, Duration available) {
    if (desired <= Duration.zero) return Duration.zero;
    final output = outputDuration(available);
    if (desired >= output) return available;
    const us = Duration(microseconds: 1);
    var length = available * (desired.inMicroseconds / output.inMicroseconds);
    while (outputDuration(length + us) <= desired) {
      length += us;
    }
    while (length > us && outputDuration(length) > desired) {
      length -= us;
    }
    return length;
  }

  TimeEdit copyWith({
    TimeKind? kind,
    double? speed,
    double? endSpeed,
    SpeedCurve? curve,
    SlowMotionCurve? slowCurve,
    Duration? hold,
    int? repeats,
    bool? muteAudio,
    bool? preservePitch,
  }) => TimeEdit(
    kind: kind ?? this.kind,
    speed: speed ?? this.speed,
    endSpeed: endSpeed ?? this.endSpeed,
    curve: (kind ?? this.kind) == TimeKind.speedRamp
        ? curve ?? this.curve
        : SpeedCurve.linear,
    slowCurve: (kind ?? this.kind) == TimeKind.slowMotion
        ? slowCurve ?? this.slowCurve
        : SlowMotionCurve.constant,
    hold: hold ?? this.hold,
    repeats: repeats ?? this.repeats,
    muteAudio: muteAudio ?? this.muteAudio,
    preservePitch: preservePitch ?? this.preservePitch,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'speed': speed,
    'endSpeed': endSpeed,
    if (kind == TimeKind.speedRamp) 'curve': curve.name,
    if (slowCurve != SlowMotionCurve.constant) 'slowCurve': slowCurve.name,
    'holdUs': hold.inMicroseconds,
    'repeats': repeats,
    'muteAudio': muteAudio,
    'preservePitch': preservePitch,
  };

  factory TimeEdit.fromJson(Map<String, dynamic> json) {
    if (json case {
      'kind': String name,
      'speed': num speed,
      'endSpeed': num endSpeed,
      'holdUs': int holdUs,
      'repeats': int repeats,
      'muteAudio': bool muteAudio,
    }) {
      final kind = TimeKind.values.asNameMap()[name];
      final curve = json.containsKey('curve')
          ? SpeedCurve.values.asNameMap()[json['curve']]
          : SpeedCurve.linear;
      final slowCurve = json.containsKey('slowCurve')
          ? SlowMotionCurve.values.asNameMap()[json['slowCurve']]
          : SlowMotionCurve.constant;
      final preservePitch = json.containsKey('preservePitch')
          ? json['preservePitch']
          : true;
      if (kind != null &&
          curve != null &&
          slowCurve != null &&
          preservePitch is bool) {
        final value = TimeEdit(
          kind: kind,
          speed: speed.toDouble(),
          endSpeed: endSpeed.toDouble(),
          curve: curve,
          slowCurve: slowCurve,
          hold: Duration(microseconds: holdUs),
          repeats: repeats,
          muteAudio: muteAudio,
          preservePitch: preservePitch,
        );
        if (value.isValid) return value;
      }
    }
    throw const FormatException('Invalid time edit');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimeEdit &&
          kind == other.kind &&
          speed == other.speed &&
          endSpeed == other.endSpeed &&
          curve == other.curve &&
          slowCurve == other.slowCurve &&
          hold == other.hold &&
          repeats == other.repeats &&
          muteAudio == other.muteAudio &&
          preservePitch == other.preservePitch;

  @override
  int get hashCode => Object.hash(
    kind,
    speed,
    endSpeed,
    curve,
    slowCurve,
    hold,
    repeats,
    muteAudio,
    preservePitch,
  );
}
