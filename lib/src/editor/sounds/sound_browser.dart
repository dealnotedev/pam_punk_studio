import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';
import '../../app/ui/units.dart';
import '../../export/export_card.dart';
import '../text/caption_drawer.dart' show LayerTileGrid;
import 'library_text_field.dart';
import 'sound_library.dart';
import 'sound_source.dart';
import 'waveform.dart';

class SoundImportButton extends StatelessWidget {
  const SoundImportButton({
    super.key,
    required this.importing,
    required this.onImport,
  });

  final bool importing;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => CustomButton(
    text: context.l10n.soundImport,
    prefixIcon: PunkGlyph.upload,
    tooltip: context.l10n.soundImportHint(
      SoundLibrary.maxDuration.inSeconds,
      SoundLibrary.maxFileBytes >> 20,
    ),
    loading: importing,
    style: CustomButtonStyle.secondary,
    onTap: importing ? null : onImport,
  );
}

class SoundBrowser extends StatefulWidget {
  const SoundBrowser({
    super.key,
    this.standalone = false,
    this.muted = false,
    required this.sources,
    required this.importing,
    required this.onImport,
    required this.onAdd,
    this.onRemoveImport,
    required this.onAudition,
  });

  final bool standalone;
  final bool muted;
  final Map<String, SoundSource> sources;
  final bool importing;
  final VoidCallback onImport;
  final ValueChanged<SoundSource> onAdd;
  final ValueChanged<String>? onRemoveImport;
  final ValueChanged<SoundSource?> onAudition;

  @override
  State<SoundBrowser> createState() => _SoundBrowserState();
}

class _SoundBrowserState extends State<SoundBrowser> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  bool _searching = false;
  String? _category;
  int _imports = 0;
  String? _target;
  String? _playing;
  Timer? _delay;

  int get _importCount => widget.sources.values.where((s) => s.imported).length;

  @override
  void initState() {
    super.initState();
    _imports = _importCount;
  }

  @override
  void didUpdateWidget(SoundBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.importing || widget.muted) _stop();
    if ((oldWidget.importing || widget.importing) && _importCount > _imports) {
      _category = 'Imported';
      _searching = false;
      _search.clear();
    }
    _imports = _importCount;
  }

  @override
  void dispose() {
    _stop();
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _stop() {
    _delay?.cancel();
    if (_playing != null) widget.onAudition(null);
    _playing = null;
    _target = null;
  }

  void _hover(SoundSource source, bool active) {
    if (!mounted) return;
    if (active ? _target == source.id : _target != source.id) return;
    setState(_stop);
    if (!active || widget.importing || widget.muted) return;
    _target = source.id;
    // Don't fire every crossed sound on the way to another control.
    _delay = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || widget.importing) return;
      setState(() => _playing = source.id);
      widget.onAudition(source);
    });
  }

  void _toggleSearch() {
    _stop();
    setState(() {
      _searching = !_searching;
      _search.clear();
    });
    if (_searching) _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final sources = widget.sources.values;
    final groups = {
      for (final source in sources)
        if (!source.imported) source.category,
      'Imported',
    };
    final current = groups.contains(_category) ? _category! : groups.first;
    final query = _search.text.toLowerCase().trim();
    final visible = sources.where(
      (s) => _searching
          ? s.label.toLowerCase().contains(query) ||
                s.category.toLowerCase().contains(query)
          : current == 'Imported'
          ? s.imported
          : s.category == current,
    );
    final importButton = SoundImportButton(
      importing: widget.importing,
      onImport: () {
        _stop();
        widget.onImport();
      },
    );
    return ExportCard(
      child: Column(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.standalone)
            Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(
                    l10n.soundAdd,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                importButton,
              ],
            ),
          Row(
            spacing: 6,
            children: [
              Expanded(
                child: _searching
                    ? LibraryTextField(
                        label: l10n.soundSearch,
                        controller: _search,
                        focusNode: _focus,
                        onChanged: (_) {
                          _stop();
                          setState(() {});
                        },
                      )
                    : PunkMenu<String>.choice(
                        tooltip: l10n.soundChooseGroup,
                        value: current,
                        items: [
                          for (final group in groups)
                            PunkMenuItem(
                              label: group == 'Imported'
                                  ? l10n.stickerImports
                                  : group,
                              value: group,
                              icon: switch (group) {
                                'Impacts' => PunkGlyph.lightning,
                                'Moves' => PunkGlyph.speed,
                                'Game' => PunkGlyph.diamond,
                                'Comedy' => PunkGlyph.comedy,
                                'Reactions' => PunkGlyph.emoji,
                                'Voices' => PunkGlyph.chat,
                                'Imported' => PunkGlyph.folderOpen,
                                _ => PunkGlyph.soundFx,
                              },
                            ),
                        ],
                        onOpen: () => setState(_stop),
                        onSelected: (value) =>
                            setState(() => _category = value),
                      ),
              ),
              RippleIcon(
                tooltip: _searching
                    ? MaterialLocalizations.of(context).closeButtonLabel
                    : l10n.soundSearch,
                size: 17,
                padding: 8,
                background: theme.inputBackground,
                borderRadius: BorderRadius.circular(5),
                iconWidget: PunkIcon(
                  _searching ? PunkGlyph.close : PunkGlyph.search,
                  size: 17,
                ),
                onTap: _toggleSearch,
              ),
              if (widget.standalone) importButton,
            ],
          ),
          if (current == 'Imported' && !_searching)
            Text(
              l10n.soundQuota(
                _importCount,
                timecode(
                  sources
                      .where((s) => s.imported)
                      .fold(Duration.zero, (total, s) => total + s.duration),
                ),
              ),
              style: theme.textTheme.bodySmall,
            ),
          Text(
            visible.isEmpty
                ? _searching
                      ? l10n.soundNoMatch
                      : l10n.soundEmpty
                : widget.muted
                ? l10n.soundPreviewMuted
                : l10n.soundHover,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.textColorSecondary,
            ),
          ),
          LayerTileGrid(
            minimumWidth: 228,
            children: [
              for (final source in visible)
                Row(
                  key: ValueKey(source.id),
                  children: [
                    Expanded(
                      child: _SoundTile(
                        source: source,
                        active: _playing == source.id,
                        onHover: (active) => _hover(source, active),
                        onTap: () {
                          setState(_stop);
                          widget.onAdd(source);
                        },
                      ),
                    ),
                    if (source.imported && widget.onRemoveImport != null)
                      RippleIcon(
                        size: 16,
                        iconWidget: const PunkIcon(PunkGlyph.delete, size: 16),
                        tooltip: '${l10n.libraryRemove} · ${source.label}',
                        onTap: widget.importing
                            ? null
                            : () {
                                setState(_stop);
                                widget.onRemoveImport!(source.id);
                              },
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SoundTile extends StatelessWidget {
  const _SoundTile({
    required this.source,
    required this.active,
    required this.onHover,
    required this.onTap,
  });
  final SoundSource source;
  final bool active;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final length = formatSeconds(context.l10n, source.duration);
    final animate = active && !MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: '${context.l10n.soundAdd} · ${source.label} · $length',
      child: Material(
        color: active ? theme.accentSubtle : theme.inputBackground,
        clipBehavior: Clip.antiAlias,
        shape: BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(7),
            bottomLeft: Radius.circular(7),
          ),
          side: BorderSide(
            color: active ? theme.accentColor : theme.border,
            width: active ? 1 : .5,
          ),
        ),
        // A menu or a scroll can reveal a new tile under a stationary pointer.
        // Audition only after an actual mouse move or keyboard focus.
        child: MouseRegion(
          onHover: (_) => onHover(true),
          onExit: (_) => onHover(false),
          child: InkWell(
            onFocusChange: onHover,
            onTap: onTap,
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [
                          Row(
                            spacing: 4,
                            children: [
                              Expanded(
                                child: Text(
                                  source.label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                length,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.textColorSecondary,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            height: 20,
                            child: RepaintBoundary(
                              child: TweenAnimationBuilder<double>(
                                key: ValueKey(animate),
                                tween: Tween(begin: 0, end: animate ? 1 : 0),
                                duration: animate
                                    ? source.duration
                                    : Duration.zero,
                                builder: (context, t, _) => Waveform(
                                  peaks: source.peaks,
                                  position: animate ? t : null,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PunkIcon(
                      PunkGlyph.add,
                      size: 18,
                      color: active
                          ? theme.accentColor
                          : theme.textColorSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
