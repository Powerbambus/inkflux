// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The result of [checkNextcloud].
enum ConnectionStatus {
  /// A Nextcloud server answered and accepted the user and password.
  ok,

  /// No answer (no network, wrong address, timeout, TLS error, maintenance).
  unreachable,

  /// A Nextcloud server answered but refused the user or password.
  unauthorized,

  /// Something answered, but it is not a Nextcloud server.
  notNextcloud,
}

/// Checks that [server] is a Nextcloud installation and that [username] and
/// [appPassword] open the files of that user.
///
/// First `status.php` (public; it tells that this is Nextcloud and whether it
/// is in maintenance), then a `PROPFIND` on the user's files with the
/// credentials. The password is only sent to [server], and only after
/// `status.php` identified it as Nextcloud.
Future<ConnectionStatus> checkNextcloud({
  required Uri server,
  required String username,
  required String appPassword,
  HttpClient? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final http = client ?? (HttpClient()..userAgent = 'InkFlux');
  try {
    final base = [
      for (final s in server.pathSegments)
        if (s.isNotEmpty) s,
    ];

    final status = await _request(
      http,
      'GET',
      server.replace(pathSegments: [...base, 'status.php']),
      timeout,
    );
    if (status.code != 200) return ConnectionStatus.notNextcloud;
    try {
      final json = jsonDecode(status.body);
      if (json is! Map<String, Object?> ||
          json['installed'] != true ||
          json['productname'] == null) {
        return ConnectionStatus.notNextcloud;
      }
      if (json['maintenance'] == true) return ConnectionStatus.unreachable;
    } on FormatException {
      return ConnectionStatus.notNextcloud;
    }

    final auth =
        'Basic ${base64.encode(utf8.encode('$username:$appPassword'))}';
    final files = await _request(
      http,
      'PROPFIND',
      server.replace(
        pathSegments: [...base, 'remote.php', 'dav', 'files', username],
      ),
      timeout,
      headers: {'Authorization': auth, 'Depth': '0'},
    );
    return switch (files.code) {
      207 => ConnectionStatus.ok,
      401 || 403 || 404 => ConnectionStatus.unauthorized,
      _ => ConnectionStatus.notNextcloud,
    };
  } on SocketException {
    return ConnectionStatus.unreachable;
  } on TlsException {
    return ConnectionStatus.unreachable;
  } on HttpException {
    return ConnectionStatus.unreachable;
  } on TimeoutException {
    return ConnectionStatus.unreachable;
  } finally {
    if (client == null) http.close();
  }
}

Future<({int code, String body})> _request(
  HttpClient client,
  String method,
  Uri url,
  Duration timeout, {
  Map<String, String> headers = const {},
}) async {
  final request = await client.openUrl(method, url).timeout(timeout);
  request.followRedirects = false;
  headers.forEach(request.headers.set);
  final response = await request.close().timeout(timeout);
  final body = await response.transform(utf8.decoder).join().timeout(timeout);
  return (code: response.statusCode, body: body);
}
