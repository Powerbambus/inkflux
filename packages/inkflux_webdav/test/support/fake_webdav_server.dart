// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A small in-memory WebDAV server that answers the way Nextcloud (SabreDAV)
/// does for the requests that [WebDavStorage] sends.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class _Node {
  _Node.folder(this.etag, this.modified) : bytes = null;
  _Node.file(this.bytes, this.etag, this.modified);

  Uint8List? bytes;
  String etag;
  DateTime modified;

  bool get isFolder => bytes == null;
}

class FakeWebDavServer {
  FakeWebDavServer._(this._server);

  static const user = 'alice';
  static const password = 'app-password';

  /// The path of the user's files on the server, with a sub-folder install
  /// in front, as many Nextcloud servers have.
  static const prefix = ['nextcloud', 'remote.php', 'dav', 'files', user];

  static Future<FakeWebDavServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeWebDavServer._(server);
    fake._nodes[''] = _Node.folder(fake._nextEtag(), fake._now());
    server.listen(fake._handle);
    return fake;
  }

  final HttpServer _server;
  final _nodes = <String, _Node>{};
  var _counter = 0;

  /// What `status.php` reports.
  bool maintenance = false;

  /// Requests that were received, as `METHOD path`.
  final log = <String>[];

  /// Answers the next requests with these statuses (and no effect).
  final _failures = <int>[];

  Uri get server => Uri.parse('http://127.0.0.1:${_server.port}/nextcloud');

  Uri get filesRoot => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: prefix,
  );

  void failNext(int status, {int times = 1}) =>
      _failures.addAll(List.filled(times, status));

  Future<void> stop() => _server.close(force: true);

  // --- changes "by another client" ----------------------------------------

  void externalWrite(String path, List<int> bytes) {
    // Another client creates the folders above a file, too.
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      final folder = parts.sublist(0, i).join('/');
      if (!_nodes.containsKey(folder)) {
        _nodes[folder] = _Node.folder(_nextEtag(), _now());
      }
    }
    _putFile(path, Uint8List.fromList(bytes));
  }

  void externalDelete(String path) {
    _nodes.remove(path);
    _touch(_parent(path));
  }

  bool exists(String path) => _nodes.containsKey(path);

  // --- internals ----------------------------------------------------------

  DateTime _now() => DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );

  String _nextEtag() => '${(++_counter).toRadixString(16)}abc';

  String _parent(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  /// A folder's ETag changes when anything below it changes.
  void _touch(String? folder) {
    var f = folder;
    while (f != null) {
      final n = _nodes[f];
      if (n != null) {
        n.etag = _nextEtag();
        n.modified = _now();
      }
      f = f.isEmpty ? null : _parent(f);
    }
  }

  void _putFile(String path, Uint8List bytes) {
    final old = _nodes[path];
    _nodes[path] = _Node.file(bytes, old?.etag ?? _nextEtag(), _now());
    _nodes[path]!.etag = _nextEtag();
    _touch(_parent(path));
  }

  Iterable<String> _children(String folder) => _nodes.keys.where(
    (k) => k.isNotEmpty && _parent(k) == folder && k != folder,
  );

  Future<void> _handle(HttpRequest req) async {
    final body = await req.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (b, chunk) => b..add(chunk),
    );
    final res = req.response;
    try {
      final segments = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
      log.add('${req.method} ${segments.join('/')}');
      if (_failures.isNotEmpty) {
        res.statusCode = _failures.removeAt(0);
        return;
      }
      if (segments.join('/') == 'nextcloud/status.php') {
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'installed': true,
            'maintenance': maintenance,
            'productname': 'Nextcloud',
            'version': '32.0.0.0',
          }),
        );
        return;
      }
      final expected = 'Basic ${base64.encode(utf8.encode('$user:$password'))}';
      if (req.headers.value('authorization') != expected) {
        res.statusCode = 401;
        return;
      }
      if (segments.length < prefix.length || !_startsWith(segments, prefix)) {
        res.statusCode = 404;
        return;
      }
      final path = segments.sublist(prefix.length).join('/');
      switch (req.method) {
        case 'PROPFIND':
          _propfind(req, res, path);
        case 'GET':
          _get(res, path);
        case 'PUT':
          _put(req, res, path, body.takeBytes());
        case 'MKCOL':
          _mkcol(res, path);
        case 'MOVE':
          _move(req, res, path);
        case 'DELETE':
          _delete(res, path);
        default:
          res.statusCode = 405;
      }
    } finally {
      await res.close();
    }
  }

  bool _startsWith(List<String> a, List<String> p) {
    for (var i = 0; i < p.length; i++) {
      if (a[i] != p[i]) return false;
    }
    return true;
  }

  String _href(String path, _Node n) {
    final segs = [...prefix, if (path.isNotEmpty) ...path.split('/')];
    final p = Uri(pathSegments: segs).path;
    return n.isFolder ? '$p/' : p;
  }

  String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;');

  String _responseXml(String path, _Node n) {
    final modified = HttpDate.format(n.modified);
    final etag = _xmlEscape('"${n.etag}"');
    if (n.isFolder) {
      return '<d:response><d:href>${_href(path, n)}</d:href>'
          '<d:propstat><d:prop><d:getlastmodified>$modified</d:getlastmodified>'
          '<d:resourcetype><d:collection/></d:resourcetype>'
          '<d:getetag>$etag</d:getetag></d:prop>'
          '<d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
          '<d:propstat><d:prop><d:getcontentlength/></d:prop>'
          '<d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>'
          '</d:response>';
    }
    return '<d:response><d:href>${_href(path, n)}</d:href>'
        '<d:propstat><d:prop><d:getlastmodified>$modified</d:getlastmodified>'
        '<d:getcontentlength>${n.bytes!.length}</d:getcontentlength>'
        '<d:resourcetype/><d:getetag>$etag</d:getetag></d:prop>'
        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>';
  }

  void _propfind(HttpRequest req, HttpResponse res, String path) {
    final node = _nodes[path];
    if (node == null) {
      res.statusCode = 404;
      return;
    }
    final depth = req.headers.value('depth') ?? 'infinity';
    final out = StringBuffer(
      '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
      'xmlns:oc="http://owncloud.org/ns">',
    )..write(_responseXml(path, node));
    if (depth == '1' && node.isFolder) {
      for (final c in _children(path)) {
        out.write(_responseXml(c, _nodes[c]!));
      }
    }
    out.write('</d:multistatus>');
    res.statusCode = 207;
    res.headers.contentType = ContentType(
      'application',
      'xml',
      charset: 'utf-8',
    );
    res.add(utf8.encode(out.toString()));
  }

  void _get(HttpResponse res, String path) {
    final node = _nodes[path];
    if (node == null) {
      res.statusCode = 404;
    } else if (node.isFolder) {
      res.statusCode = 501;
    } else {
      res.headers.set('OC-ETag', '"${node.etag}"');
      res.headers.set('ETag', '"${node.etag}-gzip"');
      res.add(node.bytes!);
    }
  }

  /// 0 = the parent is fine; otherwise the status to answer.
  int _parentStatus(String path) {
    final parent = _nodes[_parent(path)];
    if (parent == null || !parent.isFolder) return 409;
    return 0;
  }

  void _put(HttpRequest req, HttpResponse res, String path, Uint8List bytes) {
    final node = _nodes[path];
    final ifMatch = req.headers.value('if-match');
    final ifNoneMatch = req.headers.value('if-none-match');
    if (node != null && node.isFolder) {
      res.statusCode = 405;
      return;
    }
    if (ifMatch != null && (node == null || '"${node.etag}"' != ifMatch)) {
      res.statusCode = 412;
      return;
    }
    if (ifNoneMatch == '*' && node != null) {
      res.statusCode = 412;
      return;
    }
    final parent = _parentStatus(path);
    if (parent != 0) {
      res.statusCode = parent;
      return;
    }
    _putFile(path, bytes);
    res.statusCode = node == null ? 201 : 204;
    res.headers.set('OC-ETag', '"${_nodes[path]!.etag}"');
    res.headers.set('ETag', '"${_nodes[path]!.etag}"');
  }

  void _mkcol(HttpResponse res, String path) {
    if (_nodes.containsKey(path)) {
      res.statusCode = 405;
      return;
    }
    final parent = _parentStatus(path);
    if (parent != 0) {
      res.statusCode = parent;
      return;
    }
    _nodes[path] = _Node.folder(_nextEtag(), _now());
    _touch(_parent(path));
    res.statusCode = 201;
  }

  void _move(HttpRequest req, HttpResponse res, String from) {
    final node = _nodes[from];
    if (node == null) {
      res.statusCode = 404;
      return;
    }
    final dest = Uri.parse(req.headers.value('destination')!);
    final segs = dest.pathSegments.where((s) => s.isNotEmpty).toList();
    final to = segs.sublist(prefix.length).join('/');
    if (_nodes.containsKey(to)) {
      res.statusCode = req.headers.value('overwrite') == 'F' ? 412 : 403;
      return;
    }
    final parent = _parentStatus(to);
    if (parent != 0) {
      res.statusCode = parent;
      return;
    }
    final moving = _nodes.keys
        .where((k) => k == from || k.startsWith('$from/'))
        .toList();
    for (final k in moving) {
      _nodes[to + k.substring(from.length)] = _nodes.remove(k)!;
    }
    _touch(_parent(from));
    _touch(_parent(to));
    res.statusCode = 201;
  }

  void _delete(HttpResponse res, String path) {
    if (!_nodes.containsKey(path)) {
      res.statusCode = 404;
      return;
    }
    _nodes.removeWhere((k, _) => k == path || k.startsWith('$path/'));
    _touch(_parent(path));
    res.statusCode = 204;
  }
}
