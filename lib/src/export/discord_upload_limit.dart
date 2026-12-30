/// Discord advertises decimal sizes. Keep the finished MP4 below the cap.
enum DiscordUploadLimit {
  mb20(20),
  mb50(50),
  mb100(100),
  mb250(250),
  gb1(1000);

  const DiscordUploadLimit(this.megabytes);

  static const defaultLimit = mb20;

  final int megabytes;
  int get bytes => megabytes * 1_000_000;
  String get label =>
      megabytes % 1000 == 0 ? '${megabytes ~/ 1000} GB' : '$megabytes MB';
}
