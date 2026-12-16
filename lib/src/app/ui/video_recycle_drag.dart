import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'themes.dart';

class VideoRecycleArea extends StatefulWidget {
  const VideoRecycleArea({
    super.key,
    required this.child,
    required this.binLabel,
    required this.releaseLabel,
  });

  final Widget child;
  final String binLabel;
  final String releaseLabel;

  @override
  State<VideoRecycleArea> createState() => _VideoRecycleAreaState();
}

class _VideoRecycleAreaState extends State<VideoRecycleArea>
    with WidgetsBindingObserver {
  final _windowKey = GlobalKey();
  final _overlayFocus = FocusNode(debugLabel: 'Video recycle overlay');
  final _pointer = ValueNotifier(Offset.zero);
  final _open = ValueNotifier(false);
  late final AppLifecycleListener _lifecycle;
  _RecycleDrag? _drag;
  bool _recycling = false;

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
    _pointer.dispose();
    _open.dispose();
    super.dispose();
  }

  RenderBox get _window =>
      _windowKey.currentContext!.findRenderObject()! as RenderBox;

  bool _start(
    _VideoRecycleSourceState source, {
    required Offset origin,
    required Offset pointer,
    required FractionalOffset anchor,
    required bool keyboard,
  }) {
    if (_drag != null || _recycling) return false;
    final window = _window;
    final localOrigin = window.globalToLocal(origin);
    final corner = _RecycleCorner.farthestFrom(localOrigin, window.size);
    final drag = _RecycleDrag(
      source: source,
      name: source.widget.name,
      preview: source.widget.preview,
      onRecycle: source.widget.onRecycle,
      corner: corner,
      anchor: anchor,
      keyboard: keyboard,
      previousFocus: FocusManager.instance.primaryFocus,
    );
    _pointer.value = window.globalToLocal(pointer);
    _open.value = keyboard || drag.overlapsBin(window.size, _pointer.value);
    setState(() => _drag = drag);
    // The focus node is attached when the overlay's first frame is built.
    _overlayFocus.requestFocus();
    return true;
  }

  void _move(_VideoRecycleSourceState source, Offset position) {
    final drag = _drag;
    if (drag == null || drag.source != source || drag.keyboard) return;
    final window = _window;
    _pointer.value = window.globalToLocal(position);
    _open.value = drag.overlapsBin(window.size, _pointer.value);
  }

  void _release(_VideoRecycleSourceState source, Offset position) {
    final drag = _drag;
    if (drag == null || drag.source != source || drag.keyboard) return;
    final window = _window;
    if (_open.value &&
        drag.overlapsBin(window.size, window.globalToLocal(position))) {
      unawaited(_recycle());
    } else {
      _cancel();
    }
  }

  void _cancelSource(_VideoRecycleSourceState source) {
    if (_drag?.source == source) _cancel();
  }

  void _end(_RecycleDrag drag) {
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

  Future<void> _recycle() async {
    final drag = _drag;
    if (drag == null || !drag.source.mounted) return;
    _recycling = true;
    _end(drag);
    try {
      await drag.onRecycle();
    } finally {
      _recycling = false;
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _cancel();
      } else if (_drag?.keyboard == true &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
        unawaited(_recycle());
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
                    open: _open,
                    binLabel: widget.binLabel,
                    releaseLabel: widget.releaseLabel,
                    confirm: drag.keyboard ? () => unawaited(_recycle()) : null,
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
    this.thumbnailBottomInset = 0,
    this.onDragStart,
  });

  final String name;
  final Widget preview;
  final Future<void> Function() onRecycle;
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
    final origin = render.localToGlobal(
      Offset(render.size.width / 2, thumbnailHeight / 2),
    );
    if (area._start(
      this,
      origin: origin,
      pointer: position ?? origin,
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

class _RecycleDrag {
  const _RecycleDrag({
    required this.source,
    required this.name,
    required this.preview,
    required this.onRecycle,
    required this.corner,
    required this.anchor,
    required this.keyboard,
    required this.previousFocus,
  });

  final _VideoRecycleSourceState source;
  final String name;
  final Widget preview;
  final Future<void> Function() onRecycle;
  final _RecycleCorner corner;
  final FractionalOffset anchor;
  final bool keyboard;
  final FocusNode? previousFocus;

  static const _clipSize = Size(164, 118);

  Rect cardIn(Size window, Offset position) {
    final size = Size(
      math.min(_clipSize.width, window.width),
      math.min(_clipSize.height, window.height),
    );
    return (position - anchor.alongSize(size)) & size;
  }

  bool overlapsBin(Size window, Offset position) =>
      cardIn(window, position).overlaps(corner.targetIn(window));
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

  Rect targetIn(Size window) {
    final bounds = (Offset.zero & window).deflate(_inset);
    return alignment.inscribe(
      Size(
        math.min(_targetSize.width, math.max(0, bounds.width)),
        math.min(_targetSize.height, math.max(0, bounds.height)),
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
    required this.open,
    required this.binLabel,
    required this.releaseLabel,
    this.confirm,
  });

  final _RecycleDrag drag;
  final ValueNotifier<Offset> pointer;
  final ValueNotifier<bool> open;
  final String binLabel;
  final String releaseLabel;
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
            final target = drag.corner.targetIn(window);
            return Stack(
              children: [
                Positioned.fill(
                  child: ModalBarrier(color: scrim, dismissible: false),
                ),
                Positioned.fromRect(
                  rect: target,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: open,
                    builder: (context, isOpen, _) => _RecycleTarget(
                      binLabel: binLabel,
                      releaseLabel: releaseLabel,
                      open: isOpen,
                      keyboard: drag.keyboard,
                      confirm: confirm,
                    ),
                  ),
                ),
                ValueListenableBuilder<Offset>(
                  valueListenable: pointer,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: open,
                        child: _LiftedVideo(
                          name: drag.name,
                          preview: drag.preview,
                        ),
                        builder: (context, isOpen, child) => ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            isOpen && !drag.keyboard
                                ? theme.colorScheme.error.withValues(
                                    alpha: 0.36,
                                  )
                                : Colors.transparent,
                            BlendMode.srcATop,
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                  builder: (context, position, child) => Positioned.fromRect(
                    rect: drag.cardIn(window, position),
                    child: child!,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LiftedVideo extends StatelessWidget {
  const _LiftedVideo({required this.name, required this.preview});

  final String name;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: theme.cardDecoration.copyWith(
          color: theme.galleryCardSurface,
          border: Border.all(color: theme.accentColor),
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
    this.confirm,
  });

  final String binLabel;
  final String releaseLabel;
  final bool open;
  final bool keyboard;
  final VoidCallback? confirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = theme.colorScheme.secondary;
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
