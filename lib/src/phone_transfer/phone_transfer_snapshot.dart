import 'package:flutter/foundation.dart';
import 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart';

export 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart'
    show TransferFailure;

enum PhoneTransferStage {
  preparing,
  waitingForScan,
  connecting,
  sending,
  verifying,
  received,
  expired,
  cancelled,
  unconfirmed,
  failed,
}

@immutable
final class PhoneTransferSnapshot {
  const PhoneTransferSnapshot(
    this.stage, {
    this.invitation,
    this.secondsLeft = 0,
    this.received = 0,
    this.total = 0,
    this.sha256,
    this.failure,
  });

  factory PhoneTransferSnapshot.error(TransferFailure reason) {
    final stage = switch (reason) {
      TransferFailure.expired => PhoneTransferStage.expired,
      TransferFailure.cancelled => PhoneTransferStage.cancelled,
      TransferFailure.unconfirmed => PhoneTransferStage.unconfirmed,
      _ => PhoneTransferStage.failed,
    };
    return PhoneTransferSnapshot(stage, failure: reason);
  }

  final PhoneTransferStage stage;
  final String? invitation;
  final int secondsLeft;
  final int received;
  final int total;
  final String? sha256;
  final TransferFailure? failure;

  bool get active => switch (stage) {
    PhoneTransferStage.preparing ||
    PhoneTransferStage.waitingForScan ||
    PhoneTransferStage.connecting ||
    PhoneTransferStage.sending ||
    PhoneTransferStage.verifying => true,
    _ => false,
  };
}
