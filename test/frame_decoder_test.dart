import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/catalog_database.dart';
import 'package:pam_punk_studio/src/editor/editor_view_model.dart';
import 'package:pam_punk_studio/src/editor/source_player.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/frame_decoder.dart';
import 'package:pam_punk_studio/src/editor/time/preview_image.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/time/time_preview.dart';
import 'package:pam_punk_studio/src/editor/timeline_frame_reader.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'source_frame.dart';

// Use the full FFmpeg only to author the fixture. Read it through the same
// native library, isolate and cache used by the Windows editor.
const _generator = String.fromEnvironment(
  'SOUND_TEST_GENERATOR',
  defaultValue: 'ffmpeg',
);
const _ffmpeg = String.fromEnvironment(
  'SOUND_TEST_FFMPEG',
  defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
);
const _count = 240;
const _gpu = bool.fromEnvironment('PAM_TEST_GPU_PREVIEW');
// These cases require a pam_preview.dll rebuilt with the new read statuses.
const _recovery = bool.fromEnvironment('PAM_TEST_PREVIEW_RECOVERY');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('closing a decoder never waits on a lost adapter reply', () async {
    final pending = Completer<int?>();
    final decoder = FrameDecoder(
      video: const VideoInfo(
        path: 'source.mp4',
        duration: Duration(seconds: 1),
        hasAudio: false,
      ),
      ffmpeg: _ffmpeg,
      adapter: pending.future,
    );
    final read = expectLater(
      decoder.frame(0, reverse: false),
      throwsStateError,
    );
    try {
      await decoder.close().timeout(const Duration(milliseconds: 300));
      await read;
    } finally {
      pending.complete(0);
      await decoder.close();
    }
  });
  group(
    'Live Windows frame decoder',
    _cases,
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('PAM_TEST_TIME_EXPORT'),
  );
}

Future<void> _generate(List<String> arguments) async {
  final result = await Process.run(_generator, ['-v', 'error', ...arguments]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

void _cases() {
  late Directory work;
  late VideoInfo source;
  final ffprobe = File(_ffmpeg).absolute.parent.uri
      .resolve('ffprobe.exe')
      .toFilePath();
  final engine = VideoEngine.withTools(
    ffmpeg: File(_ffmpeg).absolute.path,
    ffprobe: ffprobe,
    hardware: HardwareSupport.none,
  );
  setUpAll(() async {
    work = await Directory.systemTemp.createTemp('live decoder ');
    final file = '${work.path}/café bars.mp4';
    // Each frame encodes its presentation index in eight grayscale stripes.
    // A red corner distinguishes BGRA from RGBA and all four orientations.
    // Forced B frames and a positive timestamp offset exercise both delayed
    // decoder output and conversion back to the editor's zero-based clock.
    await _generate([
      '-f',
      'lavfi',
      '-i',
      'nullsrc=size=160x96:rate=30,'
          "geq=lum='24+190*mod(floor(N/pow(2,floor(X/20))),2)':cb=128:cr=128,"
          'drawbox=x=0:y=0:w=16:h=16:c=red:t=fill',
      '-frames:v',
      '$_count',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-g',
      '30',
      '-bf',
      '3',
      '-x264-params',
      'b-adapt=0:scenecut=0',
      '-output_ts_offset',
      '2',
      file,
    ]);
    source = await engine.probe(file);
    expect(source.averageFrameRate, 30);
  });
  tearDownAll(() => work.delete(recursive: true));

  FrameDecoder open(VideoInfo video, {int? adapter}) {
    final decoder = FrameDecoder(
      video: video,
      ffmpeg: _ffmpeg,
      adapter: Future.value(adapter),
    );
    addTearDown(decoder.close);
    return decoder;
  }

  SourcePlayer player({bool refine = true, void Function()? onChanged}) {
    final playback = SourcePlayer(
      loadEngine: () async => engine,
      onChanged: onChanged,
      useHardware: false,
      refineOnPause: refine,
    );
    addTearDown(playback.dispose);
    playback.configure(longEdge: 80, cacheBytes: 16 << 20);
    return playback;
  }

  Future<int> capture(SourcePlayer playback, {int width = 160}) async {
    final png = await playback.captureFrame();
    final codec = await ui.instantiateImageCodec(png!);
    final frame = await codec.getNextFrame();
    try {
      expect(frame.image.width, width);
      final bytes = (await frame.image.toByteData())!;
      return _stripeNumber(bytes, width: width);
    } finally {
      frame.image.dispose();
      codec.dispose();
    }
  }

  test(
    'gallery autoplay uses saved slow motion from the first frame',
    () async {
      final database = CatalogDatabase(
        databasePath: File.fromUri(work.uri.resolve('catalog.sqlite')).path,
      );
      addTearDown(database.close);
      final store = CaptionStore(database: database);
      final project = CaptionController(store: store);
      addTearDown(project.dispose);
      await project.open(source);
      expect(
        project.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: Duration.zero,
          end: source.duration,
        ),
        isTrue,
      );
      project.add(
        text: 'Title',
        start: Duration.zero,
        end: const Duration(seconds: 1),
      );
      await project.open(null);

      Duration? firstMapping;
      late final SourcePlayer playback;
      playback = player(
        onChanged: () {
          if (playback.isPlaying) {
            firstMapping ??= playback.sourcePositionAt(
              const Duration(seconds: 2),
            );
          }
        },
      );
      final editor = EditorViewModel(
        playback: playback,
        probe: engine.probe,
        openProject: (video) async {
          await project.open(video);
          return PreviewProject(
            selection: project.timeMap,
            layers: project.layers,
          );
        },
        readThumbnail: (_, _, _) async => null,
      );
      addTearDown(editor.dispose);

      await editor.loadClip(source.path);
      expect(editor.state.current.previewError, isNull);
      expect(project.loadState, ProjectLoadState.loaded);
      expect(playback.isPlaying, isTrue);
      expect(firstMapping, const Duration(seconds: 1));
      expect(playback.editedLayers.single.end, const Duration(seconds: 2));
      expect(playback.backend, 'software');
    },
  );

  test(
    'gallery autoplay starts at the trim point with and without time edits',
    () async {
      final playback = player();
      const start = Duration(seconds: 2);
      const end = Duration(seconds: 5);
      const slow = Caption(
        id: 1,
        text: 'Slow Motion',
        start: start,
        end: end,
        timing: TimeEdit(kind: TimeKind.slowMotion, speed: .5),
      );
      PreviewProject project(List<Caption> layers) => PreviewProject(
        selection: TimeMap(
          start: start,
          end: end,
          layers: layers,
          sourceFrame: source.sourceFrame,
        ),
        layers: layers,
      );
      await playback.openVideo(source, project: project(const [slow]));
      expect(playback.isPlaying, isTrue);
      expect(playback.sourcePosition, start);
      expect(playback.editMap?.duration, const Duration(seconds: 6));
      expect(
        playback.sourcePositionAt(const Duration(seconds: 2)),
        const Duration(seconds: 3),
      );

      await playback.openVideo(
        source,
        project: project([slow.copyWith(bypassed: true)]),
      );
      expect(playback.isPlaying, isTrue);
      expect(playback.edited, isFalse);
      expect(playback.position, start);
      await playback.pause();
      expect(await capture(playback), 60);
    },
  );

  test('timeline PNGs keep frame order and orientation across seeks', () async {
    final copy = await File(source.path).copy('${work.path}/timeline.mp4');
    final video = await engine.probe(copy.path);
    final frames = readTimelineFrames(
      video,
      const [
        Duration(milliseconds: 250),
        Duration(milliseconds: 750),
        Duration(milliseconds: 4250),
        Duration(milliseconds: 6250),
        Duration(milliseconds: 1250),
      ],
      ThumbnailCancellation(),
      ffmpeg: _ffmpeg,
    );
    final numbers = <int>[];
    await for (final png in frames) {
      expect(ByteData.sublistView(png).getUint32(0), 0x89504E47);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      try {
        expect((image.width, image.height), (160, 96));
        final pixels = (await image.toByteData())!;
        numbers.add(_stripeNumber(pixels));
        final corner = 4 * (8 * image.width + 8);
        expect(pixels.getUint8(corner), greaterThan(200));
        expect(pixels.getUint8(corner + 1), lessThan(40));
        expect(pixels.getUint8(corner + 2), lessThan(40));
        expect(pixels.getUint8(corner + 3), 255);
      } finally {
        image.dispose();
        codec.dispose();
      }
    }
    expect(numbers, [7, 22, 127, 187, 37]);
    await copy.delete();
  });

  test(
    'source, time edit and paused source share the right frame and layers',
    () async {
      final p = player();
      await p.openVideo(source);
      await p.pause();
      await p.firstFrame.timeout(const Duration(seconds: 5));
      expect(p.duration, source.duration);
      expect(await capture(p), 0);
      await p.seek(const Duration(seconds: 2));
      expect(await capture(p), 60);
      const start = Duration(seconds: 1);
      const end = Duration(seconds: 3);
      final layers = [
        Caption(
          id: 1,
          text: 'Reverse',
          start: start,
          end: end,
          timing: TimeEdit.defaults(TimeKind.reverse),
        ),
        const Caption(id: 2, text: 'Caption', start: start, end: end),
      ];
      p.updateLayers(layers, const {});
      final trimmed = <Duration>[];
      final sourceEvents = p.positions.listen(trimmed.add);
      addTearDown(sourceEvents.cancel);
      p.showEdit(
        TimeMap(
          layers: layers,
          start: start,
          end: end,
          sourceFrame: testSourceFrame,
        ),
        position: Duration.zero,
      );
      await p.pause();
      expect(p.edited, isTrue);
      expect(p.editedLayers.single.text, 'Caption');
      expect(await capture(p), 89);
      await p.seek(const Duration(milliseconds: 500));
      expect(await capture(p), 74);
      expect(p.sourcePosition, const Duration(microseconds: 2466667));
      expect(trimmed, isEmpty);
      p.returnToSource(p.sourcePosition);
      expect(p.edited, isFalse);
      expect(p.isPlaying, isFalse);
      expect(await capture(p), 74);
      expect(trimmed.last, const Duration(microseconds: 2466667));
      await p.seek(p.duration);
      expect(p.position, p.duration);
      expect(await capture(p), 239);
      await p.play();
      await p.pause();
      expect(await capture(p), 0);
    },
  );

  test(
    'scrubbing inside a pause edits layers without leaving the held frame',
    () async {
      final p = player();
      await p.openVideo(source);
      await p.pause();
      await p.firstFrame.timeout(const Duration(seconds: 5));
      final layers = [
        Caption(
          id: 1,
          text: 'Pause',
          start: const Duration(seconds: 2),
          end: const Duration(microseconds: 2000001),
          timing: TimeEdit.defaults(TimeKind.pause),
        ),
      ];
      final map = TimeMap(
        layers: layers,
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 4),
        sourceFrame: testSourceFrame,
      );
      p.updateLayers(layers, const {});
      const cursor = Duration(milliseconds: 1315);
      final paused = p.displayPositions.firstWhere(
        (t) => t >= const Duration(milliseconds: 1300),
      );
      p.showEdit(map, position: cursor, play: false);
      expect(p.isPlaying, isFalse);
      expect(await capture(p), 60);
      p.updateLayers([
        ...layers,
        const Caption(
          id: 2,
          text: 'Here',
          outputTime: true,
          start: Duration(milliseconds: 2315),
          end: Duration(milliseconds: 2600),
        ),
      ], const {});
      expect(await paused.timeout(const Duration(seconds: 2)), cursor);
      expect(p.editedLayers.single.visibleAt(p.position), isTrue);
      await p.seek(const Duration(milliseconds: 1700));
      expect(await capture(p), 60);
      expect(p.editedLayers.single.visibleAt(p.position), isFalse);
      await p.seek(const Duration(milliseconds: 2200));
      expect(await capture(p), 66);
      // The dimmed margin uses raw source timestamps. Only the cue in
      // the margin should appear there, shifted back by the added second.
      p.updateLayers([
        ...layers,
        const Caption(
          id: 3,
          text: 'Inside',
          outputTime: true,
          start: Duration(milliseconds: 4100),
          end: Duration(milliseconds: 4600),
        ),
        const Caption(
          id: 4,
          text: 'Outside',
          outputTime: true,
          start: Duration(milliseconds: 5200),
          end: Duration(milliseconds: 5400),
        ),
      ], const {});
      p.returnToSource(const Duration(milliseconds: 4300));
      expect(
        p.editedLayers
            .where((layer) => !layer.isTime && layer.visibleAt(p.position))
            .map((layer) => layer.id),
        [4],
      );
    },
  );

  test('the right edge of a resized slow pass stays on the last source picture after a hold', () async {
    final p = player();
    await p.openVideo(source);
    await p.pause();
    await p.firstFrame.timeout(const Duration(seconds: 5));
    const anchor = Duration(seconds: 2);
    final resume = anchor + TimeKind.pause.duration;
    final slow = TimeEdit.defaults(TimeKind.slowMotion);
    final before = [
      Caption(
        id: 1,
        text: 'Slow',
        start: const Duration(seconds: 1),
        end: anchor,
        timing: slow,
      ),
      Caption(
        id: 2,
        text: 'Pause',
        start: anchor,
        end: resume,
        timing: const TimeEdit(
          kind: TimeKind.pause,
          hold: Duration(milliseconds: 1800),
        ),
      ),
    ];
    final positions = <Duration>[];
    final events = p.displayPositions.listen(positions.add);
    addTearDown(events.cancel);
    for (final (ms, frame) in [
      (3000, 89),
      (3200, 95),
      (3500, 104),
      (3100, 92),
    ]) {
      final last = Caption(
        id: 3,
        text: 'Slow',
        start: resume,
        end: Duration(milliseconds: ms),
        timing: slow,
      );
      final layers = [...before, last];
      final map = TimeMap(
        layers: layers,
        start: Duration.zero,
        end: source.duration,
        sourceFrame: testSourceFrame,
      );
      final edge = stepTimelineFrame(
        map.timelineSpans(last).single.end,
        30,
        -1,
      );
      p.updateLayers(layers, const {}, selection: map);
      p.showEdit(map, position: edge, play: false);
      expect(await capture(p), frame);
      expect(positions, [edge]);
      positions.clear();
    }
  });

  test('gallery reopens at the first frame with bounded resolution and releases the file', () async {
    final p = player(refine: false);
    final copy = await File(source.path).copy('${work.path}/gallery.mp4');
    for (var i = 0; i < 2; i++) {
      await p.open(copy.path, play: false, loop: true);
      await p.firstFrame.timeout(const Duration(seconds: 5));
      expect(p.isPlaying, isFalse);
      expect(await capture(p, width: 80), 0);
      await p.seek(const Duration(seconds: 4));
      expect(await capture(p, width: 80), 120);
      await p.play();
      await p.seek(p.duration);
      expect(p.isPlaying, isTrue);
      expect(p.position, Duration.zero);
      await p.stop();
    }
    await copy.delete();
  });

  test(
    'an unavailable adapter selects software and preserves the seek',
    () async {
      final decoder = open(source, adapter: -1);
      final result = await decoder.render(137, reverse: true);
      expect(result.surface, 0);
      expect(result.pixels, isNotNull);
      await _verifyFrame(decoder, 137);
    },
  );

  for (final adapter in <int?>[null, if (_gpu) 0]) {
    final backend = adapter == null ? 'CPU' : 'D3D11';
    test(
      '$backend keeps the presentation frame through live resizes',
      () async {
        final decoder = open(source, adapter: adapter);
        final initial = await decoder.render(101, reverse: false);
        final half = PreviewFormat(source, longEdge: 80);
        expect(decoder.resize(half), isTrue);
        expect(decoder.resize(half), isFalse);
        final resized = await decoder.render(101, reverse: false);
        if (adapter != null) {
          expect(initial.surface, isNonZero);
          expect(resized.surface, isNonZero);
          expect(resized.surface, isNot(initial.surface));
        }
        await _verifyFrame(decoder, 101);
        await _verifyFrame(decoder, 93, reverse: true);
        decoder.warm(const Duration(seconds: 4));
        expect(decoder.resize(PreviewFormat(source, longEdge: null)), isTrue);
        await _verifyFrame(decoder, 137);
        await _verifyFrame(decoder, 96, reverse: true);
      },
    );
  }

  if (_gpu) {
    for (final (codec, options) in [
      (
        'hevc',
        [
          '-c:v',
          'libx265',
          '-pix_fmt',
          'yuv420p10le',
          '-preset',
          'ultrafast',
          '-x265-params',
          'pools=2:log-level=error',
        ],
      ),
      ('av1', ['-c:v', 'libaom-av1', '-cpu-used', '8', '-threads', '2']),
    ]) {
      test(
        'D3D11 scales $codec on the device and preserves frame numbers',
        () async {
          final file = '${work.path}/$codec.mp4';
          await _generate([
            '-i',
            source.path,
            '-vf',
            'scale=1280:768',
            '-frames:v',
            '18',
            ...options,
            file,
          ]);
          final decoder = open(await engine.probe(file), adapter: 0);
          expect(decoder.format.width, 960);
          for (final i in [0, 1, 15, 12, 17, 3]) {
            final result = await decoder.render(i, reverse: i == 12);
            expect(result.surface, isNonZero);
            expect(result.pixels, isNull);
            await _verifyFrame(decoder, i);
          }
        },
      );
    }

    test(
      'D3D11 keeps a single shared handle through seeks and cache eviction',
      () async {
        final decoder = open(source, adapter: 0);
        final initial = await decoder.render(239, reverse: true);
        expect(initial.surface, isNonZero);
        expect(initial.pixels, isNull);
        for (var i = 239; i >= 0; i--) {
          final presented = await decoder.render(i, reverse: true);
          expect(presented.surface, initial.surface);
          expect(presented.pixels, isNull);
          await _verifyFrame(decoder, i, reverse: true);
        }
        for (final i in [143, 229, 12, 78, 50, 200, 199, 159, 56]) {
          await _verifyFrame(decoder, i);
        }
        final still = await decoder.render(
          213,
          reverse: false,
          output: FrameOutput.still,
        );
        expect(still.surface, initial.surface);
        expect(still.pixels, isNull);
        await _verifyFrame(decoder, 213);
        final cpu = await decoder.render(
          213,
          reverse: false,
          output: FrameOutput.software,
        );
        expect(cpu.surface, 0);
        await _verifyFrame(decoder, 213);
        expect((await decoder.render(55, reverse: false)).surface, 0);
      },
    );

    test('stopping on a GPU frame and returning during fallback keeps the latest seek', () async {
      const channel = MethodChannel('pam_punk_studio/preview');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var paints = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'adapter' => 0,
          'register' => 5,
          'present' => ++paints <= 2,
          'unregister' => null,
          _ => throw StateError(call.method),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const start = Duration(seconds: 1);
      final returning = Completer<void>();
      late final TimePreview preview;
      preview = TimePreview(
        onChanged: () {},
        onError: () => fail('Playback failed'),
        onAudioError: () => fail('Unexpected audio'),
        decodeImage: (format, bytes) {
          if (paints == 3 && !returning.isCompleted) {
            // The rejected presentation already overwrote the shared texture.
            preview.seek(start);
            returning.complete();
          }
          return previewImage(format, TransferableTypedData.fromList([bytes]));
        },
      );
      addTearDown(preview.dispose);
      void show({required bool play}) => preview.show(
        video: source,
        ffmpeg: _ffmpeg,
        map: TimeMap(
          layers: const [],
          start: Duration.zero,
          end: source.duration,
          sourceFrame: testSourceFrame,
        ),
        layers: const [],
        sources: const {},
        position: start,
        rate: 1,
        volume: 0,
        play: play,
      );

      final first = Completer<void>();
      void ready() => first.complete();
      preview.revision.addListener(ready);
      show(play: true);
      await first.future.timeout(const Duration(seconds: 5));
      preview.revision.removeListener(ready);
      show(play: false);
      expect(await preview.screenshot(), isNotEmpty);
      expect(paints, 2);

      preview.seek(const Duration(seconds: 3));
      await returning.future.timeout(const Duration(seconds: 5));
      expect(await preview.screenshot(), isNotEmpty);
      expect(preview.backend, 'software');
      expect(preview.position, start);
      expect(_stripeNumber((await preview.image.value!.toByteData())!), 30);
    });

    test(
      'presentation failure continues playback at the same source frame',
      () async {
        const channel = MethodChannel('pam_punk_studio/preview');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'adapter' => 0,
            'register' => 5,
            'present' => false,
            'unregister' => null,
            _ => throw StateError(call.method),
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final preview = TimePreview(
          onChanged: () {},
          onError: () => fail('Playback did not recover'),
          onAudioError: () => fail('Unexpected audio'),
        );
        addTearDown(preview.dispose);
        final first = Completer<void>();
        preview.revision.addListener(() => first.complete());
        const start = Duration(seconds: 1);
        const end = Duration(seconds: 3);
        final layers = [
          Caption(
            id: 3,
            text: 'Reverse',
            start: start,
            end: end,
            timing: TimeEdit.defaults(TimeKind.reverse),
          ),
        ];
        preview.show(
          video: source,
          ffmpeg: _ffmpeg,
          map: TimeMap(
            layers: layers,
            start: start,
            end: end,
            sourceFrame: testSourceFrame,
          ),
          layers: layers,
          sources: const {},
          position: Duration.zero,
          rate: 1,
          volume: 0,
        );
        preview.toggle();
        await first.future.timeout(const Duration(seconds: 5));
        expect(preview.backend, 'software');
        expect(calls, ['adapter', 'register', 'present', 'unregister']);
        final pixels = (await preview.image.value!.toByteData())!;
        expect(_stripeNumber(pixels), 89);
      },
    );

    test(
      'unsupported color metadata causes a software retry during decode',
      () async {
        final file = '${work.path}/wide.mp4';
        await _generate([
          '-i',
          source.path,
          '-c:v',
          'copy',
          '-bsf:v',
          'h264_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9',
          file,
        ]);
        final decoder = open(await engine.probe(file), adapter: 0);
        expect((await decoder.render(113, reverse: false)).surface, 0);
        await _verifyFrame(decoder, 113);
      },
    );
  }

  test('pause refines the same reverse frame and resume uses the latest choice', () async {
    final preview = TimePreview(
      useHardware: false,
      onChanged: () {},
      onError: () => fail('Playback stopped'),
      onAudioError: () => fail('Unexpected audio'),
    );
    addTearDown(preview.dispose);
    const start = Duration(seconds: 1), end = Duration(seconds: 3);
    final layers = [
      Caption(
        id: 3,
        text: 'Reverse',
        start: start,
        end: end,
        timing: TimeEdit.defaults(TimeKind.reverse),
      ),
    ];
    Future<void> nextFrame(void Function() action, int width) async {
      final ready = Completer<void>();
      void listen() {
        if (preview.image.value?.width == width && !ready.isCompleted) {
          ready.complete();
        }
      }

      preview.revision.addListener(listen);
      action();
      await ready.future.timeout(const Duration(seconds: 5));
      preview.revision.removeListener(listen);
      expect(preview.position, Duration.zero);
      final pixels = (await preview.image.value!.toByteData())!;
      expect(_stripeNumber(pixels, width: width), 89);
    }

    void select(int edge) =>
        preview.configure(longEdge: edge, cacheBytes: 64 << 20);
    select(80);
    await nextFrame(
      () => preview.show(
        video: source,
        ffmpeg: _ffmpeg,
        map: TimeMap(
          layers: layers,
          start: start,
          end: end,
          sourceFrame: testSourceFrame,
        ),
        layers: layers,
        sources: const {},
        position: Duration.zero,
        rate: 1,
        volume: 0,
      ),
      80,
    );
    await nextFrame(() {
      select(144);
      select(112);
      select(120);
    }, 120);
    expect(preview.playing, isTrue);
    final paused = nextFrame(preview.toggle, 160);
    final copy = await preview.screenshot();
    await paused;
    // Copy frame can be clicked while the native-resolution redraw is pending.
    expect(ByteData.sublistView(copy!).getUint32(16), 160);
    select(80);
    expect(preview.format!.width, 160);
    expect(preview.playing, isFalse);
    await nextFrame(preview.toggle, 80);
    expect(preview.playing, isTrue);
  });

  test(
    'warm-up, seeks, replay and skipped frames retain presentation order',
    () async {
      final decoder = open(source);
      expect(decoder.format.width, 160);
      expect(decoder.format.height, 96);
      decoder.warm(const Duration(seconds: 2));
      for (final i in [60, 61, 62, 148, 156, 164, 9, 10, 9, 10, 10, 239, 0]) {
        await _verifyFrame(decoder, i);
      }
      decoder.warm(const Duration(seconds: 6));
      decoder.warm(Duration.zero);
      for (var i = 0; i < _count; i++) {
        await _verifyFrame(decoder, i);
      }
    },
  );

  test('clearing a stalled upload releases a pending copy and permits another clip', () async {
    final waiting = Completer<void>();
    final delayed = Completer<ui.Image>();
    final previous = await previewImage(
      PreviewFormat(source),
      await open(source).frame(8, reverse: false),
    );
    var requests = 0, errors = 0;
    final preview = TimePreview(
      onChanged: () {},
      onError: () => errors++,
      onAudioError: () => fail('Unexpected audio'),
      useHardware: false,
      decodeImage: (format, bytes) {
        if (requests++ == 0) {
          waiting.complete();
          return delayed.future;
        }
        return previewImage(format, TransferableTypedData.fromList([bytes]));
      },
    );
    addTearDown(preview.dispose);
    void show(VideoInfo video) => preview.show(
      video: video,
      ffmpeg: _ffmpeg,
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      layers: const [],
      sources: const {},
      position: Duration.zero,
      rate: 1,
      volume: 0,
      play: false,
    );
    show(source);
    await waiting.future.timeout(const Duration(seconds: 5));
    final copy = preview.screenshot();
    await preview.clear();
    expect(await copy.timeout(const Duration(seconds: 1)), isNull);
    show(await engine.probe(source.path));
    expect(await preview.screenshot(), isNotEmpty);
    delayed.complete(previous);
    await Future<void>.delayed(Duration.zero);
    expect(previous.debugDisposed, isTrue);
    expect(errors, 0);
  });

  test(
    'reverse crosses the cache limit and drains the last B frames',
    () async {
      final decoder = open(source);
      expect(decoder.format.capacity, lessThan(_count));
      for (var i = _count - 1; i >= 0; i--) {
        await _verifyFrame(decoder, i, reverse: true);
      }
      await _verifyFrame(decoder, 239);
      await _verifyFrame(decoder, 238, reverse: true);
    },
  );

  test('live preview coalesces scrubbing, reuses the source and releases displayed pixels', () async {
    var errors = 0;
    final preview = TimePreview(
      onChanged: () {},
      onError: () => errors++,
      onAudioError: () => errors++,
    );
    addTearDown(preview.dispose);
    const start = Duration(seconds: 1);
    const end = Duration(seconds: 3);
    void show(TimeKind kind, {bool adjust = false}) {
      final layers = [
        Caption(
          id: 1,
          text: 'Timing',
          start: start,
          end: end,
          timing: TimeEdit.defaults(kind),
        ),
        const Caption(id: 2, text: 'Title', start: start, end: end),
      ];
      preview.show(
        video: source,
        ffmpeg: _ffmpeg,
        map: TimeMap(
          layers: layers,
          start: start,
          end: end,
          sourceFrame: testSourceFrame,
        ),
        layers: layers,
        sources: const {},
        position: Duration.zero,
        rate: 1,
        volume: 0,
        adjust: adjust,
      );
    }

    Future<void> expectImage(int expected) async {
      if (preview.image.value == null) {
        final first = Completer<void>();
        void ready() {
          if (!first.isCompleted && preview.image.value != null) {
            first.complete();
          }
        }

        preview.image.addListener(ready);
        await first.future.timeout(const Duration(seconds: 5));
        preview.image.removeListener(ready);
      }
      final frame = preview.image.value!;
      final bytes = (await frame.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      expect(_stripeNumber(bytes), expected);
    }

    preview.prepare(video: source, ffmpeg: _ffmpeg, position: start);
    show(TimeKind.reverse);
    preview.toggle();
    expect(preview.playing, isFalse);
    for (var i = 0; i <= 30; i++) {
      preview.seek(Duration(milliseconds: i * 50));
    }
    await expectImage(44);
    expect(preview.layers.single.text, 'Title');
    expect(await preview.screenshot(), isNotEmpty);
    preview.hide();
    expect(preview.image.value, isNull);
    show(TimeKind.slowMotion);
    preview.toggle();
    preview.seek(const Duration(seconds: 2));
    await expectImage(60);
    show(TimeKind.speedUp, adjust: true);
    expect(preview.position, const Duration(milliseconds: 500));
    expect(preview.playing, isFalse);
    expect(preview.layers.single.end, const Duration(seconds: 1));
    preview.hide();
    show(TimeKind.boomerang);
    preview.seek(const Duration(seconds: 2));
    await preview.clear();
    expect(preview.active, isFalse);
    expect(preview.image.value, isNull);
    expect(errors, 0);
  });

  // Intra-only frames make every packet independently decodable. Change
  // the payload after writing the seek table so the following PTS is known.
  Future<VideoInfo> damaged(int count, {bool truncate = false}) async {
    final path = '${work.path}/damaged-$count.mp4';
    await _generate([
      '-i',
      source.path,
      '-frames:v',
      '60',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-g',
      '1',
      '-movflags',
      '+faststart',
      path,
    ]);
    final probe = await Process.run(ffprobe, [
      '-v',
      'error',
      '-show_packets',
      '-show_entries',
      'packet=pos,size',
      '-of',
      'json',
      path,
    ]);
    expect(probe.exitCode, 0, reason: probe.stderr.toString());
    final packets = jsonDecode(probe.stdout as String)['packets'] as List;
    final file = File(path);
    final bytes = await file.readAsBytes();
    for (final packet in packets.skip(12).take(count)) {
      final from = int.parse(packet['pos'] as String);
      bytes.fillRange(from, from + int.parse(packet['size'] as String), 0);
    }
    await file.writeAsBytes(
      truncate
          ? bytes.sublist(0, int.parse(packets[12]['pos'] as String))
          : bytes,
    );
    return engine.probe(path);
  }

  test('a truncated recording drains the final complete picture', () async {
    final video = await damaged(0, truncate: true);
    final decoder = open(video);
    await _verifyFrame(decoder, 0);
    await _verifyFrame(decoder, 11);
    await _verifyFrame(decoder, 12, expected: 11);
    await _verifyFrame(decoder, 27, expected: 11);
    await decoder.close().timeout(const Duration(seconds: 3));
  }, skip: !_recovery);

  test(
    'one bad packet holds its predecessor and preserves the decoder backend',
    () async {
      final video = await damaged(1);
      for (final adapter in <int?>[null, if (_gpu) 0]) {
        final decoder = open(video, adapter: adapter);
        final initial = await decoder.render(0, reverse: false);
        if (adapter != null) expect(initial.surface, isNonZero);
        await _verifyFrame(decoder, 11);
        await _verifyFrame(decoder, 12, expected: 11);
        await _verifyFrame(decoder, 13);
        expect(
          (await decoder.render(14, reverse: false)).surface,
          initial.surface,
        );
      }
    },
    skip: !_recovery,
  );

  test(
    'continued damage stops within a bounded read and a new recording opens',
    () async {
      final video = await damaged(20);
      for (final adapter in <int?>[null, if (_gpu) 0]) {
        final decoder = open(video, adapter: adapter);
        await _verifyFrame(decoder, 0);
        await expectLater(
          decoder.frame(33, reverse: false).timeout(const Duration(seconds: 3)),
          throwsA(PreviewDecodeFailure.damaged),
        );
        await decoder.close().timeout(const Duration(seconds: 3));
        await _verifyFrame(open(source, adapter: adapter), 13);
      }
    },
    skip: !_recovery,
  );

  test(
    'retry retains the failed playhead and restores edited layers paused',
    () async {
      final video = await damaged(22);
      final playback = player();
      await playback.openVideo(video);
      await playback.pause();
      await playback.firstFrame.timeout(const Duration(seconds: 4));
      const layer = Caption(
        id: 1,
        text: 'Layer',
        start: Duration.zero,
        end: Duration(seconds: 1),
      );
      playback.updateLayers(const [layer], const {});
      final failure = playback.errors.first;
      const position = Duration(milliseconds: 1100);
      await playback.seek(position);
      await failure.timeout(const Duration(seconds: 4));
      expect(playback.previewFailure, PreviewDecodeFailure.damaged);
      expect(playback.sourcePosition, position);
      const earlier = Duration(milliseconds: 100);
      await playback
          .openVideo(video, retryAt: earlier)
          .timeout(const Duration(seconds: 4));
      expect(playback.isPlaying, isFalse);
      expect(playback.previewFailure, isNull);
      expect(playback.sourcePosition, earlier);
      expect(playback.editedLayers, [layer]);
      expect(await capture(playback), 3);
    },
    skip: !_recovery,
  );

  test(
    'a retry inside the edited cut keeps the edit and its result-time layers',
    () async {
      final playback = player();
      await playback.openVideo(source);
      await playback.pause();
      await playback.firstFrame.timeout(const Duration(seconds: 4));
      const caption = Caption(
        id: 7,
        text: 'GG',
        start: Duration(milliseconds: 2000),
        end: Duration(milliseconds: 2500),
        outputTime: true,
      );
      final layers = [
        Caption(
          id: 1,
          text: 'Slow',
          start: const Duration(milliseconds: 1000),
          end: const Duration(milliseconds: 1500),
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
        caption,
      ];
      final clock = TimeMap(
        layers: layers,
        start: const Duration(milliseconds: 500),
        end: const Duration(milliseconds: 3500),
        sourceFrame: testSourceFrame,
      );
      playback.updateLayers(layers, const {}, selection: clock);
      const output = Duration(milliseconds: 1600);
      playback.showEdit(clock, position: output, play: false);
      await playback
          .openVideo(source, retryAt: playback.sourcePosition)
          .timeout(const Duration(seconds: 4));
      expect(playback.edited, isTrue);
      expect(playback.editMap, same(clock));
      expect(playback.position, output);
      expect(playback.isPlaying, isFalse);
      expect(playback.editedLayers.map((l) => l.id), contains(caption.id));
      // A playhead moved to the recording before the retry stays there.
      await playback
          .openVideo(source, retryAt: const Duration(milliseconds: 100))
          .timeout(const Duration(seconds: 4));
      expect(playback.edited, isFalse);
      expect(playback.sourcePosition, const Duration(milliseconds: 100));
    },
  );

  test('preview reports the source error, releases a pending copy and recovers on retry', () async {
    final video = await damaged(21);
    var failures = 0;
    final preview = TimePreview(
      onChanged: () {},
      onError: () => failures++,
      onAudioError: () => fail('Unexpected audio'),
      useHardware: false,
    );
    addTearDown(preview.dispose);
    void show(VideoInfo video) => preview.show(
      video: video,
      ffmpeg: _ffmpeg,
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      layers: const [],
      sources: const {},
      position: Duration.zero,
      rate: 1,
      volume: 0,
      play: false,
    );
    show(video);
    expect(await preview.screenshot(), isNotEmpty);
    preview.seek(const Duration(milliseconds: 1100));
    expect(
      await preview.screenshot().timeout(const Duration(seconds: 3)),
      isNull,
    );
    expect(preview.failure, PreviewDecodeFailure.damaged);
    expect(failures, 1);
    expect(preview.active, isFalse);
    show(source);
    expect(await preview.screenshot(), isNotEmpty);
    expect(preview.failure, isNull);
  }, skip: !_recovery);

  test(
    'seeking into a variable-rate gap holds its actual preceding frame',
    () async {
      final file = '${work.path}/variable.mp4';
      await _generate([
        '-i',
        source.path,
        '-vf',
        "select='not(between(n,40,54))'",
        '-fps_mode',
        'vfr',
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        '-g',
        '30',
        file,
      ]);
      final video = await engine.probe(file);
      for (final adapter in <int?>[null, if (_gpu) 0]) {
        final forward = open(video, adapter: adapter);
        final before = forward.format.index(const Duration(milliseconds: 1300));
        final after = forward.format.index(const Duration(milliseconds: 1833));
        // Step from the last real image through the hold to the first new
        // image. The tiny cache has room for just these two frames.
        forward.resize(
          PreviewFormat(video, cacheBytes: 2 * forward.format.bytes),
        );
        for (var i = before; i < after; i++) {
          await _verifyFrame(forward, i, expected: 39);
        }
        await _verifyFrame(forward, after, expected: 55);

        final decoder = open(video, adapter: adapter);
        await _verifyFrame(decoder, 1);
        await _verifyFrame(
          decoder,
          decoder.format.index(const Duration(seconds: 7)),
          expected: 210,
        );
        // Scrub across an intentional half-second hold after a distant read.
        for (final ms in [1550, 1640, 1720, 1510, 1420]) {
          await _verifyFrame(
            decoder,
            decoder.format.index(Duration(milliseconds: ms)),
            expected: 39,
            reverse: ms < 1550,
          );
        }
      }
    },
  );

  test(
    'transport stream seeks recover the first GOP and the final B frames',
    () async {
      final file = '${work.path}/numbered.ts';
      await _generate(['-i', source.path, '-c:v', 'copy', file]);
      final video = await engine.probe(file);
      for (final adapter in <int?>[null, if (_gpu) 0]) {
        final decoder = open(video, adapter: adapter);
        decoder.resize(PreviewFormat(video, cacheBytes: 13 * 160 * 96 * 4));
        for (final i in [0, 1, 179, 230, 239, 3, 4, 65, 12, 0]) {
          await _verifyFrame(decoder, i, reverse: i == 179 || i == 12);
        }
      }
    },
  );

  for (final rotation in [90, 180, 270]) {
    test(
      'honors a $rotation degree display matrix and returns opaque BGRA',
      () async {
        final file = '${work.path}/rotation-$rotation.mp4';
        await _generate([
          '-display_rotation:v:0',
          '$rotation',
          '-i',
          source.path,
          '-c',
          'copy',
          file,
        ]);
        final video = await engine.probe(file);
        expect(video.rotation, rotation);
        final decoder = open(video);
        expect(decoder.format.width, rotation == 180 ? 160 : 96);
        expect(decoder.format.height, rotation == 180 ? 96 : 160);
        await _verifyFrame(decoder, 137, rotation: rotation);
        if (_gpu) {
          final accelerated = open(video, adapter: 0);
          expect(
            (await accelerated.render(137, reverse: false)).surface,
            isNonZero,
          );
          await _verifyFrame(accelerated, 137, rotation: rotation);
        }
      },
    );
  }

  test(
    'closing during startup settles pending reads and releases the worker',
    () async {
      final decoder = open(source);
      decoder.warm(const Duration(seconds: 1));
      final read = expectLater(
        decoder.frame(31, reverse: true),
        throwsStateError,
      );
      await decoder.close().timeout(const Duration(seconds: 5));
      await read;
      await decoder.close();
      await expectLater(decoder.frame(32, reverse: false), throwsStateError);
    },
  );

  test(
    'closing with a pending warm-up allows the file to be removed',
    () async {
      final copy = await File(source.path).copy('${work.path}/closing.mp4');
      final decoder = open(await engine.probe(copy.path));
      await _verifyFrame(decoder, 5);
      decoder.warm(const Duration(seconds: 5));
      await decoder.close().timeout(const Duration(seconds: 5));
      await copy.delete();
      expect(copy.existsSync(), isFalse);
    },
  );
}

int _stripeNumber(ByteData bytes, {int width = 160}) {
  var number = 0;
  for (var bit = 0; bit < 8; bit++) {
    final x = (10 + 20 * bit) * width ~/ 160;
    final y = 48 * width ~/ 160;
    if (bytes.getUint8(4 * (y * width + x) + 1) > 128) {
      number |= 1 << bit;
    }
  }
  return number;
}

Future<void> _verifyFrame(
  FrameDecoder decoder,
  int index, {
  bool reverse = false,
  int rotation = 0,
  int? expected,
}) async {
  final data = await decoder.frame(index, reverse: reverse);
  final pixels = data.materialize().asUint8List();
  final width = decoder.format.width;
  expect(pixels.length, width * decoder.format.height * 4);
  Uint8List pixel(int x, int y) {
    final (col, row) = switch (rotation) {
      90 => (y, 159 - x),
      180 => (159 - x, 95 - y),
      270 => (95 - y, x),
      _ => (x, y),
    };
    final scale = width / (rotation == 90 || rotation == 270 ? 96 : 160);
    final offset = 4 * ((row * scale).floor() * width + (col * scale).floor());
    return Uint8List.sublistView(pixels, offset, offset + 4);
  }

  final red = pixel(8, 8);
  expect(red[0], lessThan(40));
  expect(red[1], lessThan(40));
  expect(red[2], greaterThan(200));
  expect(red[3], 255);
  var number = 0;
  for (var bit = 0; bit < 8; bit++) {
    if (pixel(10 + bit * 20, 48)[1] > 128) number |= 1 << bit;
  }
  expect(
    number,
    expected ?? index,
    reason: 'Read frame $index with reverse=$reverse',
  );
}
