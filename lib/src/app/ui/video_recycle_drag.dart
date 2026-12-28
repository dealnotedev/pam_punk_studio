import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'ripple_icon.dart';
import 'themes.dart';

part 'video_move_targets.dart';

class VideoMoveDestination {
  const VideoMoveDestination({
    required this.name,
    required this.path,
    this.displayPath,
  });

  final String name;
  final String path;
  final String? displayPath;

  String get _label => displayPath ?? path;
}

class VideoRecycleArea extends StatefulWidget {
  const VideoRecycleArea({
    super.key,
    required this.child,
    required this.binLabel,
    required this.releaseLabel,
    this.moveLabel = 'Move to',
    this.previousFoldersLabel = 'Previous folders',
    this.nextFoldersLabel = 'More folders',
    this.cancelLabel = 'Cancel',
  });

  final Widget child;
  final String binLabel;
  final String releaseLabel;
  final String moveLabel;
  final String previousFoldersLabel;
  final String nextFoldersLabel;
  final String cancelLabel;

  @override
  State<VideoRecycleArea> createState() => _VideoRecycleAreaState();
}

class _VideoRecycleAreaState extends State<VideoRecycleArea>
    with WidgetsBindingObserver {
  final _windowKey = GlobalKey();
  final _overlayFocus = FocusNode(debugLabel: 'Video recycle overlay');
  final _pointer = ValueNotifier(Offset.zero);
  final _target = ValueNotifier<_Drop>(_noDrop);
  late final AppLifecycleListener _lifecycle;
  _RecycleDrag? _drag;
  Timer? _scrollTimer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _cancel);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _cancel();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    _overlayFocus.dispose();
    _scrollTimer?.cancel();
    _pointer.dispose();
    _target.dispose();
    super.dispose();
  }

  RenderBox get _window =>
      _windowKey.currentContext!.findRenderObject()! as RenderBox;

  bool _start(
    _VideoRecycleSourceState source, {
    required Rect thumbnail,
    required Offset pointer,
    required FractionalOffset anchor,
    required bool keyboard,
  }) {
    if (_drag != null || _busy) return false;
    final window = _window;
    final folders = keyboard || source.widget.onMove == null
        ? const <VideoMoveDestination>[]
        : source.widget.destinations.toList(growable: false);
    final layout = folders.isEmpty
        ? null
        : _MoveListLayout.fit(
            window.size,
            thumbnail,
            _RecycleDrag.cardRect(
              window.size,
              window.globalToLocal(source._pressedAt),
              anchor,
            ),
            folders.length,
            MediaQuery.textScalerOf(context),
          );
    final drag = _RecycleDrag(
      source: source,
      name: source.widget.name,
      preview: source.widget.preview,
      onRecycle: source.widget.onRecycle,
      onMove: source.widget.onMove,
      folders: folders,
      layout: layout,
      bin:
          layout?.bin ??
          _RecycleCorner.farthestFrom(
            thumbnail.center,
            window.size,
          ).targetIn(window.size),
      anchor: anchor,
      keyboard: keyboard,
      previousFocus: FocusManager.instance.primaryFocus,
    );
    _pointer.value = window.globalToLocal(pointer);
    setState(() => _drag = drag);
    _updateTarget(drag, 0);
    // The focus node is attached when the overlay's first frame is built.
    _overlayFocus.requestFocus();
    return true;
  }

  void _move(_VideoRecycleSourceState source, Offset position) {
    final drag = _drag;
    if (drag == null || drag.source != source || drag.keyboard) return;
    _pointer.value = _window.globalToLocal(position);
    _updateTarget(drag, _target.value.first);
  }

  void _updateTarget(_RecycleDrag drag, int first) {
    final previous = _target.value;
    final next = drag.hit(_window.size, _pointer.value, first, previous.folder);
    _target.value = next;
    if (next.step == previous.step && _scrollTimer != null) return;
    _scrollTimer?.cancel();
    _scrollTimer = null;
    if (next.step == 0) return;
    _scrollTimer = Timer(const Duration(milliseconds: 420), () {
      _scrollTimer = Timer.periodic(
        const Duration(milliseconds: 170),
        (_) => _scroll(next.step),
      );
      _scroll(next.step);
    });
  }

  void _scroll(int step) {
    final drag = _drag;
    final layout = drag?.layout;
    if (drag == null || layout == null) return;
    final first = (_target.value.first + step).clamp(
      0,
      drag.folders.length - layout.rows,
    );
    _updateTarget(drag, first);
  }

  void _release(_VideoRecycleSourceState source, Offset position) {
    final drag = _drag;
    if (drag == null || drag.source != source || drag.keyboard) return;
    final window = _window;
    final selected = _target.value;
    final drop = drag.hit(
      window.size,
      window.globalToLocal(position),
      selected.first,
      selected.folder,
    );
    if ((drop.bin || drop.folder != null) && selected == drop) {
      unawaited(_accept(drop.folder));
    } else {
      _cancel();
    }
  }

  void _cancelSource(_VideoRecycleSourceState source) {
    if (_drag?.source == source) _cancel();
  }

  void _end(_RecycleDrag drag) {
    _scrollTimer?.cancel();
    _scrollTimer = null;
    drag.source._activeArea = null;
    setState(() => _drag = null);
    final previous = drag.previousFocus;
    if (previous != null &&
        previous.context != null &&
        previous.canRequestFocus) {
      previous.requestFocus();
    }
  }

  void _cancel() {
    final drag = _drag;
    if (drag != null) _end(drag);
  }

  Future<void> _accept(VideoMoveDestination? folder) async {
    final drag = _drag;
    if (drag == null || !drag.source.mounted) return;
    _busy = true;
    _end(drag);
    try {
      if (folder == null) {
        await drag.onRecycle();
      } else {
        await drag.onMove!(folder);
      }
    } finally {
      _busy = false;
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _cancel();
      } else if (_drag?.keyboard == true &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
        unawaited(_accept(null));
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final drag = _drag;
    return _VideoRecycleScope(
      area: this,
      child: Stack(
        key: _windowKey,
        fit: StackFit.expand,
        children: [
          widget.child,
          if (drag != null)
            Positioned.fill(
              child: Focus(
                focusNode: _overlayFocus,
                onKeyEvent: _onKey,
                child: Material(
                  type: MaterialType.transparency,
                  child: _VideoRecycleOverlay(
                    drag: drag,
                    pointer: _pointer,
                    target: _target,
                    labels: widget,
                    onScroll: _scroll,
                    onCancel: _cancel,
                    confirm: drag.keyboard
                        ? () => unawaited(_accept(null))
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _VideoRecycleScope extends InheritedWidget {
  const _VideoRecycleScope({required this.area, required super.child});

  final _VideoRecycleAreaState area;

  static _VideoRecycleAreaState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_VideoRecycleScope>()?.area;

  @override
  bool updateShouldNotify(_VideoRecycleScope oldWidget) =>
      area != oldWidget.area;
}

class VideoRecycleSource extends StatefulWidget {
  const VideoRecycleSource({
    super.key,
    required this.name,
    required this.preview,
    required this.onRecycle,
    required this.child,
    this.destinations = const [],
    this.onMove,
    this.thumbnailBottomInset = 0,
    this.onDragStart,
  });

  final String name;
  final Widget preview;
  final Future<void> Function() onRecycle;
  final Iterable<VideoMoveDestination> destinations;
  final Future<void> Function(VideoMoveDestination destination)? onMove;
  final Widget child;
  final double thumbnailBottomInset;
  final VoidCallback? onDragStart;

  @override
  State<VideoRecycleSource> createState() => _VideoRecycleSourceState();
}

class _VideoRecycleSourceState extends State<VideoRecycleSource> {
  _VideoRecycleAreaState? _activeArea;
  int? _pointerId;
  Offset _pressedAt = Offset.zero;
  Offset _position = Offset.zero;
  FractionalOffset _pressAnchor = FractionalOffset.center;
  bool _panAccepted = false;
  bool _pickupAttempted = false;

  void _start(_VideoRecycleAreaState area, {Offset? position}) {
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;
    final thumbnailHeight = math.max(
      0.0,
      render.size.height - widget.thumbnailBottomInset,
    );
    final window = area._window;
    final thumbnail = Rect.fromPoints(
      render.localToGlobal(Offset.zero, ancestor: window),
      render.localToGlobal(
        Offset(render.size.width, thumbnailHeight),
        ancestor: window,
      ),
    );
    if (area._start(
      this,
      thumbnail: thumbnail,
      pointer: position ?? window.localToGlobal(thumbnail.center),
      anchor: position == null ? FractionalOffset.center : _pressAnchor,
      keyboard: position == null,
    )) {
      _activeArea = area;
      widget.onDragStart?.call();
    }
  }

  void _movePointer(_VideoRecycleAreaState area) {
    if (!_panAccepted || _pointerId == null) return;
    final activeArea = _activeArea;
    if (activeArea != null) {
      activeArea._move(this, _position);
    } else if (!_pickupAttempted &&
        (_position - _pressedAt).distanceSquared >
            _RecyclePanRecognizer.pickupDistanceSquared) {
      _pickupAttempted = true;
      _start(area, position: _position);
    }
  }

  void _finishPointer(PointerEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    _panAccepted = false;
    _pickupAttempted = false;
    if (event is PointerUpEvent) {
      _activeArea?._release(this, event.position);
    } else {
      _activeArea?._cancelSource(this);
    }
  }

  @override
  void dispose() {
    final area = _activeArea;
    if (area != null && area._drag?.source == this) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (area.mounted) area._cancelSource(this);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final area = _VideoRecycleScope.maybeOf(context);
    if (area == null) return widget.child;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.delete): () => _start(area),
      },
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: area.widget.binLabel): () =>
              _start(area),
        },
        // Flutter reports a recognized pan as ended for both an up and a
        // cancel. Use the originating pointer to distinguish actual drops.
        child: Listener(
          onPointerDown: (event) {
            if (_pointerId != null || event.buttons != kPrimaryButton) return;
            final size = context.size;
            if (size == null || size.isEmpty) return;
            _pointerId = event.pointer;
            _pressedAt = _position = event.position;
            _pressAnchor = FractionalOffset.fromOffsetAndSize(
              event.localPosition,
              size,
            );
          },
          onPointerMove: (event) {
            if (event.pointer != _pointerId) return;
            if (event.buttons != kPrimaryButton) {
              _finishPointer(event);
              return;
            }
            _position = event.position;
            _movePointer(area);
          },
          onPointerUp: _finishPointer,
          onPointerCancel: _finishPointer,
          child: RawGestureDetector(
            excludeFromSemantics: true,
            gestures: {
              _RecyclePanRecognizer:
                  GestureRecognizerFactoryWithHandlers<_RecyclePanRecognizer>(
                    _RecyclePanRecognizer.new,
                    (recognizer) => recognizer.onStart = (_) {
                      _panAccepted = true;
                      _movePointer(area);
                    },
                  ),
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

final class _RecyclePanRecognizer extends PanGestureRecognizer {
  _RecyclePanRecognizer()
    : super(
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
      ) {
    onlyAcceptDragOnThreshold = true;
  }

  static const _pickupDistance = 10.0;
  static const pickupDistanceSquared = _pickupDistance * _pickupDistance;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved.abs() > _pickupDistance &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
}

typedef _Drop = ({bool bin, VideoMoveDestination? folder, int first, int step});
const _Drop _noDrop = (bin: false, folder: null, first: 0, step: 0);

class _RecycleDrag {
  const _RecycleDrag({
    required this.source,
    required this.name,
    required this.preview,
    required this.onRecycle,
    required this.onMove,
    required this.folders,
    required this.layout,
    required this.bin,
    required this.anchor,
    required this.keyboard,
    required this.previousFocus,
  });

  final _VideoRecycleSourceState source;
  final String name;
  final Widget preview;
  final Future<void> Function() onRecycle;
  final Future<void> Function(VideoMoveDestination destination)? onMove;
  final List<VideoMoveDestination> folders;
  final _MoveListLayout? layout;
  final Rect bin;
  final FractionalOffset anchor;
  final bool keyboard;
  final FocusNode? previousFocus;

  static const _clipSize = Size(164, 118);

  static Rect cardRect(Size window, Offset position, FractionalOffset anchor) {
    final size = Size(
      math.min(_clipSize.width, window.width),
      math.min(_clipSize.height, window.height),
    );
    return (position - anchor.alongSize(size)) & size;
  }

  Rect cardIn(Size window, Offset position) =>
      cardRect(window, position, anchor);

  _Drop hit(
    Size window,
    Offset pointer,
    int first,
    VideoMoveDestination? previous,
  ) {
    final card = cardIn(window, pointer);
    final tray = layout;
    if (tray != null) {
      if (!(Offset.zero & window).contains(pointer) ||
          tray.cancel.contains(pointer)) {
        return (bin: false, folder: null, first: first, step: 0);
      }
      if (tray.canScroll) {
        if (tray.up.contains(pointer) || tray.down.contains(pointer)) {
          final step = tray.up.contains(pointer)
              ? (first > 0 ? -1 : 0)
              : (first + tray.rows < folders.length ? 1 : 0);
          return (bin: false, folder: null, first: first, step: step);
        }
      }
      final folder = tray.overlappingFolder(card, folders, first, previous);
      if (folder != null) {
        return (bin: false, folder: folder, first: first, step: 0);
      }
    }
    return (
      bin: keyboard || card.overlaps(bin),
      folder: null,
      first: first,
      step: 0,
    );
  }
}

enum _RecycleCorner {
  topLeft(Alignment.topLeft),
  topRight(Alignment.topRight),
  bottomLeft(Alignment.bottomLeft),
  bottomRight(Alignment.bottomRight);

  const _RecycleCorner(this.alignment);

  final Alignment alignment;

  static const _inset = 14.0;
  static const _targetSize = Size(138, 108);

  Rect targetIn(Size window, {bool compact = false}) {
    final bounds = (Offset.zero & window).deflate(_inset);
    final target = compact ? const Size(106, 80) : _targetSize;
    return alignment.inscribe(
      Size(
        math.min(target.width, math.max(0, bounds.width)),
        math.min(target.height, math.max(0, bounds.height)),
      ),
      bounds,
    );
  }

  static _RecycleCorner farthestFrom(Offset origin, Size size) {
    var farthest = values.first;
    var greatestDistance = -1.0;
    for (final corner in values) {
      final distance = (corner.targetIn(size).center - origin).distanceSquared;
      if (distance > greatestDistance) {
        farthest = corner;
        greatestDistance = distance;
      }
    }
    return farthest;
  }
}

class _VideoRecycleOverlay extends StatelessWidget {
  const _VideoRecycleOverlay({
    required this.drag,
    required this.pointer,
    required this.target,
    required this.labels,
    required this.onScroll,
    required this.onCancel,
    this.confirm,
  });

  final _RecycleDrag drag;
  final ValueNotifier<Offset> pointer;
  final ValueNotifier<_Drop> target;
  final VideoRecycleArea labels;
  final ValueChanged<int> onScroll;
  final VoidCallback onCancel;
  final VoidCallback? confirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scrim = theme.surfacePrimary.withValues(
      alpha: theme.dark ? 0.78 : 0.75,
    );
    return BlockSemantics(
      child: MouseRegion(
        cursor: drag.keyboard ? MouseCursor.defer : SystemMouseCursors.grabbing,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final window = constraints.biggest;
            return Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent &&
                    event.scrollDelta.dy != 0 &&
                    drag.layout?.canScroll == true) {
                  GestureBinding.instance.pointerSignalResolver.register(
                    event,
                    (_) {
                      onScroll(event.scrollDelta.dy.sign.toInt());
                    },
                  );
                }
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ModalBarrier(color: scrim, dismissible: false),
                  ),
                  Positioned.fromRect(
                    rect: drag.bin,
                    child: ValueListenableBuilder<_Drop>(
                      valueListenable: target,
                      builder: (context, drop, _) => _RecycleTarget(
                        binLabel: labels.binLabel,
                        releaseLabel: labels.releaseLabel,
                        compact: drag.layout != null,
                        open: drop.bin,
                        keyboard: drag.keyboard,
                        confirm: confirm,
                      ),
                    ),
                  ),
                  ValueListenableBuilder<Offset>(
                    valueListenable: pointer,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: ValueListenableBuilder<_Drop>(
                          valueListenable: target,
                          builder: (context, drop, _) => ColorFiltered(
                            colorFilter: ColorFilter.mode(
                              drop.bin && !drag.keyboard
                                  ? theme.colorScheme.error.withValues(
                                      alpha: 0.36,
                                    )
                                  : Colors.transparent,
                              BlendMode.srcATop,
                            ),
                            child: _LiftedVideo(
                              name: drag.name,
                              preview: drag.preview,
                              moving: drop.folder != null,
                            ),
                          ),
                        ),
                      ),
                    ),
                    builder: (context, position, child) => Positioned.fromRect(
                      rect: drag.cardIn(window, position),
                      child: child!,
                    ),
                  ),
                  // Keep the destination and its path legible under the pointer.
                  if (drag.layout case final layout?) ...[
                    Positioned.fromRect(
                      rect: layout.rect,
                      child: ValueListenableBuilder<_Drop>(
                        valueListenable: target,
                        builder: (context, drop, _) => _MoveList(
                          layout: layout,
                          folders: drag.folders,
                          drop: drop,
                          labels: labels,
                          onScroll: onScroll,
                          onCancel: onCancel,
                        ),
                      ),
                    ),
                    ValueListenableBuilder<_Drop>(
                      valueListenable: target,
                      builder: (context, drop, _) => drop.folder == null
                          ? const SizedBox.shrink()
                          : _MovePath(
                              layout: layout,
                              window: window,
                              path: drop.folder!._label,
                            ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LiftedVideo extends StatelessWidget {
  const _LiftedVideo({
    required this.name,
    required this.preview,
    required this.moving,
  });

  final String name;
  final Widget preview;
  final bool moving;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: theme.cardDecoration.copyWith(
          color: theme.galleryCardSurface,
          border: Border.all(
            color: moving ? theme.colorScheme.secondary : theme.accentColor,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: ColoredBox(color: theme.surfaceTertiary, child: preview),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(3, 4, 3, 2),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecycleTarget extends StatelessWidget {
  const _RecycleTarget({
    required this.binLabel,
    required this.releaseLabel,
    required this.open,
    required this.keyboard,
    required this.compact,
    this.confirm,
  });

  final String binLabel;
  final String releaseLabel;
  final bool open;
  final bool keyboard;
  final bool compact;
  final VoidCallback? confirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = compact
        ? theme.layerStickerColor
        : theme.colorScheme.secondary;
    final border = open ? active : theme.accentColor;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 210);
    final label = open && !keyboard ? releaseLabel : binLabel;
    return Semantics(
      button: true,
      label: label,
      onTap: confirm,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          shape: BeveledRectangleBorder(
            side: BorderSide(color: border, width: open ? 1.6 : 1),
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(13),
              bottomLeft: Radius.circular(13),
              topLeft: Radius.circular(6),
              bottomRight: Radius.circular(6),
            ),
          ),
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              Color.alphaBlend(
                border.withValues(alpha: 0.10),
                theme.surfaceSecondary,
              ),
              theme.surfaceSecondary,
            ],
          ),
          shadows: open
              ? [
                  BoxShadow(
                    color: active.withValues(alpha: theme.dark ? 0.21 : 0.13),
                    blurRadius: 18,
                  ),
                ]
              : theme.cardShadow,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: 73,
                    height: 63,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: open ? 1 : 0),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      builder: (context, openness, _) => CustomPaint(
                        painter: _RecycleBinPainter(
                          openness: openness,
                          body: theme.accentColor,
                          shaded: theme.accentSubtle,
                          outline: Color.lerp(
                            theme.accentColor,
                            active,
                            openness,
                          )!,
                          interior: theme.inputBackground,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 27, left: 1),
                          child: Center(
                            child: PunkIcon(
                              PunkGlyph.recycle,
                              size: 19,
                              color: Color.lerp(
                                theme.textColorPrimary,
                                theme.positiveColor,
                                openness,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const Gap(2),
              ExcludeSemantics(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: open ? active : theme.textColorPrimary,
                    decoration: TextDecoration.none,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    letterSpacing: 0.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecycleBinPainter extends CustomPainter {
  const _RecycleBinPainter({
    required this.openness,
    required this.body,
    required this.shaded,
    required this.outline,
    required this.interior,
  });

  final double openness;
  final Color body;
  final Color shaded;
  final Color outline;
  final Color interior;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 73, size.height / 63);
    final face = Path()
      ..moveTo(13, 28)
      ..lineTo(60, 28)
      ..lineTo(56, 54)
      ..lineTo(50, 60)
      ..lineTo(23, 60)
      ..lineTo(17, 55)
      ..close();
    final edge = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.bevel;
    canvas.drawPath(
      face,
      Paint()
        ..shader = LinearGradient(
          colors: [Color.lerp(body, shaded, 0.48)!, shaded],
        ).createShader(const Rect.fromLTWH(13, 28, 47, 32)),
    );
    canvas.drawPath(face, edge);
    final opening = const BeveledRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(4)),
    ).getOuterPath(const Rect.fromLTWH(12, 24, 49, 10));
    canvas.drawPath(opening, Paint()..color = interior);
    canvas.drawPath(opening, edge);

    canvas.translate(13 - 2 * openness, 26 - 2 * openness);
    canvas.rotate(-0.46 * openness);
    final lid = Path()
      ..moveTo(-2, -4)
      ..lineTo(45, -4)
      ..lineTo(49, 0)
      ..lineTo(46, 5)
      ..lineTo(-2, 5)
      ..close();
    canvas.drawPath(lid, Paint()..color = Color.lerp(shaded, body, 0.42)!);
    canvas.drawPath(lid, edge);
    canvas.drawPath(
      Path()
        ..moveTo(17, -4)
        ..lineTo(17, -9)
        ..lineTo(29, -9)
        ..lineTo(29, -4),
      edge,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RecycleBinPainter oldDelegate) =>
      openness != oldDelegate.openness ||
      body != oldDelegate.body ||
      shaded != oldDelegate.shaded ||
      outline != oldDelegate.outline ||
      interior != oldDelegate.interior;
}
