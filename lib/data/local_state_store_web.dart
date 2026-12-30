import 'dart:convert';

import 'package:web/web.dart' as web;

import 'local_state_store.dart';

LocalStateStore createLocalStateStore() => _BrowserStateStore();

class _BrowserStateStore extends LocalStateStore {
  static const _key = 'reelo.library_state_v1';

  @override
  Future<Map<String, dynamic>?> read() async {
    final encoded = web.window.localStorage.getItem(_key);
    if (encoded == null || encoded.isEmpty) return null;
    final decoded = jsonDecode(encoded);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Stored library state must be a JSON object');
    }
    return decoded;
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    web.window.localStorage.setItem(_key, jsonEncode(value));
  }
}
