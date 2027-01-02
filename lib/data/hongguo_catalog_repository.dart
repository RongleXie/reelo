import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/cancellation_token.dart';
import '../core/playback_request.dart';
import '../domain/models.dart';
import 'catalog_repository.dart';
import 'catalog_transport_stub.dart'
    if (dart.library.io) 'catalog_transport_io.dart'
    if (dart.library.js_interop) 'catalog_transport_web.dart'
    as transport;

class HongguoCatalogRepository
    implements
        CatalogRepository,
        PreparableCatalog,
        PaginatedCatalogRepository,
        SearchableCatalogPages,
        RefreshableCatalog,
        CachedFeaturedCatalog,
        CachedWorkCatalog {
  HongguoCatalogRepository({String? webProxy, DateTime Function()? now})
    : _proxy = webProxy ?? const String.fromEnvironment('REELO_SOURCE_PROXY'),
      _now = now ?? DateTime.now;

  static const _site = 'https://hongguoduanju.com';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';
  final String _proxy;
  final DateTime Function() _now;
  final _pending = <String, Future<_Page>>{};
  final _cache = <String, _Page>{};
  final _pendingDetails = <String, Future<Work>>{};
  final _details = <String, ({Work work, DateTime expires})>{};
  Map<String, String> _slugs = const {};
  int _generation = 0;
  int _searchedPages = 0;
  int _totalPages = 0;
  String _query = '';
  _Preparation? _preparation;

  @override
  String get searchScopeNotice => _searchedPages == 0
      ? '搜索红果公开目录和已浏览的分类'
      : '已搜索公开目录 $_searchedPages / $_totalPages 页及已浏览的分类';

  @override
  bool get canSearchMore => _searchedPages < _totalPages;

  @override
  Future<List<Work>> featured() => byGenre('');

  @override
  List<Work>? get cachedFeatured {
    final page = _cache[':1'];
    return page != null && page.expires.isAfter(_now()) ? page.works : null;
  }

  @override
  Future<List<Work>> refreshFeatured() {
    _cache.clear();
    _pending.clear();
    return featured();
  }

  @override
  Future<List<String>> genres() async {
    await _page('', 1);
    return List.unmodifiable(_slugs.keys);
  }

  @override
  Future<List<Work>> byGenre(String genre) => moreByGenre(genre, 1);

  @override
  Future<List<Work>> moreByGenre(String genre, int page) async {
    if (genre.isNotEmpty && !_slugs.containsKey(genre) && !_isSlug(genre)) {
      await genres();
    }
    final slug = _slugs[genre] ?? genre;
    if (slug.isNotEmpty && !_isSlug(slug)) throw ArgumentError.value(genre);
    return (await _page(slug, page)).works;
  }

  bool _isSlug(String value) => RegExp(r'^[a-z0-9-]+$').hasMatch(value);

  @override
  void cancelSearch() {
    // Retain the last completed cursor so restored discovery results can
    // continue when the user returns from another tab.
    _generation++;
  }

  @override
  Future<List<Work>> search(String query) {
    cancelSearch();
    _searchedPages = 0;
    _totalPages = 0;
    _query = query.trim().toLowerCase();
    return _query.isEmpty ? featured() : _scan(2);
  }

  @override
  Future<List<Work>> searchMore(String query) {
    if (_query.isEmpty || _query != query.trim().toLowerCase()) {
      return search(query);
    }
    return _scan(3);
  }

  Future<List<Work>> _scan(int batchSize) async {
    // Requests may be shared with the home page. Cancel only the scan, not
    // another view's copy of the in-flight page.
    final generation = ++_generation;
    final end = _searchedPages + batchSize;
    var cursor = _searchedPages;
    var total = _totalPages;
    while (cursor < end && (cursor == 0 || cursor < total)) {
      final page = await _page('', cursor + 1);
      if (generation != _generation) return const [];
      cursor++;
      total = page.totalPages;
    }
    _searchedPages = cursor;
    _totalPages = total;
    final matches = <String, Work>{};
    final now = _now();
    for (final entry in _cache.entries) {
      // Unfiltered pages warmed by an earlier query are outside this cursor.
      if (entry.key.startsWith(':') &&
          int.parse(entry.key.substring(1)) > cursor) {
        continue;
      }
      final page = entry.value;
      if (!page.expires.isAfter(now)) continue;
      for (final work in page.works) {
        if (work.title.toLowerCase().contains(_query) ||
            work.description.toLowerCase().contains(_query) ||
            work.genres.any((genre) => genre.toLowerCase().contains(_query))) {
          matches[work.id] = work;
        }
      }
    }
    return List.unmodifiable(matches.values);
  }

  @override
  Work? cachedWork(String workId) {
    if (!workId.startsWith('hg:')) {
      return DemoCatalogRepository().cachedWork(workId);
    }
    final cached = _details[workId.substring(3)];
    return cached != null && cached.expires.isAfter(_now())
        ? cached.work
        : null;
  }

  @override
  Future<Work?> refreshWork(String workId) {
    if (_preparation?.key.startsWith('$workId:') == true) cancelPreparation();
    if (workId.startsWith('hg:')) {
      final id = workId.substring(3);
      _details.remove(id);
      _pendingDetails.remove(id);
    }
    return findWork(workId);
  }

  @override
  Future<Work?> findWork(String key) async {
    if (!key.startsWith('hg:')) return DemoCatalogRepository().findWork(key);
    final id = key.substring(3);
    if (!_sid(id)) return null;
    final cached = _details[id];
    if (cached != null && cached.expires.isAfter(_now())) return cached.work;
    final pending = _pendingDetails[id];
    if (pending != null) return pending;
    final request = _loadDetail(id);
    _pendingDetails[id] = request;
    try {
      final work = await request;
      if (identical(_pendingDetails[id], request)) {
        _details[id] = (
          work: work,
          expires: _now().add(const Duration(minutes: 3)),
        );
        if (_details.length > 150) _details.remove(_details.keys.first);
      }
      return work;
    } finally {
      if (identical(_pendingDetails[id], request)) _pendingDetails.remove(id);
    }
  }

  Future<Work> _loadDetail(String id) async {
    final r = _router(
      _text(await _get(Uri.parse('$_site/detail?series_id=$id'))),
    );
    final l = r['loaderData'];
    final d = l is Map ? _detail(l) : null;
    if (d == null || d['isSuccess'] == false || d['seriesDetail'] is! Map) {
      throw StateError('红果详情暂不可用');
    }
    final m = d['seriesDetail'] as Map;
    if (_id(m['series_id']) != id) throw const FormatException('红果短剧编号不匹配');
    return _work(m, id);
  }

  @override
  Future<Episode?> findEpisode(String key) async {
    final d = await DemoCatalogRepository().findEpisode(key);
    if (d != null) return d;
    final p = _parts(key);
    final w = await findWork('hg:${p.$1}');
    for (final e in w?.episodes ?? const <Episode>[]) {
      if (e.id == key) return e;
    }
    return null;
  }

  @override
  Future<void> prepareAsset(String assetId) async {
    cancelPreparation(keep: assetId);
    if (_preparation != null || !assetId.startsWith('hg:')) return;
    final preparation = _Preparation(assetId);
    _preparation = preparation;
    preparation.result = _resolveAsset(
      assetId,
      preparation: preparation,
    ).catchError((Object _) => null);
    await preparation.result;
  }

  @override
  void cancelPreparation({String? keep}) {
    final preparation = _preparation;
    if (preparation == null || preparation.key == keep) return;
    _preparation = null;
    preparation.cancellation.cancel();
  }

  @override
  Future<MediaAsset?> findAsset(
    String key, {
    CancellationToken? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) return null;
    cancelPreparation(keep: key);
    final preparation = _preparation;
    if (preparation != null) {
      // A single foreground request takes ownership of the pending prefetch.
      _preparation = null;
      MediaAsset? asset;
      try {
        asset = await waitForOperation(preparation.result, cancellation);
      } on OperationCancelledException {
        preparation.cancellation.cancel();
        return null;
      }
      if (cancellation?.isCancelled == true) return null;
      if (asset != null && preparation.validUntil?.isAfter(_now()) == true) {
        if (cancellation is PlaybackRequest) {
          cancellation.record('prefetch.hit');
        }
        return asset;
      }
    }
    if (cancellation is PlaybackRequest) cancellation.record('prefetch.miss');
    final demo = await DemoCatalogRepository().findAsset(key);
    if (cancellation?.isCancelled == true) return null;
    if (demo != null) return demo;
    return _resolveAsset(key, cancellation: cancellation);
  }

  Future<MediaAsset?> _resolveAsset(
    String key, {
    _Preparation? preparation,
    CancellationToken? cancellation,
  }) async {
    final token = preparation?.cancellation ?? cancellation;
    final p = _parts(key);
    // Detach the caller without aborting the shared detail request.
    final Work? w;
    try {
      w = await waitForOperation(findWork('hg:${p.$1}'), token);
    } on OperationCancelledException {
      return null;
    }
    if (w == null || token?.isCancelled == true) return null;
    final ep = w.episodes.where((episode) => episode.id == key).firstOrNull;
    if (ep == null) return null;
    final Uint8List raw;
    try {
      raw = await _get(
        Uri.parse('$_site/api/video/protected/fallback-play-info'),
        method: 'POST',
        body: jsonEncode({'item_id': p.$2}),
        json: true,
        cancelled: token?.whenCancelled,
      );
    } catch (_) {
      if (token?.isCancelled == true) return null;
      rethrow;
    }
    if (token?.isCancelled == true) return null;
    final data = _json(raw);
    final base = data['base_resp'];
    if (data['error'] != null || (base is Map && base['StatusCode'] != 0)) {
      if (preparation == null) _details.remove(p.$1);
      throw StateError('此集暂时无法通过红果公开来源播放');
    }
    final v = data['main_url'];
    final uri = v is String ? Uri.tryParse(v) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        !_mediaHost(uri.host)) {
      throw const FormatException('红果媒体地址无效');
    }
    final expiry = data['url_expire'];
    final clock = data['server_time'];
    DateTime? sourceExpiresAt;
    if (expiry is num) {
      final now = _now();
      final serverSeconds = clock is num
          ? clock
          : now.millisecondsSinceEpoch / 1000;
      final remaining = expiry - serverSeconds - 5;
      if (remaining <= 0) throw StateError('红果地址已过期，请重试');
      sourceExpiresAt = now.add(
        Duration(milliseconds: ((expiry - serverSeconds) * 1000).round()),
      );
      preparation?.validUntil = now.add(
        Duration(seconds: remaining.floor().clamp(0, 180)),
      );
    }
    final variants = <MediaVariant>[
      MediaVariant(
        id: 'main',
        label: '主线路',
        path: uri.toString(),
        mimeType: 'video/mp4',
        headers: _headers(),
        validUntil: sourceExpiresAt,
      ),
      ..._mediaVariants(data, uri, sourceExpiresAt),
    ];
    final uniqueVariants = <String, MediaVariant>{
      for (final item in variants) item.path: item,
    }.values.toList();
    return MediaAsset(
      id: key,
      workId: w.id,
      episodeId: key,
      displayName: '${w.title} 第${ep.number}集',
      path: uri.toString(),
      mimeType: 'video/mp4',
      duration: Duration.zero,
      redistributable: false,
      isRemote: true,
      headers: _headers(),
      variants: List.unmodifiable(uniqueVariants),
    );
  }

  List<MediaVariant> _mediaVariants(
    Map<String, Object?> data,
    Uri primary,
    DateTime? validUntil,
  ) {
    final raw = data['backup_urls'] ?? data['play_urls'] ?? data['urls'];
    if (raw is! List) return const [];
    final result = <MediaVariant>[];
    final usedIds = <String>{'main'};
    String nextVariantId() {
      var index = result.length + 1;
      while (usedIds.contains('variant-$index')) {
        index++;
      }
      return 'variant-$index';
    }

    for (final value in raw) {
      if (result.length >= 8) break;
      final rawUrl = value is String
          ? value
          : value is Map
          ? value['url'] ?? value['main_url']
          : null;
      if (rawUrl is! String) continue;
      final uri = Uri.tryParse(rawUrl);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          !_mediaHost(uri.host) ||
          uri.toString() == primary.toString()) {
        continue;
      }
      final quality = value is Map && value['quality'] is num
          ? (value['quality'] as num).toInt()
          : null;
      if (quality != null && (quality < 1 || quality > 8192)) continue;
      final rawLabel = value is Map && value['label'] is String
          ? (value['label'] as String).trim()
          : quality == null
          ? '备用线路'
          : '${quality}P';
      final label = rawLabel.isEmpty || rawLabel.length > 40
          ? (quality == null ? '备用线路' : '${quality}P')
          : rawLabel;
      final rawId = value is Map ? value['id'] : null;
      final requestedId = rawId is String ? rawId.trim() : '';
      final variantId =
          requestedId.isNotEmpty &&
              requestedId.length <= 100 &&
              !usedIds.contains(requestedId)
          ? requestedId
          : nextVariantId();
      usedIds.add(variantId);
      result.add(
        MediaVariant(
          id: variantId,
          label: label,
          path: uri.toString(),
          mimeType: 'video/mp4',
          headers: _headers(),
          quality: quality,
          validUntil: validUntil,
        ),
      );
    }
    return result;
  }

  Future<_Page> _page(String slug, int page) async {
    final number = page < 1 ? 1 : page;
    final key = '$slug:$number';
    final cached = _cache[key];
    if (cached != null && cached.expires.isAfter(_now())) return cached;
    final pending = _pending[key];
    if (pending != null) return pending;
    final request = _load(slug, number);
    _pending[key] = request;
    try {
      final result = await request;
      if (identical(_pending[key], request)) {
        if (slug.isEmpty && number == 1) _slugs = result.slugs;
        _cache[key] = result;
        if (_cache.length > 80) _cache.remove(_cache.keys.first);
      }
      return result;
    } finally {
      if (identical(_pending[key], request)) _pending.remove(key);
    }
  }

  Future<_Page> _load(String slug, int n) async {
    final path = slug.isEmpty
        ? '/category/real-drama'
        : '/category/real-drama/$slug';
    final uri = Uri.parse(_site + path + (n == 1 ? '' : '?page=$n'));
    final root = _router(_text(await _get(uri)));
    final loaders = root['loaderData'];
    Map? data;
    if (loaders is Map) {
      for (final v in loaders.values) {
        if (v is Map &&
            v['categoryRoute'] is Map &&
            (v['categoryRoute'] as Map)['contentType'] == 'real-drama') {
          data = v;
          break;
        }
      }
    }
    if (data == null ||
        data['isSuccess'] == false ||
        data['recommendList'] is! List) {
      throw StateError('红果目录暂不可用，请重试');
    }
    final works = <Work>[];
    final seen = <String>{};
    final cards = data['recommendList'] as List;
    for (final r in cards.whereType<Map>()) {
      final id = _id(r['series_id']);
      if (id == null || seen.contains(id)) continue;
      try {
        works.add(_work(r, id));
        seen.add(id);
      } on FormatException {
        // A single damaged card should not hide the rest of a valid page.
        continue;
      }
    }
    if (cards.isNotEmpty && works.isEmpty) {
      throw const FormatException('红果目录内容无效，请重试');
    }
    final slugs = <String, String>{};
    if (data['selectorList'] is List) {
      for (final row in (data['selectorList'] as List).whereType<Map>()) {
        if (row['items'] is List) {
          for (final x in (row['items'] as List).whereType<Map>()) {
            final label = x['show_name'];
            final slug = x['selector_item_id'];
            if (label is String &&
                label != '全部' &&
                slug is String &&
                _isSlug(slug)) {
              slugs[label] = slug;
            }
          }
        }
      }
    }
    final pagination = data['pagination'];
    final pageNumber = pagination is Map ? pagination['pageNum'] : null;
    final total = pagination is Map ? pagination['totalPages'] : null;
    if (pageNumber is int && pageNumber != n && works.isNotEmpty) {
      throw const FormatException('红果目录页码不匹配');
    }
    return _Page(
      List.unmodifiable(works),
      Map.unmodifiable(slugs),
      total is int && total > n && works.isNotEmpty ? total : n,
      _now().add(const Duration(minutes: 10)),
    );
  }

  Work _work(Map r, String id) {
    final title = r['series_name'] ?? r['series_title'];
    if (title is! String || title.trim().isEmpty) {
      throw const FormatException('红果剧名无效');
    }
    final tags = _strings(r['tags']);
    final tokens = <String>[];
    if (r['vid_list'] is List) {
      for (final t in r['vid_list'] as List) {
        if (t is! String || !RegExp(r'^v1_[A-Za-z0-9_-]{8,128}$').hasMatch(t)) {
          throw const FormatException('红果分集编号无效');
        }
        if (!tokens.contains(t)) tokens.add(t);
      }
    }
    final eps = [
      for (var i = 0; i < tokens.length; i++)
        Episode(
          id: 'hg:$id:${tokens[i]}',
          workId: 'hg:$id',
          number: i + 1,
          title: '第${i + 1}集',
          duration: const Duration(minutes: 2),
          assetId: 'hg:$id:${tokens[i]}',
        ),
    ];
    final cover = r['series_cover'];
    return Work(
      id: 'hg:$id',
      title: title.trim(),
      tagline: tags.take(3).join(' · '),
      description: r['series_intro'] is String
          ? r['series_intro'] as String
          : '',
      genres: List.unmodifiable(tags.take(5)),
      episodes: List.unmodifiable(eps),
      posterColors: const [0xFF24242B, 0xFF46404C, 0xFF9C6374],
      accentColor: 0xFFFF6680,
      badge: '红果短剧',
      posterUrl: _cover(cover),
      totalEpisodeCount: r['episode_cnt'] is num
          ? (r['episode_cnt'] as num).toInt()
          : null,
      sourceName: '红果短剧',
      isRemote: true,
    );
  }

  Map? _detail(Map d) {
    for (final k in [
      'detail_page',
      'player_(series_id)/page',
      'player_(series_id)/(vid)/page',
    ]) {
      if (d[k] is Map) return d[k] as Map;
    }
    return null;
  }

  Map<String, Object?> _router(String html) {
    final m = RegExp(r'(?:window\.)?_ROUTER_DATA\s*=\s*\{').firstMatch(html);
    if (m == null) throw const FormatException('红果页面未包含目录数据');
    final start = m.end - 1;
    var depth = 0, quoted = false, escape = false;
    for (var i = start; i < html.length; i++) {
      final c = html[i];
      if (quoted) {
        if (escape) {
          escape = false;
        } else if (c == r'\') {
          escape = true;
        } else if (c == '"') {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}' && --depth == 0) {
        final value = jsonDecode(html.substring(start, i + 1));
        if (value is Map<String, Object?>) return value;
        break;
      }
    }
    throw const FormatException('红果目录数据格式无效');
  }

  (String, String) _parts(String value) {
    final m = RegExp(
      r'^hg:(\d{6,30}):(v1_[A-Za-z0-9_-]{8,128})$',
    ).firstMatch(value);
    if (m == null) throw StateError('红果分集编号无效');
    return (m.group(1)!, m.group(2)!);
  }

  String? _id(Object? v) {
    final s = v?.toString() ?? '';
    return _sid(s) ? s : null;
  }

  bool _sid(String s) => RegExp(r'^\d{6,30}$').hasMatch(s);
  List<String> _strings(Object? x) => x is List
      ? [
          for (final v in x)
            if (v is String && v.trim().isNotEmpty) v.trim(),
        ]
      : const [];
  String? _cover(Object? x) {
    if (x is! String) return null;
    final u = Uri.tryParse(x);
    if (u == null ||
        u.scheme != 'https' ||
        !(RegExp(r'^p[0-9]+-novel\.byteimg\.com$').hasMatch(u.host) ||
            RegExp(
              r'^p[0-9]+-reading-sign\.fqnovelpic\.com$',
            ).hasMatch(u.host))) {
      return null;
    }
    final imagePath = u.path.split('~').first;
    if (!RegExp(r'^/novel-pic/[A-Za-z0-9_-]+$').hasMatch(imagePath)) {
      return null;
    }
    final normalized = Uri.https(
      'p3-novel.byteimg.com',
      '$imagePath~tplv-shrink:640:0.image',
    );
    return _proxy.isEmpty
        ? normalized.toString()
        : Uri.parse(_proxy)
              .resolveUri(
                Uri(
                  path: '/_cover',
                  queryParameters: {'url': normalized.toString()},
                ),
              )
              .toString();
  }

  bool _mediaHost(String h) => [
    'qznovelvod.com',
    'fqnovelvod.com',
    'douyinvod.com',
  ].any((d) => h == d || h.endsWith('.$d'));
  Map<String, String> _headers({bool json = false}) => {
    'User-Agent': _ua,
    'Accept': json ? 'application/json' : 'text/html,application/json,*/*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    'Referer': '$_site/',
    if (json) 'Content-Type': 'application/json',
  };
  Future<Uint8List> _get(
    Uri uri, {
    String method = 'GET',
    String? body,
    bool json = false,
    Future<void>? cancelled,
  }) {
    if (uri.scheme != 'https' || uri.host != 'hongguoduanju.com') {
      throw const FormatException('红果请求目标无效');
    }
    final target = _proxy.isEmpty
        ? uri
        : Uri.parse(_proxy).resolve(
            '_hongguo${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}',
          );
    return transport.sourceRequest(
      target,
      method: method,
      headers: _headers(json: json),
      body: body,
      cancelled: cancelled,
    );
  }

  String _text(Uint8List b) => utf8.decode(b, allowMalformed: false);
  Map<String, Object?> _json(Uint8List b) {
    final x = jsonDecode(_text(b));
    if (x is Map<String, Object?>) return x;
    throw const FormatException('红果播放响应无效');
  }
}

class _Preparation {
  _Preparation(this.key);

  final String key;
  final cancellation = CancellationToken();
  late final Future<MediaAsset?> result;
  DateTime? validUntil;
}

class _Page {
  const _Page(this.works, this.slugs, this.totalPages, this.expires);
  final List<Work> works;
  final Map<String, String> slugs;
  final int totalPages;
  final DateTime expires;
}
