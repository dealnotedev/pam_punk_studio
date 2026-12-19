import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/app_settings.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/punk_emoji_picker.dart';
import '../../app/ui/punk_text_field.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/workspace_toolbar.dart';
import '../../export/export_card.dart';
import '../control_letter.dart';
import '../layer_commands.dart';
import '../stickers/sticker_browser.dart';
import '../stickers/sticker_library.dart';
import '../video_clock.dart';
import 'caption.dart';
import 'caption_controller.dart';
import 'caption_inspector.dart';
import 'caption_text.dart';
import 'caption_timeline.dart';
import 'layer_label.dart';

export 'layer_label.dart';

/// The floating palette separates adding layers from adjusting the selection.
enum LayerToolMode {
  combined,
  insert,
  inspect;

  bool get showsLibrary => this != inspect;
  bool get showsSettings => this != insert;
}

class CaptionDrawer extends StatefulWidget {
  const CaptionDrawer({
    super.key,
    this.mode = LayerToolMode.combined,
    required this.controller,
    required this.onClose,
    required this.onAdd,
    required this.onSelect,
    required this.onPreview,
    this.onTime,
    this.onSeek,
    this.settings,
    this.textFocus,
    this.autofocus = false,
    this.library,
    this.stickers = false,
    this.onImport,
    this.onSticker,
    this.onFavorite,
    this.onRemoveImport,
    this.importing = false,
  });

  final LayerToolMode mode;
  final CaptionController controller;
  final VoidCallback onClose;
  final VoidCallback onAdd;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final VoidCallback? onTime;
  final ValueChanged<Duration>? onSeek;
  final AppSettings? settings;
  final FocusNode? textFocus;
  final bool autofocus;
  final StickerLibrary? library;
  final bool stickers;
  final VoidCallback? onImport;
  final ValueChanged<String>? onSticker;
  final ValueChanged<String>? onFavorite;
  final ValueChanged<String>? onRemoveImport;
  final bool importing;

  @override
  State<CaptionDrawer> createState() => _CaptionDrawerState();
}

class _CaptionDrawerState extends State<CaptionDrawer> {
  final _content = CaptionTextController();
  final _internalFocus = FocusNode();
  final _scroll = ScrollController();
  int? _selection;
  FocusNode get _focus => widget.textFocus ?? _internalFocus;
  CaptionController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_sync);
    _sync();
    if (widget.autofocus && widget.mode.showsSettings) _focusContent();
  }

  @override
  void didUpdateWidget(CaptionDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_sync);
      _controller.addListener(_sync);
      _sync();
    }
    if (widget.autofocus &&
        widget.mode.showsSettings &&
        (!oldWidget.autofocus || !oldWidget.mode.showsSettings)) {
      _focusContent();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_sync);
    _internalFocus.dispose();
    _scroll.dispose();
    _content.dispose();
    super.dispose();
  }

  // Keep native selection and IME composition during typing and playback.
  // Replace the field only for external edits such as undo or layer selection.
  void _sync() {
    final layer = _controller.selected;
    if (_selection != layer?.id) {
      _selection = layer?.id;
      if (widget.mode.showsSettings &&
          layer?.isSticker == true &&
          _scroll.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    }
    final text = layer == null || !layer.isText ? '' : layer.text;
    if (_content.text == text) return;
    _content.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _focusContent() {
    final id = _controller.selected?.id;
    if (id == null || !_controller.selected!.isText) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller.selected?.id != id) return;
      _focus.requestFocus();
      _content.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _content.text.length,
      );
    });
  }

  void _add() {
    widget.onAdd();
    _focusContent();
  }

  void _edit(Caption Function(Caption) edit, {Object? coalesceKey}) {
    final layer = _controller.selected;
    if (layer != null && layer.isText) {
      _controller.update(edit(layer), coalesceKey: coalesceKey);
    }
  }

  void _write(String text) =>
      _edit((layer) => layer.copyWith(text: text), coalesceKey: _content);

  KeyEventResult _handleTextKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.space ||
        (_focus.hasFocus && !_content.value.composing.isCollapsed)) {
      return KeyEventResult.skipRemainingHandlers;
    }
    final keys = HardwareKeyboard.instance;
    const bold = ControlLetter(
      LogicalKeyboardKey.keyB,
      PhysicalKeyboardKey.keyB,
    );
    const italic = ControlLetter(
      LogicalKeyboardKey.keyI,
      PhysicalKeyboardKey.keyI,
    );
    const escape = SingleActivator(
      LogicalKeyboardKey.escape,
      includeRepeats: false,
    );
    if (widget.mode == LayerToolMode.inspect && escape.accepts(event, keys)) {
      widget.onClose();
    } else if (_focus.hasFocus && bold.accepts(event, keys)) {
      _edit((layer) => layer.copyWith(bold: !layer.bold));
    } else if (_focus.hasFocus && italic.accepts(event, keys)) {
      _edit((layer) => layer.copyWith(italic: !layer.italic));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _insertEmoji(String emoji) {
    final text = _content.text;
    final selection = _content.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final replacement = text.replaceRange(start, end, emoji);
    if (replacement.characters.length > Caption.maxLength) return;
    _content.value = TextEditingValue(
      text: replacement,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    _write(replacement);
    unawaited(
      widget.settings?.recordEmoji(emoji).catchError((Object error) {
        debugPrint('Could not save recent emoji: $error');
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final selected = _controller.selected;
      final visual = selected?.isForeground == true ? selected : null;
      final sticker = widget.library?.sources[selected?.stickerId];
      final missingSticker = visual?.isSticker == true && sticker == null;
      final showControls = switch (widget.mode) {
        LayerToolMode.combined =>
          !widget.stickers || _controller.layers.isNotEmpty,
        LayerToolMode.insert => false,
        LayerToolMode.inspect => visual != null,
      };
      final l10n = context.l10n;
      return LayerDrawerFrame(
        mode: widget.mode,
        title: widget.stickers ? l10n.stickerTitle : l10n.captionTitle,
        icon: widget.stickers ? PunkGlyph.sticker : PunkGlyph.text,
        controller: _controller,
        scroll: _scroll,
        onClose: widget.onClose,
        onTime: widget.onTime,
        children: [
          if (widget.stickers &&
              _controller.ready &&
              widget.library != null &&
              (widget.mode.showsLibrary || missingSticker))
            StickerBrowser(
              library: widget.library!,
              standalone: widget.mode != LayerToolMode.combined,
              selection: widget.mode == LayerToolMode.insert
                  ? null
                  : selected?.id,
              stickerId: selected?.stickerId,
              importing: widget.importing,
              onImport: widget.onImport,
              onSticker: widget.onSticker,
              onFavorite: widget.onFavorite,
              onRemoveImport: widget.onRemoveImport,
            ),
          if (!_controller.ready || showControls)
            ExportCard(child: _layers(context, visual)),
          if (widget.mode.showsSettings && visual != null)
            CaptionInspector(
              controller: _controller,
              layer: visual,
              onPreview: widget.onPreview,
              animated: sticker != null && sticker.period > Duration.zero,
            ),
        ],
      );
    },
  );

  Widget _layers(BuildContext context, Caption? selected) {
    final l10n = context.l10n;
    if (!_controller.ready) {
      return Text(
        _controller.loading ? l10n.captionLoading : l10n.captionReadFailed,
      );
    }
    final mixed = widget.stickers || _controller.layers.any((l) => !l.isText);
    final add = widget.stickers
        ? Text(
            l10n.stickerLayers,
            style: Theme.of(context).textTheme.titleMedium,
          )
        : CustomButton(
            text: l10n.captionAdd,
            style: CustomButtonStyle.primary,
            prefixIcon: PunkGlyph.add,
            onTap: _add,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (widget.mode == LayerToolMode.combined) ...[
          if (selected == null)
            add
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final actions = LayerActions(
                  controller: _controller,
                  reorder: true,
                );
                return constraints.maxWidth <
                        176 + MediaQuery.textScalerOf(context).scale(72)
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 6,
                        children: [add, actions],
                      )
                    : Row(
                        spacing: 8,
                        children: [
                          Expanded(child: add),
                          actions,
                        ],
                      );
              },
            ),
          if (_controller.layers.isEmpty)
            Text(
              l10n.captionEmptyHint,
              style: TextStyle(color: Theme.of(context).textColorSecondary),
            )
          else
            LayerPicker(
              controller: _controller,
              onSelect: widget.onSelect,
              textOnly: !mixed,
            ),
        ],
        if (selected != null && selected.isText)
          PunkEmojiPicker(
            key: ValueKey('emoji-${selected.id}'),
            fieldFocus: _focus,
            recent: widget.settings?.recentEmoji ?? const [],
            onSelected: _insertEmoji,
            builder: (button) => Focus(
              canRequestFocus: false,
              onKeyEvent: _handleTextKey,
              child: PunkTextField(
                label: l10n.captionContent,
                labelAction: button,
                hintText: l10n.captionHint,
                controller: _content,
                focusNode: _focus,
                maxCharacters: Caption.maxLength,
                minLines: 2,
                maxLines: 4,
                onChanged: _write,
              ),
            ),
          ),
        if (selected != null)
          CaptionTimes(
            key: ValueKey(selected.id),
            controller: _controller,
            layer: selected,
            onSeek: widget.onSeek,
          ),
      ],
    );
  }
}

/// Shared panel chrome for timeline layers.
class LayerDrawerFrame extends StatelessWidget {
  const LayerDrawerFrame({
    super.key,
    this.mode = LayerToolMode.combined,
    required this.controller,
    required this.scroll,
    required this.title,
    required this.icon,
    required this.onClose,
    this.onTime,
    required this.children,
  });

  final LayerToolMode mode;
  final CaptionController controller;
  final ScrollController scroll;
  final String title;
  final PunkGlyph icon;
  final VoidCallback onClose;
  final VoidCallback? onTime;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
    child: Material(
      color: Theme.of(context).surfacePrimary,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (mode == LayerToolMode.combined) _toolbar(context),
          Flexible(
            fit: mode == LayerToolMode.combined ? FlexFit.tight : FlexFit.loose,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: _contents(),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _contents() {
    final contents = SingleChildScrollView(
      // The next tool should start at its controls even after browsing far
      // down the previous library. Keep the position during setting changes.
      key: ValueKey(mode),
      controller: scroll,
      primary: false,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: children,
      ),
    );
    return mode == LayerToolMode.combined
        ? contents
        : Scrollbar(controller: scroll, thumbVisibility: true, child: contents);
  }

  Widget _toolbar(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return WorkspaceToolbar(
      child: Row(
        children: [
          PunkIcon(icon, size: 18, color: theme.colorScheme.secondary),
          const Gap(8),
          Expanded(
            child: Semantics(
              header: true,
              child: FittedBox(
                alignment: AlignmentDirectional.centerStart,
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  maxLines: 1,
                  style: TextStyle(
                    color: theme.textColorPrimary,
                    fontWeight: FontWeight.w800,
                    fontSize: 20,
                  ),
                ),
              ),
            ),
          ),
          if (onTime != null)
            _action(PunkGlyph.speedTime, l10n.timeTitle, onTime),
          _action(
            PunkGlyph.undo,
            l10n.captionUndo,
            controller.canUndo ? controller.undo : null,
          ),
          _action(
            PunkGlyph.redo,
            l10n.captionRedo,
            controller.canRedo ? controller.redo : null,
          ),
          const Gap(8),
          RippleIcon(
            size: 18,
            padding: 10,
            background: theme.surfaceTertiary,
            borderRadius: BorderRadius.circular(6),
            iconWidget: PunkIcon(
              PunkGlyph.close,
              size: 18,
              semanticLabel: MaterialLocalizations.of(context).closeButtonLabel,
            ),
            onTap: onClose,
          ),
        ],
      ),
    );
  }
}

Widget _action(
  PunkGlyph glyph,
  String label,
  VoidCallback? onTap, {
  String? disabledReason,
}) => RippleIcon(
  iconWidget: PunkIcon(glyph, size: 18),
  tooltip: label,
  disabledReason: disabledReason,
  onTap: onTap,
  size: 18,
  padding: 7,
  borderRadius: BorderRadius.circular(5),
);

/// Library tiles grow to fill the available width and wrap at larger font sizes.
class LayerTileGrid extends StatelessWidget {
  const LayerTileGrid({
    super.key,
    this.minimumWidth = 136,
    this.equalHeights = false,
    required this.children,
  });

  final double minimumWidth;

  /// Stretches the tiles in each row to the tallest one, for tiles whose
  /// text wraps to a different number of lines.
  final bool equalHeights;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final minimum = MediaQuery.textScalerOf(context).scale(minimumWidth);
      final columns = ((box.maxWidth + gap) / (minimum + gap)).floor().clamp(
        1,
        4,
      );
      final width = (box.maxWidth - (columns - 1) * gap) / columns;
      if (equalHeights) {
        return Column(
          spacing: gap,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < children.length; i += columns)
              IntrinsicHeight(
                child: Row(
                  spacing: gap,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final child in children.skip(i).take(columns))
                      SizedBox(width: width, child: child),
                  ],
                ),
              ),
          ],
        );
      }
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class LayerActions extends StatelessWidget {
  const LayerActions({
    super.key,
    required this.controller,
    this.reorder = false,
    this.reserveOrder = false,
  });
  final CaptionController controller;
  final bool reorder;
  final bool reserveOrder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // An older footage layer appears once per play of a Replay. Both actions
    // apply to every play, like the timeline selection.
    final layer = controller.selected;
    final plays = layer == null || layer.isTime
        ? 1
        : controller.timeMap.timelineSpans(layer).length;
    // A sound or an effect is never copied on top of itself.
    final duplicable = controller.canDuplicate;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (reorder || reserveOrder) ...[
          _action(
            PunkGlyph.layerDown,
            reorder ? l10n.captionMoveBackward : l10n.timelineNoOrder,
            reorder && controller.canMoveBackward
                ? controller.moveBackward
                : null,
          ),
          _action(
            PunkGlyph.layerUp,
            reorder ? l10n.captionMoveForward : l10n.timelineNoOrder,
            reorder && controller.canMoveForward
                ? controller.moveForward
                : null,
          ),
        ],
        _action(
          PunkGlyph.duplicate,
          plays > 1
              ? l10n.captionDuplicateRepeated(plays)
              : l10n.captionDuplicate,
          duplicable ? () => duplicateLayer(context, controller) : null,
          disabledReason: layer != null && !duplicable
              ? l10n.captionDuplicateNoRoom
              : null,
        ),
        _action(
          PunkGlyph.delete,
          plays > 1 ? l10n.captionRemoveRepeated(plays) : l10n.captionRemove,
          () => deleteSelection(context, controller),
        ),
      ],
    );
  }
}

class LayerPicker extends StatelessWidget {
  const LayerPicker({
    super.key,
    required this.controller,
    required this.onSelect,
    this.textOnly = false,
    this.placeholder,
  });

  final CaptionController controller;
  final ValueChanged<Caption> onSelect;
  final bool textOnly;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final order = layerStackOrder(controller.layers);
    return PunkMenu<int>.choice(
      tooltip: textOnly ? l10n.captionLayers : l10n.stickerLayers,
      placeholder:
          placeholder ?? (textOnly ? l10n.captionSelect : l10n.stickerSelect),
      value: controller.selected?.id,
      onSelected: (id) =>
          onSelect(controller.layers.firstWhere((layer) => layer.id == id)),
      items: [
        for (final layer in controller.layers.reversed)
          PunkMenuItem(
            value: layer.id,
            icon: layerGlyph(layer),
            label: layerLabel(
              context,
              order[layer.id],
              controller.timelineSpan(layer),
              clock: VideoClock.of(controller),
            ),
          ),
      ],
    );
  }
}

/// [layer] holds timeline positions, shown on [clock].
String layerLabel(
  BuildContext context,
  int? order,
  Caption layer, {
  VideoClock clock = VideoClock.recording,
}) {
  final label = layerName(context, layer);
  final start = clock.format(layer.start);
  return order == null ? '$label · $start' : '#$order · $label · $start';
}
