import '../app/ui/timecode.dart';
import 'text/caption_controller.dart';

/// The single clock of the layer editor. 0:00 is the first frame of the
/// exported video, with or without Speed & Time edits. Positions before the
/// cut are negative and positions after it continue past the video length.
///
/// The clock converts only what is shown and typed. Timeline positions (the
/// cut start plus the time in the edited video) and saved projects keep
/// their own coordinates.
extension type const VideoClock(Duration origin) {
  /// The layer editor counts from the start of the cut.
  VideoClock.of(CaptionController controller)
    : origin = controller.framing.start;

  /// Recording time. The simple trim view and the Precise trim Start and
  /// End fields show positions in the original recording.
  static const recording = VideoClock(Duration.zero);

  /// The time shown for a timeline position.
  Duration show(Duration position) => position - origin;

  /// The timeline position of a time typed on this clock.
  Duration read(Duration time) => time + origin;

  String format(Duration position, {bool showMilliseconds = true}) =>
      timecode(show(position), showMilliseconds: showMilliseconds);

  String formatExact(Duration position) => editableTimecode(show(position));
}
