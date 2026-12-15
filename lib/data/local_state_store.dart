import 'dart:convert';

import 'package:flutter/services.dart';

class LocalStateStore {
  LocalStateStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('reelo.storage');

  static Map<String, dynamic>? _memoryState;

  final MethodChannel _channel;

  Future<Map<String, dynamic>?> read() async {
    try {
      final result = await _channel.invokeMethod<dynamic>('readState');
      if (result is String && result.isNotEmpty) {
        final decoded = jsonDecode(result);
        if (decoded is Map) return _asStringMap(decoded);
        throw const FormatException(
          'Stored library state must be a JSON object',
        );
      }
      if (result is Map) return _asStringMap(result);
      if (result != null && result != '') {
        throw const FormatException(
          'Stored library state has an invalid shape',
        );
      }
      return null;
    } on MissingPluginException {
      // Hosts without the native bridge use the in-process fallback.
    }
    return _memoryState == null
        ? null
        : Map<String, dynamic>.from(_memoryState!);
  }

  Map<String, dynamic> _asStringMap(Map<dynamic, dynamic> value) {
    try {
      return Map<String, dynamic>.from(value);
    } on TypeError {
      throw const FormatException('Stored library state keys must be strings');
    }
  }

  Future<void> write(Map<String, dynamic> value) async {
    final encoded = jsonEncode(value);
    try {
      await _channel.invokeMethod<void>('writeState', encoded);
    } on MissingPluginException {
      // Keep the memory fallback for hosts without the native plugin.
    }
    _memoryState = Map<String, dynamic>.from(value);
  }
}
