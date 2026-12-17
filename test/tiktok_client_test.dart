import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/tiktok/client.dart';
import 'package:pam_punk_studio/src/tiktok/client_transport.dart';
import 'package:pam_punk_studio/src/tiktok/desktop_login.dart';
import 'package:pam_punk_studio/src/tiktok/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _publicLevels = [
  'PUBLIC_TO_EVERYONE',
  'MUTUAL_FOLLOW_FRIENDS',
  'SELF_ONLY',
];

void main() {
  const backend = String.fromEnvironment('PAM_TEST_GO_ORIGIN');
  if (backend.isNotEmpty) {
    test('Desktop API contract', () async {
      expect(Uri.parse(backend).host, '127.0.0.1');
      final sink = await _Api.start();
      final client = DesktopTikTokClient.configured(
        backend,
        open: (uri) async {
          expect(uri.queryParameters['client_key'], 'test-client');
          await _callback(uri, {
            'code': 'local-test-grant',
            'state': uri.queryParameters['state']!,
          });
        },
      )!;
      await client.connect();
      const audited = bool.fromEnvironment('PAM_TEST_AUDITED');
      final creator = await client.creator();
      expect(creator.username, 'artist');
      expect(creator.audited, audited);
      expect(creator.privacyLevels, audited ? _publicLevels : ['SELF_ONLY']);
      Future<TikTokStatus> publish({int size = 5, DateTime? modifiedAt}) =>
          sink.publish(
            client,
            creator: creator,
            privacy: audited ? 'PUBLIC_TO_EVERYONE' : 'SELF_ONLY',
            branded: audited,
            size: size,
            modifiedAt: modifiedAt,
          );
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(await publish(), TikTokStatus.processing);
      }, _LocalNetwork(sink.origin));
      expect(sink.uploaded, [1, 2, 3, 4, 5]);
      expect(sink.uploadAuth, isNull);
      expect(await client.pending(), TikTokStatus.published);
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          await sink.publish(client, draft: true, creator: null),
          TikTokStatus.processing,
        );
      }, _LocalNetwork(sink.origin));
      expect(await client.pending(), TikTokStatus.delivered);
      expect(client.hasPending, isFalse);
      // Use the server's plan and merge the remainder into the final PUT.
      const size = 64_000_001;
      const chunk = 8 << 20;
      final modified = await sink.writeLargeClip(size: size, split: chunk);
      sink.uploadReplies.addAll([...List.filled(6, 206), 201]);
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          await publish(size: size, modifiedAt: modified),
          TikTokStatus.processing,
        );
      }, _LocalNetwork(sink.origin));
      expect(sink.parts.skip(2), [
        ('bytes 0-8388607/64000001', chunk, 10, 11),
        ('bytes 8388608-16777215/64000001', chunk, 12, 0),
        for (var i = 2; i < 6; i++)
          ('bytes ${i * chunk}-${(i + 1) * chunk - 1}/64000001', chunk, 0, 0),
        ('bytes 50331648-64000000/64000001', 13_668_353, 0, 13),
      ]);
      expect(await client.pending(), TikTokStatus.published);
      await client.disconnect();
      expect(client.connected, isFalse);
    });
  }

  test('TikTok defaults to dealnote.dev and respects build overrides', () {
    const overridden = bool.hasEnvironment('PAM_TIKTOK_API');
    const endpoint = String.fromEnvironment('PAM_TIKTOK_API');
    expect(
      TikTokClient.apiOrigin,
      overridden ? endpoint : 'https://dealnote.dev',
    );
  });

  test('the production domain cannot reuse a session for an IP address', () {
    final store = _SessionStore();
    final session = TikTokSession(
      origin: Uri.parse('https://192.0.2.1'),
      token: 'test-token',
      account: 'test-account',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    expect(session.save(store), isTrue);
    final stored = store.value;
    final client = DesktopTikTokClient.configured(
      'https://dealnote.dev',
      sessionStore: store,
    )!;
    expect(client.connected, isFalse);
    expect(client.accountId, isNull);
    expect(store.value, stored);
  });

  test(
    'only enables a configured HTTPS backend or explicit IPv4 loopback port',
    () {
      for (final origin in [
        '',
        'http://example.org',
        'http://127.0.0.1',
        'http://localhost:8090',
        'https://x@y',
        'https://example.org/api',
        'https://example.org/?k=1',
      ]) {
        expect(DesktopTikTokClient.configured(origin), isNull);
      }
      expect(DesktopTikTokClient.configured('https://example.org/'), isNotNull);
      expect(
        DesktopTikTokClient.configured('http://127.0.0.1:8090'),
        isNotNull,
      );
    },
  );

  test(
    'desktop PKCE ignores incorrect state and exchanges one matching code',
    () async {
      final api = await _Api.start();
      late Map<String, String> login;
      final pages = <_CallbackPage>[];
      final client = api.client(
        open: (uri) async {
          login = uri.queryParameters;
          final state = login['state']!;
          pages.add(
            await _callback(uri, {'state': 'wrong-state', 'code': 'bad-code'}),
          );
          pages.add(
            await _callback(uri, {
              'state': [state, state],
              'code': 'bad-code',
            }),
          );
          pages.add(
            await _callback(uri, {'state': state, 'code': 'one/time+'}),
          );
        },
      );
      await client.connect();
      expect(client.connected, isTrue);
      expect(pages.map((page) => page.status), [400, 400, 200]);
      for (final page in pages.take(2)) {
        _expectCallbackPage(page, 'Invalid sign-in request');
        expect(page.html, isNot(contains('bad-code')));
      }
      _expectCallbackPage(pages.last, 'Sign-in approved');
      expect(pages.last.html, isNot(contains('one/time+')));
      expect(pages.last.html, isNot(contains(login['state']!)));
      expect(login['scope'], 'user.info.basic,video.publish,video.upload');
      expect(login['code_challenge_method'], 'S256');
      final redirect = Uri.parse(login['redirect_uri']!);
      expect(redirect.host, '127.0.0.1');
      expect(redirect.port, greaterThan(0));
      expect(redirect.path, '/callback/');
      final exchange = api.exchanges.single;
      expect(exchange['redirect_uri'], redirect.toString());
      expect(exchange['code'], 'one/time+');
      final verifier = exchange['code_verifier'] as String;
      expect(verifier, matches(r'^[a-zA-Z0-9_-]{43,128}$'));
      expect(
        login['code_challenge'],
        sha256.convert(ascii.encode(verifier)).toString(),
      );
      expect(login.values, isNot(contains(verifier)));
      expect((await client.creator()).username, 'creator');
      expect(api.posts, isEmpty);
      expect(await client.pending(), isNull);
      await client.disconnect();
      expect(client.connected, isFalse);
      expect(api.revoked, isTrue);
      await expectLater(client.creator(), _fails('unauthorized'));
    },
  );

  test('restart restores the session and forgets the pending post', () async {
    final api = await _Api.start();
    final store = _SessionStore();
    final client = api.client(sessionStore: store);
    await client.connect();
    expect(store.value, isNotNull);
    api.initError = (502, 'upstream_unavailable');
    await expectLater(api.publish(client), _fails('upstream_unavailable'));
    expect(await client.pending(), TikTokStatus.uncertain);
    await expectLater(api.publish(client), _fails('pending_post'));
    expect(await SharedPreferencesAsync().getAll(), isEmpty);

    final other = DesktopTikTokClient.configured(
      'https://other.invalid',
      sessionStore: store,
    )!;
    expect(other.connected, isFalse);
    final restarted = api.client(
      sessionStore: store,
      open: (_) async => fail('Restoring a session opened the browser'),
    );
    expect(restarted.connected, isTrue);
    await restarted.connect();
    await HttpOverrides.runWithHttpOverrides(
      () => expectLater(restarted.creator(), _fails('network_error')),
      _LocalNetwork(api.origin, offline: true),
    );
    expect(api.client(sessionStore: store).connected, isTrue);
    expect((await restarted.creator()).username, 'creator');
    expect(await restarted.pending(), isNull);
    expect(api.exchanges, hasLength(1));
    expect(api.posts, hasLength(1));
    expect(api.uploaded, isEmpty);

    api.initError = null;
    await HttpOverrides.runWithHttpOverrides(() async {
      expect(await api.publish(restarted), TikTokStatus.processing);
    }, _LocalNetwork(api.origin));
    expect(api.posts, hasLength(2));
    expect(await SharedPreferencesAsync().getAll(), isEmpty);
  });

  test(
    'an old session cannot erase a newer account on authentication failure',
    () async {
      final api = await _Api.start();
      final store = _SessionStore();
      final old = api.client(sessionStore: store);
      await old.connect();
      api.initError = (502, 'upstream_unavailable');
      await expectLater(api.publish(old), _fails('upstream_unavailable'));

      store.clear();
      api.account = 'another';
      api.token = 'another-session';
      await api.client(sessionStore: store).connect();
      await expectLater(old.creator(), _fails('unauthorized'));
      expect(old.connected, isFalse);
      final current = api.client(sessionStore: store);
      expect(current.connected, isTrue);
      expect(await current.pending(), isNull);
      expect((await current.creator()).username, 'creator');
    },
  );

  test('restoring a grant does not extend its 24-hour lifetime', () async {
    final api = await _Api.start();
    final store = _SessionStore();
    final start = DateTime.utc(2026, 1, 1);
    var clock = start;
    TikTokClient restart() => api.client(sessionStore: store, now: () => clock);
    await restart().connect();
    clock = start.add(const Duration(hours: 23));
    final running = restart();
    expect(running.connected, isTrue);
    clock = start.add(const Duration(hours: 24));
    expect(restart().connected, isFalse);
    expect(running.connected, isFalse);
    await expectLater(running.creator(), _fails('unauthorized'));
    expect(store.value, isNull);
    expect(api.exchanges, hasLength(1));
  });

  test(
    'corrupt or unavailable storage allows a fresh in-memory sign-in',
    () async {
      final api = await _Api.start();
      final store = _SessionStore();
      for (final corrupt in ['{', '{}', '[]']) {
        store.value = corrupt;
        expect(api.client(sessionStore: store).connected, isFalse);
        expect(store.value, isNull);
      }
      expect(api.exchanges, isEmpty);
      store.unavailable = true;
      final client = api.client(sessionStore: store);
      expect(client.connected, isFalse);
      await client.connect();
      expect(client.sessionSaveFailed, isTrue);
      expect((await client.creator()).username, 'creator');
      expect(await SharedPreferencesAsync().getAll(), isEmpty);
      store.unavailable = false;
      expect(api.client(sessionStore: store).connected, isFalse);
    },
  );

  test(
    'local cleanup errors do not restore a revoked account in memory',
    () async {
      final api = await _Api.start();
      final store = _SessionStore();
      final client = api.client(sessionStore: store);
      await client.connect();
      store.unavailable = true;
      await expectLater(client.disconnect(), _fails('session_cleanup_failed'));
      expect(api.revoked, isTrue);
      expect(client.connected, isFalse);
      await expectLater(client.creator(), _fails('unauthorized'));
    },
  );

  test('decline, timeout and cancellation never exchange a code', () async {
    final api = await _Api.start();
    final store = _SessionStore();
    late _CallbackPage page;
    final denied = api.client(
      sessionStore: store,
      open: (uri) async {
        page = await _callback(uri, {
          'state': uri.queryParameters['state']!,
          'error': 'access_denied',
        });
      },
    );
    await expectLater(denied.connect(), _fails('login_cancelled'));
    expect(page.status, 200);
    _expectCallbackPage(page, 'Sign-in declined');
    expect(page.html, isNot(contains('access_denied')));
    final timeout = DesktopLogin();
    await expectLater(
      timeout.authorize(
        clientKey: 'test',
        open: (_) async {},
        timeout: const Duration(milliseconds: 20),
      ),
      _fails('login_timeout'),
    );
    final opened = Completer<void>();
    final client = api.client(
      sessionStore: store,
      open: (_) async => opened.complete(),
    );
    final attempt = client.connect();
    await opened.future;
    client.cancelLogin();
    await expectLater(attempt, _fails('login_cancelled'));
    expect(api.exchanges, isEmpty);
    expect(store.value, isNull);
  });

  test(
    'one confirmed upload, correct headers, no bearer or caption on the PUT',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      final progress = <double>[];
      final uploads = _LocalNetwork(api.origin);
      await HttpOverrides.runWithHttpOverrides(() async {
        final sending = api.publish(client, onProgress: progress.add);
        await expectLater(api.publish(client), _fails('busy'));
        expect(await sending, TikTokStatus.processing);
      }, uploads);
      expect(api.posts.single['consent'], isTrue);
      expect(api.posts.single['video_size'], 5);
      expect(api.posts.single['duration_ms'], 3100);
      expect(api.posts.single['post_info'], {
        'title': 'A clip',
        'privacy_level': 'SELF_ONLY',
        'disable_comment': false,
        'disable_duet': true,
        'disable_stitch': true,
        'brand_organic_toggle': true,
        'brand_content_toggle': false,
        'is_aigc': false,
      });
      expect(uploads.urls.single.toString(), api.uploadUrl);
      expect(api.uploaded, [1, 2, 3, 4, 5]);
      expect(api.range, 'bytes 0-4/5');
      expect(api.length, 5);
      expect(api.type, 'video/mp4');
      expect(api.uploadAuth, isNull);
      expect(progress.last, 1);
      await expectLater(api.publish(client), _fails('pending_post'));
      expect(await client.pending(), TikTokStatus.processing);
      expect(api.statusMode, 'bounded');
      api.status = 'PUBLISH_COMPLETE';
      expect(await client.pending(), TikTokStatus.published);
      expect(await client.pending(), isNull);
    },
  );

  test(
    'a public profile can compose but cannot post before the audit',
    () async {
      final api = await _Api.start();
      api.levels = _publicLevels;
      final client = api.client();
      await client.connect();
      final creator = await client.creator();
      expect(creator.allowsAudience('SELF_ONLY'), isTrue);
      await expectLater(
        api.publish(client, creator: creator),
        _fails('invalid_request'),
      );
      expect(api.posts, isEmpty);
      expect(client.hasPending, isFalse);
    },
  );

  test('an inbox draft sends only video and completes on delivery', () async {
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    expect(client.accountId, api.account);
    await HttpOverrides.runWithHttpOverrides(() async {
      final upload = api.publish(client, draft: true, creator: null);
      expect(client.pendingDraft, isTrue);
      expect(await upload, TikTokStatus.processing);
    }, _LocalNetwork(api.origin));
    expect(api.posts, isEmpty);
    expect(api.drafts.single, {
      'attempt_id': isNotEmpty,
      'video_size': 5,
      'duration_ms': 3100,
      'consent': true,
    });
    expect(api.uploaded, [1, 2, 3, 4, 5]);
    expect(client.pendingDraft, isTrue);
    await expectLater(api.publish(client), _fails('pending_post'));
    api.status = 'SEND_TO_USER_INBOX';
    expect(await client.pending(), TikTokStatus.delivered);
    expect(client.pendingDraft, isFalse);
    expect(client.hasPending, isFalse);
    expect(await client.pending(), isNull);
    expect(api.statusChecks, 1);
    await client.disconnect();
    expect(client.accountId, isNull);
  });

  test(
    'a lost PUT reply can be confirmed by draft delivery without replay',
    () async {
      final api = await _Api.start();
      api.levels = _publicLevels;
      final client = api.client();
      await client.connect();
      final creator = await client.creator();
      api.losePutResponse = true;
      api.status = 'SEND_TO_USER_INBOX';
      final report = api.report = Completer<Map<String, dynamic>>();
      final progress = <double>[];
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          await api.publish(
            client,
            creator: creator,
            draft: true,
            onProgress: progress.add,
          ),
          TikTokStatus.delivered,
        );
      }, _LocalNetwork(api.origin));
      expect(api.parts, hasLength(1));
      expect(api.posts, isEmpty);
      expect(progress.last, 1);
      expect(client.hasPending, isFalse);
      final result = await report.future.timeout(const Duration(seconds: 3));
      expect(result['event'], 'completed');
      expect(result['confirmed_bytes'], 5);
    },
  );

  test(
    'drafts use the ten-minute upload limit independently of Direct Post',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      await expectLater(
        api.publish(client, creator: null),
        _fails('invalid_request'),
      );
      await HttpOverrides.runWithHttpOverrides(() async {
        await expectLater(
          api.publish(client, draft: true, durationMs: 600001),
          _fails('invalid_media'),
        );
        expect(
          await api.publish(client, draft: true, durationMs: 600000),
          TikTokStatus.processing,
        );
      }, _LocalNetwork(api.origin));
      expect(api.drafts.single['duration_ms'], 600000);
      expect(api.posts, isEmpty);
    },
  );

  test('only an explicit audit flag enables wider audiences', () async {
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    api.levels = ['MUTUAL_FOLLOW_FRIENDS', 'SELF_ONLY'];
    final uploads = _LocalNetwork(api.origin);
    await HttpOverrides.runWithHttpOverrides(() async {
      for (final flag in [null, false, 'true', 1]) {
        api.audited = flag;
        final creator = await client.creator();
        expect(creator.audited, isFalse);
        await expectLater(
          api.publish(
            client,
            creator: creator,
            privacy: 'MUTUAL_FOLLOW_FRIENDS',
          ),
          _fails('invalid_request'),
        );
      }
    }, uploads);
    expect(api.posts, isEmpty);
    expect(uploads.urls, isEmpty);
    expect(await client.pending(), isNull);
  });

  test(
    'audited posts send the chosen audience and both disclosure flags',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      api.audited = true;
      api.status = 'PUBLISH_COMPLETE';
      await HttpOverrides.runWithHttpOverrides(() async {
        for (final (privacy, branded) in [
          ('PUBLIC_TO_EVERYONE', true),
          ('MUTUAL_FOLLOW_FRIENDS', true),
          ('FOLLOWER_OF_CREATOR', false),
        ]) {
          api.levels = privacy == 'FOLLOWER_OF_CREATOR'
              ? ['FOLLOWER_OF_CREATOR', 'MUTUAL_FOLLOW_FRIENDS', 'SELF_ONLY']
              : _publicLevels;
          final creator = await client.creator();
          expect(creator.audited, isTrue);
          expect(
            await api.publish(
              client,
              creator: creator,
              privacy: privacy,
              branded: branded,
            ),
            TikTokStatus.processing,
          );
          final request = api.posts.last;
          expect(request.containsKey('audited'), isFalse);
          expect(request['consent'], isTrue);
          expect(request['post_info'], {
            'title': 'A clip',
            'privacy_level': privacy,
            'disable_comment': false,
            'disable_duet': true,
            'disable_stitch': true,
            'brand_organic_toggle': true,
            'brand_content_toggle': branded,
            'is_aigc': false,
          });
          expect(await client.pending(), TikTokStatus.published);
        }
      }, _LocalNetwork(api.origin));
      expect(api.posts, hasLength(3));
      expect(api.parts, hasLength(3));
    },
  );

  test(
    'an audit cannot override creator options or branded content rules',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      api.audited = true;
      api.levels = ['FOLLOWER_OF_CREATOR', 'SELF_ONLY', 'UNKNOWN'];
      final creator = await client.creator();
      final uploads = _LocalNetwork(api.origin);
      await HttpOverrides.runWithHttpOverrides(() async {
        for (final (privacy, branded) in [
          ('PUBLIC_TO_EVERYONE', false),
          ('UNKNOWN', false),
          ('FOLLOWER_OF_CREATOR', true),
          ('SELF_ONLY', true),
        ]) {
          await expectLater(
            api.publish(
              client,
              creator: creator,
              privacy: privacy,
              branded: branded,
            ),
            _fails('invalid_request'),
          );
        }
      }, uploads);
      expect(api.posts, isEmpty);
      expect(uploads.urls, isEmpty);
      expect(await client.pending(), isNull);
    },
  );

  test(
    'large uploads use ordered chunks and retry only the failed PUT',
    () async {
      const chunk = 32 << 20;
      const size = 2 * chunk + 3;
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      final modified = await api.writeLargeClip(size: size, split: chunk);
      api.chunkSize = chunk;
      api.uploadReplies.addAll([503, 206, 201]);
      final progress = <double>[];
      final uploads = _LocalNetwork(api.origin);
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(
          await api.publish(
            client,
            size: size,
            modifiedAt: modified,
            onProgress: progress.add,
          ),
          TikTokStatus.processing,
        );
      }, uploads);
      expect(api.posts.single['video_size'], size);
      expect(
        uploads.urls.map((uri) => uri.toString()),
        List.filled(3, api.uploadUrl),
      );
      expect(api.parts, [
        ('bytes 0-${chunk - 1}/$size', chunk, 10, 11),
        ('bytes 0-${chunk - 1}/$size', chunk, 10, 11),
        ('bytes $chunk-${size - 1}/$size', chunk + 3, 12, 13),
      ]);
      expect(progress.first, greaterThan(0));
      expect(progress, orderedEquals(progress.toSet().toList()..sort()));
      expect(progress.last, 1);
      expect(await client.pending(), TikTokStatus.processing);
    },
  );

  test(
    'invalid sizes and malformed chunk plans never reach the upload host',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      for (final size in [0, 4_000_000_001]) {
        await expectLater(
          api.publish(client, size: size),
          _fails('invalid_media'),
        );
      }
      expect(api.posts, isEmpty);
      final transport = TikTokTransport(api.origin);
      final uploads = _LocalNetwork(api.origin);
      await HttpOverrides.runWithHttpOverrides(() async {
        for (final (size, chunk) in [
          (5, 0),
          (5, 6),
          (5, 2),
          (64_000_001, 64_000_001),
          (20_000_000, 12_000_000),
        ]) {
          await expectLater(
            transport.upload(
              api.uploadUrl,
              file: api.file,
              modified: api.modified,
              size: size,
              chunkSize: chunk,
            ),
            _fails('invalid_response'),
          );
        }
      }, uploads);
      expect(uploads.urls, isEmpty);
    },
  );

  test('416 advances only past a chunk TikTok confirms as received', () async {
    const chunk = 8 << 20;
    const size = 2 * chunk + 3;
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    final modified = await api.writeLargeClip(size: size, split: chunk);
    api.chunkSize = chunk;
    api.uploadReplies.addAll([416, 201]);
    api.uploadedBytes = chunk;
    await HttpOverrides.runWithHttpOverrides(() async {
      expect(
        await api.publish(client, size: size, modifiedAt: modified),
        TikTokStatus.processing,
      );
    }, _LocalNetwork(api.origin));
    expect(api.posts, hasLength(1));
    expect(api.statusChecks, 1);
    expect(api.parts, [
      ('bytes 0-${chunk - 1}/$size', chunk, 10, 11),
      ('bytes $chunk-${size - 1}/$size', chunk + 3, 12, 13),
    ]);
  });

  test('a partial response to the final PUT keeps the pending post', () async {
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    api.uploadReplies.add(206);
    await HttpOverrides.runWithHttpOverrides(() async {
      expect(await api.publish(client), TikTokStatus.uncertain);
    }, _LocalNetwork(api.origin));
    expect(api.parts, hasLength(1));
    expect(api.statusChecks, 1);
    expect(await client.pending(), TikTokStatus.uncertain);
    await expectLater(api.publish(client), _fails('pending_post'));
  });

  test(
    'reopening follows a live PUT and shares the processing deadline',
    () async {
      final api = await _Api.start();
      var now = DateTime.utc(2026);
      final client = api.client(now: () => now);
      await client.connect();
      final verifying = Completer<void>();
      client.transfer.addListener(() {
        if (client.transfer.value?.phase == TikTokTransferPhase.verifying &&
            !verifying.isCompleted) {
          verifying.complete();
        }
      });
      final release = api.holdPut = Completer<void>();
      await HttpOverrides.runWithHttpOverrides(() async {
        final upload = api.publish(client);
        expect(client.transfer.value?.phase, TikTokTransferPhase.initializing);
        await verifying.future.timeout(const Duration(seconds: 5));
        expect(client.transfer.value?.phase, TikTokTransferPhase.verifying);
        final watching = client.pending();
        client.dismissPending();
        expect(client.hasPending, isTrue);
        expect(api.statusChecks, 0);
        release.complete();
        expect(await upload, TikTokStatus.processing);
        expect(await watching, TikTokStatus.processing);
      }, _LocalNetwork(api.origin));
      expect(client.transfer.value, isNull);
      now = now.add(const Duration(seconds: 85));
      expect(await client.pending(), TikTokStatus.processing);
      expect(client.processingRemaining, const Duration(seconds: 35));
      now = now.add(const Duration(minutes: 1));
      expect(client.processingRemaining, Duration.zero);
      expect(api.parts, hasLength(1));
      expect(api.posts, hasLength(1));
    },
  );

  test(
    'reports a lost response without secrets and ignores a rejected report',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      api.losePutResponse = true;
      api.uploadedBytes = 2;
      final report = api.report = Completer<Map<String, dynamic>>();
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(await api.publish(client), TikTokStatus.uncertain);
      }, _LocalNetwork(api.origin));
      expect(await report.future.timeout(const Duration(seconds: 3)), {
        'event': 'interrupted',
        'confirmed_bytes': 2,
        'retries': 0,
        'transport_error': 'network_error',
      });
      expect(client.connected, isTrue);
      expect(await client.pending(), TikTokStatus.uncertain);
    },
  );

  for (final bytes in [null, 0, 2, 5, 9]) {
    test(
      'lost final response with uploaded_bytes=$bytes never replays the PUT',
      () async {
        final api = await _Api.start();
        final client = api.client();
        await client.connect();
        api.losePutResponse = true;
        api.uploadedBytes = bytes;
        final phases = <TikTokTransferPhase>[];
        client.transfer.addListener(() {
          if (client.transfer.value case final state?) phases.add(state.phase);
        });
        await HttpOverrides.runWithHttpOverrides(() async {
          expect(
            await api.publish(client),
            bytes == 5 ? TikTokStatus.processing : TikTokStatus.uncertain,
          );
        }, _LocalNetwork(api.origin));
        expect(phases.last, TikTokTransferPhase.verifying);
        expect(api.statusChecks, 1);
        expect(api.posts, hasLength(1));
        expect(api.parts, hasLength(1));
        await expectLater(api.publish(client), _fails('pending_post'));
        api.status = 'PUBLISH_COMPLETE';
        expect(await client.pending(), TikTokStatus.published);
        expect(client.hasPending, isFalse);
      },
    );
  }

  for (final code in [403, 404, 416]) {
    test(
      'HTTP $code with missing progress only checks the existing post',
      () async {
        final api = await _Api.start();
        final client = api.client();
        await client.connect();
        api.uploadReplies.add(code);
        await HttpOverrides.runWithHttpOverrides(() async {
          expect(await api.publish(client), TikTokStatus.uncertain);
        }, _LocalNetwork(api.origin));
        expect(api.statusChecks, 1);
        expect(api.posts, hasLength(1));
        expect(api.parts, hasLength(1));
        client.dismissPending();
        expect(await client.pending(), isNull);
        expect(client.connected, isTrue);
      },
    );
  }

  test('a late result after dismissal cannot clear a new attempt', () async {
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    api.initError = (502, 'upstream_unavailable');
    await expectLater(api.publish(client), _fails('upstream_unavailable'));
    final started = api.checkStarted = Completer<void>();
    final release = api.holdCheck = Completer<void>();
    final oldCheck = client.pending();
    await started.future;
    client.dismissPending();
    await expectLater(api.publish(client), _fails('upstream_unavailable'));
    api.status = 'PUBLISH_COMPLETE';
    release.complete();
    await expectLater(oldCheck, _fails('status_expired'));
    expect(client.hasPending, isTrue);
    expect(api.posts, hasLength(2));
    expect(api.posts.first['attempt_id'], isNot(api.posts.last['attempt_id']));
  });

  test(
    'offline recovery retries status before sending a confirmed range',
    () async {
      final api = await _Api.start();
      final delays = <Duration>[];
      final transport = TikTokTransport(
        api.origin,
        delay: (value) async => delays.add(value),
      );
      final network = _LocalNetwork(api.origin)..refusedPuts = 1;
      var checks = 0;
      await HttpOverrides.runWithHttpOverrides(() async {
        final result = await transport.upload(
          api.uploadUrl,
          file: api.file,
          modified: api.modified,
          size: 5,
          chunkSize: 5,
          checkStatus: () async {
            expect(network.urls, hasLength(1));
            if (++checks == 1) throw const TikTokException('network_error');
            return (status: TikTokStatus.uncertain, uploadedBytes: 0);
          },
        );
        expect(result, TikTokStatus.processing);
      }, network);
      expect(checks, 2);
      expect(delays.map((d) => d.inSeconds), [2, 5]);
      expect(network.urls, hasLength(2));
      expect(api.parts, hasLength(1));
    },
  );

  test('5xx retries the same range three times with bounded backoff', () async {
    final api = await _Api.start();
    api.uploadReplies.addAll([503, 502, 500, 503]);
    final delays = <Duration>[];
    final retries = <int>[];
    final transport = TikTokTransport(
      api.origin,
      delay: (value) async => delays.add(value),
    );
    await HttpOverrides.runWithHttpOverrides(() async {
      final result = await transport.upload(
        api.uploadUrl,
        file: api.file,
        modified: api.modified,
        size: 5,
        chunkSize: 5,
        onTransfer: (state) {
          if (state.phase == TikTokTransferPhase.reconnecting) {
            retries.add(state.retry);
          }
        },
        checkStatus: () async =>
            (status: TikTokStatus.uncertain, uploadedBytes: 0),
      );
      expect(result, TikTokStatus.uncertain);
    }, _LocalNetwork(api.origin));
    expect(delays.map((d) => d.inSeconds), [2, 5, 10]);
    expect(retries, [1, 2, 3]);
    expect(api.parts.map((p) => p.$1), List.filled(4, 'bytes 0-4/5'));
  });

  test(
    'an uncertain attempt stays with its creator across sign-ins in one run',
    () async {
      final api = await _Api.start();
      api.initError = (502, 'upstream_unavailable');
      final client = api.client();
      await client.connect();
      await expectLater(api.publish(client), _fails('upstream_unavailable'));
      api.statusError = (401, 'unauthorized');
      await expectLater(client.pending(), _fails('unauthorized'));
      api.statusError = null;
      api.account = 'another';
      await client.connect();
      expect(await client.pending(), isNull);
      await client.disconnect();
      api.account = 'original';
      await client.connect();
      expect(await client.pending(), TikTokStatus.uncertain);
      await expectLater(api.publish(client), _fails('pending_post'));
      api.status = 'FAILED';
      expect(await client.pending(), TikTokStatus.failed);
      expect(api.posts, hasLength(1));
      expect(api.uploaded, isEmpty);
    },
  );

  test(
    'polling keeps the attempt through rate limits and reauthentication',
    () async {
      final api = await _Api.start();
      api.initError = (409, 'duplicate_attempt');
      final store = _SessionStore();
      final client = api.client(sessionStore: store);
      await client.connect();
      await expectLater(api.publish(client), _fails('duplicate_attempt'));
      api.statusError = (429, 'rate_limit_exceeded');
      await expectLater(client.pending(), _fails('rate_limit_exceeded'));
      expect(api.client(sessionStore: store).connected, isTrue);
      api.statusError = (401, 'unauthorized');
      await expectLater(client.pending(), _fails('unauthorized'));
      expect(client.connected, isFalse);
      expect(store.value, isNull);
      api.statusError = null;
      await client.connect();
      expect(await client.pending(), TikTokStatus.uncertain);
      await expectLater(api.publish(client), _fails('pending_post'));
      api.status = 'FAILED';
      api.reason = 'spam_risk_text';
      await expectLater(
        client.pending(),
        throwsA(
          isA<TikTokException>()
              .having((e) => e.code, 'code', 'spam_risk_text')
              .having((e) => e.terminal, 'terminal', isTrue),
        ),
      );
      expect(await client.pending(), isNull);
      expect(api.posts, hasLength(1));
    },
  );

  for (final code in [
    'rate_limit_exceeded',
    'spam_risk_too_many_posts',
    'spam_risk_too_many_pending_share',
    'upload_scope_required',
    'publish_scope_required',
    'spam_risk_user_banned_from_posting',
    'reached_active_user_cap',
  ]) {
    test('a recovered initialization failure preserves $code', () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      api.initError = (502, 'upstream_unavailable');
      final draft =
          code == 'spam_risk_too_many_pending_share' ||
          code == 'upload_scope_required';
      await expectLater(
        api.publish(client, draft: draft),
        _fails('upstream_unavailable'),
      );
      expect(client.pendingDraft, draft);
      api.status = 'FAILED';
      api.reason = code;
      await expectLater(
        client.pending(),
        throwsA(
          isA<TikTokException>()
              .having((e) => e.code, 'code', code)
              .having((e) => e.terminal, 'terminal', isTrue),
        ),
      );
      expect(await client.pending(), isNull);
      expect(draft ? api.drafts : api.posts, hasLength(1));
    });
  }

  test(
    'an expired status does not claim failure or reinitialize the post',
    () async {
      final api = await _Api.start();
      api.initError = (503, 'service_unavailable');
      final client = api.client();
      await client.connect();
      await expectLater(api.publish(client), _fails('service_unavailable'));
      api.statusError = (404, 'not_found');
      await expectLater(client.pending(), _fails('status_expired'));
      expect(await client.pending(), isNull);
      expect(api.posts, hasLength(1));
    },
  );

  test('a terminal auth_removed result clears the stored session', () async {
    final api = await _Api.start();
    final store = _SessionStore();
    final client = api.client(sessionStore: store);
    await client.connect();
    api.initError = (502, 'upstream_unavailable');
    await expectLater(api.publish(client), _fails('upstream_unavailable'));
    api.status = 'FAILED';
    api.reason = 'auth_removed';
    await expectLater(client.pending(), _fails('unauthorized'));
    expect(client.connected, isFalse);
    expect(store.value, isNull);
    await client.connect();
    expect(await client.pending(), isNull);
  });

  test('failed revocation can be retried and only successful logout forgets the attempt', () async {
    final api = await _Api.start();
    api.initError = (502, 'upstream_unavailable');
    final store = _SessionStore();
    final client = api.client(sessionStore: store);
    await client.connect();
    await expectLater(api.publish(client), _fails('upstream_unavailable'));
    api.logoutFailure = true;
    await expectLater(client.disconnect(), _fails('service_unavailable'));
    expect(client.connected, isTrue);
    expect(api.client(sessionStore: store).connected, isTrue);
    expect(await client.pending(), TikTokStatus.uncertain);
    api.logoutFailure = false;
    await client.disconnect();
    expect(store.value, isNull);
    expect(api.client(sessionStore: store).connected, isFalse);
    await client.connect();
    expect(await client.pending(), isNull);
  });

  test(
    'rejects a changed clip and invalid visibility before initialization',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      await expectLater(
        api.publish(client, privacy: 'PUBLIC_TO_EVERYONE'),
        _fails('invalid_request'),
      );
      await api.file.writeAsBytes([0]);
      await expectLater(api.publish(client), _fails('file_changed'));
      expect(api.posts, isEmpty);
      expect(client.hasPending, isFalse);
    },
  );

  test('a replacement after initialization cannot be uploaded instead of the preview', () async {
    final api = await _Api.start();
    final client = api.client();
    await client.connect();
    api.changeBeforeUpload = true;
    await HttpOverrides.runWithHttpOverrides(() async {
      await expectLater(api.publish(client), _fails('file_changed'));
    }, _LocalNetwork(api.origin));
    expect(api.uploaded, isEmpty);
    expect(await client.pending(), isNull);
  });

  test(
    'creator changes clear the attempt, unauthenticated sessions require login',
    () async {
      final api = await _Api.start();
      final client = api.client();
      await client.connect();
      api.initError = (409, 'creator_settings_changed');
      await expectLater(
        api.publish(client),
        _fails('creator_settings_changed'),
      );
      expect(await client.pending(), isNull);
      api.initError = (401, 'unauthorized');
      await expectLater(api.publish(client), _fails('unauthorized'));
      expect(client.connected, isFalse);
      await client.connect();
      expect(await client.pending(), isNull);
    },
  );

  test('cannot send a video to an untrusted upload target', () async {
    final api = await _Api.start();
    final transport = TikTokTransport(api.origin);
    for (final url in [
      'http://upload.tiktokapis.com/video/?token=test',
      'https://upload.tiktokapis.com.evil.example/?token=test',
      'https://evil.example@upload.tiktokapis.com/?token=test',
      'https://upload.tiktokapis.com:8443/?token=test',
      'https://upload.tiktokapis.com/?token=test#fragment',
      'https://upload.tiktokapis.com/video/',
    ]) {
      await expectLater(
        transport.upload(
          url,
          file: api.file,
          modified: api.modified,
          size: 5,
          chunkSize: 5,
        ),
        _fails('invalid_response'),
      );
    }
  });
}

Matcher _fails(String code) =>
    throwsA(isA<TikTokException>().having((error) => error.code, 'code', code));

typedef _CallbackPage = ({int status, HttpHeaders headers, String html});

void _expectCallbackPage(_CallbackPage page, String heading) {
  final headers = page.headers;
  expect(headers.contentType?.mimeType, 'text/html');
  expect(headers.contentType?.charset, 'utf-8');
  expect(headers.value(HttpHeaders.cacheControlHeader), 'no-store');
  expect(headers.value('Referrer-Policy'), 'no-referrer');
  final policy = headers.value('Content-Security-Policy');
  expect(policy, contains("default-src 'none'"));
  final style = RegExp(
    '<style>(.*?)</style>',
    dotAll: true,
  ).firstMatch(page.html);
  final hash = base64.encode(
    sha256.convert(utf8.encode(style!.group(1)!)).bytes,
  );
  expect(policy, contains("style-src 'sha256-$hash'"));
  final body = page.html.split('<body').last.replaceAll(RegExp('<[^>]*>'), '');
  expect(body, contains(heading));
  expect(body, contains('TikTok'));
  expect(body, contains('Pam Punk Studio'));
  expect(page.html, isNot(contains(RegExp(r'<(img|script|link|svg)\b|url\('))));
}

Future<_CallbackPage> _callback(Uri login, Map<String, dynamic> query) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(login.queryParameters['redirect_uri']!)
        .replace(queryParameters: query);
    final response = await (await client.getUrl(uri)).close();
    return (
      status: response.statusCode,
      headers: response.headers,
      html: await utf8.decoder.bind(response).join(),
    );
  } finally {
    client.close();
  }
}

class _SessionStore implements TikTokSessionStore {
  String? value;
  bool unavailable = false;

  @override
  String? read() {
    if (unavailable) throw StateError('Storage unavailable');
    return value;
  }

  @override
  void write(String value) {
    if (unavailable) throw StateError('Storage unavailable');
    this.value = value;
  }

  @override
  void clear() => value = null;
}

class _Api {
  _Api(this.origin, this.file, this.modified);
  static const _privateCreator = TikTokCreator(
    nickname: 'Creator',
    username: 'creator',
    privacyLevels: ['SELF_ONLY'],
    commentDisabled: false,
    duetDisabled: true,
    stitchDisabled: true,
    maxDurationSeconds: 60,
  );

  final Uri origin;
  final File file;
  final DateTime modified;
  String account = 'original';
  String token = 'opaque';
  Object? audited;
  List<String> levels = _privateCreator.privacyLevels;
  final exchanges = <Map<String, dynamic>>[];
  final posts = <Map<String, dynamic>>[];
  final drafts = <Map<String, dynamic>>[];
  String? _attemptId;
  final uploadUrl =
      'https://open-upload.tiktokapis.com/video/?upload_id=1&upload_token=mock';
  final uploaded = <int>[];
  final parts = <(String?, int, int?, int?)>[];
  final uploadReplies = <int>[];
  int? chunkSize;
  String? range;
  String? type;
  String? uploadAuth;
  int? length;
  bool revoked = false;
  String status = 'PROCESSING_UPLOAD';
  int statusChecks = 0;
  String? statusMode;
  int? uploadedBytes;
  bool losePutResponse = false;
  Completer<void>? holdPut;
  Completer<void>? checkStarted;
  Completer<void>? holdCheck;
  Completer<Map<String, dynamic>>? report;
  (int, String)? initError;
  (int, String)? statusError;
  String? reason;
  bool logoutFailure = false;
  bool changeBeforeUpload = false;

  static Future<_Api> start() async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final dir = await Directory.systemTemp.createTemp('tiktok-client-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File('${dir.path}/test.mp4')
        .writeAsBytes([1, 2, 3, 4, 5]);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final api = _Api(
      Uri.http('127.0.0.1:${server.port}'),
      file,
      await file.lastModified(),
    );
    server.listen(api._handle);
    return api;
  }

  TikTokClient client({
    Future<void> Function(Uri)? open,
    TikTokSessionStore? sessionStore,
    DateTime Function() now = DateTime.now,
  }) => DesktopTikTokClient.configured(
    origin.toString(),
    sessionStore: sessionStore,
    now: now,
    open:
        open ??
        (uri) async {
          await _callback(uri, {
            'code': 'mock',
            'state': uri.queryParameters['state']!,
          });
        },
    loginTimeout: const Duration(seconds: 3),
  )!;

  Future<DateTime> writeLargeClip({
    required int size,
    required int split,
  }) async {
    final output = await file.open(mode: FileMode.write);
    try {
      await output.writeByte(10);
      await output.setPosition(split - 1);
      await output.writeFrom([11, 12]);
      await output.setPosition(size - 1);
      await output.writeByte(13);
    } finally {
      await output.close();
    }
    return file.lastModified();
  }

  Future<TikTokStatus> publish(
    TikTokClient client, {
    TikTokCreator? creator = _privateCreator,
    bool draft = false,
    int durationMs = 3100,
    String privacy = 'SELF_ONLY',
    bool branded = false,
    int size = 5,
    DateTime? modifiedAt,
    void Function(double)? onProgress,
  }) => client.publish(
    creator: creator,
    path: file.path,
    size: size,
    durationMs: durationMs,
    modified: modifiedAt ?? modified,
    onProgress: onProgress,
    post: draft
        ? const TikTokInboxDraft()
        : TikTokPost(
            caption: 'A clip',
            privacy: privacy,
            comments: true,
            ownBrand: true,
            branded: branded,
          ),
  );

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final auth = request.headers.value(HttpHeaders.authorizationHeader);
    final route = '${request.method} ${request.uri.path}';
    Future<Map<String, dynamic>> body() async =>
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    void send(Map<String, dynamic> data) => response.write(jsonEncode(data));
    if (route == 'GET /v1/config') {
      send({'client_key': 'example'});
    } else if (route == 'POST /v1/session') {
      exchanges.add(await body());
      send({'session': token, 'account_id': account});
    } else if (route == 'PUT /video/') {
      uploadAuth = auth;
      range = request.headers.value(HttpHeaders.contentRangeHeader);
      length = request.contentLength;
      type = request.headers.contentType?.mimeType;
      int? first, last;
      var received = 0;
      await for (final bytes in request) {
        if (bytes.isEmpty) continue;
        if (request.contentLength <= 1024) uploaded.addAll(bytes);
        first ??= bytes.first;
        last = bytes.last;
        received += bytes.length;
      }
      expect(received, request.contentLength);
      expect(auth, isNull);
      expect(type, 'video/mp4');
      parts.add((range, received, first, last));
      await holdPut?.future;
      if (losePutResponse) {
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      response.statusCode = uploadReplies.isEmpty
          ? 201
          : uploadReplies.removeAt(0);
    } else if (auth != 'Bearer $token') {
      // A stale client can receive an unauthorized response without JSON.
      response.statusCode = 401;
    } else if (route == 'DELETE /v1/session') {
      if (logoutFailure) {
        response.statusCode = 503;
        send({'error': 'service_unavailable'});
      } else {
        revoked = true;
        response.statusCode = 204;
      }
    } else if (route == 'GET /v1/creator') {
      send({
        if (audited != null) 'audited': audited,
        'creator_nickname': _privateCreator.nickname,
        'creator_username': _privateCreator.username,
        'privacy_level_options': levels,
        'comment_disabled': _privateCreator.commentDisabled,
        'duet_disabled': _privateCreator.duetDisabled,
        'stitch_disabled': _privateCreator.stitchDisabled,
        'max_video_post_duration_sec': _privateCreator.maxDurationSeconds,
      });
    } else if (route == 'POST /v1/posts' || route == 'POST /v1/posts/drafts') {
      final requestBody = await body();
      _attemptId = requestBody['attempt_id'] as String;
      (route == 'POST /v1/posts' ? posts : drafts).add(requestBody);
      if (changeBeforeUpload) await file.writeAsBytes([6]);
      if (initError case (final code, final error)) {
        response.statusCode = code;
        send({'error': error});
      } else {
        send({
          'upload_url': uploadUrl,
          if (chunkSize != null) 'chunk_size': chunkSize,
        });
      }
    } else if (report != null &&
        _attemptId != null &&
        route == 'POST /v1/posts/$_attemptId/progress') {
      report!.complete(await body());
      response.statusCode = 401;
    } else if (_attemptId != null && route == 'GET /v1/posts/$_attemptId') {
      statusChecks++;
      statusMode = request.headers.value('X-Pam-Status-Mode');
      checkStarted?.complete();
      await holdCheck?.future;
      if (statusError case (final code, final error)) {
        response.statusCode = code;
        send({'error': error});
      } else {
        send({
          'status': status,
          'fail_reason': reason,
          if (uploadedBytes != null) 'uploaded_bytes': uploadedBytes,
        });
      }
    } else {
      response.statusCode = 404;
      send({'error': 'not_found'});
    }
    await response.close();
  }
}

// Preserve the security checks and redirect signed PUTs to the local test server.
class _LocalNetwork extends HttpOverrides {
  _LocalNetwork(this.origin, {this.offline = false});
  final Uri origin;
  final bool offline;
  final urls = <Uri>[];
  int refusedPuts = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LocalClient(super.createHttpClient(context), this);
}

class _LocalClient implements HttpClient {
  _LocalClient(this.inner, this.network);
  final HttpClient inner;
  final _LocalNetwork network;

  @override
  void close({bool force = false}) => inner.close(force: force);

  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;

  @override
  set findProxy(String Function(Uri)? value) => inner.findProxy = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (network.offline) throw const SocketException('Offline');
    return inner.openUrl(method, url);
  }

  @override
  Future<HttpClientRequest> putUrl(Uri url) {
    network.urls.add(url);
    if (network.refusedPuts > 0) {
      network.refusedPuts--;
      throw const SocketException('Offline');
    }
    return inner.putUrl(
      network.origin.replace(path: url.path, query: url.query),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
