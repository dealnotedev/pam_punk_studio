import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/app/emoji_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EmojiCatalog catalog;
  setUpAll(() async {
    catalog = await EmojiCatalog.load();
  });

  test('quick picks and gaming show the curated reactions in order', () {
    expect(
      catalog.quickPicks.map((item) => item.value).join(),
      '🔥😂💀👀🤯👏💯❤️',
    );
    final games = catalog.entries(EmojiCategory.gaming);
    expect(
      games.map((item) => item.value).join(),
      '🎮🕹️🎯🏆🥇🏁⚡🚀💥💣🛡️⚔️👑💎🧩🎲👾🤖👻🐉🥷🎧🎬📸',
    );
    expect(catalog.lookup('🎮')?.name, 'video game');
    expect(catalog.lookup('not an emoji'), isNull);
  });

  test('browsing the bundled categories reaches every Unicode 18 emoji', () {
    final values = {
      for (final category in EmojiCategory.values)
        for (final entry in catalog.entries(category)) entry.value,
    };
    expect(values, hasLength(3972));
    expect(
      values,
      containsAll(['🫫', '🧑🏿‍🚀', '🏳️‍🌈', '🇺🇦', '🦰', '❤️‍🔥']),
    );
    final hands = catalog
        .entries(EmojiCategory.hands)
        .map((entry) => entry.value);
    expect(hands, containsAllInOrder(['👋', '👍', '👋🏻', '👍🏽']));
  });

  test('search prioritizes exact names, emoji and gaming reactions', () {
    for (final (query, value) in [
      ('  FiRe ', '🔥'),
      ('heart on fire', '❤️‍🔥'),
      ('👩🏿‍🚀', '👩🏿‍🚀'),
      ('controller', '🎮'),
      ('clutch', '🎯'),
      ('GG', '🏆'),
      ('rip', '💀'),
      ('flag ukra', '🇺🇦'),
    ]) {
      expect(catalog.search(query).first.value, value, reason: query);
    }
    expect(catalog.search('no-such-emoji'), isEmpty);
  });
}
