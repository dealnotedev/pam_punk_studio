// Standalone Windows lab. Run from the repository root. No catalog or network.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/preview_seek_bar.dart';
import 'package:pam_punk_studio/src/app/ui/punk_text_field.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/export/export_toggle.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'fun/preset.dart';
import 'fun/scene.dart' as source;
import 'take.dart';
import 'timeline/scene.dart' as timeline;

// Decode the small synthetic clip once so dragging needs no file reads.
// This deliberately fixed 90-frame cache is only suitable for this fixture.
Future<List<ui.Image>> loadClip() async {
  final directory = await Directory.systemTemp.createTemp('pam-overlay-');
  final file = File('${directory.path}/base.yuv');
  final result = <ui.Image>[];
  try {
    source.writeScene(file);
    final handle = file.openSync();
    try {
      for (var n = 0; n < source.frames; n++) {
        result.add(await readFrame(handle, n));
      }
    } finally {
      handle.closeSync();
    }
    return result;
  } catch (_) {
    for (final frame in result) {
      frame.dispose();
    }
    rethrow;
  } finally {
    if (file.existsSync()) file.deleteSync();
    directory.deleteSync();
  }
}

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.contains('--verify-export')) {
    // Exercise release-mode rasterization and the packaged encoder without
    // presenting a window, opening any user media or invoking a save dialog.
    WidgetsBinding.instance.deferFirstFrame();
    final home = File(Platform.resolvedExecutable).parent;
    final work = home.createTempSync('verification-');
    try {
      final take = Take(work.path, hang, originalLayers)..prepare();
      final ms = await take.encode(
        binary: File.fromUri(home.uri.resolve('ffmpeg/bin/ffmpeg.exe')).path,
      );
      take.dispose();
      File('${work.path}/time-ms.txt').writeAsStringSync('$ms');
      exit(0);
    } catch (error, stack) {
      File('${work.path}/error.txt').writeAsStringSync('$error\n$stack');
      exit(1);
    }
  }
  runApp(StudioLab(frames: await loadClip()));
}

class StudioLab extends StatelessWidget {
  const StudioLab({super.key, required this.frames});
  final List<ui.Image> frames;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Pam Punk Studio · Overlay lab',
    debugShowCheckedModeBanner: false,
    theme: Themes.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: _Editor(frames),
  );
}

class _Editor extends StatefulWidget {
  const _Editor(this.frames);
  final List<ui.Image> frames;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with SingleTickerProviderStateMixin {
  final text = TextEditingController(text: originalLayers.first.content);
  final off = Cue('off', source.beat);
  final clock = timeline.FrameGrid('30');
  late final play = AnimationController(
    vsync: this,
    duration: length,
    value: 50 / 105,
  );
  List<timeline.Layer> layers = [...originalLayers];
  bool sticker = true;
  bool saving = false;
  String message = 'Silent preview. Sound is included in the MP4.';
  Cue effect = hang;
  timeline.Layer? target;
  late Take take = snapshot('');
  Duration get length =>
      Duration(microseconds: clock.ptsUs(effect.outputFrames));
  int get frame => (play.value * effect.outputFrames + 1e-8).floor().clamp(
    0,
    effect.outputFrames - 1,
  );

  Take snapshot(String root) => Take(root, effect, [
    if (text.text.trim().isNotEmpty) layers.first,
    if (sticker) layers.last,
  ]);
  void revise(VoidCallback fn) {
    final old = take;
    final at = frame;
    play.stop();
    setState(() {
      fn();
      take = snapshot('');
      play.duration = length;
      play.value = (at / effect.outputFrames).clamp(0, 1);
    });
    old.dispose();
  }

  void reset() {
    revise(() {
      effect = hang;
      layers = [...originalLayers];
      text.text = layers.first.content;
      sticker = true;
    });
    play.value = 50 / 105;
  }

  Future<void> save() async {
    play.stop();
    setState(() => saving = true);
    try {
      const binary = 'ffmpeg/bin/ffmpeg.exe';
      final local = File.fromUri(
        File(Platform.resolvedExecutable).parent.uri.resolve(binary),
      );
      final encoder = local.existsSync()
          ? local
          : File('build/windows/x64/runner/Release/$binary');
      if (!encoder.existsSync()) throw StateError('Missing release runtime');
      final location = await getSaveLocation(
        suggestedName: 'Hang-time.mp4',
        acceptedTypeGroups: const [
          XTypeGroup(label: 'MP4', extensions: ['mp4']),
        ],
      );
      if (location == null || !mounted) return;
      final destination = File(location.path);
      if (destination.existsSync()) {
        message = 'Choose a new file name to keep the existing file.';
        return;
      }
      final work = await Directory.systemTemp.createTemp('pam-take-');
      final shot = snapshot(work.path);
      try {
        shot.prepare();
        await shot.encode(binary: encoder.absolute.path);
        await destination.create(exclusive: true);
        try {
          await File('${work.path}/canvas.mp4')
              .openRead()
              .pipe(destination.openWrite());
        } catch (_) {
          await destination.delete();
          rethrow;
        }
        message = 'Saved ${destination.uri.pathSegments.last}';
      } finally {
        shot.dispose();
        for (final name in [
          'canvas.mp4',
          'mix.wav',
          'layers.json',
          'scene.yuv',
        ]) {
          final file = File('${work.path}/$name');
          if (file.existsSync()) file.deleteSync();
        }
        work.deleteSync();
      }
    } catch (error) {
      message = 'Could not export. Check the bundled FFmpeg and destination.';
      debugPrint('$error');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    take.dispose();
    play.dispose();
    text.dispose();
    for (final image in widget.frames) {
      image.dispose();
    }
    super.dispose();
  }

  Widget preview() => AspectRatio(
    aspectRatio: 9 / 16,
    child: LayoutBuilder(
      builder: (context, space) {
        final scale = space.maxWidth / 720;
        return GestureDetector(
          key: const ValueKey('canvas'),
          onPanDown: (e) {
            play.stop();
            final p = e.localPosition / scale;
            target = take.sampler.canvas.hit(
              take.sampler.frame(frame),
              p.dx,
              p.dy,
            );
            setState(() {});
          },
          onPanUpdate: (e) {
            final layer = target;
            if (layer == null) return;
            final index = layers.indexWhere((item) => item.id == layer.id);
            if (index < 0) return;
            revise(() {
              layers[index] = layer.edit(
                x: (layer.x + e.delta.dx / space.maxWidth).clamp(.03, .97),
                y: (layer.y + e.delta.dy / space.maxHeight).clamp(.03, .97),
              );
              target = layers[index];
            });
          },
          child: ClipRect(
            child: CustomPaint(
              size: space.biggest,
              painter: _ClipPainter(
                take,
                frame,
                widget.frames[effect.sourceFrame(frame)],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget inspector(ThemeData theme) => SingleChildScrollView(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 19,
      children: [
        Row(
          children: [
            const Expanded(child: StudioWordmark(title: 'Pam Punk Studio')),
            PunkIcon(PunkGlyph.pam, size: 34, color: theme.accentColor),
          ],
        ),
        Text(
          'Overlay lab',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          'Drag the caption or sticker on the clip. Scrub to see when each appears.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.textColorSecondary,
          ),
        ),
        PunkTextField(
          label: 'Text',
          controller: text,
          onChanged: (s) => revise(() {
            layers[0] = layers[0].edit(content: s);
          }),
        ),
        PunkSwitch(
          label: 'OOF! sticker',
          value: sticker,
          onChanged: (v) => revise(() => sticker = v),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text('Fun', style: theme.textTheme.labelLarge),
            ExportToggle(
              label: 'Fun preset',
              options: [
                for (final (cue, label, icon) in [
                  (off, 'Off', PunkGlyph.movie),
                  (punch, 'Punch', PunkGlyph.lightning),
                  (hang, 'Hang time', PunkGlyph.pause),
                ])
                  ExportToggleOption(
                    selected: effect == cue,
                    label: label,
                    icon: icon,
                    dense: true,
                    onTap: () {
                      revise(() => effect = cue);
                      play.forward(from: .26);
                    },
                  ),
              ],
            ),
            Text(
              effect == hang
                  ? 'Zoom in, freeze for 0.5 s and hit the beat.'
                  : effect == punch
                  ? 'Punch in and back out on the beat.'
                  : 'Original motion and sound.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textColorSecondary,
              ),
            ),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            CustomButton(
              text: 'Reset',
              style: CustomButtonStyle.secondary,
              onTap: reset,
            ),
            Expanded(
              child: CustomButton(
                text: 'Save MP4',
                prefixIcon: PunkGlyph.download,
                style: CustomButtonStyle.primary,
                loading: saving,
                onTap: save,
              ),
            ),
          ],
        ),
        Text(
          message,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.textColorSecondary,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final player = ListenableBuilder(
      listenable: play,
      builder: (context, child) => Column(
        children: [
          Expanded(child: Center(child: preview())),
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Row(
              spacing: 14,
              children: [
                CustomButton(
                  text: play.isAnimating ? 'Pause' : 'Play',
                  prefixIcon: play.isAnimating
                      ? PunkGlyph.pause
                      : PunkGlyph.play,
                  style: CustomButtonStyle.secondary,
                  onTap: () => setState(() {
                    if (play.isAnimating) {
                      play.stop();
                    } else {
                      play.forward(from: play.value == 1 ? 0 : null);
                    }
                  }),
                ),
                Expanded(
                  child: PreviewSeekBar(
                    position: length * play.value,
                    duration: length,
                    label: 'Preview',
                    onSeek: (p) => setState(() {
                      play.stop();
                      play.value = p.inMicroseconds / length.inMicroseconds;
                    }),
                  ),
                ),
                Text(
                  '${(frame / 30).toStringAsFixed(2)} s',
                  style: theme.textTheme.labelLarge,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      body: AbsorbPointer(
        absorbing: saving,
        child: LayoutBuilder(
          builder: (context, c) {
            final panel = DecoratedBox(
              decoration: theme.cardDecoration,
              child: inspector(theme),
            );
            if (c.maxWidth < 680) {
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SizedBox(height: 440, child: player),
                  const Gap(12),
                  panel,
                ],
              );
            }
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1050),
                child: Padding(
                  padding: const EdgeInsets.all(26),
                  child: Row(
                    spacing: 32,
                    children: [
                      Expanded(child: player),
                      SizedBox(width: 360, child: panel),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ClipPainter extends CustomPainter {
  _ClipPainter(this.take, this.frame, this.image);
  final Take take;
  final int frame;
  final ui.Image image;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 720);
    take.paint(canvas, frame, image);
  }

  @override
  bool shouldRepaint(_ClipPainter old) =>
      old.frame != frame || old.take != take;
}
