// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:inkflux_webdav/src/multistatus.dart';
import 'package:test/test.dart';

// An answer in the shape Nextcloud sends: prefixed names, extra namespaces,
// absolute and encoded hrefs, a 404 propstat for the size of a folder.
const _nextcloud = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns"
    xmlns:oc="http://owncloud.org/ns" xmlns:nc="http://nextcloud.org/ns">
  <d:response>
    <d:href>/nextcloud/remote.php/dav/files/alice/InkFlux/</d:href>
    <d:propstat>
      <d:prop>
        <d:getlastmodified>Mon, 26 Oct 2026 10:00:00 GMT</d:getlastmodified>
        <d:resourcetype><d:collection/></d:resourcetype>
        <d:getetag>&quot;6540abc12&quot;</d:getetag>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop><d:getcontentlength/></d:prop>
      <d:status>HTTP/1.1 404 Not Found</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/nextcloud/remote.php/dav/files/alice/InkFlux/%C3%9Cbung%20%231.onf</d:href>
    <d:propstat>
      <d:prop>
        <d:getlastmodified>Mon, 26 Oct 2026 10:05:30 GMT</d:getlastmodified>
        <d:getcontentlength>2048</d:getcontentlength>
        <d:resourcetype/>
        <d:getetag>&quot;ab12cd&quot;</d:getetag>
        <oc:fileid>42</oc:fileid>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''';

void main() {
  test('reads a Nextcloud answer', () {
    final list = parseMultiStatus(_nextcloud);
    expect(list, hasLength(2));

    final folder = list[0];
    expect(folder.isCollection, isTrue);
    expect(folder.size, 0);
    expect(folder.etag, '6540abc12');
    expect(folder.segments, [
      'nextcloud',
      'remote.php',
      'dav',
      'files',
      'alice',
      'InkFlux',
    ]);

    final file = list[1];
    expect(file.isCollection, isFalse);
    expect(file.size, 2048);
    expect(file.etag, 'ab12cd');
    expect(file.segments.last, 'Übung #1.onf');
    expect(file.modified, DateTime.utc(2026, 10, 26, 10, 5, 30));
  });

  test('missing properties are null or zero', () {
    final list = parseMultiStatus(
      '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/a</d:href>'
      '</d:response></d:multistatus>',
    );
    expect(list.single.etag, isNull);
    expect(list.single.modified, isNull);
    expect(list.single.size, 0);
  });

  test('a document that is not a multistatus is a FormatException', () {
    expect(() => parseMultiStatus('<html/>'), throwsFormatException);
    expect(() => parseMultiStatus('no xml'), throwsFormatException);
  });

  test('etags are normalized', () {
    expect(normalizeEtag('"abc"'), 'abc');
    expect(normalizeEtag('W/"abc"'), 'abc');
    expect(normalizeEtag('"abc-gzip"'), 'abc');
    expect(normalizeEtag('abc'), 'abc');
  });
}
