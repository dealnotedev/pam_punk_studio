import 'dart:async';

import 'package:flutter/services.dart';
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
import '../../app/ui/timecode.dart';
import '../../app/ui/workspace_toolbar.dart';
import '../../export/export_card.dart';
import '../stickers/sticker_browser.dart';
import '../stickers/sticker_library.dart';
import 'caption.dart';
import 'caption_controller.dart';
import 'caption_inspector.dart';
import 'caption_text.dart';
import 'caption_timeline.dart';

class CaptionDrawer extends StatefulWidget {
  const CaptionDrawer({
    super.key,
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
    this.importing = false,
  });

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
    if (widget.autofocus) _focusContent();
  }

  @override
  void didUpdateWidget(CaptionDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_sync);
      _controller.addListener(_sync);
      _sync();
    }
    if (widget.autofocus && !oldWidget.autofocus) _focusContent();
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
      if (layer?.isSticker == true && _scroll.hasClients) {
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
      final l10n = context.l10n;
      return LayerDrawerFrame(
        title: widget.stickers ? l10n.stickerTitle : l10n.captionTitle,
        icon: widget.stickers ? PunkGlyph.sticker : PunkGlyph.text,
        controller: _controller,
        scroll: _scroll,
        onClose: widget.onClose,
        onTime: widget.onTime,
        children: [
          if (widget.stickers && _controller.ready && widget.library != null)
            StickerBrowser(
              library: widget.library!,
              selection: selected?.id,
              stickerId: selected?.stickerId,
              importing: widget.importing,
              onImport: widget.onImport,
              onSticker: widget.onSticker,
              onFavorite: widget.onFavorite,
            ),
          if (!widget.stickers ||
              _controller.layers.isNotEmpty ||
              !_controller.ready)
            ExportCard(child: _layers(context, visual)),
          if (visual != null)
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
        if (selected != null && selected.isText)
          Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) =>
                event.logicalKey == LogicalKeyboardKey.space
                ? KeyEventResult.skipRemainingHandlers
                : KeyEventResult.ignored,
            child: PunkEmojiPicker(
              key: ValueKey(selected.id),
              fieldFocus: _focus,
              recent: widget.settings?.recentEmoji ?? const [],
              onSelected: _insertEmoji,
              builder: (button) => CallbackShortcuts(
                bindings: {
                  const SingleActivator(
                    LogicalKeyboardKey.keyB,
                    control: true,
                    includeRepeats: false,
                  ): () =>
                      _edit((layer) => layer.copyWith(bold: !layer.bold)),
                  const SingleActivator(
                    LogicalKeyboardKey.keyI,
                    control: true,
                    includeRepeats: false,
                  ): () =>
                      _edit((layer) => layer.copyWith(italic: !layer.italic)),
                },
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
    required this.controller,
    required this.scroll,
    required this.title,
    required this.icon,
    required this.onClose,
    this.onTime,
    required this.children,
  });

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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _toolbar(context),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: SingleChildScrollView(
                controller: scroll,
                primary: false,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _toolbar(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return WorkspaceToolbar(
      child: Row(
        children: [
          PunkIcon(icon, size: 18, color: theme.colorScheme.secondary),
          const SizedBox(width: 8),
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
          const SizedBox(width: 8),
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

Widget _action(PunkGlyph glyph, String label, VoidCallback? onTap) =>
    RippleIcon(
      iconWidget: PunkIcon(glyph, size: 18),
      tooltip: label,
      onTap: onTap,
      size: 18,
      padding: 7,
      borderRadius: BorderRadius.circular(5),
    );

class LayerActions extends StatelessWidget {
  const LayerActions({
    super.key,
    required this.controller,
    this.reorder = false,
  });
  final CaptionController controller;
  final bool reorder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (reorder) ...[
          _action(
            PunkGlyph.layerDown,
            l10n.captionMoveBackward,
            controller.canMoveBackward ? controller.moveBackward : null,
          ),
          _action(
            PunkGlyph.layerUp,
            l10n.captionMoveForward,
            controller.canMoveForward ? controller.moveForward : null,
          ),
        ],
        _action(
          PunkGlyph.copy,
          l10n.captionDuplicate,
          controller.canDuplicate ? controller.duplicate : null,
        ),
        _action(PunkGlyph.delete, l10n.captionRemove, controller.remove),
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
    return PunkMenu<int>.choice(
      tooltip: textOnly ? l10n.captionLayers : l10n.stickerLayers,
      placeholder:
          placeholder ?? (textOnly ? l10n.captionSelect : l10n.stickerSelect),
      value: controller.selected?.id,
      onSelected: (id) =>
          onSelect(controller.layers.firstWhere((layer) => layer.id == id)),
      items: [
        for (final (index, layer)
            in controller.layers.indexed.toList().reversed)
          PunkMenuItem(
            value: layer.id,
            icon: layerGlyph(layer),
            label: layerLabel(context, index, layer),
          ),
      ],
    );
  }
}

PunkGlyph layerGlyph(Caption layer) {
  if (layer.isTime) return PunkGlyph.speedTime;
  if (layer.isSound) return PunkGlyph.soundFx;
  if (layer.isEffect) return PunkGlyph.effects;
  if (layer.isSticker) return PunkGlyph.sticker;
  return PunkGlyph.text;
}

String layerName(BuildContext context, Caption layer) {
  final text =
      layer.timing?.kind.label ??
      layer.effect?.label ??
      layer.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return context.l10n.captionUntitled;
  return text.characters.length <= 34 ? text : '${text.characters.take(33)}…';
}

String layerLabel(BuildContext context, int index, Caption layer) {
  final label = layerName(context, layer);
  final start = timecode(layer.start);
  return layer.isEffect || layer.isSound || layer.isTime
      ? '${index + 1} · $label · $start'
      : '${index + 1} · $start · $label';
}
