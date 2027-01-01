import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'local_state_store.dart';

LocalStateStore createLocalStateStore() => _BrowserStateStore();

class _BrowserStateStore extends LocalStateStore {
  static const _key = 'reelo.library_state_v1';
  static const _coordinationDatabase = 'reelo.library_coordination_v1';
  static const _coordinationStore = 'library';

  Future<web.IDBDatabase>? _database;
  String? _lastEncoded;
  bool _hasRead = false;

  Future<web.IDBDatabase> _openDatabase() async {
    final existing = _database;
    if (existing != null) return existing;
    final ready = Completer<web.IDBDatabase>();
    _database = ready.future;
    try {
      final request = web.window.indexedDB.open(_coordinationDatabase, 1);
      request.addEventListener(
        'upgradeneeded',
        ((web.Event event) {
          final database = request.result as web.IDBDatabase;
          database.createObjectStore(_coordinationStore);
        }).toJS,
      );
      request.addEventListener(
        'success',
        ((web.Event event) {
          final database = request.result as web.IDBDatabase;
          if (ready.isCompleted) {
            database.close();
            return;
          }
          database.addEventListener(
            'versionchange',
            ((web.Event event) {
              database.close();
              _database = null;
            }).toJS,
          );
          ready.complete(database);
        }).toJS,
      );
      void fail(web.Event event) {
        event.preventDefault();
        if (!ready.isCompleted) {
          ready.completeError(StateError('Library coordination unavailable'));
        }
      }

      request.addEventListener('error', fail.toJS);
      request.addEventListener('blocked', fail.toJS);
      return await ready.future;
    } catch (_) {
      _database = null;
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>?> read() async {
    // Coordination is required even when the saved library is empty.
    await _openDatabase();
    final encoded = web.window.localStorage.getItem(_key);
    _lastEncoded = encoded;
    _hasRead = true;
    if (encoded == null || encoded.isEmpty) return null;
    final decoded = jsonDecode(encoded);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Stored library state must be a JSON object');
    }
    return decoded;
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    if (!_hasRead) throw StateError('Read the library before saving');
    final encoded = jsonEncode(value);
    final database = await _openDatabase();
    final completed = Completer<void>();
    final transaction = database.transaction(
      _coordinationStore.toJS,
      'readwrite',
    );
    Object? failure;
    StackTrace? failureStack;
    var persisted = false;

    void finish(web.Event event) {
      if (event.type == 'error') event.preventDefault();
      if (completed.isCompleted) return;
      // localStorage is durable. A later coordination abort cannot undo
      // setItem and must not trigger a controller rollback.
      if (persisted) {
        completed.complete();
      } else {
        completed.completeError(
          failure ?? StateError('Library coordination failed'),
          failureStack,
        );
      }
    }

    transaction.addEventListener('complete', finish.toJS);
    transaction.addEventListener('abort', finish.toJS);
    transaction.addEventListener('error', finish.toJS);
    final request = transaction.objectStore(_coordinationStore).get(_key.toJS);
    request.addEventListener(
      'success',
      ((web.Event event) {
        // Compare and save synchronously while the request keeps the shared
        // readwrite transaction active. All new Web clients use this scope.
        try {
          if (web.window.localStorage.getItem(_key) != _lastEncoded) {
            throw const LocalStateConflict();
          }
          web.window.localStorage.setItem(_key, encoded);
          _lastEncoded = encoded;
          persisted = true;
        } catch (error, stack) {
          failure = error;
          failureStack = stack;
        }
      }).toJS,
    );
    await completed.future;
  }
}
