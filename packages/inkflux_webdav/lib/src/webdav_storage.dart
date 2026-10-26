// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'multistatus.dart';

/// A [NoteStorage] on a WebDAV server, written for Nextcloud.
///
/// - Version tokens are ETags. A write that replaces a file sends
///   `If-Match`, a create sends `If-None-Match: *`; the server decides
///   atomically, and a refusal (412) is turned into `StorageConflict` or
///   `AlreadyExists`.
/// - A write is one `PUT`, which Nextcloud applies atomically.
/// - Network failures (no connection, timeout, TLS) are `Offline`; 401 and
///   403 are `PermissionDenied`; 507 and 413 are `NoSpace`; everything else
///   unexpected (5xx, 429, locked, redirects) is `Unavailable`.
/// - The server cannot push changes: [watch] is unsupported.
/// - Several interface rules ("a folder is `InvalidPath` for `read`") need a
///   look at what is at a path first. Those calls make an extra request and
///   are therefore not atomic against other clients; the write calls that
///   matter for data safety (`write`, `move`) are not affected.
class WebDavStorage implements NoteStorage {
  /// [root] is the URL of the folder that is the root of this storage, for
  /// example `https://cloud.example/remote.php/dav/files/alice/InkFlux`.
  /// [anchor] is the part of [root] that the server creates itself (the
  /// user's files); [ensureRoot] creates the folders below it.
  WebDavStorage({
    required Uri root,
    required String username,
    required String appPassword,
    Uri? anchor,
    HttpClient? client,
    this.timeout = const Duration(seconds: 30),
    bool supportsServerTrash = true,
  }) : _rootSegments = _segmentsOf(root),
       _anchorSegments = anchor == null
           ? _segmentsOf(root)
           : _segmentsOf(anchor),
       _root = root,
       _authorization =
           'Basic ${base64.encode(utf8.encode('$username:$appPassword'))}',
       _client = client ?? (HttpClient()..userAgent = 'InkFlux'),
       capabilities = StorageCapabilities(
         isRemote: true,
         supportsWatch: false,
         supportsVersionTokens: true,
         supportsServerTrash: supportsServerTrash,
         // Nextcloud propagates ETag changes up to the root of the user.
         folderTokensCoverSubtree: true,
       );

  /// A storage for the files of a Nextcloud user. [server] is the address
  /// of the installation (`https://cloud.example`, or with a sub-folder
  /// `https://example.org/nextcloud`); [baseFolder] is the folder on the
  /// server that is the root of the storage (the root of the user's files for
  /// the whole-Nextcloud mode).
  factory WebDavStorage.nextcloud({
    required Uri server,
    required String username,
    required String appPassword,
    StoragePath baseFolder = StoragePath.root,
    HttpClient? client,
    Duration timeout = const Duration(seconds: 30),
  }) {
    final base = [
      for (final s in server.pathSegments)
        if (s.isNotEmpty) s,
      'remote.php',
      'dav',
      'files',
      username,
    ];
    return WebDavStorage(
      root: server.replace(pathSegments: [...base, ...baseFolder.segments]),
      anchor: server.replace(pathSegments: base),
      username: username,
      appPassword: appPassword,
      client: client,
      timeout: timeout,
    );
  }

  static List<String> _segmentsOf(Uri u) => [
    for (final s in u.pathSegments)
      if (s.isNotEmpty) s,
  ];

  final Uri _root;
  final List<String> _rootSegments;
  final List<String> _anchorSegments;
  final String _authorization;
  final HttpClient _client;
  final Duration timeout;

  @override
  final StorageCapabilities capabilities;

  // --- requests -----------------------------------------------------------

  Uri _url(StoragePath path) =>
      _root.replace(pathSegments: [..._rootSegments, ...path.segments]);

  Future<_Response> _send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    Uint8List? body,
  }) async {
    try {
      final request = await _client.openUrl(method, url).timeout(timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, _authorization);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        bytes.add(chunk);
      }
      return _Response(
        response.statusCode,
        response.headers,
        bytes.takeBytes(),
      );
    } on SocketException catch (e) {
      throw Offline(e.message);
    } on TlsException catch (e) {
      throw Offline('secure connection failed: ${e.message}');
    } on HttpException catch (e) {
      throw Offline(e.message);
    } on TimeoutException {
      throw const Offline('the server did not answer in time');
    }
  }

  static const _propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:resourcetype/><d:getcontentlength/>'
      '<d:getlastmodified/><d:getetag/>'
      '</d:prop></d:propfind>';

  Future<_Response> _propfind(StoragePath path, int depth) => _send(
    'PROPFIND',
    _url(path),
    headers: {'Depth': '$depth', 'Content-Type': 'application/xml'},
    body: Uint8List.fromList(utf8.encode(_propfindBody)),
  );

  /// The failure for an answer that the calling method has no special rule
  /// for.
  StorageException _failure(_Response r, StoragePath path) {
    final p = path.value;
    return switch (r.status) {
      401 || 403 => PermissionDenied(p, 'the server refused (${r.status})'),
      404 => NotFound(p),
      413 ||
      507 => const NoSpace('the server has no space or refuses the size'),
      423 => Unavailable('the file is locked on the server'),
      _ => Unavailable('unexpected answer ${r.status}'),
    };
  }

  StorageEntry _entry(DavResource r, StoragePath path) {
    final kind = r.isCollection
        ? EntryKind.folder
        : EntryKind.ofFileName(path.name);
    final modified =
        r.modified ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return StorageEntry(
      path: path,
      kind: kind,
      size: r.size,
      modified: modified,
      version: VersionToken(
        r.etag ?? 'x:${r.size}:${modified.millisecondsSinceEpoch}',
      ),
    );
  }

  /// The path below the root of this storage, or null if [segments] is not
  /// inside it or is not a valid path.
  StoragePath? _relative(List<String> segments) {
    if (segments.length < _rootSegments.length) return null;
    for (var i = 0; i < _rootSegments.length; i++) {
      if (segments[i] != _rootSegments[i]) return null;
    }
    try {
      return StoragePath.parse(
        segments.sublist(_rootSegments.length).join('/'),
      );
    } on InvalidPath {
      return null;
    }
  }

  List<DavResource> _parse(_Response r) {
    try {
      return parseMultiStatus(utf8.decode(r.body));
    } on FormatException catch (e) {
      throw Unavailable('the server sent an unreadable answer: ${e.message}');
    }
  }

  /// Why something below a missing or wrong parent failed: `InvalidPath` if
  /// the nearest existing ancestor of [path] is a file, otherwise `NotFound`.
  Future<StorageException> _parentProblem(StoragePath path) async {
    var ancestor = path.parent;
    while (ancestor != null) {
      final e = await stat(ancestor);
      if (e != null) {
        return e.isFolder
            ? NotFound(path.value, 'the parent folder does not exist')
            : InvalidPath(path.value, 'a parent is a file');
      }
      ancestor = ancestor.parent;
    }
    return NotFound(path.value, 'the parent folder does not exist');
  }

  // --- NoteStorage --------------------------------------------------------

  @override
  Future<List<StorageEntry>> list(StoragePath folder) async {
    final r = await _propfind(folder, 1);
    if (r.status == 404) throw NotFound(folder.value);
    if (r.status != 207) throw _failure(r, folder);
    final entries = <StorageEntry>[];
    var selfIsFolder = false;
    for (final res in _parse(r)) {
      final path = _relative(res.segments);
      if (path == null) continue;
      if (path == folder) {
        selfIsFolder = res.isCollection;
      } else if (path.parent == folder) {
        entries.add(_entry(res, path));
      }
    }
    if (!selfIsFolder) throw InvalidPath(folder.value, 'not a folder');
    return entries;
  }

  @override
  Future<StorageEntry?> stat(StoragePath path) async {
    final r = await _propfind(path, 0);
    if (r.status == 404) return null;
    if (r.status != 207) throw _failure(r, path);
    for (final res in _parse(r)) {
      if (_relative(res.segments) == path) return _entry(res, path);
    }
    return null;
  }

  @override
  Future<StorageRead> read(StoragePath path) async {
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    final r = await _send('GET', _url(path));
    switch (r.status) {
      case 200:
        if (r.headers.contentType?.mimeType == 'httpd/unix-directory') {
          throw InvalidPath(path.value, 'a folder');
        }
        final token = r.etag ?? (await stat(path))?.version.value;
        if (token == null) throw NotFound(path.value);
        return StorageRead(r.body, VersionToken(token));
      case 405 || 501:
        throw InvalidPath(path.value, 'a folder');
      default:
        throw _failure(r, path);
    }
  }

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) async {
    if (expected != null && overwrite) {
      throw ArgumentError('expected and overwrite exclude each other');
    }
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    final r = await _send(
      'PUT',
      _url(path),
      headers: {
        if (expected != null) 'If-Match': '"${expected.value}"',
        if (expected == null && !overwrite) 'If-None-Match': '*',
      },
      body: bytes,
    );
    if (r.status == 200 || r.status == 201 || r.status == 204) {
      final token = r.etag ?? (await stat(path))?.version.value;
      if (token == null) throw const Unavailable('the file vanished');
      return VersionToken(token);
    }
    switch (r.status) {
      case 412:
        if (expected != null) {
          throw StorageConflict(
            path.value,
            expected: expected,
            actual: (await stat(path))?.version,
          );
        }
        throw AlreadyExists(path.value);
      case 405:
        throw AlreadyExists(path.value, 'a folder is there');
      case 409:
        throw await _parentProblem(path);
      default:
        throw _failure(r, path);
    }
  }

  @override
  Future<void> createFolder(StoragePath path, {String? origin}) async {
    if (path.isRoot) throw AlreadyExists(path.value);
    final r = await _send('MKCOL', _url(path));
    switch (r.status) {
      case 200 || 201:
        return;
      case 405:
        if (await stat(path) != null) throw AlreadyExists(path.value);
        throw await _parentProblem(path);
      case 409:
        throw await _parentProblem(path);
      default:
        throw _failure(r, path);
    }
  }

  @override
  Future<void> move(StoragePath from, StoragePath to, {String? origin}) async {
    if (from.isRoot || to.isRoot) {
      throw InvalidPath(from.value, 'the root cannot be moved');
    }
    if (from == to) {
      if (await stat(from) == null) throw NotFound(from.value);
      throw AlreadyExists(to.value);
    }
    if (to.isWithin(from)) {
      throw InvalidPath(to.value, 'a folder cannot move into itself');
    }
    final r = await _send(
      'MOVE',
      _url(from),
      headers: {'Destination': _url(to).toString(), 'Overwrite': 'F'},
    );
    switch (r.status) {
      case 200 || 201 || 204:
        return;
      case 404:
        throw NotFound(from.value);
      case 412:
        throw AlreadyExists(to.value);
      case 409:
        throw await _parentProblem(to);
      default:
        throw _failure(r, from);
    }
  }

  @override
  Future<void> deleteFile(StoragePath path, {String? origin}) async {
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    final e = await stat(path);
    if (e == null) throw NotFound(path.value);
    if (e.isFolder) throw InvalidPath(path.value, 'a folder');
    await _delete(path);
  }

  @override
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  }) async {
    if (path.isRoot) {
      throw InvalidPath(path.value, 'the root cannot be deleted');
    }
    final e = await stat(path);
    if (e == null) throw NotFound(path.value);
    if (!e.isFolder) throw InvalidPath(path.value, 'a file');
    if (!recursive && (await list(path)).isNotEmpty) {
      throw FolderNotEmpty(path.value);
    }
    await _delete(path);
  }

  Future<void> _delete(StoragePath path) async {
    final r = await _send('DELETE', _url(path));
    if (r.status == 200 || r.status == 204) return;
    throw _failure(r, path);
  }

  @override
  Stream<StorageChange> watch(StoragePath folder) => throw UnsupportedError(
    'a WebDAV server cannot push changes; sync by asking',
  );

  @override
  Future<void> close() async => _client.close();

  // --- beyond the interface ----------------------------------------------

  /// Creates the root folder and the folders above it that are below the
  /// anchor (see the constructor). Folders that exist are left alone.
  Future<void> ensureRoot() async {
    for (var n = _anchorSegments.length + 1; n <= _rootSegments.length; n++) {
      final url = _root.replace(pathSegments: _rootSegments.sublist(0, n));
      final r = await _send('MKCOL', url);
      // 405: it exists.
      if (r.status != 201 && r.status != 405) {
        throw _failure(r, StoragePath.root);
      }
    }
  }
}

class _Response {
  _Response(this.status, this.headers, this.body);

  final int status;
  final HttpHeaders headers;
  final Uint8List body;

  /// The ETag of the answer, normalized. Nextcloud sends `OC-ETag` with the
  /// value that its PROPFIND answers use.
  String? get etag {
    final raw =
        headers.value('oc-etag') ?? headers.value(HttpHeaders.etagHeader);
    return raw == null ? null : normalizeEtag(raw);
  }
}
