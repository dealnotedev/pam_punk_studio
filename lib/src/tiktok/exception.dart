/// Never include HTTP bodies, authorization codes, tokens or upload URLs in errors.
final class TikTokException implements Exception {
  const TikTokException(
    this.code, {
    this.httpStatus,
    this.terminal = false,
    this.mayHaveSentBody = true,
  });

  final String code;
  final int? httpStatus;

  /// No further status checks are possible for this attempt.
  final bool terminal;

  /// False only when the entire PUT body could not have reached the server.
  final bool mayHaveSentBody;

  @override
  String toString() => 'TikTokException($code)';
}
