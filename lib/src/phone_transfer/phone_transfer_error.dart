import '../../l10n/app_localizations.dart';
import 'phone_transfer_snapshot.dart';

extension PhoneTransferError on TransferFailure {
  bool get canRetry =>
      this != TransferFailure.tooLarge && this != TransferFailure.fileChanged;

  String message(AppLocalizations l10n) => switch (this) {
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
    TransferFailure.cancelled => l10n.phoneCancelled,
  };
}
