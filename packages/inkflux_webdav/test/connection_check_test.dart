// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:inkflux_webdav/inkflux_webdav.dart';
import 'package:test/test.dart';

import 'support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer fake;

  setUp(() async => fake = await FakeWebDavServer.start());
  tearDown(() => fake.stop());

  Future<ConnectionStatus> check({
    String user = FakeWebDavServer.user,
    String password = FakeWebDavServer.password,
    Uri? server,
  }) => checkNextcloud(
    server: server ?? fake.server,
    username: user,
    appPassword: password,
    timeout: const Duration(seconds: 2),
  );

  test('a Nextcloud server with the right password is ok', () async {
    expect(await check(), ConnectionStatus.ok);
  });

  test('a wrong password is unauthorized', () async {
    expect(await check(password: 'nope'), ConnectionStatus.unauthorized);
  });

  test('the password is not sent before the server is identified', () async {
    // Another path of the same server is not Nextcloud (404 for status.php).
    final other = fake.server.replace(path: '/other');
    expect(await check(server: other), ConnectionStatus.notNextcloud);
    expect(fake.log.where((l) => l.startsWith('PROPFIND')), isEmpty);
  });

  test('a server in maintenance is unreachable', () async {
    fake.maintenance = true;
    expect(await check(), ConnectionStatus.unreachable);
  });

  test('a closed port is unreachable', () async {
    final url = fake.server;
    await fake.stop();
    expect(await check(server: url), ConnectionStatus.unreachable);
    fake = await FakeWebDavServer.start();
  });

  test('something that is not Nextcloud', () async {
    final plain = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => plain.close(force: true));
    plain.listen((r) {
      r.response
        ..write('<html>hello</html>')
        ..close();
    });
    expect(
      await check(server: Uri.parse('http://127.0.0.1:${plain.port}')),
      ConnectionStatus.notNextcloud,
    );
  });
}
