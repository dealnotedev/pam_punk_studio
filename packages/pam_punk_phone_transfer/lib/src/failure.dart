enum TransferFailure {
  fileMissing,
  fileChanged,
  tooLarge,
  signaling,
  expired,
  cancelled,
  handshake,
  directBlocked,
  directInterrupted,
  relayFailed,
  interrupted,
  integrity,
  unconfirmed,
}

/// A local diagnostic. Never include a path, ticket, address or remote text.
final class TransferException implements Exception {
  const TransferException(this.failure, this.message);

  final TransferFailure failure;
  final String message;

  @override
  String toString() => message;
}

const cancelled = TransferException(TransferFailure.cancelled, 'Cancelled.');
const expired = TransferException(
  TransferFailure.expired,
  'Invitation expired.',
);
