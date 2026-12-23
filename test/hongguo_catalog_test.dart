import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/cancellation_token.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/hongguo_catalog_repository.dart';

const _firstId = '7712756416481610777';
const _workId = 'hg:$_firstId';
const _token = 'v1_abcdefgh';
const _assetId = '$_workId:$_token';
const _fixtures = 'test/fixtures';

String _router(String key, Map<String, Object?> data) {
  final body = jsonEncode({
    'loaderData': {key: data},
  });
  return '<script>window._ROUTER_DATA = $body;</script>';
}

String _catalog(int page, {int total = 5, String? title}) =>
    _router('category', {
      'categoryRoute': {'contentType': 'real-drama'},
      'pagination': {'pageNum': page, 'totalPages': total},
      'selectorList': [
        {
          'items': [
            {'show_name': '爱情', 'selector_item_id': 'romance'},
          ],
        },
      ],
      'recommendList': [
        {'series_id': '123456$page', 'series_name': title ?? '短剧$page'},
        {'series_id': '123456$page', 'series_name': '重复'},
        {'series_id': '1234568', 'series_name': ''},
      ],
    });

String _detail({
  List<String> episodes = const [_token],
  String id = _firstId,
}) => _router('detail_page', {
  'seriesDetail': {
    'series_id': id,
    'series_name': '回放样本',
    'series_intro': '括号 } 与引号 " 和换行\n',
    'episode_cnt': 69,
    'vid_list': episodes,
  },
});

void main() {
  late HttpServer server;
  late CatalogRepository catalog;
  late DateTime clock;
  late FutureOr<String> Function(HttpRequest) respond;
  late List<Uri> calls;

  setUp(() async {
    calls = [];
    clock = DateTime.utc(2026, 12, 13);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      calls.add(request.uri);
      final body = await respond(request);
      request.response.add(utf8.encode(body));
      await request.response.close();
    });
    catalog = HongguoCatalogRepository(
      webProxy: 'http://127.0.0.1:${server.port}/',
      now: () => clock,
    );
    respond = (request) =>
        _catalog(int.parse(request.uri.queryParameters['page'] ?? '1'));
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test(
    'real snapshots retain IDs, title, cover, count and old demo access',
    () async {
      respond = (request) {
        final kind = request.uri.path.endsWith('/detail')
            ? 'detail'
            : 'catalog';
        return File('$_fixtures/$kind-public-fixture.html').readAsString();
      };
      final works = await catalog.featured();
      expect(works.length, 3);
      expect(works.first.id, _workId);
      expect(works.first.title, '再婚关系');
      expect(works.first.posterUrl, contains('/_cover?'));
      expect(await catalog.genres(), contains('爱情'));
      final detail = await catalog.findWork(_workId);
      expect(detail?.episodeCount, 69);
      expect(detail?.episodes, hasLength(5));
      final first = detail!.episodes.first;
      expect((await catalog.findEpisode(first.id))?.number, 1);
      expect((await catalog.findWork('summer-letter'))?.title, '夏风有信');
      expect(calls, hasLength(2));
    },
  );

  test(
    'cold search finds a second-page title and continues in bounded batches',
    () async {
      expect((await catalog.search(' 短剧2 ')).single.title, '短剧2');
      expect(calls, hasLength(2));
      expect(catalog.searchScopeNotice, contains('2 / 5'));
      expect(catalog.canSearchMore, isTrue);
      expect(await catalog.search('短剧'), hasLength(2));
      expect(await catalog.searchMore('短剧'), hasLength(5));
      expect(catalog.canSearchMore, isFalse);
      expect(await catalog.searchMore('短剧'), hasLength(5));
      expect(calls, hasLength(5));
    },
  );

  test(
    'a new query only includes public pages inside its own cursor',
    () async {
      await catalog.search('短剧');
      await catalog.searchMore('短剧');
      expect(await catalog.search('短剧5'), isEmpty);
      expect(catalog.searchScopeNotice, contains('2 / 5'));
      expect((await catalog.searchMore('短剧5')).single.title, '短剧5');
      expect(calls, hasLength(5));
    },
  );

  test(
    'a genre deep link shares the first request and uses the resolved slug',
    () async {
      final works = catalog.byGenre('爱情');
      await catalog.featured();
      expect(await works, hasLength(1));
      expect(calls, hasLength(2));
      expect(calls.last.path, endsWith('/real-drama/romance'));
      expect(await catalog.search('短剧1'), hasLength(1));
    },
  );

  test(
    'cancelled search stops requesting pages without cancelling shared requests',
    () async {
      final started = Completer<void>();
      final page = Completer<String>();
      respond = (request) {
        started.complete();
        return page.future;
      };
      final search = catalog.search('短剧');
      final home = catalog.featured();
      await started.future;
      catalog.cancelSearch();
      page.complete(_catalog(1));
      expect(await search, isEmpty);
      expect(await home, hasLength(1));
      expect(calls, hasLength(1));
      expect(catalog.canSearchMore, isFalse);
    },
  );

  test('cache retains 80 pages and evicts the oldest page', () async {
    for (var page = 1; page <= 81; page++) {
      await catalog.moreByGenre('', page);
    }
    await catalog.moreByGenre('', 2);
    expect(calls, hasLength(81));
    await catalog.featured();
    expect(calls, hasLength(82));
  });

  test('an oversized response is rejected and can be retried', () async {
    respond = (_) => 'x' * (8 * 1024 * 1024 + 1);
    await expectLater(
      catalog.featured(),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          '红果响应数据过大',
        ),
      ),
    );
    respond = (_) => _catalog(1);
    expect((await catalog.featured()).single.title, '短剧1');
  });

  test('a stalled response times out and releases the pending page', () async {
    final stalled = Completer<String>();
    respond = (_) => stalled.future;
    await expectLater(catalog.featured(), throwsA(isA<TimeoutException>()));
    stalled.complete(_catalog(1));
    respond = (_) => _catalog(1, title: '重试成功');
    expect((await catalog.featured()).single.title, '重试成功');
  });

  test('a slow page cannot replace a newer refresh', () async {
    final started = Completer<void>();
    final page = Completer<String>();
    respond = (request) {
      if (calls.length == 1) {
        started.complete();
        return page.future;
      }
      return _catalog(1, title: '更新');
    };
    final old = catalog.featured();
    await started.future;
    expect((await catalog.refreshFeatured()).single.title, '更新');
    page.complete(_catalog(1));
    await old;
    expect((await catalog.featured()).single.title, '更新');
    clock = clock.add(const Duration(minutes: 11));
    await catalog.featured();
    expect(calls, hasLength(3));
  });

  test('missing or invalid pages fail visibly and can be retried', () async {
    respond = (request) {
      if (calls.length == 1) request.response.statusCode = 503;
      if (calls.length == 2) return '<html>no data</html>';
      return _catalog(1, total: 1);
    };
    await expectLater(catalog.search('短剧'), throwsA(isA<HttpException>()));
    await expectLater(catalog.search('短剧'), throwsFormatException);
    expect(await catalog.search('短剧'), hasLength(1));
    expect(catalog.canSearchMore, isFalse);
  });

  test(
    'details reject wrong IDs and refresh changed public episodes',
    () async {
      respond = (request) => switch (calls.length) {
        1 => _detail(id: '1234567'),
        2 => _detail(),
        _ => _detail(episodes: []),
      };
      await expectLater(catalog.findWork(_workId), throwsFormatException);
      expect((await catalog.findWork(_workId))?.episodes, hasLength(1));
      expect((await catalog.refreshWork(_workId))?.episodes, isEmpty);
      expect(await catalog.findAsset(_assetId), isNull);
      expect(calls, hasLength(3));
      clock = clock.add(const Duration(minutes: 4));
      await catalog.findWork(_workId);
      expect(calls, hasLength(4));
    },
  );

  test(
    'media checks expiry, keeps ID stable and resolves a fresh URL on retry',
    () async {
      var attempts = 0;
      respond = (request) async {
        if (request.uri.path.endsWith('/detail')) return _detail();
        expect(request.method, 'POST');
        expect(request.headers.contentType?.mimeType, 'application/json');
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'item_id': _token,
        });
        attempts++;
        return jsonEncode({
          'base_resp': {'StatusCode': 0},
          'main_url':
              'https://example.qznovelvod.com/movie.mp4?attempt=$attempts',
          'server_time': 1000,
          'url_expire': attempts == 1 ? 1001 : 2000,
        });
      };
      await expectLater(catalog.findAsset(_assetId), throwsStateError);
      final first = (await catalog.findAsset(_assetId))!;
      final second = (await catalog.findAsset(_assetId))!;
      expect(first.id, _assetId);
      expect(second.id, first.id);
      expect(second.path, isNot(first.path));
      expect(first.isRemote, isTrue);
      expect(first.headers['Referer'], 'https://hongguoduanju.com/');
      expect(first.headers['User-Agent'], isNotEmpty);
    },
  );

  test('backup media variants are validated and deduplicated', () async {
    respond = (request) {
      if (request.uri.path.endsWith('/detail')) return _detail();
      return jsonEncode({
        'base_resp': {'StatusCode': 0},
        'main_url': 'https://example.qznovelvod.com/main.mp4',
        'server_time': 1000,
        'url_expire': 2000,
        'backup_urls': [
          {
            'id': '720p',
            'label': '720P',
            'quality': 720,
            'url': 'https://example.fqnovelvod.com/backup.mp4',
          },
          {
            'id': 'insecure',
            'url': 'http://example.qznovelvod.com/insecure.mp4',
          },
          {'id': 'wrong-host', 'url': 'https://example.invalid/wrong.mp4'},
          {
            'id': 'duplicate-main',
            'url': 'https://example.qznovelvod.com/main.mp4',
          },
        ],
      });
    };

    final asset = (await catalog.findAsset(_assetId))!;
    expect(asset.variants, hasLength(2));
    expect(asset.variants.first.id, 'main');
    expect(asset.variants.last.id, '720p');
    expect(asset.variants.last.quality, 720);
    for (final variant in asset.variants) {
      expect(variant.validUntil, clock.add(const Duration(seconds: 1000)));
    }
    expect(
      asset.withVariant(asset.variants.last).path,
      endsWith('/backup.mp4'),
    );
  });

  test(
    'prefetched URL is consumed once and stale addresses are refreshed',
    () async {
      final preparation = catalog as PreparableCatalog;
      var attempts = 0;
      respond = (request) {
        if (request.uri.path.endsWith('/detail')) return _detail();
        attempts++;
        return jsonEncode({
          'main_url':
              'https://example.qznovelvod.com/movie.mp4?attempt=$attempts',
          'server_time': 1000,
          'url_expire': 1030,
        });
      };
      await preparation.prepareAsset(_assetId);
      expect(attempts, 1);
      expect((await catalog.findAsset(_assetId))?.path, endsWith('attempt=1'));
      expect((await catalog.findAsset(_assetId))?.path, endsWith('attempt=2'));
      await preparation.prepareAsset(_assetId);
      clock = clock.add(const Duration(seconds: 26));
      expect((await catalog.findAsset(_assetId))?.path, endsWith('attempt=4'));
    },
  );

  test(
    'valid backup media URLs become variants without adding fake routes',
    () async {
      respond = (request) {
        if (request.uri.path.endsWith('/detail')) return _detail();
        return jsonEncode({
          'base_resp': {'StatusCode': 0},
          'main_url': 'https://example.qznovelvod.com/main.mp4',
          'backup_urls': [
            {
              'url': 'https://example.qznovelvod.com/backup.mp4',
              'quality': 720,
            },
            {'url': 'http://insecure.example/blocked.mp4', 'quality': 1080},
            {'url': 'https://not-allowed.example/blocked.mp4'},
            {'url': 'https://example.qznovelvod.com/main.mp4'},
          ],
        });
      };
      final asset = (await catalog.findAsset(_assetId))!;
      expect(asset.variants, hasLength(2));
      expect(asset.variants.first.label, '主线路');
      expect(asset.variants.last.quality, 720);
      expect(asset.variants.last.path, endsWith('/backup.mp4'));
      expect(asset.hasVariants, isTrue);
      expect(
        asset.withVariant(asset.variants.last).path,
        endsWith('/backup.mp4'),
      );
    },
  );

  test('cancelling a pending prefetch releases the network request', () async {
    final preparation = catalog as PreparableCatalog;
    final started = Completer<void>();
    final response = Completer<String>();
    respond = (request) {
      if (request.uri.path.endsWith('/detail')) return _detail();
      started.complete();
      return response.future;
    };
    final pending = preparation.prepareAsset(_assetId);
    await started.future;
    preparation.cancelPreparation();
    try {
      await pending.timeout(const Duration(seconds: 2));
    } finally {
      response.complete('{}');
    }
    expect(calls, hasLength(2));
  });

  test(
    'cancelling foreground asset lookup leaves shared details reusable',
    () async {
      final detailStarted = Completer<void>();
      final detailResponse = Completer<String>();
      respond = (request) {
        if (request.uri.path.endsWith('/detail')) {
          detailStarted.complete();
          return detailResponse.future;
        }
        return jsonEncode({
          'main_url': 'https://example.qznovelvod.com/movie.mp4',
          'server_time': 1000,
          'url_expire': 1030,
        });
      };
      final cancellation = CancellationToken();
      final pending = catalog.findAsset(_assetId, cancellation: cancellation);
      await detailStarted.future;
      cancellation.cancel();
      expect(await pending.timeout(const Duration(seconds: 2)), isNull);
      detailResponse.complete(_detail());
      final asset = await catalog.findAsset(_assetId);
      expect(asset?.path, 'https://example.qznovelvod.com/movie.mp4');
      expect(calls, hasLength(2));
    },
  );

  for (final prefetched in [false, true]) {
    final mode = prefetched ? 'claimed prefetch' : 'direct lookup';
    test(
      'cancelling $mode stops the POST and allows immediate retry',
      () async {
        final started = Completer<void>();
        final response = Completer<String>();
        respond = (request) {
          if (request.uri.path.endsWith('/detail')) return _detail();
          if (!started.isCompleted) {
            started.complete();
            return response.future;
          }
          return jsonEncode({
            'main_url': 'https://example.qznovelvod.com/retry.mp4',
            'server_time': 1000,
            'url_expire': 1030,
          });
        };
        final token = CancellationToken();
        final preparation = catalog as PreparableCatalog;
        final pending = prefetched ? preparation.prepareAsset(_assetId) : null;
        if (prefetched) await started.future;
        final lookup = catalog.findAsset(_assetId, cancellation: token);
        await started.future;
        expect(calls, hasLength(2));
        token.cancel();
        try {
          expect(await lookup.timeout(const Duration(seconds: 2)), isNull);
          await pending?.timeout(const Duration(seconds: 2));
          expect(
            (await catalog.findAsset(_assetId))?.path,
            endsWith('retry.mp4'),
          );
          expect(calls, hasLength(3));
        } finally {
          response.complete('{}');
        }
      },
    );
  }

  test('unavailable media invalidates the cached episode list', () async {
    respond = (request) {
      if (request.uri.path.endsWith('/detail')) {
        return calls.length == 1 ? _detail() : _detail(episodes: []);
      }
      return jsonEncode({'error': 'unavailable'});
    };
    await expectLater(catalog.findAsset(_assetId), throwsStateError);
    expect(await catalog.findEpisode(_assetId), isNull);
    expect(calls, hasLength(3));
  });
}
