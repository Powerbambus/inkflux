// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:isolate';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'sync_client.dart';
import 'sync_host.dart';

/// A connection to a [SyncHost] that runs in a background isolate. Spawn it
/// with an entry function that calls [runSyncHostInIsolate].
class IsolateConnection implements HostConnection {
  IsolateConnection._(this._isolate, this._toHost, this._fromHost);

  final Isolate _isolate;
  final SendPort _toHost;
  final ReceivePort _fromHost;
  final _events = StreamController<Map<String, Object?>>.broadcast();
  final _pending = <int, Completer<Map<String, Object?>>>{};
  var _nextId = 0;
  var _closed = false;

  /// Starts an isolate that runs [entry] with `[SendPort, config]`. The entry
  /// must call [runSyncHostInIsolate]. [config] must be plain data.
  static Future<IsolateConnection> spawn(
    void Function(List<Object?> start) entry,
    Map<String, Object?> config,
  ) async {
    final fromHost = ReceivePort();
    final errors = ReceivePort();
    final isolate = await Isolate.spawn(
      entry,
      <Object?>[fromHost.sendPort, config],
      onError: errors.sendPort,
      onExit: errors.sendPort,
      errorsAreFatal: true,
    );
    final ready = Completer<SendPort>();
    late final IsolateConnection connection;
    fromHost.listen((message) {
      if (!ready.isCompleted) {
        ready.complete(message as SendPort);
        return;
      }
      connection._onMessage(message as List<Object?>);
    });
    final toHost = await ready.future;
    connection = IsolateConnection._(isolate, toHost, fromHost);
    // The isolate ended or crashed: nothing waits for it any more.
    errors.listen((message) {
      connection._failAll(
        message is List<Object?>
            ? '${message.first}'
            : 'the sync isolate ended',
      );
      errors.close();
    });
    return connection;
  }

  void _onMessage(List<Object?> m) {
    switch (m[0]) {
      case 'event':
        if (!_events.isClosed) {
          _events.add((m[1]! as Map<Object?, Object?>).cast<String, Object?>());
        }
      case 'ok':
        _pending
            .remove(m[1])
            ?.complete(
              (m[2]! as Map<Object?, Object?>).cast<String, Object?>(),
            );
      case 'storage':
        _pending
            .remove(m[1])
            ?.completeError(
              StorageException.fromWire(m[2]! as Map<Object?, Object?>),
            );
      case 'crash':
        _pending.remove(m[1])?.completeError(SyncHostError('${m[2]}'));
    }
  }

  void _failAll(String why) {
    _closed = true;
    for (final c in _pending.values) {
      c.completeError(SyncHostError(why));
    }
    _pending.clear();
  }

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Future<Map<String, Object?>> call(
    String command, [
    Map<String, Object?> args = const {},
  ]) {
    if (_closed) {
      return Future.error(const SyncHostError('the sync isolate is gone'));
    }
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _toHost.send(<Object?>[id, command, args]);
    return completer.future;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    try {
      await call('shutdown').timeout(const Duration(seconds: 3));
    } on Object {
      // Kill it anyway.
    }
    _closed = true;
    _isolate.kill(priority: Isolate.immediate);
    _fromHost.close();
    await _events.close();
  }
}

/// The body of the entry function of a host isolate. [start] is what the entry
/// received: `[SendPort, config]`. [create] makes the host from the config and
/// the function that sends events; [dispose] is called at the end, to close the
/// storages.
void runSyncHostInIsolate(
  List<Object?> start,
  SyncHost Function(
    Map<String, Object?> config,
    void Function(Map<String, Object?> event) emit,
  )
  create, {
  Future<void> Function()? dispose,
}) {
  final toMain = start[0]! as SendPort;
  final config = (start[1]! as Map<Object?, Object?>).cast<String, Object?>();
  final port = ReceivePort();
  final host = create(
    config,
    (event) => toMain.send(<Object?>['event', event]),
  );
  toMain.send(port.sendPort);
  port.listen((message) async {
    final m = message as List<Object?>;
    final id = m[0]! as int;
    final command = m[1]! as String;
    if (command == 'shutdown') {
      await host.dispose();
      await dispose?.call();
      toMain.send(<Object?>['ok', id, const <String, Object?>{}]);
      port.close();
      return;
    }
    try {
      final answer = await host.handle(
        command,
        (m[2]! as Map<Object?, Object?>).cast<String, Object?>(),
      );
      toMain.send(<Object?>['ok', id, answer]);
    } on StorageException catch (e) {
      toMain.send(<Object?>['storage', id, e.toWire()]);
    } on Object catch (e, stack) {
      toMain.send(<Object?>['crash', id, '$e\n$stack']);
    }
  });
}
