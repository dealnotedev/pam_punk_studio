import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/export_media_frame.dart';
import 'package:pam_punk_studio/src/export/export_preview.dart';

import 'punk_glyph_finder.dart';

const _video = ValueKey('exported video');
final _frame = find.ancestor(
  of: find.byKey(_video),
  matching: find.byType(ExportMediaFrame),
);
final _seek = find.byWidgetPredicate(
  (widget) => widget is Slider && widget.label == 'Preview position',
);

void main() {
  testWidgets(
    'Square and portrait video share the landscape backdrop and controls',
    (tester) async {
      tester.view.physicalSize =
          const Size(800, 988) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_preview(aspectRatio: 1));
      final backdrop = tester.getRect(_frame);
      final square = tester.getRect(find.byKey(_video));
      expect(backdrop.size, const Size(588, 330.75));
      expect(square.size, Size.square(backdrop.height));
      expect(square.center, backdrop.center);
      final overlay = find.ancestor(
        of: _seek,
        matching: find.byType(AnimatedOpacity),
      );
      final controls = tester.getRect(overlay);
      final track = tester.getRect(_seek);
      expect(controls.left, closeTo(backdrop.left + 12, 0.01));
      expect(controls.right, closeTo(backdrop.right - 12, 0.01));

      await tester.pumpWidget(_preview(aspectRatio: 9 / 16));
      expect(tester.getRect(_frame), backdrop);
      expect(tester.getRect(overlay), controls);
      expect(tester.getRect(_seek), track);
      final portrait = tester.getRect(find.byKey(_video));
      expect(portrait.center, backdrop.center);
      expect(portrait.height, backdrop.height);
      expect(portrait.width, closeTo(backdrop.height * 9 / 16, 0.01));

      await tester.pumpWidget(_preview(aspectRatio: 21 / 9));
      final wide = tester.getRect(find.byKey(_video));
      expect(tester.getRect(_frame), backdrop);
      expect(wide.center, backdrop.center);
      expect(wide.width, backdrop.width);
      expect(wide.height, closeTo(backdrop.width * 9 / 21, 0.01));
    },
  );

  testWidgets('Controls adapt to the width supplied by the dialog', (
    tester,
  ) async {
    await tester.pumpWidget(_preview(width: 440, aspectRatio: 4 / 3));
    final video = tester.getRect(find.byKey(_video));
    expect(tester.getRect(_frame).size, const Size(440, 247.5));
    expect(video.size, const Size(330, 247.5));
    expect(tester.getRect(_seek).bottom, lessThan(video.bottom));
    expect(find.text('00:11 / 00:31'), findsOneWidget);

    await tester.pumpWidget(_preview(width: 330, aspectRatio: 1));
    expect(
      tester.getRect(_seek).top,
      greaterThan(tester.getRect(_frame).bottom),
    );
  });

  testWidgets('A short window caps the backdrop and moves controls below it', (
    tester,
  ) async {
    tester.view.physicalSize =
        const Size(800, 320) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_preview(aspectRatio: 1));
    final frame = tester.getRect(_frame);
    expect(frame.width, 588);
    expect(frame.height, closeTo(320 * .44, .01));
    expect(tester.getSize(find.byKey(_video)), Size.square(frame.height));
    expect(tester.getRect(_seek).top, greaterThan(frame.bottom));
    expect(_seek.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'Playback controls sit inside the frame and leave its center clear',
    (tester) async {
      var toggles = 0;
      var mutes = 0;
      final seeks = <Duration>[];
      await tester.pumpWidget(
        _preview(
          onToggle: () => toggles++,
          onMute: () => mutes++,
          onSeek: seeks.add,
        ),
      );
      final frame = tester.getRect(find.byKey(_video));
      final track = tester.getRect(_seek);
      final play = findPunkGlyph(PunkGlyph.play);
      final mute = find.bySemanticsLabel('Mute preview');
      expect(track.bottom, lessThan(frame.bottom));
      expect(track.top, greaterThan(frame.center.dy));
      expect(tester.getCenter(play).dy, closeTo(track.center.dy, 1));
      expect(tester.getTopRight(play).dx, lessThan(track.left));
      expect(tester.getTopLeft(mute).dx, greaterThan(track.right));
      expect(find.text('00:11'), findsOneWidget);
      expect(find.text('00:31'), findsOneWidget);

      await tester.tapAt(frame.center);
      expect(toggles, 1);
      await tester.tap(play);
      expect(toggles, 2);
      await tester.tap(mute);
      expect(mutes, 1);
      await tester.tapAt(track.centerLeft + const Offset(1, 0));
      expect(seeks, [Duration.zero]);
      expect(toggles, 2);
    },
  );

  testWidgets('Hover and keyboard focus reveal controls during playback', (
    tester,
  ) async {
    await tester.pumpWidget(_preview(playing: true));
    expect(_seek.hitTestable(), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(_video)));
    await tester.pumpAndSettle();
    expect(_seek.hitTestable(), findsOneWidget);
    expect(findPunkGlyph(PunkGlyph.pause).hitTestable(), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(_seek.hitTestable(), findsNothing);
    await mouse.removePointer();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(_seek.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'Starting accessibility during playback keeps both sliders attached',
    (tester) async {
      await tester.pumpWidget(_preview(playing: true));
      await tester.pumpAndSettle();
      expect(_seek.hitTestable(), findsNothing);

      // Windows can request its first semantics tree while the bar is hidden.
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpAndSettle();
        final sliders = find.semantics.byPredicate(
          (node) => node.getSemanticsData().flagsCollection.isSlider,
        );
        expect(sliders, findsExactly(2));
        final ids = sliders.evaluate().map((node) => node.id).toList();
        expect(_seek.hitTestable(), findsNothing);

        await tester.pumpWidget(_preview());
        await tester.pumpAndSettle();
        expect(_seek.hitTestable(), findsOneWidget);
        expect(sliders.evaluate().map((node) => node.id), ids);
        expect(
          find.semantics.byAction(SemanticsAction.increase),
          findsExactly(2),
        );
      } finally {
        semantics.dispose();
      }
    },
    semanticsEnabled: false,
  );

  testWidgets(
    'Scrubbing outside the frame keeps the bar visible until release',
    (tester) async {
      final seeks = <Duration>[];
      await tester.pumpWidget(_preview(playing: true, onSeek: seeks.add));
      final frame = tester.getRect(find.byKey(_video));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: frame.center);
      await tester.pumpAndSettle();
      final track = tester.getRect(_seek);
      await mouse.moveTo(track.center);
      await tester.pumpAndSettle();
      expect(find.text('00:15.500'), findsOneWidget);
      expect(find.text('00:11'), findsOneWidget);
      expect(seeks, isEmpty);

      await mouse.down(track.center);
      await tester.pump(kPressTimeout);
      expect(find.text('00:15'), findsOneWidget);
      expect(tester.getRect(_seek), track);
      await mouse.moveTo(frame.centerRight + const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(_seek.hitTestable(), findsOneWidget);
      expect(find.text('00:31.000'), findsOneWidget);
      expect(seeks, isEmpty);
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(seeks, [const Duration(seconds: 31)]);
      expect(find.text('00:31.000'), findsNothing);
      expect(_seek.hitTestable(), findsNothing);
    },
  );

  testWidgets('Resizing during a drag restores the playback clock', (
    tester,
  ) async {
    await tester.pumpWidget(_preview());
    for (final width in [440.0, 280.0]) {
      final drag = await tester.startGesture(tester.getCenter(_seek));
      await tester.pump(kPressTimeout);
      expect(find.text('00:15.500'), findsOneWidget);
      await tester.pumpWidget(_preview(width: width));
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('00:11'), findsOneWidget);
      await tester.pumpWidget(_preview());
      expect(find.text('00:11'), findsOneWidget);
    }
  });

  testWidgets('A narrow portrait preview keeps the controls below the video', (
    tester,
  ) async {
    await tester.pumpWidget(
      _preview(
        width: 280,
        aspectRatio: 9 / 16,
        textScale: 2,
        position: const Duration(hours: 1, seconds: 11),
        duration: const Duration(hours: 1, minutes: 30),
      ),
    );
    final frame = tester.getRect(_frame);
    final video = tester.getRect(find.byKey(_video));
    final track = tester.getRect(_seek);
    expect(frame.size, const Size(280, 157.5));
    expect(video.center, frame.center);
    expect(video.width / video.height, closeTo(9 / 16, 0.001));
    expect(track.top, greaterThanOrEqualTo(frame.bottom));
    expect(track.width, greaterThan(160));
    expect(find.text('01:00:11 / 01:30:00'), findsOneWidget);
    expect(_seek.hitTestable(), findsOneWidget);
    expect(findPunkGlyph(PunkGlyph.play).hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('Mute preview').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Widget _preview({
  bool playing = false,
  double width = 588,
  double aspectRatio = 16 / 9,
  double textScale = 1,
  Duration position = const Duration(seconds: 11),
  Duration duration = const Duration(seconds: 31),
  VoidCallback? onToggle,
  VoidCallback? onMute,
  ValueChanged<Duration>? onSeek,
}) => MaterialApp(
  theme: Themes.light,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: ExportPreview(
          video: const ColoredBox(key: _video, color: Colors.black),
          aspectRatio: aspectRatio,
          playing: playing,
          position: position,
          duration: duration,
          volume: 75,
          onTogglePlayback: onToggle ?? () {},
          onSeek: onSeek ?? (_) {},
          onVolumeChanged: (_) {},
          onToggleMute: onMute ?? () {},
        ),
      ),
    ),
  ),
);
