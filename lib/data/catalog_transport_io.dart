import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> sourceRequest(
  Uri uri, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? body,
  Future<void>? cancelled,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  cancelled?.then((_) => client.close(force: true));
  try {
    final request = await client.openUrl(method, uri);
    request.followRedirects = true;
    request.maxRedirects = 5;
    headers.forEach(request.headers.set);
    if (body != null) request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('红果请求失败（HTTP ${response.statusCode}）', uri: uri);
    }
    final bytes = await response
        .fold<BytesBuilder>(BytesBuilder(copy: false), (buffer, chunk) {
          if (buffer.length + chunk.length > 8 * 1024 * 1024) {
            throw const FormatException('红果响应数据过大');
          }
          return buffer..add(chunk);
        })
        .timeout(const Duration(seconds: 20));
    return bytes.takeBytes();
  } finally {
    client.close(force: true);
  }
}

Future<String> coverRequestUrl(Uri uri) async => uri.toString();
