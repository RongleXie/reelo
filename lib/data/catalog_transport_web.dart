import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<Uint8List> sourceRequest(
  Uri uri, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? body,
  Future<void>? cancelled,
}) async {
  final proxy = const String.fromEnvironment('REELO_SOURCE_PROXY');
  if (proxy.isEmpty) {
    throw StateError('Web预览需要配置红果同源代理');
  }
  final options = web.RequestInit(method: method);
  if (cancelled != null) {
    final controller = web.AbortController();
    options.signal = controller.signal;
    cancelled.then((_) => controller.abort());
  }
  if (body != null) options.body = body.toJS;
  final requestHeaders = web.Headers();
  final contentType = headers['Content-Type'];
  if (contentType != null) requestHeaders.set('Content-Type', contentType);
  options.headers = requestHeaders;
  final response = await web.window
      .fetch(uri.toString().toJS, options)
      .toDart
      .timeout(const Duration(seconds: 22));
  if (!response.ok) {
    throw StateError('红果请求失败（HTTP ${response.status}）');
  }
  final buffer = await response.arrayBuffer().toDart.timeout(
    const Duration(seconds: 22),
  );
  final bytes = buffer.toDart;
  if (bytes.lengthInBytes > 8 * 1024 * 1024) {
    throw const FormatException('红果响应数据过大');
  }
  return bytes.asUint8List();
}

Future<String> coverRequestUrl(Uri uri) async {
  final proxy = const String.fromEnvironment('REELO_SOURCE_PROXY');
  if (proxy.isEmpty) return uri.toString();
  final base = Uri.parse(proxy);
  return base
      .resolveUri(
        Uri(path: '/_cover', queryParameters: {'url': uri.toString()}),
      )
      .toString();
}
