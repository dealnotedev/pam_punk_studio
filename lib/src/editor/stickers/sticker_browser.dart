import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../export/export_card.dart';
import '../../export/export_toggle.dart';
import 'sticker_library.dart';
import 'sticker_source.dart';

enum _Shelf { studio, specials, imports, favorites, recent }

/// The library opens for the first insertion, then folds away to make room
/// for the selected layer's controls. Import remains available for relinking.
class StickerBrowser extends StatefulWidget {
  const StickerBrowser({
    super.key,
    this.standalone = false,
    required this.library,
    required this.selection,
    required this.stickerId,
    required this.importing,
    required this.onImport,
    required this.onSticker,
    required this.onFavorite,
    this.onRemoveImport,
  });

  final bool standalone;
  final StickerLibrary library;
  final int? selection;
  final String? stickerId;
  final bool importing;
  final VoidCallback? onImport;
  final ValueChanged<String>? onSticker;
  final ValueChanged<String>? onFavorite;
  final ValueChanged<String>? onRemoveImport;

  @override
  State<StickerBrowser> createState() => _StickerBrowserState();
}

class _StickerBrowserState extends State<StickerBrowser> {
  var _shelf = _Shelf.studio;
  var _expanded = false;
  StickerLibrary get _library => widget.library;

  @override
  void didUpdateWidget(StickerBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selection != oldWidget.selection) _expanded = false;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _library,
    builder: (context, _) =>
        ExportCard(child: LayoutBuilder(builder: _content)),
  );

  Widget _content(BuildContext context, BoxConstraints box) {
    final l10n = context.l10n;
    final id = widget.stickerId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        _header(context, box.maxWidth),
        if (widget.importing)
          Semantics(liveRegion: true, child: Text(l10n.stickerImporting))
        else if (id != null && !_library.sources.containsKey(id))
          Text(
            l10n.stickerMissing,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (widget.selection == null || _expanded) ...[
          if (!widget.standalone) _tabs(context),
          _stickers(context, box.maxWidth),
        ],
      ],
    );
  }

  Widget _header(BuildContext context, double width) {
    final l10n = context.l10n;
    final importButton = CustomButton(
      text: l10n.stickerImport,
      tooltip: l10n.stickerImportHint(StickerLibrary.maxFileBytes >> 20),
      prefixIcon: PunkGlyph.upload,
      style: CustomButtonStyle.secondary,
      loading: widget.importing,
      onTap: widget.importing ? null : widget.onImport,
    );
    // A missing sticker only needs the import action for relinking.
    if (widget.standalone && widget.selection != null) return importButton;
    final add = widget.selection == null
        ? widget.standalone
              ? _tabs(context)
              : Semantics(
                  header: true,
                  child: Text(
                    l10n.stickerAdd,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                )
        : Semantics(
            expanded: _expanded,
            child: CustomButton(
              text: l10n.stickerAdd,
              prefixIcon: _expanded ? PunkGlyph.chevronDown : PunkGlyph.add,
              style: CustomButtonStyle.primary,
              onTap: () => setState(() => _expanded = !_expanded),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            ),
          );
    final scale = MediaQuery.textScalerOf(context);
    // Reserve 180 px for the five tabs and 56 px for the gap, icon and padding.
    final minWidth = widget.standalone
        ? 180 + 56 + scale.scale(52)
        : 100 + scale.scale(138);
    if (width < minWidth) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [add, importButton],
      );
    }
    return Row(
      spacing: 8,
      children: [
        Expanded(child: add),
        importButton,
      ],
    );
  }

  Widget _tabs(BuildContext context) {
    final l10n = context.l10n;
    return TooltipTheme(
      data: TooltipTheme.of(context)
          .copyWith(preferBelow: false, verticalOffset: 20),
      child: ExportToggle(
        label: l10n.stickerTitle,
        options: [
          for (final (shelf, title, glyph) in [
            (_Shelf.studio, l10n.stickerBuiltIns, PunkGlyph.sticker),
            (_Shelf.specials, l10n.stickerSpecials, PunkGlyph.diamond),
            (_Shelf.imports, l10n.stickerImports, PunkGlyph.folderOpen),
            (_Shelf.favorites, l10n.stickerFavorites, PunkGlyph.favorite),
            (_Shelf.recent, l10n.stickerRecent, PunkGlyph.recent),
          ])
            ExportToggleOption(
              icon: glyph,
              label: title,
              tooltip: title,
              selected: _shelf == shelf,
              compact: true,
              onTap: () => setState(() => _shelf = shelf),
            ),
        ],
      ),
    );
  }

  Widget _stickers(BuildContext context, double maxWidth) {
    final l10n = context.l10n;
    final sources = _library.sources;
    Iterable<String> builtIns(StickerCollection collection) => sources.values
        .where((source) => source.collection == collection)
        .map((source) => source.id);
    final ids = switch (_shelf) {
      _Shelf.studio => builtIns(StickerCollection.studio),
      _Shelf.specials => builtIns(StickerCollection.specials),
      _Shelf.imports => _library.imports,
      _Shelf.favorites => _library.favorites,
      _Shelf.recent => _library.recent,
    };
    if (ids.isEmpty) {
      final message = switch (_shelf) {
        _Shelf.studio || _Shelf.specials => null,
        _Shelf.imports => l10n.stickerNoImports,
        _Shelf.favorites => l10n.stickerNoFavorites,
        _Shelf.recent => l10n.stickerNoRecent,
      };
      if (message == null) return const SizedBox.shrink();
      return Text(
        message,
        style: TextStyle(color: Theme.of(context).textColorSecondary),
      );
    }
    final add = widget.onSticker;
    final toggle = widget.onFavorite;
    final favorites = _library.favorites.toSet();
    final removable =
        widget.importing ||
            widget.onRemoveImport == null ||
            _shelf == _Shelf.studio ||
            _shelf == _Shelf.specials
        ? const <String>{}
        : _library.imports.toSet();
    const gap = 6.0;
    final minimum = MediaQuery.textScalerOf(context).scale(70);
    final columns = ((maxWidth + gap) / (minimum + gap)).floor().clamp(1, 8);
    final width = (maxWidth - gap * (columns - 1)) / columns;
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final id in ids)
          SizedBox(
            key: ValueKey(id),
            width: width,
            child: _StickerTile(
              label: _library.labelFor(id),
              thumbnail: _library.thumbnailFor(id),
              source: sources[id],
              favorite: favorites.contains(id),
              onTap: widget.importing || add == null ? null : () => add(id),
              onFavorite: toggle == null ? null : () => toggle(id),
              onRemove: removable.contains(id)
                  ? () => widget.onRemoveImport!(id)
                  : null,
            ),
          ),
      ],
    );
  }
}

class _StickerTile extends StatefulWidget {
  const _StickerTile({
    required this.label,
    required this.source,
    required this.thumbnail,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
    required this.onRemove,
  });

  final String label;
  final StickerSource? source;
  final Uint8List? thumbnail;
  final bool favorite;
  final VoidCallback? onTap;
  final VoidCallback? onFavorite;
  final VoidCallback? onRemove;

  @override
  State<_StickerTile> createState() => _StickerTileState();
}

class _StickerTileState extends State<_StickerTile>
    with SingleTickerProviderStateMixin {
  AnimationController? _animation;
  bool _hovered = false;
  bool _focused = false;

  @override
  void didUpdateWidget(_StickerTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source) _animation?.reset();
  }

  void _preview({bool? hovered, bool? focused}) {
    _hovered = hovered ?? _hovered;
    _focused = focused ?? _focused;
    final period = widget.source?.period;
    if ((!_hovered && !_focused) ||
        period == null ||
        period == Duration.zero ||
        MediaQuery.disableAnimationsOf(context)) {
      _animation?.reset();
      return;
    }
    _animation?.repeat(period: period);
  }

  @override
  void dispose() {
    _animation?.dispose();
    super.dispose();
  }

  Widget _label(BuildContext context, BoxConstraints constraints) {
    final style = DefaultTextStyle.of(context).style.copyWith(
      fontSize: 10.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: Theme.of(context).textColorPrimary,
    );
    final label = Text(
      widget.label,
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
      maxLines: 1,
      style: style,
    );
    final width = TextPainter.computeWidth(
      text: TextSpan(text: widget.label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    return width > constraints.maxWidth
        ? Tooltip(message: widget.label, child: label)
        : label;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final source = widget.source;
    final thumbnail = widget.thumbnail;
    final star = widget.favorite
        ? l10n.stickerRemoveFavorite
        : l10n.stickerAddFavorite;
    return Material(
      color: theme.inputBackground,
      clipBehavior: Clip.antiAlias,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(7),
          bottomLeft: Radius.circular(7),
        ),
        side: BorderSide(color: theme.border, width: .5),
      ),
      child: Stack(
        children: [
          Semantics(
            button: true,
            label: '${l10n.stickerAdd} · ${widget.label}',
            child: InkWell(
              onTap: widget.onTap,
              onHover: (value) => _preview(hovered: value),
              onFocusChange: (value) => _preview(focused: value),
              hoverColor: theme.accentColor.withValues(alpha: .13),
              focusColor: theme.accentColor.withValues(alpha: .2),
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(3, 17, 3, 6),
                  child: Column(
                    spacing: 4,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 55,
                        child: RepaintBoundary(
                          child: source != null
                              ? CustomPaint(
                                  painter: _Art(
                                    source,
                                    _animation ??= AnimationController(
                                      vsync: this,
                                    ),
                                  ),
                                )
                              : thumbnail != null
                              ? Image.memory(
                                  thumbnail,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Center(
                                    child: PunkIcon(PunkGlyph.warning),
                                  ),
                                )
                              : const Center(
                                  child: PunkIcon(PunkGlyph.warning),
                                ),
                        ),
                      ),
                      LayoutBuilder(builder: _label),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (widget.onRemove != null)
            Positioned(
              top: 0,
              left: 0,
              child: RippleIcon(
                size: 14,
                padding: 5,
                iconWidget: const PunkIcon(PunkGlyph.delete, size: 14),
                tooltip: '${l10n.libraryRemove} · ${widget.label}',
                onTap: widget.onRemove,
              ),
            )
          else if (source != null && source.period > Duration.zero)
            Positioned(
              top: 4,
              left: 5,
              child: IgnorePointer(
                child: PunkIcon(
                  PunkGlyph.play,
                  size: 13,
                  color: theme.colorScheme.secondary,
                ),
              ),
            ),
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              label: widget.label,
              selected: widget.favorite,
              child: RippleIcon(
                size: 14,
                padding: 5,
                tooltip: star,
                onTap: widget.onFavorite,
                iconWidget: PunkIcon(
                  widget.favorite
                      ? PunkGlyph.favoriteFilled
                      : PunkGlyph.favorite,
                  size: 14,
                  color: widget.favorite
                      ? theme.positiveColor
                      : theme.textColorSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Art extends CustomPainter {
  _Art(this.source, this.animation) : super(repaint: animation);
  final StickerSource source;
  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final ratio = source.aspectRatio;
    final width = math.min(size.width, size.height * ratio);
    final height = width / ratio;
    canvas.save();
    canvas.translate((size.width - width) / 2, (size.height - height) / 2);
    source.paint(canvas, Size(width, height), source.period * animation.value);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Art oldDelegate) => source != oldDelegate.source;
}
