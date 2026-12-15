import 'dart:typed_data';

Future<Uint8List> sourceRequest(
  Uri uri, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? body,
  Future<void>? cancelled,
}) => throw UnsupportedError('This platform has no HTTP transport');

Future<String> coverRequestUrl(Uri uri) async => uri.toString();
