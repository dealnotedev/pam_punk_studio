import 'dart:io';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/recording_card_menu.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _name = 'Round 7 & overtime.mp4';
final _path = File('Replays${Platform.pathSeparator}$_name').absolute.path;

Future<List<Object?>> _mount(
  WidgetTester tester, {
  String name = _name,
  bool enabled = true,
  Alignment alignment = Alignment.center,
  Size cardSize = const Size(160, 90),
}) async {
  final actions = <Object?>[];
  var isNew = true;
  final clip = (
    name: name,
    path: 'Replays/$name',
    created: DateTime(2026),
    modified: DateTime(2026),
    size: 1024000,
    game: '',
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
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
      ),
    ),
  );
  await tester.pumpAndSettle();
  return actions;
}

Future<void> _rightClick(WidgetTester tester) async {
  await tester.tap(
    find.byType(RecordingCardMenu),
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
      await tester.tapAt(
        pointer,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(
        corner.withinRect(_menuRect(tester, _name)),
        offsetMoreOrLessEquals(pointer, epsilon: 0.01),
      );
      await tester.tapAt(corner.withinRect(card.deflate(12)));
      await tester.pumpAndSettle();
      expect(find.text(_name), findsNothing);
      expect(actions, isEmpty);
    });
  }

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
