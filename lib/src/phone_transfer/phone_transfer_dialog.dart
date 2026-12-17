import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';
import 'package:qr/qr.dart';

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
    final l10n = context.l10n;
    final labels = MaterialLocalizations.of(context);
    void close() {
      if (ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop();
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Dialog(
          backgroundColor: theme.surfaceSecondary,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(16),
          constraints: const BoxConstraints(maxWidth: 432),
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(6),
              bottomRight: Radius.circular(18),
              bottomLeft: Radius.circular(6),
            ),
            side: BorderSide(color: theme.accentColor.withValues(alpha: 0.7)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PunkIcon(PunkGlyph.phone, color: theme.accentColor),
                    const Gap(10),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          l10n.sendToPhone,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: theme.textColorPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    const Gap(8),
                    RippleIcon(
                      size: 18,
                      padding: 11,
                      background: theme.surfaceTertiary,
                      borderRadius: BorderRadius.circular(6),
                      iconWidget: PunkIcon(
                        PunkGlyph.close,
                        size: 18,
                        color: theme.textColorPrimary,
                      ),
                      tooltip: labels.closeButtonLabel,
                      onTap: close,
                    ),
                  ],
                ),
                const Gap(16),
                ValueListenableBuilder(
                  valueListenable: session,
                  builder: (context, snapshot, _) => _TransferBody(
                    snapshot: snapshot,
                    retry: () => unawaited(session.retry()),
                    close: close,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TransferBody extends StatelessWidget {
  const _TransferBody({
    required this.snapshot,
    required this.retry,
    required this.close,
  });

  final PhoneTransferSnapshot snapshot;
  final VoidCallback retry;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final labels = MaterialLocalizations.of(context);
    final progress =
        snapshot.stage == PhoneTransferStage.sending && snapshot.total > 0
        ? (snapshot.received / snapshot.total).clamp(0.0, 1.0)
        : null;
    final (title, hint) = switch (snapshot.stage) {
      PhoneTransferStage.waitingForScan => (l10n.phoneScan, l10n.phoneScanHint),
      PhoneTransferStage.connecting => (
        l10n.phoneConnecting,
        l10n.phoneKeepOpen,
      ),
      PhoneTransferStage.sending => (
        l10n.phoneSending(((progress ?? 0) * 100).floor()),
        l10n.phoneKeepOpen,
      ),
      PhoneTransferStage.verifying => (l10n.phoneVerifying, l10n.phoneKeepOpen),
      PhoneTransferStage.received => (l10n.phoneReceived, l10n.phoneSaveHint),
      PhoneTransferStage.expired => (l10n.phoneExpired, l10n.phoneExpiredHint),
      PhoneTransferStage.preparing => (l10n.phonePreparing, null),
      PhoneTransferStage.cancelled => (l10n.phoneCancelled, null),
      PhoneTransferStage.unconfirmed => (
        l10n.phoneUnconfirmed,
        l10n.phoneUnconfirmedHint,
      ),
      PhoneTransferStage.failed => (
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
    final scanning = snapshot.stage == PhoneTransferStage.waitingForScan;
    final received = snapshot.stage == PhoneTransferStage.received;
    final failed = snapshot.stage == PhoneTransferStage.failed;
    final canRetry =
        snapshot.failure != TransferFailure.tooLarge &&
        snapshot.failure != TransferFailure.fileChanged;
    final showProgress =
        snapshot.active &&
        !scanning &&
        (progress != null || !MediaQuery.disableAnimationsOf(context));
    final seconds = snapshot.secondsLeft;
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (received) ...[
              PunkIcon(PunkGlyph.success, color: theme.positiveColor),
              const Gap(8),
            ] else if (failed) ...[
              PunkIcon(PunkGlyph.error, color: theme.colorScheme.error),
              const Gap(8),
            ],
            Expanded(
              child: Semantics(
                liveRegion: progress == null,
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: received
                        ? theme.positiveColor
                        : theme.textColorPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (showProgress) ...[const Gap(12), PunkProgressBar(value: progress)],
        if (hint != null) ...[
          const Gap(6),
          Text(hint, style: TextStyle(color: theme.textColorSecondary)),
        ],
        if (scanning && snapshot.invitation != null) ...[
          const Gap(16),
          _InvitationCode(invitation: snapshot.invitation!),
          const Gap(8),
          Text(
            l10n.phoneExpiresIn(time),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: theme.textColorPrimary,
            ),
          ),
          const Gap(12),
          Text(
            l10n.phonePrivacyHint,
            style: TextStyle(color: theme.textColorSecondary),
          ),
        ],
        if (snapshot.active || canRetry) ...[
          const Gap(16),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: snapshot.active
                ? CustomButton(
                    key: const ValueKey('cancelTransfer'),
                    style: CustomButtonStyle.secondary,
                    text: labels.cancelButtonLabel,
                    onTap: close,
                  )
                : CustomButton(
                    style: CustomButtonStyle.primary,
                    prefixIcon: PunkGlyph.refresh,
                    text: received ? l10n.phoneSendAgain : l10n.phoneTryAgain,
                    onTap: retry,
                  ),
          ),
        ],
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
    final maxSide = (MediaQuery.sizeOf(context).height * 0.48).clamp(208, 304);
    final painter = _QrPainter(_matrix);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(maxSide, constraints.maxWidth);
        final pixels = math.max(1, (width * ratio / painter.modules).floor());
        final side = painter.modules * pixels / ratio;
        return Center(
          child: Semantics(
            image: true,
            label: context.l10n.phoneQrLabel,
            child: CustomPaint(size: Size.square(side), painter: painter),
          ),
        );
      },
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
