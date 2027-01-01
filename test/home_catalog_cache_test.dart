import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/hongguo_catalog_repository.dart';
import 'package:reelo/data/hongguo_source_adapter.dart';

void main() {
  late HttpServer server;
  late CatalogRepository source;
  late DateTime clock;
  late FutureOr<String> Function(HttpRequest) respond;
  late String fixture;

  setUp(() async {
    fixture = await File(
      'test/fixtures/catalog-public-fixture.html',
    ).readAsString();
    clock = DateTime.utc(2027);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(utf8.encode(await respond(request)));
      await request.response.close();
    });
    source = HongguoSourceAdapter(
      repository: HongguoCatalogRepository(
        webProxy: 'http://127.0.0.1:${server.port}/',
        now: () => clock,
      ),
    );
    respond = (_) => fixture;
  });

  tearDown(() async => server.close(force: true));

  test(
    'featured seed uses the existing ten minute cache and source identity',
    () async {
      expect(source.cachedFeatured, isNull);
      final works = await source.featured();
      expect(source.cachedFeatured, same(works));
      expect(HongguoCatalogRepository().cachedFeatured, isNull);
      clock = clock.add(const Duration(minutes: 9, seconds: 59));
      expect(source.cachedFeatured, same(works));
      clock = clock.add(const Duration(seconds: 1));
      expect(source.cachedFeatured, isNull);
      respond = (request) {
        request.response.statusCode = 503;
        return '';
      };
      await expectLater(source.featured(), throwsA(isA<HttpException>()));
      expect(source.cachedFeatured, isNull);
    },
  );

  test(
    'refresh invalidates the seed immediately and failure leaves it absent',
    () async {
      await source.featured();
      final response = Completer<String>();
      respond = (_) => response.future;
      final refresh = source.refreshFeatured();
      expect(source.cachedFeatured, isNull);
      response.complete('<html>unavailable</html>');
      await expectLater(refresh, throwsFormatException);
      expect(source.cachedFeatured, isNull);
      respond = (_) => fixture;
      final fresh = await source.featured();
      expect(source.cachedFeatured, same(fresh));
    },
  );

  test(
    'an old pending page cannot restore a seed after a newer refresh fails',
    () async {
      final started = Completer<void>();
      final response = Completer<String>();
      var requests = 0;
      respond = (_) {
        if (requests++ == 0) {
          started.complete();
          return response.future;
        }
        return '<html>unavailable</html>';
      };
      final old = source.featured();
      await started.future;
      await expectLater(source.refreshFeatured(), throwsFormatException);
      response.complete(fixture);
      await old;
      expect(source.cachedFeatured, isNull);
    },
  );
}
