import 'package:material_ui/material_ui.dart';

/// The compact menu is only shown on the library screen.
class LibraryLayout extends InheritedWidget {
  const LibraryLayout({
    super.key,
    required double workspaceWidth,
    required this.videoOpen,
    required super.child,
  }) : compact = workspaceWidth < 1000;

  final bool compact;
  final bool videoOpen;
  double get paneWidth => compact ? 96 : 248;
  bool get showQueue => videoOpen && !compact;

  static LibraryLayout? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryLayout>();

  @override
  bool updateShouldNotify(LibraryLayout oldWidget) =>
      videoOpen != oldWidget.videoOpen || compact != oldWidget.compact;
}
