import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/localized_failure.dart';
import '../app/ui/menu.dart';
import '../catalog/clip_file_key.dart';
import '../export/encoding_plan.dart' show AudioFormat;
import '../media/video_engine.dart';
import '../platform/windows/windows_explorer.dart';
import 'gallery_hover_playback.dart';
import 'gameplay_recording_library.dart';
import 'recording_properties_dialog.dart';

enum _Command {
  open,
  player,
  tags,
  viewed,
  newRecording,
  reveal,
  copyPath,
  properties,
  recycle,
}

typedef _Item = PunkMenuItem<_Command>;

/// Commands operate on this card even when another video is in the editor.
/// Export rows reuse the file commands and keep their own Open behavior.
class RecordingCardMenu extends StatefulWidget {
  const RecordingCardMenu({
    super.key,
    required this.clip,
    required this.child,
    required this.onOpen,
    this.playback,
    this.onEditTags,
    this.isNew,
    this.onSetViewed,
    this.onRecycle,
    this.probe,
    this.reveal = WindowsExplorer.revealFile,
    this.openPlayer = WindowsExplorer.openVideo,
  });

  final GameplayRecordingClip clip;
  final Widget child;
  final VoidCallback? onOpen;
  final GalleryHoverPlayback? playback;
  final VoidCallback? onEditTags;
  final bool? isNew;
  final ValueChanged<bool>? onSetViewed;
  final VoidCallback? onRecycle;
  final Future<VideoInfo> Function(String path)? probe;
  final Future<void> Function(String path) reveal;
  final Future<void> Function(String path) openPlayer;

  @override
  State<RecordingCardMenu> createState() => _RecordingCardMenuState();
}

class _RecordingCardMenuState extends State<RecordingCardMenu> {
  final _menu = PunkContextMenuController();
  GalleryHoverPlayback? _heldPreview;

  void _show(Offset position) {
    if (widget.onOpen == null || ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    _menu.open(position);
  }

  void _showFromKeyboard() {
    final box = context.findRenderObject() as RenderBox;
    _show(box.localToGlobal(box.size.center(Offset.zero)));
  }

  void _onOpen() {
    _heldPreview = widget.playback;
    _heldPreview?.pauseForMenu(widget.clip.path);
  }

  void _onClose() {
    _heldPreview?.menuClosed();
    _heldPreview = null;
  }

  @override
  void didUpdateWidget(RecordingCardMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_menu.isOpen && oldWidget.clip.fileKey != widget.clip.fileKey) {
      _menu.close();
    }
  }

  @override
  void dispose() {
    // A live scan can remove a card while its menu is up.
    _onClose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onOpen != null;
    return PunkContextMenu<_Command>(
      controller: _menu,
      title: widget.clip.name,
      menuConstraints: const BoxConstraints(
        minWidth: 242,
        maxWidth: 300,
        maxHeight: 520,
      ),
      items: _items(),
      onOpen: _onOpen,
      onClose: _onClose,
      onSelected: enabled ? _select : null,
      child: CallbackShortcuts(
        bindings: {
          if (enabled) ...{
            const SingleActivator(
              LogicalKeyboardKey.contextMenu,
              includeRepeats: false,
            ): _showFromKeyboard,
            const SingleActivator(
              LogicalKeyboardKey.f10,
              shift: true,
              includeRepeats: false,
            ): _showFromKeyboard,
          },
        },
        child: GestureDetector(
          excludeFromSemantics: true,
          onSecondaryTapUp: enabled
              ? (event) => _show(event.globalPosition)
              : null,
          child: widget.child,
        ),
      ),
    );
  }

  List<_Item> _items() {
    final l10n = context.l10n;
    return [
      _Item(
        value: _Command.open,
        label: l10n.videoOpen,
        icon: AudioFormat.fromPath(widget.clip.path) == null
            ? PunkGlyph.openVideo
            : PunkGlyph.musicNote,
      ),
      _Item(
        value: _Command.player,
        label: l10n.videoOpenDefaultPlayer,
        icon: PunkGlyph.play,
      ),
      if (widget.onEditTags != null)
        _Item(
          value: _Command.tags,
          label: l10n.videoEditTags,
          icon: PunkGlyph.tag,
          dividerBefore: true,
        ),
      if (widget.isNew case final isNew? when widget.onSetViewed != null)
        _Item(
          value: isNew ? _Command.viewed : _Command.newRecording,
          label: isNew ? l10n.videoMarkViewed : l10n.videoMarkNew,
          icon: isNew ? PunkGlyph.check : PunkGlyph.recent,
          dividerBefore: widget.onEditTags == null,
        ),
      _Item(
        value: _Command.reveal,
        label: l10n.showInExplorer,
        icon: PunkGlyph.folderOpen,
        dividerBefore: true,
      ),
      _Item(
        value: _Command.copyPath,
        label: l10n.videoCopyPath,
        icon: PunkGlyph.copy,
      ),
      _Item(
        value: _Command.properties,
        label: l10n.videoProperties,
        icon: PunkGlyph.info,
      ),
      if (widget.onRecycle != null)
        _Item(
          value: _Command.recycle,
          label: l10n.videoMoveToBin,
          icon: PunkGlyph.recycle,
          dividerBefore: true,
          destructive: true,
        ),
    ];
  }

  void _select(_Command action) {
    switch (action) {
      case _Command.open:
        widget.onOpen?.call();
      case _Command.tags:
        widget.onEditTags?.call();
      case _Command.viewed || _Command.newRecording:
        widget.onSetViewed?.call(action == _Command.viewed);
      case _Command.properties:
        unawaited(
          showRecordingProperties(context, widget.clip, probe: widget.probe),
        );
      case _Command.recycle:
        widget.onRecycle?.call();
      case _Command.player || _Command.reveal || _Command.copyPath:
        unawaited(_fileCommand(action));
    }
  }

  Future<void> _fileCommand(_Command action) async {
    final path = absoluteClipPath(widget.clip.path);
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      if (action == _Command.player) {
        if (!acceptsGameplayRecordingVideo(path) &&
            AudioFormat.fromPath(path) == null) {
          throw const FormatException();
        }
        return await widget.openPlayer(path);
      }
      if (action == _Command.reveal) return await widget.reveal(path);
      await Clipboard.setData(ClipboardData(text: path));
      message = l10n.videoPathCopied;
    } catch (error) {
      message = switch (action) {
        _Command.reveal => l10n.showInExplorerFailed(
          localizedFailure(error, l10n),
        ),
        _Command.player => l10n.videoDefaultPlayerFailed,
        _ => l10n.videoCopyPathFailed,
      };
    }
    if (messenger.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
