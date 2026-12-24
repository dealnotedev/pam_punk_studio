import 'dart:math' as math;

/// Slow Motion holds its target speed between optional transitions to 1×.
/// Each transition occupies a quarter of the edited section's output time.
enum SlowMotionCurve {
  constant(enter: false, exit: false),
  easeIn(enter: true, exit: false),
  easeOut(enter: false, exit: true),
  easeInOut(enter: true, exit: true);

  const SlowMotionCurve({required this.enter, required this.exit});
  final bool enter, exit;
  static const transition = .25;

  double speedAt(double t, double speed) {
    if (enter && t < transition) {
      return SpeedCurve.easeInOut.speedAt(t / transition, 1, speed);
    }
    if (exit && t > 1 - transition) {
      return SpeedCurve.easeInOut.speedAt((1 - t) / transition, 1, speed);
    }
    return speed;
  }

  double meanSpeed(double speed) {
    // Each transition averages the target and normal speed.
    final edges = (enter ? 1 : 0) + (exit ? 1 : 0);
    return speed + edges * transition * (1 - speed) / 2;
  }

  /// Integrate the extra speed above the plateau at each end. The integral
  /// of smoothstep from zero to u is u³(1 − u/2).
  double sourceFraction(double t, double speed) {
    if (this == constant || speed == 1 || t == 0 || t == 1) return t;
    double edge(double distance) {
      if (distance >= transition) return 0;
      final u = 1 - distance / transition;
      return u * u * u * (1 - u / 2);
    }

    final extra = (enter ? .5 - edge(t) : 0) + (exit ? edge(1 - t) : 0);
    return (t * speed + (1 - speed) * transition * extra) / meanSpeed(speed);
  }

  double outputFraction(double s, double speed) {
    if (this == constant || speed == 1 || s == 0 || s == 1) return s;
    final mean = meanSpeed(speed);
    final distance = s * mean;
    final edge = transition * (1 + speed) / 2;
    double invert(double d) =>
        transition * SpeedCurve.easeInOut.outputFraction(d / edge, 1, speed);
    if (enter && distance < edge) return invert(distance);
    if (exit && mean - distance < edge) return 1 - invert(mean - distance);
    return (distance - (enter ? transition * (1 - speed) / 2 : 0)) / speed;
  }
}

/// Playback speed varies over normalized video time, from 0 to 1.
enum SpeedCurve {
  linear,
  easeIn,
  easeOut,
  easeInOut;

  double speedAt(double t, double initial, double end) {
    final progress = switch (this) {
      linear => t,
      easeIn => t * t,
      easeOut => t * (2 - t),
      easeInOut => t * t * (3 - 2 * t),
    };
    return initial + (end - initial) * progress;
  }

  /// Integral of the speed over the whole ramp. A quadratic ramp spends
  /// more time near the speed at its flatter end.
  double meanSpeed(double initial, double end) => switch (this) {
    linear || easeInOut => (initial + end) / 2,
    easeIn => (2 * initial + end) / 3,
    easeOut => (initial + 2 * end) / 3,
  };

  /// Distance into the recording at video time [t]. Integrate speed up
  /// to [t] and divide by the total distance to reach both endpoints.
  double sourceFraction(double t, double initial, double end) {
    if (t == 0 || t == 1 || initial == end) return t;
    final progress = switch (this) {
      linear => t / 2,
      easeIn => t * t / 3,
      easeOut => t * (1 - t / 3),
      easeInOut => t * t * (1 - t / 2),
    };
    return t * (initial + (end - initial) * progress) / meanSpeed(initial, end);
  }

  /// Video time at recording fraction [s].
  double outputFraction(double s, double initial, double end) {
    if (s == 0 || s == 1 || initial == end) return s;
    if (this == linear) {
      // The rationalized inverse stays stable for nearly equal speeds.
      return s *
          (initial + end) /
          (initial + math.sqrt(initial * initial * (1 - s) + end * end * s));
    }
    // Newton's method uses the speed as the derivative of distance.
    // Speeds are positive, so the solution is unique even at 0.125×.
    final mean = meanSpeed(initial, end);
    var t = s;
    for (var i = 0; i < 12; i++) {
      final error = sourceFraction(t, initial, end) - s;
      final next = (t - error * mean / speedAt(t, initial, end)).clamp(
        0.0,
        1.0,
      );
      if ((next - t).abs() < 1e-14) return next;
      t = next;
    }
    return t;
  }
}
