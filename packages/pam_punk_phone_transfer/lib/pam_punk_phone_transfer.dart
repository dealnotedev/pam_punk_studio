/// Send a local MP4 to the phone that accepts a one-time invitation.
library;

export 'src/failure.dart' show TransferException, TransferFailure;
export 'src/sender.dart' show sendClip;
export 'src/signaling.dart' show defaultOrigin, parseOrigin;
export 'src/transfer.dart' show phoneMaxBytes;
