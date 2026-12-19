import '../../../l10n/app_localizations.dart';
import '../../app/ui/units.dart';
import '../video_clock.dart';
import 'time_edit.dart';

/// What a creator learns after adding a time edit at the playhead.
///
/// [moved] is true when there was no room at the playhead and the edit
/// starts elsewhere, so the editor can show it. [message] explains a shorter
/// or moved edit and is null when the edit sits where it was asked for.
({bool moved, String? message}) timeInsertionNotice(
  AppLocalizations l10n, {
  required TimeKind kind,
  required Duration length,
  required Duration start,
  required Duration cursor,
  required Duration frame,
  required VideoClock clock,
}) {
  // A pause takes no footage, so it always fits at the playhead.
  if (kind == TimeKind.pause) return (moved: false, message: null);
  final moved = (start - cursor).abs() > frame;
  if (length < kind.duration) {
    final free = formatSeconds(l10n, length);
    return (
      moved: moved,
      message: moved
          ? l10n.timeAddedShorterMoved(free, kind.label, clock.format(start))
          : l10n.timeAddedShorter(free, kind.label),
    );
  }
  return (
    moved: moved,
    message: moved
        ? l10n.timeAddedMoved(kind.label, clock.format(start))
        : null,
  );
}
