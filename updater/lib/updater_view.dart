import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'core/update_failure.dart';
import 'l10n/failure_message.dart';
import 'l10n/generated/updater_localizations.dart';
import 'release_notes.dart';
import 'update_view_model.dart';
import 'updater_header.dart';

String _megabytes(int bytes, UpdaterLocalizations strings) =>
    NumberFormat('0.0', strings.localeName).format(bytes / 1048576);

final class UpdatePresentation {
  const UpdatePresentation({
    required this.phase,
    required this.title,
    required this.detail,
    this.action,
    this.current,
    this.latest,
    this.packageSize,
    this.cancelled = false,
    this.notes = '',
  });

  factory UpdatePresentation.fromState(
    UpdateState state,
    UpdaterLocalizations strings,
  ) {
    final release = state.release;
    final cancelled = state.error == UpdateIssue.cancelled;
    final (title, detail, action) = switch (state.phase) {
      UpdatePhase.checking => (
        strings.checkingTitle,
        strings.checkingDetail,
        null,
      ),
      UpdatePhase.current => (
        strings.currentTitle,
        strings.currentDetail,
        strings.openStudio,
      ),
      UpdatePhase.available => switch (state.releaseComparison) {
        > 0 => (
          strings.availableTitle,
          strings.installFolderDetail,
          strings.updateStudio,
        ),
        0 => (
          strings.reinstallTitle,
          strings.installFolderDetail,
          strings.reinstallStudio,
        ),
        _ => (
          strings.downgradeTitle,
          strings.installFolderDetail,
          strings.downgradeStudio(release!.version.toString()),
        ),
      },
      UpdatePhase.downloading => (
        strings.downloadTitle,
        strings.downloadDetail,
        strings.cancelDownload,
      ),
      UpdatePhase.verifying => (
        strings.verifyTitle,
        strings.verifyDetail,
        null,
      ),
      UpdatePhase.stopping => (strings.stopTitle, strings.stopDetail, null),
      UpdatePhase.installing => (
        strings.installTitle,
        strings.installDetail,
        null,
      ),
      UpdatePhase.recovering => (
        strings.recoveryTitle,
        strings.recoveryDetail,
        null,
      ),
      UpdatePhase.done => (
        strings.doneTitle,
        strings.doneDetail,
        strings.openStudio,
      ),
      UpdatePhase.opening => (strings.openingStudio, '', null),
      UpdatePhase.error => (
        cancelled ? strings.cancelledTitle : strings.errorTitle,
        failureMessage(strings, state.error ?? UpdateIssue.unexpected),
        strings.retry,
      ),
    };
    return UpdatePresentation(
      phase: state.phase,
      title: title,
      detail: detail,
      action: action,
      current: state.installedVersion?.toString(),
      latest: release?.version.toString(),
      packageSize: state.phase == UpdatePhase.available
          ? strings.packageSize(_megabytes(release!.size, strings))
          : null,
      notes: release?.notes.trim() ?? '',
      cancelled: cancelled,
    );
  }

  final UpdatePhase phase;
  final String title, detail, notes;
  final String? action, current, latest, packageSize;
  final bool cancelled;
}

class UpdaterView extends StatelessWidget {
  const UpdaterView({
    required this.state,
    required this.onAction,
    required this.onCancel,
    this.download,
    super.key,
  });

  final UpdatePresentation state;
  final ValueListenable<DownloadProgress>? download;
  final VoidCallback onAction, onCancel;

  @override
  Widget build(BuildContext context) {
    final header = UpdaterHeader(
      phase: state.phase,
      cancelled: state.cancelled,
      title: state.title,
      current: state.current,
      latest: state.latest,
      packageSize: state.packageSize,
    );
    final footer = _Footer(
      state: state,
      download: download,
      onAction: onAction,
      onCancel: onCancel,
    );
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    if (state.latest == null) {
                      return SingleChildScrollView(child: header);
                    }
                    // Keep actions in reach. When space is tight, let the header
                    // scroll with the notes instead of shrinking their viewport.
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final inline = bounds.maxHeight < 235 * scale;
                    final notes = _NotesPanel(
                      notes: state.notes,
                      inline: inline,
                    );
                    final content = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        inline ? notes : Expanded(child: notes),
                      ],
                    );
                    return inline
                        ? SingleChildScrollView(child: content)
                        : content;
                  },
                ),
              ),
              footer,
            ],
          ),
        ),
      ),
    );
  }
}

class _NotesPanel extends StatefulWidget {
  const _NotesPanel({required this.notes, required this.inline});
  final String notes;
  final bool inline;

  @override
  State<_NotesPanel> createState() => _NotesPanelState();
}

class _NotesPanelState extends State<_NotesPanel> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant _NotesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notes != widget.notes && _scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = UpdaterLocalizations.of(context);
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: widget.notes.isEmpty
          ? Text(
              strings.noNotes,
              style: TextStyle(color: theme.textColorSecondary),
            )
          : ReleaseNotes(data: widget.notes),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: theme.surfaceSecondary,
        shape: BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(14),
            bottomLeft: Radius.circular(14),
          ),
          side: BorderSide(color: theme.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Row(
                children: [
                  PunkIcon(
                    PunkGlyph.releaseNotes,
                    color: theme.colorScheme.secondary,
                    size: 19,
                  ),
                  const SizedBox(width: 9),
                  Text(
                    strings.whatsNew,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.2,
                      color: theme.textColorPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: theme.border,
              indent: 16,
              endIndent: 16,
            ),
            if (widget.inline)
              body
            else
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  thickness: 4,
                  radius: const Radius.circular(4),
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                      controller: _scroll,
                      child: body,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.state,
    required this.download,
    required this.onAction,
    required this.onCancel,
  });

  final UpdatePresentation state;
  final ValueListenable<DownloadProgress>? download;
  final VoidCallback onAction, onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = UpdaterLocalizations.of(context);
    final phase = state.phase;
    final downloading = phase == UpdatePhase.downloading;
    final message = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phase == UpdatePhase.available) ...[
          Text(
            strings.installWarning,
            style: TextStyle(
              color: theme.textColorPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
        ],
        if (state.detail.isNotEmpty)
          Text(
            state.detail,
            style: TextStyle(
              color: theme.textColorSecondary,
              fontSize: phase == UpdatePhase.available ? 12 : 13,
              height: 1.4,
            ),
          ),
        if (state.action == null) ...[
          const SizedBox(height: 10),
          const PunkProgressBar(),
        ],
      ],
    );
    final info = downloading && download != null
        ? ValueListenableBuilder<DownloadProgress>(
            valueListenable: download!,
            builder: (context, progress, _) =>
                _DownloadStatus(progress: progress, fallback: state.detail),
          )
        : message;

    final action = state.action;
    final button = action == null
        ? null
        : CustomButton(
            text: action,
            style: downloading
                ? CustomButtonStyle.secondary
                : CustomButtonStyle.primary,
            prefixIcon: switch (phase) {
              UpdatePhase.downloading => PunkGlyph.close,
              UpdatePhase.error => PunkGlyph.refresh,
              UpdatePhase.done || UpdatePhase.current => PunkGlyph.openVideo,
              _ => PunkGlyph.download,
            },
            onTap: downloading ? onCancel : onAction,
          );
    return Padding(
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, bounds) {
          if (button == null) return info;
          final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
          if (bounds.maxWidth < 430 * scale) {
            return Column(
              crossAxisAlignment: downloading
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.stretch,
              children: [info, const SizedBox(height: 12), button],
            );
          }
          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              button,
            ],
          );
        },
      ),
    );
  }
}

class _DownloadStatus extends StatelessWidget {
  const _DownloadStatus({required this.progress, required this.fallback});

  final DownloadProgress progress;
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = UpdaterLocalizations.of(context);
    final fraction = progress.fraction;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                fraction == null
                    ? fallback
                    : strings.downloadProgress(
                        _megabytes(progress.received, strings),
                        _megabytes(progress.total, strings),
                      ),
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            if (fraction != null)
              Text(
                '${(fraction * 100).round()}%',
                style: TextStyle(
                  color: theme.colorScheme.secondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        PunkProgressBar(value: fraction),
      ],
    );
  }
}
