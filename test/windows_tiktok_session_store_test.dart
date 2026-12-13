import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/platform/windows/tiktok_session_store.dart';

void main() {
  test(
    'Windows keeps the test session across instances and isolates API origins',
    () {
      final id = Random.secure().nextInt(1 << 32);
      final origin = Uri.https('pam-vault-$id.invalid');
      final store = WindowsTikTokSessionStore(origin);
      final reopened = WindowsTikTokSessionStore(origin.replace(path: '/'));
      final other = WindowsTikTokSessionStore(origin.replace(port: 8443));
      expect(store.read(), isNull);
      expect(other.read(), isNull);
      addTearDown(store.clear);
      store.write('synthetic 🎵');
      expect(reopened.read(), 'synthetic 🎵');
      expect(other.read(), isNull);
      reopened.write('replacement');
      expect(() => store.write('x' * 2561), throwsStateError);
      expect(store.read(), 'replacement');
      reopened.clear();
      expect(store.read(), isNull);
    },
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('PAM_TEST_WINDOWS_VAULT'),
  );
}
