import 'dart:convert';

import 'package:flutter/services.dart';

class LocalStateConflict implements Exception {
  const LocalStateConflict();
}

class LocalStateStore {
  LocalStateStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('reelo.storage');

  final MethodChannel _channel;

  Future<Map<String, dynamic>?> read() async {
    final result = await _channel.invokeMethod<dynamic>('readState');
    if (result == null || result == '') return null;
    final decoded = result is String ? jsonDecode(result) : result;
    if (decoded is! Map) {
      throw const FormatException('Stored library state must be a JSON object');
    }
    try {
      return Map<String, dynamic>.from(decoded);
    } on TypeError {
      throw const FormatException('Stored library state keys must be strings');
    }
  }

  Future<void> write(Map<String, dynamic> value) async {
    await _channel.invokeMethod<void>('writeState', jsonEncode(value));
  }
}

class PreviewStateStore extends LocalStateStore {
  String? _encoded;

  @override
  Future<Map<String, dynamic>?> read() async =>
      _encoded == null ? null : jsonDecode(_encoded!) as Map<String, dynamic>;

  @override
  Future<void> write(Map<String, dynamic> value) async {
    _encoded = jsonEncode(value);
  }
}
