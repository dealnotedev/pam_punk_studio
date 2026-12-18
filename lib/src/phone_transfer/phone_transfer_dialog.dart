import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';
import 'package:qr/qr.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/ripple_icon.dart';
import 'phone_transfer_session.dart';

Future<void> showPhoneTransferDialog(
  BuildContext context,
  PhoneTransferSession session,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: false,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => _PhoneTransferDialog(session: session),
  );
}

class _PhoneTransferDialog extends StatelessWidget {
  const _PhoneTransferDialog({required this.session});

  final PhoneTransferSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = MaterialLocalizations.of(context);
    void close() {
      if (ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop();
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: ValueListenableBuilder(
          valueListenable: session,
          child: RippleIcon(
            size: 18,
            padding: 11,
            borderRadius: BorderRadius.circular(6),
            iconWidget: PunkIcon(
              PunkGlyph.close,
              size: 18,
              color: theme.textColorSecondary,
            ),
            tooltip: labels.closeButtonLabel,
            onTap: close,
          ),
          builder: (context, snapshot, closeButton) {
            return Dialog(
              backgroundColor: theme.surfaceSecondary,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.all(16),
              constraints: const BoxConstraints(maxWidth: 360),
              shape: BeveledRectangleBorder(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(6),
                  bottomRight: Radius.circular(18),
                  bottomLeft: Radius.circular(6),
                ),
                side: BorderSide(
                  color: theme.accentColor.withValues(alpha: .6),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                key: ValueKey(snapshot.stage),
                primary: false,
                child: _TransferCard(
                  snapshot: snapshot,
                  retry: () => unawaited(session.retry()),
                  close: close,
                  closeButton: closeButton!,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({
    required this.snapshot,
    required this.closeButton,
    required this.close,
    required this.retry,
  });

  final PhoneTransferSnapshot snapshot;
  final Widget closeButton;
  final VoidCallback close;
  final VoidCallback retry;

  (PunkGlyph, String, String?) _status(AppLocalizations l10n) =>
      switch (snapshot.stage) {
        PhoneTransferStage.preparing => (
          PunkGlyph.phonePreparing,
          l10n.phonePreparing,
          l10n.phonePreparingHint,
        ),
        PhoneTransferStage.waitingForScan => (
          PunkGlyph.phoneScan,
          l10n.phoneScan,
          l10n.phoneScanHint,
        ),
        PhoneTransferStage.connecting => (
          PunkGlyph.phoneConnecting,
          l10n.phoneConnecting,
          l10n.phoneKeepOpen,
        ),
        PhoneTransferStage.sending => (
          PunkGlyph.phoneSending,
          l10n.phoneSending,
          l10n.phoneKeepOpen,
        ),
        PhoneTransferStage.verifying => (
          PunkGlyph.phoneVerifying,
          l10n.phoneVerifying,
          l10n.phoneKeepOpen,
        ),
        PhoneTransferStage.received => (
          PunkGlyph.phoneReceived,
          l10n.phoneReceived,
          l10n.phoneSaveHint,
        ),
        PhoneTransferStage.expired => (
          PunkGlyph.phoneExpired,
          l10n.phoneExpired,
          l10n.phoneExpiredHint,
        ),
        PhoneTransferStage.cancelled => (
          PunkGlyph.phoneCancelled,
          l10n.phoneCancelled,
          null,
        ),
        PhoneTransferStage.unconfirmed => (
          PunkGlyph.phoneUnconfirmed,
          l10n.phoneUnconfirmed,
          l10n.phoneUnconfirmedHint,
        ),
        PhoneTransferStage.failed => (
          PunkGlyph.phoneFailed,
          l10n.phoneFailed,
          switch (snapshot.failure) {
            TransferFailure.fileMissing => l10n.phoneFileMissing,
            TransferFailure.fileChanged => l10n.phoneFileChanged,
            TransferFailure.tooLarge => l10n.phoneTooLarge,
            TransferFailure.signaling => l10n.phoneSignalingFailed,
            TransferFailure.handshake => l10n.phoneHandshakeFailed,
            TransferFailure.directBlocked => l10n.phoneDirectBlocked,
            TransferFailure.directInterrupted => l10n.phoneDirectInterrupted,
            TransferFailure.relayFailed => l10n.phoneRelayFailed,
            TransferFailure.integrity => l10n.phoneIntegrityFailed,
            TransferFailure.interrupted => l10n.phoneInterrupted,
            TransferFailure.expired => l10n.phoneExpiredHint,
            TransferFailure.unconfirmed => l10n.phoneUnconfirmedHint,
            TransferFailure.cancelled || null => null,
          },
        ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final stage = snapshot.stage;
    final scanning = stage == PhoneTransferStage.waitingForScan;
    final compact = scanning && MediaQuery.sizeOf(context).height < 640;
    final (icon, title, hint) = _status(l10n);
    final progress = stage == PhoneTransferStage.sending && snapshot.total > 0
        ? (snapshot.received / snapshot.total).clamp(0.0, 1.0)
        : null;
    final showProgress =
        snapshot.active &&
        !scanning &&
        (progress != null || !MediaQuery.disableAnimationsOf(context));
    final canRetry =
        snapshot.failure != TransferFailure.tooLarge &&
        snapshot.failure != TransferFailure.fileChanged;

    return Stack(
      children: [
        Container(
          width: double.infinity,
          padding: compact
              ? const EdgeInsets.fromLTRB(24, 10, 24, 12)
              : const EdgeInsets.fromLTRB(24, 20, 24, 24),
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, scanning ? -.8 : -.5),
              radius: .52,
              colors: [
                theme.accentColor.withValues(alpha: theme.dark ? .2 : .12),
                theme.accentColor.withValues(alpha: 0),
              ],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PunkIcon(
                icon,
                size: compact
                    ? 44
                    : scanning
                    ? 72
                    : 100,
                color: theme.accentColor,
              ),
              Gap(compact ? 4 : 8),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: theme.textColorPrimary,
                    fontWeight: FontWeight.w800,
                    fontSize: 23,
                  ),
                ),
              ),
              if (hint != null) ...[
                Gap(compact ? 4 : 8),
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.textColorSecondary,
                    height: 1.4,
                  ),
                ),
              ],
              if (scanning && snapshot.invitation != null) ...[
                Gap(compact ? 10 : 16),
                _InvitationCode(invitation: snapshot.invitation!),
                Gap(compact ? 8 : 12),
                _ExpiryCountdown(seconds: snapshot.secondsLeft),
                const Gap(6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 256),
                  child: Text(
                    l10n.phonePrivacyHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              if (showProgress) ...[
                const Gap(14),
                _TransferProgress(value: progress),
              ],
              if (snapshot.active || canRetry) ...[
                Gap(compact ? 12 : 20),
                if (snapshot.active)
                  CustomButton(
                    key: const ValueKey('cancelTransfer'),
                    style: CustomButtonStyle.outlined,
                    text: MaterialLocalizations.of(context).cancelButtonLabel,
                    onTap: close,
                  )
                else
                  CustomButton(
                    style: CustomButtonStyle.outlined,
                    prefixIcon: PunkGlyph.refresh,
                    text: stage == PhoneTransferStage.received
                        ? l10n.phoneSendAgain
                        : l10n.phoneTryAgain,
                    onTap: retry,
                  ),
              ],
            ],
          ),
        ),
        PositionedDirectional(top: 8, end: 8, child: closeButton),
      ],
    );
  }
}

class _TransferProgress extends StatelessWidget {
  const _TransferProgress({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final progress = value;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: scaler.scale(25),
      child: Row(
        children: [
          Expanded(
            child: ExcludeSemantics(
              excluding: progress != null,
              child: PunkProgressBar(value: progress),
            ),
          ),
          if (progress != null) ...[
            const Gap(12),
            // Reserve space for 100% so the bar never shrinks mid-transfer.
            SizedBox(
              width: scaler.scale(50),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  context.l10n.phoneProgress((progress * 100).floor()),
                  style: TextStyle(
                    color: Theme.of(context).positiveColor,
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ExpiryCountdown extends StatelessWidget {
  const _ExpiryCountdown({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).positiveColor;
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PunkIcon(PunkGlyph.recent, size: 16, color: color),
        const Gap(6),
        Flexible(
          child: Text(
            context.l10n.phoneExpiresIn(time),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _InvitationCode extends StatefulWidget {
  const _InvitationCode({required this.invitation});

  final String invitation;

  @override
  State<_InvitationCode> createState() => _InvitationCodeState();
}

class _InvitationCodeState extends State<_InvitationCode> {
  // Reuse the matrix for countdown ticks. Never use the invitation as a key.
  late QrImage _matrix = _encode();

  QrImage _encode() => QrImage(
    QrCode.fromData(
      data: widget.invitation,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    ),
  );

  @override
  void didUpdateWidget(_InvitationCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.invitation != widget.invitation) _matrix = _encode();
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final maxSide = (MediaQuery.sizeOf(context).height * .38).clamp(180, 270);
    final theme = Theme.of(context);
    final painter = _QrPainter(_matrix);
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: ShapeDecoration(
        color: Colors.white,
        shape: BeveledRectangleBorder(
          side: BorderSide(color: theme.accentColor.withValues(alpha: .55)),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(8),
            bottomLeft: Radius.circular(8),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.min(maxSide, constraints.maxWidth);
          final pixels = math.max(1, (width * ratio / painter.modules).floor());
          final side = painter.modules * pixels / ratio;
          return Semantics(
            image: true,
            label: context.l10n.phoneQrLabel,
            child: CustomPaint(size: Size.square(side), painter: painter),
          );
        },
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.matrix);

  final QrImage matrix;
  static const _border = 4;
  int get modules => matrix.moduleCount + 2 * _border;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / modules;
    final ink = Paint()
      ..isAntiAlias = false
      ..color = Colors.white;
    canvas.drawRect(Offset.zero & size, ink);
    ink.color = Colors.black;
    for (var row = 0; row < matrix.moduleCount; row++) {
      for (var column = 0; column < matrix.moduleCount; column++) {
        if (matrix.isDark(row, column)) {
          canvas.drawRect(
            Rect.fromLTWH(
              (column + _border) * unit,
              (row + _border) * unit,
              unit,
              unit,
            ),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => matrix != oldDelegate.matrix;
}
