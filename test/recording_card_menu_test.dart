import 'dart:io';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/recording_card_menu.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _name = 'Round 7 & overtime.mp4';
final _path = File('Replays${Platform.pathSeparator}$_name').absolute.path;

GameplayRecordingClip _clip(String name) => (
  name: name,
  path: 'Replays/$name',
  created: DateTime(2026),
  modified: DateTime(2026),
  size: 1024000,
  game: '',
);

Future<void> _mountCards(WidgetTester tester, Widget body) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: body),
    ),
  );
  await tester.pumpAndSettle();
}

Future<List<Object?>> _mount(
  WidgetTester tester, {
  String name = _name,
  bool enabled = true,
  Alignment alignment = Alignment.center,
  Size cardSize = const Size(160, 90),
}) async {
  final actions = <Object?>[];
  var isNew = true;
  final clip = _clip(name);
  await _mountCards(
    tester,
    Align(
      alignment: alignment,
      child: StatefulBuilder(
        builder: (context, update) => RecordingCardMenu(
          clip: clip,
          onOpen: enabled ? () => actions.add('open') : null,
          openPlayer: (path) async => actions.add(('player', path)),
          reveal: (path) async => actions.add(('reveal', path)),
          onEditTags: () => actions.add('tags'),
          isNew: isNew,
          onSetViewed: (viewed) {
            actions.add(('viewed', viewed));
            update(() => isNew = !viewed);
          },
          onRecycle: () => actions.add('recycle'),
          probe: (path) async {
            actions.add(('probe', path));
            return VideoInfo(
              path: path,
              duration: const Duration(seconds: 15),
              hasAudio: true,
            );
          },
          child: InkWell(
            autofocus: true,
            onTap: () => actions.add('primary tap'),
            child: SizedBox.fromSize(size: cardSize),
          ),
        ),
      ),
    ),
  );
  return actions;
}

Future<void> _rightClick(WidgetTester tester, [Offset? point]) async {
  await tester.tapAt(
    point ?? tester.getCenter(find.byType(RecordingCardMenu)),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Rect _menuRect(WidgetTester tester, String name) => tester.getRect(
  find.ancestor(of: find.text(name), matching: find.byType(Material)).first,
);

void main() {
  for (final (alignment, corner) in const [
    (Alignment.topCenter, Alignment.topLeft),
    (Alignment.bottomCenter, Alignment.bottomLeft),
    (Alignment.topRight, Alignment.topRight),
    (Alignment.bottomRight, Alignment.bottomRight),
  ]) {
    testWidgets('the card menu anchors $corner at the right-click position', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final actions = await _mount(
        tester,
        alignment: alignment,
        cardSize: const Size(320, 180),
      );
      final card = tester.getRect(find.byType(RecordingCardMenu));
      final pointer = alignment.y > 0
          ? card.center
          : card.topLeft + const Offset(180, 60);
      await _rightClick(tester, pointer);

      expect(
        corner.withinRect(_menuRect(tester, _name)),
        offsetMoreOrLessEquals(pointer, epsilon: 0.01),
      );
      await tester.tapAt(
        corner.withinRect(card.deflate(12)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text(_name), findsNothing);
      expect(actions, isEmpty);
    });
  }

  testWidgets('a second right-click moves the menu on the same card', (
    tester,
  ) async {
    final actions = await _mount(tester, alignment: Alignment.topCenter);
    final card = tester.getRect(find.byType(RecordingCardMenu));
    await _rightClick(tester, card.center);
    expect(_menuRect(tester, _name).topLeft, card.center);

    final next = card.topLeft + const Offset(16, 16);
    await _rightClick(tester, next);
    expect(find.text(_name), findsOneWidget);
    expect(_menuRect(tester, _name).topLeft, next);
    expect(actions, isEmpty);
    await _select(tester, 'Edit tags…');
    expect(actions, ['tags']);
  });

  testWidgets('right-clicking empty space dismisses the card menu', (
    tester,
  ) async {
    final actions = await _mount(tester, alignment: Alignment.topCenter);
    await _rightClick(tester);
    expect(find.text(_name), findsOneWidget);
    await _rightClick(tester, const Offset(10, 10));
    expect(find.text(_name), findsNothing);
    expect(actions, isEmpty);
  });

  testWidgets('one right-click switches the open menu to another card', (
    tester,
  ) async {
    const other = 'Next round.mp4';
    final opened = <String>[];
    await _mountCards(
      tester,
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final name in [_name, other])
            RecordingCardMenu(
              clip: _clip(name),
              onOpen: () => opened.add(name),
              child: const ColoredBox(
                color: Colors.transparent,
                child: SizedBox(width: 160, height: 90),
              ),
            ),
        ],
      ),
    );
    final cards = find.byType(RecordingCardMenu);
    await _rightClick(tester, tester.getCenter(cards.first));
    expect(find.text(_name), findsOneWidget);
    await _rightClick(tester, tester.getCenter(cards.last));
    expect(find.text(_name), findsNothing);
    expect(find.text(other), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(opened, isEmpty);
    await _select(tester, 'Open');
    expect(opened, [other]);
  });

  testWidgets('right-click opens the card menu without activating the card', (
    tester,
  ) async {
    final actions = await _mount(tester);
    await _rightClick(tester);
    expect(find.text(_name), findsOneWidget);
    expect(find.text('Copy file'), findsNothing);
    expect(find.text('Move to…'), findsNothing);
    expect(find.text('Set rating'), findsNothing);
    expect(find.byType(SubmenuButton), findsNothing);
    expect(actions, isEmpty);
    await _select(tester, 'Edit tags…');
    expect(find.text(_name), findsNothing);
    await _rightClick(tester);
    await _select(tester, 'Move to Recycle Bin');
    expect(actions, ['tags', 'recycle']);
    await tester.tap(find.byType(RecordingCardMenu));
    await tester.pumpAndSettle();
    expect(actions.last, 'primary tap');
  });

  testWidgets('Shift+F10 and the Menu key target the focused card', (
    tester,
  ) async {
    final actions = await _mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsNothing);
    expect(actions, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(actions, ['open']);
  });

  testWidgets('a disabled card ignores mouse and keyboard context requests', (
    tester,
  ) async {
    final actions = await _mount(tester, enabled: false);
    await _rightClick(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsNothing);
    expect(actions, isEmpty);
  });

  testWidgets('viewing status switches in both directions on the same card', (
    tester,
  ) async {
    final actions = await _mount(tester);
    await _rightClick(tester);
    await _select(tester, 'Mark as viewed');
    await _rightClick(tester);
    expect(find.text('Mark as viewed'), findsNothing);
    await _select(tester, 'Mark as new');
    await _rightClick(tester);
    expect(find.text('Mark as viewed'), findsOneWidget);
    expect(actions, [('viewed', true), ('viewed', false)]);
  });

  testWidgets('file commands pass the absolute path and copy only text', (
    tester,
  ) async {
    final clipboard = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final actions = await _mount(tester);
    for (final label in [
      'Open in default player',
      'Show in File Explorer',
      'Copy path',
    ]) {
      await _rightClick(tester);
      await _select(tester, label);
    }
    expect(actions, [('player', _path), ('reveal', _path)]);
    expect(clipboard, [
      {'text': _path},
    ]);
    expect(find.text('File path copied to the clipboard.'), findsOneWidget);
  });

  testWidgets('audio properties and default player skip the video probe', (
    tester,
  ) async {
    const name = 'Round 7 & overtime.Mp3';
    final actions = await _mount(tester, name: name);
    await _rightClick(tester);
    await _select(tester, 'Properties');
    expect(actions, isEmpty);
    expect(find.text('Audio format'), findsOneWidget);
    expect(find.text('MP3'), findsOneWidget);
    expect(find.text('Resolution'), findsNothing);
    await _select(tester, 'Close');
    await _rightClick(tester);
    await _select(tester, 'Open in default player');
    final path = File('Replays${Platform.pathSeparator}$name').absolute.path;
    expect(actions, [('player', path)]);
  });

  testWidgets('Properties probes the card without opening the recording', (
    tester,
  ) async {
    final actions = await _mount(tester);
    await _rightClick(tester);
    await _select(tester, 'Properties');
    expect(actions, [('probe', 'Replays/$_name')]);
    expect(find.text('00:15.000'), findsOneWidget);
    await _select(tester, 'Close');
  });

  testWidgets('long clip names fit in a small window', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 260);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final name = '${'Tournament' * 12}.mp4';
    final actions = await _mount(tester, name: name);
    await _rightClick(tester);
    final label = find.text(name);
    expect(tester.widget<Text>(label).overflow, TextOverflow.ellipsis);
    final rect = _menuRect(tester, name);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(300));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(260));
    await _select(tester, 'Move to Recycle Bin');
    expect(actions, ['recycle']);
  });
}
