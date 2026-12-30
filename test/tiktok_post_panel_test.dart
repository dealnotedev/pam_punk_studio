import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/app/emoji_catalog.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dropdown.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_card.dart';
import 'package:pam_punk_studio/src/export/export_drawer.dart';
import 'package:pam_punk_studio/src/export/export_panel.dart';
import 'package:pam_punk_studio/src/export/export_result_sheet.dart';
import 'package:pam_punk_studio/src/export/export_session.dart';
import 'package:pam_punk_studio/src/export/export_speed.dart';
import 'package:pam_punk_studio/src/export/export_toggle.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/tiktok/client.dart';
import 'package:pam_punk_studio/src/tiktok/export_options.dart';
import 'package:pam_punk_studio/src/tiktok/post_clip.dart';

const _path = 'private-filename.mp4';
const _qualitySummary = 'x265 · CRF 14';

PostClip _clip({
  double fps = 30,
  int height = 720,
  int width = 1280,
  Duration duration = const Duration(seconds: 10),
  String codec = 'hevc',
}) => PostClip(
  video: VideoInfo(
    path: _path,
    duration: duration,
    hasAudio: true,
    frameSize: (width: width, height: height),
    averageFrameRate: fps,
    videoCodec: codec,
  ),
  size: 1024000,
  modified: DateTime.utc(2026),
);

class _Client implements TikTokClient {
  @override
  bool connected = true;
  @override
  String? get accountId => connected ? 'account-$username' : null;
  @override
  bool pendingDraft = false;
  @override
  bool sessionSaveFailed = false;
  @override
  final ValueNotifier<TikTokTransfer?> transfer = ValueNotifier(null);
  @override
  Duration processingRemaining = const Duration(minutes: 2);
  @override
  bool get hasPending =>
      status == TikTokStatus.processing || status == TikTokStatus.uncertain;
  int dismissed = 0;
  int creatorCalls = 0;
  int statusCalls = 0;
  int cancellations = 0;
  final posts = <TikTokPost>[];
  final drafts = <TikTokInboxDraft>[];
  final durations = <int>[];
  final links = <Uri>[];
  TikTokStatus? status;
  Completer<void>? login;
  Completer<void>? upload;
  Completer<TikTokStatus?>? nextPoll;
  String? postError;
  String? terminalError;
  String? statusError;
  String? creatorError;
  String username = 'gameplay';
  bool audited = false;
  bool commentDisabled = false;
  List<String> privacy = [
    'SELF_ONLY',
    'MUTUAL_FOLLOW_FRIENDS',
    'FOLLOWER_OF_CREATOR',
  ];

  @override
  Future<void> connect() async {
    if (login case final pending?) await pending.future;
    connected = true;
  }

  @override
  void cancelLogin() {
    cancellations++;
    login?.completeError(const TikTokException('login_cancelled'));
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<TikTokCreator> creator() async {
    creatorCalls++;
    if (creatorError case final code?) throw TikTokException(code);
    return TikTokCreator(
      nickname: 'Local creator',
      username: username,
      audited: audited,
      privacyLevels: privacy,
      commentDisabled: commentDisabled,
      duetDisabled: true,
      stitchDisabled: false,
      maxDurationSeconds: 60,
    );
  }

  @override
  Future<void> openLink(Uri uri) async => links.add(uri);

  @override
  void dismissPending() {
    expect(transfer.value, isNull);
    dismissed++;
    status = null;
    statusError = null;
  }

  @override
  Future<TikTokStatus?> pending() async {
    statusCalls++;
    if (transfer.value != null) await upload!.future;
    if (nextPoll case final poll?) {
      nextPoll = null;
      return poll.future;
    }
    if (statusError case final code?) throw TikTokException(code);
    if (terminalError case final code?) {
      status = null;
      throw TikTokException(code, terminal: true);
    }
    return status;
  }

  @override
  Future<TikTokStatus> publish({
    required String path,
    required TikTokCreator? creator,
    required TikTokDestination post,
    required int durationMs,
    required int size,
    required DateTime modified,
    void Function(double progress)? onProgress,
  }) async {
    pendingDraft = post is TikTokInboxDraft;
    switch (post) {
      case TikTokPost():
        posts.add(post);
      case TikTokInboxDraft():
        drafts.add(post);
    }
    durations.add(durationMs);
    expect(path, _path);
    expect(size, _clip().size);
    expect(modified, _clip().modified);
    if (postError case final code?) {
      if (code == 'network_error') status = TikTokStatus.uncertain;
      throw TikTokException(code);
    }
    if (upload case final active?) {
      transfer.value = const TikTokTransfer(
        TikTokTransferPhase.uploading,
        progress: 0.5,
      );
      onProgress?.call(0.5);
      await active.future;
      transfer.value = null;
    }
    onProgress?.call(1);
    return status = TikTokStatus.processing;
  }
}

final class _Encoding implements EncodeTask {
  final output = Completer<File>();

  @override
  Future<File> get result => output.future;

  @override
  void cancel() => output.completeError(const EncodeCancelled());
}

Future<void> _show(
  WidgetTester tester,
  _Client client, {
  double scale = 1,
  PostClip? clip,
  _Encoding? encoding,
}) async {
  final draft = TikTokDraft();
  addTearDown(draft.dispose);
  await _showDrawer(
    tester,
    client,
    draft,
    scale: scale,
    clip: clip,
    encoding: encoding,
  );
}

Future<void> _showDrawer(
  WidgetTester tester,
  _Client client,
  TikTokDraft draft, {
  int seconds = 10,
  _Encoding? encoding,
  PostClip? clip,
  Future<PostClip> Function(File)? inspect,
  double scale = 1,
  double width = 300,
  VideoCrop? crop,
  String? fastUnavailableReason,
  bool starting = false,
}) async {
  final duration = Duration(seconds: seconds);
  final settings = AppSettings.inMemory();
  final video = _clip(duration: duration).video;
  var profile = ExportProfile.tiktok;
  var revision = 0;
  var speed = starting ? ExportSpeed.fast : ExportSpeed.quality;
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            width: width,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.space): () =>
                    fail('Caption typing reached the editor'),
              },
              child: StatefulBuilder(
                builder: (context, setState) {
                  final plan = profile.planFor(
                    video,
                    duration,
                    speed == ExportSpeed.fast
                        ? HevcEncoder.nvenc
                        : HevcEncoder.x265,
                    crop: crop,
                  );
                  Future<void> post(TikTokSubmission submission) async {
                    final task =
                        encoding ?? (_Encoding()..output.complete(File(_path)));
                    final session = ExportSession(
                      sourceName: 'source.mp4',
                      plan: plan!,
                      startEncoding: (_) => task,
                    );
                    addTearDown(session.dispose);
                    final dialog = showExportSheet(
                      context,
                      session: session,
                      postBuilder: (file, close) => TikTokPostPanel.upload(
                        submission: submission,
                        file: file,
                        inspect: inspect ?? (_) async => clip ?? _clip(),
                        onBack: close,
                      ),
                    );
                    unawaited(session.start());
                    await dialog;
                    if (context.mounted) setState(() => revision++);
                  }

                  return ExportDrawer(
                    video: video,
                    frames: const [],
                    start: Duration.zero,
                    end: duration,
                    profile: profile,
                    discordUploadLimit: settings.discordUploadLimit.value,
                    onDiscordUploadLimitChanged: null,
                    tikTokAvailable: true,
                    onProfileChanged: (value) =>
                        setState(() => profile = value),
                    onClose: () {},
                    child: ExportPanel(
                      plan: plan,
                      profile: profile,
                      speed: speed,
                      onSpeedChanged: (choice) =>
                          setState(() => speed = choice),
                      fastUnavailableReason: fastUnavailableReason,
                      starting: starting,
                      encoderLabel: starting ? 'GPU' : null,
                      onExport: () {},
                      postOptionsBuilder: profile == ExportProfile.tiktok
                          ? (enabled) => TikTokExportOptions(
                              key: ValueKey(revision),
                              settings: settings,
                              client: client,
                              draft: draft,
                              duration: duration,
                              onPost: enabled ? post : null,
                            )
                          : null,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> _tap(
  WidgetTester tester,
  String text, {
  bool toggle = false,
}) async {
  final target = find.text(text);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(toggle ? find.bySemanticsLabel(text) : target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

CustomButton _post(WidgetTester tester) => tester.widget<CustomButton>(
  find.widgetWithText(CustomButton, 'Post to TikTok'),
);

PunkCheckbox _checkbox(WidgetTester tester, String label) =>
    tester.widget<PunkCheckbox>(find.widgetWithText(PunkCheckbox, label));

Finder _audienceField(String value) =>
    find.widgetWithText(PunkDropdown<String>, value);

void _expectOption(WidgetTester tester, String label, {required bool enabled}) {
  final option = find.text(label);
  expect(option, findsOneWidget);
  expect(
    tester.getSemantics(option),
    isSemantics(label: label, isEnabled: enabled, hasTapAction: enabled),
  );
}

Future<void> _openAudience(WidgetTester tester) async {
  expect(find.text('Who can watch this video?'), findsOneWidget);
  expect(_audienceField('Choose an audience'), findsOneWidget);
  await _tap(tester, 'Choose an audience');
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  _expectOption(tester, label, enabled: true);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  expect(_audienceField(label), findsOneWidget);
}

Future<void> _audience(WidgetTester tester, [String label = 'Only me']) async {
  await _openAudience(tester);
  await _choose(tester, label);
}

void main() {
  testWidgets('the emoji grid scrolls edge to edge with inset end rows', (
    tester,
  ) async {
    await tester.runAsync(EmojiCatalog.load);
    await _show(tester, _Client());
    final field = find.byType(TextField);
    await Scrollable.ensureVisible(tester.element(field), alignment: .2);
    await tester.pumpAndSettle();
    final caption = tester.getRect(field);
    await tester.tap(find.byTooltip('Insert emoji'));
    await tester.pumpAndSettle();

    final grid = find.byType(GridView);
    final viewport = tester.getRect(grid);
    expect(viewport.left, caption.left);
    expect(viewport.right, caption.right);
    final first = tester.getRect(find.bySemanticsLabel('video game'));
    expect(first.left - viewport.left, 10);
    expect(first.top, greaterThan(viewport.top));

    await tester.enterText(
      find.widgetWithText(TextField, 'Search emoji'),
      'flags',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final last = tester.getRect(find.bySemanticsLabel('flag: Wales'));
    expect(tester.getRect(grid).bottom - last.bottom, closeTo(10, .01));
  });

  testWidgets('opening emoji from the keyboard moves focus to search', (
    tester,
  ) async {
    await tester.runAsync(EmojiCatalog.load);
    await _show(tester, _Client());
    final field = find.byType(TextField);
    await Scrollable.ensureVisible(tester.element(field), alignment: .2);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Edit');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    final caption = tester.widget<TextField>(field);
    expect(caption.controller!.selection.extentOffset, 3);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, 'Search emoji');
    expect(tester.widget<TextField>(search).focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(caption.controller!.text, 'Edi🎮t');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(caption.focusNode!.hasPrimaryFocus, isTrue);
  });

  testWidgets('emoji search fits a short drawer with enlarged text', (
    tester,
  ) async {
    await tester.runAsync(EmojiCatalog.load);
    await tester.binding.setSurfaceSize(const Size(480, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _show(tester, _Client(), scale: 2);
    final trigger = find.byTooltip('Insert emoji');
    await Scrollable.ensureVisible(tester.element(trigger), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, 'Search emoji');
    await tester.enterText(search, 'thumbs up medium skin tone');
    await tester.pumpAndSettle();
    await tester.tap(find.text('👍🏽'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Gaming'), findsOneWidget);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '👍🏽',
    );
  });

  testWidgets(
    'emoji categories reach flags and keep over-limit drafts editable',
    (tester) async {
      await tester.runAsync(EmojiCatalog.load);
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      await _showDrawer(tester, _Client(), draft, width: 368);
      await _audience(tester);
      final field = find.byType(TextField);
      await Scrollable.ensureVisible(tester.element(field), alignment: .2);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'x' * 2199);
      final caption = tester.widget<TextField>(field);
      await tester.tap(find.byTooltip('Insert emoji'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hands'));
      await tester.pumpAndSettle();
      expect(find.text('👋'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('More categories'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Flags'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Flags'));
      await tester.pumpAndSettle();
      expect(find.text('🏳️‍🌈'), findsOneWidget);
      await tester.tap(find.text('🏳️‍🌈'));
      await tester.pump();
      expect(caption.controller!.text, '${'x' * 2199}🏳️‍🌈');
      expect(find.text('2205 / 2200'), findsOneWidget);
      expect(_post(tester).onTap, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Back in range');
      await tester.pump();
      expect(_post(tester).onTap, isNotNull);
    },
  );

  testWidgets(
    'emoji search accepts spaces, keyboard selection and recent picks',
    (tester) async {
      await tester.runAsync(EmojiCatalog.load);
      await _show(tester, _Client());
      final field = find.byType(TextField);
      await Scrollable.ensureVisible(tester.element(field), alignment: .3);
      await tester.pumpAndSettle();
      final caption = tester.widget<TextField>(field);
      final button = find.byTooltip('Insert emoji');
      await tester.tap(button);
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, 'Search emoji');
      await tester.enterText(search, 'notanemoji');
      await tester.pump();
      expect(find.text('No emoji found'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.enterText(search, 'heart on fire');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(caption.controller!.text, '❤️‍🔥');
      await tester.enterText(search, 'clutch');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(caption.controller!.text, '❤️‍🔥🏆');
      await tester.tap(find.text('Esc'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Recent'), findsOneWidget);
      expect(find.text('❤️‍🔥'), findsOneWidget);
      await tester.tapAt(const Offset(750, 100));
      await tester.pumpAndSettle();
      expect(find.text('Search emoji'), findsNothing);
    },
  );

  testWidgets('emoji replace the selection and stay in the posted caption', (
    tester,
  ) async {
    await tester.runAsync(EmojiCatalog.load);
    final client = _Client();
    await _show(tester, client);
    await _audience(tester);
    final field = find.byType(TextField);
    await Scrollable.ensureVisible(tester.element(field), alignment: .3);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'GG here #gameplay');
    final caption = tester.widget<TextField>(field);
    caption.controller!.selection = const TextSelection(
      baseOffset: 7,
      extentOffset: 3,
    );
    await tester.tap(find.byTooltip('Insert emoji'));
    await tester.pumpAndSettle();
    expect(find.text('Quick picks'), findsOneWidget);
    await tester.tap(find.text('🔥'));
    await tester.pump();
    await tester.tap(find.text('🎮'));
    await tester.pump();
    expect(find.text('GG 🔥🎮 #gameplay'), findsOneWidget);
    expect(find.text('17 / 2200'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Search emoji'), findsNothing);
    expect(caption.focusNode!.hasFocus, isTrue);
    expect(
      caption.controller!.selection,
      const TextSelection.collapsed(offset: 7),
    );
    await _tap(tester, 'Post to TikTok');
    expect(client.posts.single.caption, 'GG 🔥🎮 #gameplay');
  });

  testWidgets(
    'a temporary sign-in stays usable with a visible storage warning',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      final client = _Client()..sessionSaveFailed = true;
      await _showDrawer(tester, client, draft);
      expect(
        find.textContaining('Windows could not save your sign-in'),
        findsOneWidget,
      );
      expect(find.text('Post to TikTok'), findsOneWidget);
      expect(find.text('Connect TikTok'), findsNothing);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets(
    'the narrow drawer shows distinct audience options and disables non-private choices',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      final client = _Client();
      client.privacy.addAll(['SELF_ONLY', 'UNKNOWN_LEVEL']);
      await _showDrawer(tester, client, draft, scale: 2);
      await _openAudience(tester);
      expect(find.text('UNKNOWN_LEVEL'), findsNothing);
      expect(find.text('Everyone'), findsNothing);
      for (final label in ['Friends', 'Followers']) {
        _expectOption(tester, label, enabled: false);
      }
      await _choose(tester, 'Only me');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an audited public profile requires a manual audience and supports both brand disclosures',
    (tester) async {
      final client = _Client()
        ..audited = true
        ..privacy = [
          'PUBLIC_TO_EVERYONE',
          'MUTUAL_FOLLOW_FRIENDS',
          'SELF_ONLY',
        ];
      await _show(tester, client);
      expect(find.textContaining('Only private posts'), findsNothing);
      expect(_post(tester).onTap, isNull);
      await _openAudience(tester);
      expect(find.text('Followers'), findsNothing);
      _expectOption(tester, 'Only me', enabled: true);
      _expectOption(tester, 'Friends', enabled: true);
      await _choose(tester, 'Everyone');
      expect(_post(tester).onTap, isNotNull);
      await _tap(tester, 'Promote a brand, product or service', toggle: true);
      expect(_post(tester).onTap, isNull);
      await _tap(tester, 'Your brand', toggle: true);
      expect(find.textContaining('Promotional content'), findsOneWidget);
      await _tap(tester, 'Branded content', toggle: true);
      expect(find.textContaining('Promotional content'), findsNothing);
      expect(find.textContaining('Paid partnership'), findsOneWidget);
      for (final link in [
        'Branded Content Policy',
        'Music Usage Confirmation',
      ]) {
        await tester.ensureVisible(
          find.textContaining(link, findRichText: true),
        );
        await tester.pumpAndSettle();
        await tester.tapOnText(find.textRange.ofSubstring(link));
        await tester.pumpAndSettle();
      }
      expect(client.links.map((link) => link.toString()), [
        'https://www.tiktok.com/legal/page/global/bc-policy/en',
        'https://www.tiktok.com/legal/page/global/music-usage-confirmation/en',
      ]);
      expect(client.posts, isEmpty);
      await _tap(tester, 'Post to TikTok');
      final sent = client.posts.single;
      expect(sent.privacy, 'PUBLIC_TO_EVERYONE');
      expect(sent.branded, isTrue);
      expect(sent.ownBrand, isTrue);
      client.status = TikTokStatus.published;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('TikTok published your post.'), findsOneWidget);
    },
  );

  testWidgets(
    'choosing branded content first leaves only eligible audiences selectable',
    (tester) async {
      final client = _Client()..audited = true;
      await _show(tester, client);
      await _tap(tester, 'Promote a brand, product or service', toggle: true);
      await _tap(tester, 'Branded content', toggle: true);
      expect(find.textContaining('Paid partnership'), findsOneWidget);
      expect(_post(tester).onTap, isNull);
      await _openAudience(tester);
      expect(find.text('Everyone'), findsNothing);
      _expectOption(tester, 'Only me', enabled: false);
      _expectOption(tester, 'Followers', enabled: false);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(find.text('Only me')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.text('Branded content visibility cannot be set to private.'),
        findsOneWidget,
      );
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await _choose(tester, 'Friends');
      await _tap(tester, 'Post to TikTok');
      final sent = client.posts.single;
      expect(sent.privacy, 'MUTUAL_FOLLOW_FRIENDS');
      expect(sent.branded, isTrue);
      expect(sent.ownBrand, isFalse);
    },
  );

  testWidgets('a saved draft cannot silently drop a paid partnership', (
    tester,
  ) async {
    final client = _Client()..audited = true;
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    await _showDrawer(tester, client, draft);
    await _audience(tester, 'Friends');
    await _tap(tester, 'Promote a brand, product or service', toggle: true);
    await _tap(tester, 'Your brand', toggle: true);
    await _tap(tester, 'Branded content', toggle: true);
    await _tap(tester, 'Discord');
    client.privacy = ['SELF_ONLY'];
    await _tap(tester, 'TikTok');
    expect(_audienceField('Choose an audience'), findsOneWidget);
    expect(_checkbox(tester, 'Your brand').value, isFalse);
    expect(_checkbox(tester, 'Branded content').onChanged, isNull);
    await _audience(tester);
    expect(_post(tester).onTap, isNull);
    expect(client.posts, isEmpty);
  });

  for (final (audience, level) in [
    ('Followers', 'FOLLOWER_OF_CREATOR'),
    ('Only me', 'SELF_ONLY'),
  ]) {
    testWidgets(
      'selecting $audience prevents third-party promotion without widening visibility',
      (tester) async {
        final client = _Client()..audited = true;
        await _show(tester, client);
        await _audience(tester, audience);
        await _tap(tester, 'Promote a brand, product or service', toggle: true);
        expect(_checkbox(tester, 'Branded content').onChanged, isNull);
        expect(find.textContaining('Third-party promotions'), findsOneWidget);
        await _tap(tester, 'Your brand', toggle: true);
        await _tap(tester, 'Post to TikTok');
        final sent = client.posts.single;
        expect(sent.privacy, level);
        expect(sent.branded, isFalse);
        expect(sent.ownBrand, isTrue);
      },
    );
  }

  testWidgets(
    'turning off disclosure clears both flags and the branded agreement',
    (tester) async {
      final client = _Client()
        ..audited = true
        ..privacy = ['MUTUAL_FOLLOW_FRIENDS'];
      await _show(tester, client);
      expect(_post(tester).onTap, isNull);
      await _audience(tester, 'Friends');
      await _tap(tester, 'Promote a brand, product or service', toggle: true);
      await _tap(tester, 'Your brand', toggle: true);
      await _tap(tester, 'Branded content', toggle: true);
      await _tap(tester, 'Promote a brand, product or service', toggle: true);
      expect(find.textContaining('Paid partnership'), findsNothing);
      expect(
        find.textContaining('Branded Content Policy', findRichText: true),
        findsNothing,
      );
      await _tap(tester, 'Post to TikTok');
      final sent = client.posts.single;
      expect(sent.privacy, 'MUTUAL_FOLLOW_FRIENDS');
      expect(sent.branded || sent.ownBrand, isFalse);
    },
  );

  for (final change in ['audit approval', 'audience permission']) {
    testWidgets('losing $change during conversion stops a public upload', (
      tester,
    ) async {
      final client = _Client()
        ..audited = true
        ..privacy = ['PUBLIC_TO_EVERYONE', 'SELF_ONLY'];
      final encoding = _Encoding();
      await _show(tester, client, encoding: encoding);
      await _audience(tester, 'Everyone');
      await _tap(tester, 'Post to TikTok');
      if (change == 'audit approval') {
        client.audited = false;
      } else {
        client.privacy = ['SELF_ONLY'];
      }
      encoding.output.complete(File(_path));
      await tester.pumpAndSettle();
      expect(client.creatorCalls, 2);
      expect(client.posts, isEmpty);
      expect(
        find.textContaining(
          change == 'audit approval'
              ? 'Private account'
              : 'account settings changed',
        ),
        findsOneWidget,
      );
      await _tap(tester, 'Back to export');
      expect(client.posts, isEmpty);
      if (change == 'audience permission') {
        expect(_audienceField('Choose an audience'), findsOneWidget);
        expect(_post(tester).onTap, isNull);
      }
    });
  }

  testWidgets('post settings ignore clicks on the control labels', (
    tester,
  ) async {
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    await _showDrawer(tester, _Client(), draft);
    for (final label in [
      'Allow comments',
      'Promote a brand, product or service',
    ]) {
      final text = find.text(label);
      await Scrollable.ensureVisible(tester.element(text), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(text));
      await tester.pumpAndSettle();
    }
    expect(_checkbox(tester, 'Allow comments').value, isFalse);
    expect(tester.widget<PunkSwitch>(find.byType(PunkSwitch)).value, isFalse);
    expect(find.text('Your brand'), findsNothing);
  });

  testWidgets(
    'post checkboxes form one compact column with hints below each brand option',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      await _showDrawer(tester, _Client(), draft, width: 368);
      await _tap(tester, 'Promote a brand, product or service', toggle: true);

      const labels = [
        'Allow comments',
        'Allow Duet',
        'Allow Stitch',
        'AI-generated content',
        'Your brand',
        'Branded content',
      ];
      Rect checkRow(String label) {
        final row = tester.getRect(find.widgetWithText(PunkCheckbox, label));
        final content = tester
            .getRect(find.bySemanticsLabel(label))
            .expandToInclude(tester.getRect(find.text(label)));
        expect(content.top - row.top, closeTo(8, 0.01));
        expect(row.bottom - content.bottom, closeTo(8, 0.01));
        return row;
      }

      final rows = labels.map(checkRow).toList();
      for (var i = 0; i < rows.length; i++) {
        expect(rows[i].left, rows.first.left);
        expect(rows[i].width, rows.first.width);
        if (i == 0) continue;
        // The disclosure switch sits between the AI and brand controls.
        if (labels[i] == 'Your brand') {
          expect(rows[i].top, greaterThan(rows[i - 1].bottom));
        } else {
          expect(rows[i].top, rows[i - 1].bottom);
        }
      }

      final notice = find.textContaining('Promotional content');
      final hint = find.textContaining('Third-party promotions');
      expect(notice, findsNothing);
      expect(tester.getRect(hint).top, greaterThanOrEqualTo(rows.last.bottom));
      expect(tester.getRect(hint).width, rows.first.width);

      void checkBrandHints() {
        final own = tester.getRect(find.bySemanticsLabel('Your brand'));
        final branded = tester.getRect(
          find.bySemanticsLabel('Branded content'),
        );
        expect(own.left, branded.left);
        expect(tester.getRect(notice).top, greaterThan(own.bottom));
        expect(tester.getRect(notice).left, closeTo(own.left, 2));
        expect(branded.top, greaterThan(tester.getRect(notice).bottom));
        expect(tester.getRect(hint).top, greaterThan(branded.bottom));
        expect(tester.getRect(hint).left, closeTo(branded.left, 2));
      }

      await _tap(tester, 'Your brand', toggle: true);
      checkBrandHints();
      await _showDrawer(tester, _Client(), draft, scale: 2);
      expect(checkRow(labels.last).height, greaterThan(rows.last.height));
      checkBrandHints();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the drawer puts consent and all settings above Post to TikTok', (
    tester,
  ) async {
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    final client = _Client()..connected = false;
    await _showDrawer(tester, client, draft);
    expect(find.widgetWithText(ExportCard, 'Connect TikTok'), findsOneWidget);
    await _tap(tester, 'Connect TikTok');

    final account = find.widgetWithText(ExportCard, '@gameplay');
    final settings = find.widgetWithText(ExportCard, 'Allow comments');
    final post = find.widgetWithText(CustomButton, 'Post to TikTok');
    final notice = find.textContaining('Your clip uploads directly');
    final consent = find.textContaining('Music Usage Confirmation');
    expect(find.text('Review post'), findsNothing);
    expect(find.text('Allow Duet'), findsOneWidget);
    expect(find.text('Allow Stitch'), findsOneWidget);
    expect(find.text('AI-generated content'), findsOneWidget);
    expect(
      find.descendant(of: account, matching: find.text('Disconnect')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: settings, matching: find.byType(TextField)),
      findsOneWidget,
    );
    final details = tester.getRect(settings);
    expect(details.top, greaterThan(tester.getRect(account).bottom));
    expect(tester.getRect(notice).top, greaterThan(details.bottom));
    expect(
      tester.getRect(consent).top - tester.getRect(notice).bottom,
      greaterThanOrEqualTo(8),
    );
    expect(
      tester.getRect(post).top - tester.getRect(consent).bottom,
      greaterThanOrEqualTo(16),
    );
    expect(tester.getSize(post).width, details.width);
    expect(tester.widget<CustomButton>(post).onTap, isNull);
    await _audience(tester);
    expect(tester.widget<CustomButton>(post).onTap, isNotNull);
    expect(client.posts, isEmpty);
  });

  testWidgets(
    'changing speed keeps the editor crop, TikTok draft and account',
    (tester) async {
      final client = _Client();
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      await _showDrawer(
        tester,
        client,
        draft,
        width: 368,
        crop: VideoCrop.vertical.positioned(.2, .5),
      );
      await tester.enterText(find.byType(TextField), 'Same clip');
      await _audience(tester);
      await _tap(tester, 'Allow comments', toggle: true);
      for (final (speed, encoder) in [
        ('Fast', 'NVENC'),
        ('Quality', _qualitySummary),
      ]) {
        await _tap(tester, speed);
        expect(find.textContaining(encoder), findsOneWidget);
        expect(find.textContaining('396 × 704'), findsOneWidget);
        expect(find.text('Same clip'), findsOneWidget);
        expect(_audienceField('Only me'), findsOneWidget);
        expect(_checkbox(tester, 'Allow comments').value, isTrue);
        expect(_post(tester).onTap, isNotNull);
      }
      expect(client.creatorCalls, 1);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets('TikTok waits for GPU detection and explains CPU fallback', (
    tester,
  ) async {
    final client = _Client();
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    await _showDrawer(
      tester,
      client,
      draft,
      starting: true,
      crop: VideoCrop.square,
    );
    await _audience(tester);
    expect(find.textContaining('GPU ·'), findsOneWidget);
    expect(find.text('Checking the GPU…'), findsOneWidget);
    expect(_post(tester).onTap, isNull);
    expect(find.textContaining('720 × 720'), findsOneWidget);

    const reason = 'No supported GPU encoder was found. Exports use the CPU.';
    await _showDrawer(
      tester,
      client,
      draft,
      fastUnavailableReason: reason,
      crop: VideoCrop.square,
    );
    expect(find.textContaining('720 × 720'), findsOneWidget);
    expect(find.text(reason), findsOneWidget);
    final fast = find.widgetWithText(ExportToggleOption, 'Fast');
    expect(tester.widget<ExportToggleOption>(fast).onTap, isNull);
    expect(find.textContaining(_qualitySummary), findsOneWidget);
    expect(_post(tester).onTap, isNotNull);
    expect(client.creatorCalls, 1);
  });

  testWidgets('switching profiles keeps the TikTok caption and audience', (
    tester,
  ) async {
    final client = _Client();
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    await _showDrawer(tester, client, draft);
    await tester.enterText(find.byType(TextField), 'Bayou at dusk');
    final audience = _audienceField('Choose an audience');
    final profiles = find.widgetWithText(ExportToggle, 'TikTok');
    expect(tester.getSize(audience).width, tester.getSize(profiles).width);
    await _audience(tester);
    await _tap(tester, 'Discord');
    expect(find.text('Export clip'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await _tap(tester, 'Send to Phone');
    expect(find.text('Export and send'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(client.posts, isEmpty);
    await _tap(tester, 'TikTok');
    expect(find.text('Bayou at dusk'), findsOneWidget);
    expect(_audienceField('Only me'), findsOneWidget);
    expect(client.posts, isEmpty);
  });

  testWidgets(
    'one tap encodes the trim and sends the verified MP4 without another preview',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      final client = _Client()..connected = false;
      await _showDrawer(tester, client, draft, seconds: 65);
      expect(find.text('00:00.000 – 01:05.000'), findsOneWidget);
      expect(find.text('Edited length · 01:05.000'), findsOneWidget);
      await _tap(tester, 'Connect TikTok');
      expect(find.textContaining('up to 60 seconds'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Final round');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await _audience(tester);
      await _tap(tester, 'Allow comments', toggle: true);
      await _tap(tester, 'Allow Stitch', toggle: true);
      await _tap(tester, 'AI-generated content', toggle: true);
      expect(_post(tester).onTap, isNull);

      final encoding = _Encoding();
      await _showDrawer(
        tester,
        client,
        draft,
        encoding: encoding,
        clip: _clip(duration: const Duration(microseconds: 10000001)),
      );
      expect(find.text('00:00.000 – 00:10.000'), findsOneWidget);
      expect(find.text('Edited length · 00:10.000'), findsOneWidget);
      expect(find.text('Final round'), findsOneWidget);
      expect(client.creatorCalls, 1);
      await _tap(tester, 'Post to TikTok');
      expect(find.text('Encoding video'), findsOneWidget);
      expect(client.posts, isEmpty);

      final transfer = client.upload = Completer<void>();
      encoding.output.complete(File(_path));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(client.creatorCalls, 2);
      expect(client.posts.single.caption, 'Final round');
      expect(client.posts.single.privacy, 'SELF_ONLY');
      expect(client.posts.single.comments, isTrue);
      expect(client.posts.single.stitch, isTrue);
      expect(client.posts.single.aiGenerated, isTrue);
      expect(client.durations.single, 10001);
      expect(find.textContaining('Uploading to TikTok'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      expect(find.text('Show in Explorer'), findsNothing);
      tester.view.physicalSize = const Size(760, 540);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pump();
      transfer.complete();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('processing your post'), findsOneWidget);
      client.status = TikTokStatus.published;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('TikTok published your post.'), findsOneWidget);
      client.status = null;
      await _tap(tester, 'Back to export');
      expect(find.text('Final round'), findsNothing);
      expect(_audienceField('Choose an audience'), findsOneWidget);
      expect(client.posts, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelled conversion keeps the draft and never sends a clip', (
    tester,
  ) async {
    final client = _Client();
    final encoding = _Encoding();
    await _show(tester, client, encoding: encoding);
    await tester.enterText(find.byType(TextField), 'Keep this caption');
    await _audience(tester);
    await _tap(tester, 'Post to TikTok');
    await _tap(tester, 'Cancel');
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Keep this caption'), findsOneWidget);
    expect(_audienceField('Only me'), findsOneWidget);
    expect(client.posts, isEmpty);
  });

  testWidgets('a failed conversion never opens the uploader', (tester) async {
    final client = _Client();
    final encoding = _Encoding();
    await _show(tester, client, encoding: encoding);
    await _audience(tester);
    await _tap(tester, 'Post to TikTok');
    encoding.output.completeError(VideoFailure.emptyOutput);
    await tester.pumpAndSettle();
    expect(find.text('Export failed'), findsOneWidget);
    expect(client.creatorCalls, 1);
    expect(client.posts, isEmpty);
  });

  for (final change in ['account', 'comments', 'audience']) {
    testWidgets('changes to $change during conversion stop the post', (
      tester,
    ) async {
      final client = _Client();
      final encoding = _Encoding();
      await _show(tester, client, encoding: encoding);
      await _audience(tester);
      await _tap(tester, 'Allow comments', toggle: true);
      await _tap(tester, 'Post to TikTok');
      switch (change) {
        case 'account':
          client.username = 'second';
        case 'comments':
          client.commentDisabled = true;
        case 'audience':
          client.privacy = ['FOLLOWER_OF_CREATOR'];
      }
      encoding.output.complete(File(_path));
      await tester.pumpAndSettle();
      expect(find.textContaining('account settings changed'), findsOneWidget);
      expect(client.posts, isEmpty);
      await _tap(tester, 'Back to export');
      expect(client.posts, isEmpty);
    });
  }

  testWidgets('closing during MP4 verification prevents publication', (
    tester,
  ) async {
    final client = _Client();
    final draft = TikTokDraft();
    addTearDown(draft.dispose);
    final inspection = Completer<PostClip>();
    await _showDrawer(tester, client, draft, inspect: (_) => inspection.future);
    await _audience(tester);
    await _tap(tester, 'Post to TikTok');
    expect(find.textContaining('Checking the exported video'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    inspection.complete(_clip());
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    expect(client.posts, isEmpty);
  });

  testWidgets(
    'reopening keeps one draft but revalidates permissions and account identity',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      final client = _Client();
      await _showDrawer(tester, client, draft);
      await tester.enterText(find.byType(TextField), 'First account only');
      await _tap(tester, 'Allow comments', toggle: true);
      await tester.pumpWidget(const SizedBox());
      client.commentDisabled = true;
      await _showDrawer(tester, client, draft);
      expect(find.text('First account only'), findsOneWidget);
      final comments = _checkbox(tester, 'Allow comments');
      expect(comments.value, isFalse);
      expect(comments.onChanged, isNull);
      await _audience(tester);
      client.username = 'second';
      await tester.pumpWidget(const SizedBox());
      await _showDrawer(tester, client, draft);
      expect(find.text('First account only'), findsNothing);
      expect(_audienceField('Choose an audience'), findsOneWidget);
      expect(_post(tester).onTap, isNull);
      await tester.enterText(find.byType(TextField), 'Discard on logout');
      await _tap(tester, 'Disconnect');
      await _showDrawer(tester, client, draft, scale: 2);
      await _tap(tester, 'Connect TikTok');
      expect(find.text('Discard on logout'), findsNothing);
      expect(find.text('@second'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the drawer recovers pending uploads before checking the private account',
    (tester) async {
      final draft = TikTokDraft();
      addTearDown(draft.dispose);
      final client = _Client()..status = TikTokStatus.processing;
      await _showDrawer(tester, client, draft);
      expect(client.creatorCalls, 0);
      expect(find.text('Post to TikTok'), findsNothing);
      client.status = TikTokStatus.published;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      client.status = null;
      client.privacy = ['SELF_ONLY', 'PUBLIC_TO_EVERYONE'];
      await _tap(tester, 'New post');
      expect(find.text('Send as Draft'), findsOneWidget);
      await _tap(tester, 'Direct Post');
      expect(_post(tester).onTap, isNull);
      client.privacy = ['SELF_ONLY'];
      await _tap(tester, 'Check again');
      expect(find.text('Post to TikTok'), findsOneWidget);
      expect(find.text('Friends'), findsNothing);
      expect(find.text('Followers'), findsNothing);
      await _audience(tester);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets(
    'posting requires an audience and disclosure before explicit consent',
    (tester) async {
      final client = _Client()..connected = false;
      await _show(tester, client);
      expect(client.creatorCalls, 0);
      await _tap(tester, 'Connect TikTok');
      expect(find.text('Local creator'), findsOneWidget);
      expect(find.text('@gameplay'), findsOneWidget);
      expect(client.creatorCalls, 1);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      final checks = tester.widgetList<PunkCheckbox>(find.byType(PunkCheckbox));
      expect(checks.every((control) => !control.value), isTrue);
      expect(_checkbox(tester, 'Allow Duet').onChanged, isNull);
      expect(_post(tester).onTap, isNull);
      await _audience(tester);
      expect(_post(tester).onTap, isNotNull);
      await tester.enterText(find.byType(TextField), '🎮' * 1101);
      await tester.pump();
      expect(_post(tester).onTap, isNull);
      await tester.enterText(find.byType(TextField), 'Final round 🏁');
      await _tap(tester, 'Allow comments', toggle: true);
      await _tap(tester, 'Promote a brand, product or service', toggle: true);
      expect(_post(tester).onTap, isNull);
      expect(_post(tester).tooltip, isNotNull);
      expect(_checkbox(tester, 'Branded content').onChanged, isNull);
      await _tap(tester, 'Your brand', toggle: true);
      await _tap(
        tester,
        'By posting, you agree to TikTok’s Music Usage Confirmation.',
      );
      expect(client.links.single.host, 'www.tiktok.com');
      expect(client.posts, isEmpty);
      await _tap(tester, 'Post to TikTok');
      expect(client.posts, hasLength(1));
      final sent = client.posts.single;
      expect(sent.caption, 'Final round 🏁');
      expect(sent.privacy, 'SELF_ONLY');
      expect(client.durations.single, 10000);
      expect(sent.comments, isTrue);
      expect(sent.duet || sent.stitch || sent.branded, isFalse);
      expect(sent.ownBrand, isTrue);
      expect(find.textContaining('processing your post'), findsOneWidget);
      client.status = TikTokStatus.published;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('TikTok published your post.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reopening during processing checks the earlier attempt before offering another post',
    (tester) async {
      final client = _Client()..status = TikTokStatus.processing;
      await _show(tester, client);
      expect(find.textContaining('previous post'), findsOneWidget);
      expect(find.text('Post to TikTok'), findsNothing);
      expect(client.creatorCalls, 0);
      client.status = TikTokStatus.failed;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(client.statusCalls, 2);
      expect(find.textContaining('could not publish'), findsOneWidget);
      client.status = null;
      await _tap(tester, 'Try again');
      expect(client.creatorCalls, 1);
      expect(client.posts, isEmpty);
      expect(_post(tester).onTap, isNull);
    },
  );

  testWidgets('closing the dialog tracks the same live upload in the drawer', (
    tester,
  ) async {
    final active = Completer<void>();
    final client = _Client()..upload = active;
    await _show(tester, client);
    await _audience(tester);
    await _tap(tester, 'Post to TikTok');
    expect(find.text('50%'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.textContaining('Uploading to TikTok'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.textContaining('previous post'), findsNothing);
    expect(find.textContaining('processing your post'), findsNothing);
    client.transfer.value = const TikTokTransfer(
      TikTokTransferPhase.reconnecting,
      progress: 0.5,
      retry: 2,
    );
    await tester.pump();
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    expect(find.textContaining('Retry 2'), findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
    expect(find.text('Dismiss'), findsNothing);
    expect(find.text('50%'), findsOneWidget);
    client.transfer.value = const TikTokTransfer(
      TikTokTransferPhase.verifying,
      progress: 1,
    );
    await tester.pump();
    expect(find.textContaining('confirm the upload'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    active.complete();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('previous post'), findsNothing);
    expect(find.textContaining('processing your post'), findsOneWidget);
    client.status = TikTokStatus.published;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('TikTok published your post.'), findsOneWidget);
    expect(client.posts, hasLength(1));
  });

  testWidgets(
    'two minutes of processing stop automatic checks and allow a single recheck',
    (tester) async {
      final client = _Client()..status = TikTokStatus.processing;
      await _show(tester, client);
      for (final seconds in [3, 6, 12, ...List.filled(6, 15), 8]) {
        await tester.pump(Duration(seconds: seconds));
        await tester.pump();
      }
      expect(find.textContaining('processing your post'), findsOneWidget);
      expect(client.statusCalls, 10);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('Automatic checks'), findsOneWidget);
      expect(find.textContaining('does not cancel'), findsOneWidget);
      expect(find.textContaining('duplicate'), findsOneWidget);
      expect(find.text('Post to TikTok'), findsNothing);
      await _tap(tester, 'Check post status');
      await tester.pump(const Duration(minutes: 3));
      expect(client.statusCalls, 11);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      client.status = TikTokStatus.published;
      await _tap(tester, 'Check post status');
      expect(find.text('TikTok published your post.'), findsOneWidget);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets(
    'reopening uses the remaining time and can dismiss during an outstanding poll',
    (tester) async {
      final client = _Client()
        ..status = TikTokStatus.processing
        ..processingRemaining = const Duration(seconds: 4);
      await _show(tester, client);
      final poll = client.nextPoll = Completer<TikTokStatus?>();
      await tester.pump(const Duration(seconds: 3));
      expect(client.statusCalls, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await _tap(tester, 'Dismiss');
      expect(client.dismissed, 1);
      expect(find.text('Post to TikTok'), findsOneWidget);
      poll.complete(TikTokStatus.processing);
      await tester.pump();
      await tester.pump(const Duration(minutes: 3));
      expect(find.text('Post to TikTok'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(client.statusCalls, 3);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets(
    'a final result arriving after checks pause still updates the drawer',
    (tester) async {
      final pending = Completer<TikTokStatus?>();
      final client = _Client()
        ..status = TikTokStatus.processing
        ..processingRemaining = const Duration(seconds: 1)
        ..nextPoll = pending;
      await _show(tester, client);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Dismiss'), findsOneWidget);
      pending.complete(TikTokStatus.published);
      await tester.pump();
      await tester.pump();
      expect(find.text('TikTok published your post.'), findsOneWidget);
      expect(find.text('Dismiss'), findsNothing);
      expect(client.statusCalls, 1);
    },
  );

  testWidgets('reopening after the deadline immediately offers manual checks', (
    tester,
  ) async {
    final client = _Client()
      ..status = TikTokStatus.processing
      ..processingRemaining = Duration.zero;
    await _show(tester, client, scale: 2);
    await tester.pump(const Duration(minutes: 3));
    expect(client.statusCalls, 0);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Check post status'), findsOneWidget);
    await _tap(tester, 'Dismiss');
    expect(find.text('Post to TikTok'), findsOneWidget);
    expect(client.posts, isEmpty);
  });

  testWidgets(
    'an unconfirmed upload and failed manual checks offer safe dismissal',
    (tester) async {
      final client = _Client()..status = TikTokStatus.uncertain;
      await _show(tester, client);
      expect(find.textContaining('confirm the upload'), findsOneWidget);
      expect(find.textContaining('processing your post'), findsNothing);
      await tester.pump(const Duration(minutes: 3));
      expect(client.statusCalls, 1);
      client.statusError = 'network_error';
      await _tap(tester, 'Check post status');
      expect(find.text('Check post status'), findsOneWidget);
      expect(find.textContaining('duplicate'), findsOneWidget);
      await _tap(tester, 'Dismiss');
      expect(find.text('Post to TikTok'), findsOneWidget);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets(
    'a lost upload can be dismissed directly from the progress dialog',
    (tester) async {
      final client = _Client()..postError = 'network_error';
      await _show(tester, client);
      await _audience(tester);
      await _tap(tester, 'Post to TikTok');
      expect(find.text('Check post status'), findsOneWidget);
      await _tap(tester, 'Dismiss');
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Post to TikTok'), findsOneWidget);
      expect(client.dismissed, 1);
      expect(client.posts, hasLength(1));
      expect(_post(tester).onTap, isNull);
    },
  );

  testWidgets(
    'a lost upload response offers status recovery, never a second upload',
    (tester) async {
      final client = _Client()..postError = 'network_error';
      await _show(tester, client);
      await tester.enterText(find.byType(TextField), 'Send once');
      await _audience(tester);
      await _tap(tester, 'Post to TikTok');
      expect(find.text('Check post status'), findsOneWidget);
      client.status = TikTokStatus.published;
      await _tap(tester, 'Check post status');
      expect(find.text('TikTok published your post.'), findsOneWidget);
      expect(find.textContaining('previous post'), findsNothing);
      client.status = null;
      await _tap(tester, 'Back to export');
      expect(find.text('Send once'), findsNothing);
      expect(_audienceField('Choose an audience'), findsOneWidget);
      expect(client.posts, hasLength(1));
    },
  );

  testWidgets(
    'small windows and large text support account changes without reusing metadata',
    (tester) async {
      tester.view.physicalSize = const Size(460, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = _Client();
      await _show(tester, client, scale: 2);
      await tester.enterText(find.byType(TextField), 'Unsaved caption');
      await _tap(tester, 'Allow comments', toggle: true);
      tester.view.physicalSize = const Size(980, 660);
      await tester.pumpAndSettle();
      expect(find.text('Unsaved caption'), findsOneWidget);
      expect(_checkbox(tester, 'Allow comments').value, isTrue);
      tester.view.physicalSize = const Size(460, 400);
      await tester.pumpAndSettle();
      await _tap(tester, 'Disconnect');
      expect(client.connected, isFalse);
      await _tap(tester, 'Connect TikTok');
      expect(client.creatorCalls, 2);
      expect(find.text('Unsaved caption'), findsNothing);
      expect(_checkbox(tester, 'Allow comments').value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a terminal failure explains the issue and stops polling', (
    tester,
  ) async {
    final client = _Client()..status = TikTokStatus.processing;
    await _show(tester, client);
    client.terminalError = 'spam_risk_text';
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.textContaining('could not accept the caption'), findsOneWidget);
    expect(find.text('Check post status'), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    expect(client.statusCalls, 2);
  });

  testWidgets('leaving while the browser is open cancels sign-in', (
    tester,
  ) async {
    final client = _Client()
      ..connected = false
      ..login = Completer();
    await _show(tester, client);
    await _tap(tester, 'Connect TikTok');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(client.cancellations, 1);
    expect(client.creatorCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'public profiles can draft and edit while only posting is blocked',
    (tester) async {
      final client = _Client()
        ..privacy = [
          'PUBLIC_TO_EVERYONE',
          'MUTUAL_FOLLOW_FRIENDS',
          'SELF_ONLY',
        ];
      await _show(tester, client);
      expect(find.text('@gameplay'), findsOneWidget);
      expect(find.text('Send as Draft'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(ExportCard, '@gameplay'),
          matching: find.byType(Divider),
        ),
        findsNothing,
      );
      expect(find.byType(TextField), findsNothing);
      await _tap(tester, 'Direct Post');
      await tester.enterText(find.byType(TextField), 'Keep my settings');
      await _audience(tester);
      expect(_post(tester).onTap, isNull);
      expect(_post(tester).tooltip, contains('private account'));
      expect(find.textContaining('Only private posts'), findsNothing);
      final check = find.widgetWithText(CustomButton, 'Check again');
      final message = find.textContaining('Direct Post requires');
      expect(tester.widget<CustomButton>(check).tooltip, isNull);
      expect(
        tester.getSize(check).width,
        lessThan(tester.getSize(message).width),
      );
      expect(
        tester.getTopLeft(check).dy - tester.getBottomLeft(message).dy,
        8,
      );
      await _tap(tester, 'Check again');
      expect(client.creatorCalls, 2);
      expect(find.text('Keep my settings'), findsOneWidget);
      expect(_post(tester).onTap, isNull);
      client.privacy = ['SELF_ONLY'];
      await _tap(tester, 'Check again');
      expect(client.creatorCalls, 3);
      expect(find.text('Friends'), findsNothing);
      expect(_audienceField('Only me'), findsOneWidget);
      expect(_post(tester).onTap, isNotNull);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets('Sandbox account privacy is separate from the Only me audience', (
    tester,
  ) async {
    final client = _Client()
      ..postError = 'unaudited_client_can_only_post_to_private_accounts';
    await _show(tester, client);
    await _audience(tester);
    await _tap(tester, 'Post to TikTok');
    expect(client.posts.single.privacy, 'SELF_ONLY');
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Disconnect'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('cannot post privately'), findsNothing);
    expect(find.textContaining('Private account'), findsOneWidget);
    expect(find.textContaining('limits who can watch'), findsOneWidget);
    client.postError = null;
    await _tap(tester, 'Back to export');
    expect(client.creatorCalls, 3);
    expect(client.posts, hasLength(1));
    expect(_audienceField('Only me'), findsOneWidget);
  });

  for (final (code, message) in const [
    ('rate_limit_exceeded', 'Wait a minute'),
    ('spam_risk_too_many_posts', '24-hour posting limit'),
    ('spam_risk_user_banned_from_posting', 'Check your account status'),
    ('reached_active_user_cap', 'daily limit for active creators'),
  ]) {
    testWidgets('the export dialog explains $code without reposting', (
      tester,
    ) async {
      final client = _Client()..postError = code;
      await _show(tester, client);
      await _audience(tester);
      await _tap(tester, 'Post to TikTok');
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Check post status'), findsNothing);
      await _tap(tester, 'Back to export');
      expect(client.posts, hasLength(1));
    });
  }

  testWidgets('a posting restriction offers an account check without posting', (
    tester,
  ) async {
    final client = _Client()
      ..creatorError = 'spam_risk_user_banned_from_posting';
    await _show(tester, client);
    expect(find.textContaining('Check your account status'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await _tap(tester, 'Check account again');
    expect(client.creatorCalls, 2);
    expect(client.posts, isEmpty);
  });

  testWidgets(
    'a creator limit or missing audience only blocks direct posting',
    (tester) async {
      final client = _Client()..creatorError = 'spam_risk_too_many_posts';
      await _show(tester, client);
      expect(find.text('Send as Draft'), findsOneWidget);
      await _tap(tester, 'Direct Post');
      expect(find.textContaining('24-hour posting limit'), findsOneWidget);
      expect(_post(tester).onTap, isNull);
      client.creatorError = null;
      client.privacy = ['FOLLOWER_OF_CREATOR'];
      await _tap(tester, 'Check again');
      await _tap(tester, 'Direct Post');
      expect(find.textContaining('does not offer “Only me”'), findsOneWidget);
      expect(find.textContaining('Private account'), findsNothing);
      expect(_post(tester).onTap, isNull);
      await _tap(tester, 'Draft');
      expect(find.text('Send as Draft'), findsOneWidget);
      expect(client.posts, isEmpty);
    },
  );

  testWidgets('sending a public profile draft ends at inbox delivery', (
    tester,
  ) async {
    final client = _Client()..privacy = ['PUBLIC_TO_EVERYONE', 'SELF_ONLY'];
    final encoding = _Encoding();
    await _show(
      tester,
      client,
      encoding: encoding,
      clip: _clip(duration: const Duration(minutes: 2)),
    );
    expect(find.textContaining('TikTok inbox'), findsOneWidget);
    expect(find.byType(PunkCheckbox), findsNothing);
    expect(find.text('Choose an audience'), findsNothing);
    expect(find.textContaining('Music Usage Confirmation'), findsNothing);
    await _tap(tester, 'Send as Draft');
    expect(client.drafts, isEmpty);
    encoding.output.complete(File(_path));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(client.drafts, hasLength(1));
    expect(client.posts, isEmpty);
    expect(client.durations.single, 120000);
    expect(find.textContaining('processing your draft'), findsOneWidget);
    client.status = TikTokStatus.delivered;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.textContaining('Draft sent.'), findsOneWidget);
    expect(find.textContaining('published your post'), findsNothing);
    final polls = client.statusCalls;
    await tester.pump(const Duration(minutes: 3));
    expect(client.statusCalls, polls);
    expect(client.creatorCalls, 1);
  });

  testWidgets('switching modes keeps direct settings out of the draft', (
    tester,
  ) async {
    final client = _Client();
    await _show(tester, client);
    await tester.enterText(find.byType(TextField), 'Direct post only');
    await _audience(tester);
    await _tap(tester, 'Promote a brand, product or service', toggle: true);
    expect(_post(tester).onTap, isNull);
    await _tap(tester, 'Draft');
    expect(find.text('Direct post only'), findsNothing);
    expect(find.text('Post to TikTok'), findsNothing);
    expect(find.byType(PunkSwitch), findsNothing);
    await _tap(tester, 'Send as Draft');
    expect(client.drafts, hasLength(1));
    expect(client.posts, isEmpty);
    client.status = TikTokStatus.delivered;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    client.status = null;
    await _tap(tester, 'Back to export');
    await _tap(tester, 'Direct Post');
    expect(find.text('Direct post only'), findsOneWidget);
    expect(_audienceField('Only me'), findsOneWidget);
    expect(_post(tester).onTap, isNull);
  });

  testWidgets(
    'media validation covers creator duration and TikTok boundaries',
    (tester) async {
      final client = _Client();
      await _show(tester, client, clip: _clip(fps: 22.99));
      await _audience(tester);
      await _tap(tester, 'Post to TikTok');
      expect(find.textContaining('23 and 60 fps'), findsOneWidget);
      expect(client.posts, isEmpty);
      final l10n = AppLocalizations.of(tester.element(find.byType(Dialog)))!;
      expect(_clip(fps: 23, height: 360).issue(l10n, 10), isNull);
      expect(_clip(fps: 60, width: 4096).issue(l10n, 10), isNull);
      expect(_clip(fps: 60.01).issue(l10n, 10), l10n.tiktokFrameRate);
      expect(_clip(width: 359).issue(l10n, 10), l10n.tiktokFrameSize);
      expect(_clip(height: 4097).issue(l10n, 10), l10n.tiktokFrameSize);
      expect(_clip(codec: 'av1').issue(l10n, 10), l10n.tiktokInvalidClip);
      expect(
        _clip(duration: const Duration(minutes: 10)).issue(l10n, null),
        isNull,
      );
      expect(
        _clip(duration: const Duration(seconds: 601)).issue(l10n, null),
        l10n.tiktokDraftLength,
      );
      expect(
        _clip(duration: const Duration(milliseconds: 10001)).issue(l10n, 10),
        l10n.tiktokDuration(10),
      );
    },
  );

  testWidgets('a draft cannot follow a different account after encoding', (
    tester,
  ) async {
    final encoding = _Encoding();
    final client = _Client()..creatorError = 'publish_scope_required';
    await _show(tester, client, encoding: encoding);
    await _tap(tester, 'Send as Draft');
    client.username = 'other-account';
    encoding.output.complete(File(_path));
    await tester.pumpAndSettle();
    expect(find.textContaining('account settings changed'), findsOneWidget);
    expect(client.drafts, isEmpty);
    expect(client.posts, isEmpty);
  });

  testWidgets('a draft quota error is separate from Direct Post limits', (
    tester,
  ) async {
    final client = _Client()
      ..creatorError = 'publish_scope_required'
      ..postError = 'spam_risk_too_many_pending_share';
    await _show(tester, client);
    await _tap(tester, 'Send as Draft');
    expect(find.textContaining('5 pending drafts'), findsOneWidget);
    expect(client.drafts, hasLength(1));
    expect(client.posts, isEmpty);
    expect(find.text('Check draft status'), findsNothing);
  });

  testWidgets(
    'reopening an uncertain draft checks the inbox without uploading again',
    (tester) async {
      final client = _Client()
        ..pendingDraft = true
        ..status = TikTokStatus.uncertain;
      await _show(tester, client);
      expect(find.textContaining('previous draft'), findsOneWidget);
      expect(find.textContaining('Check your TikTok inbox'), findsOneWidget);
      client.status = TikTokStatus.delivered;
      await _tap(tester, 'Check draft status');
      expect(find.textContaining('Draft sent.'), findsOneWidget);
      expect(client.posts, isEmpty);
      expect(client.drafts, isEmpty);
    },
  );
}
