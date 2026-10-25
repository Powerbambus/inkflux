// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';

import '../library/helpers.dart';

void main() {
  testWidgets('export settings are saved', (tester) async {
    final store = await pumpApp(tester, storage: newStorage());
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PNG'));
    await tester.tap(find.text('Include the paper'));
    await tester.pumpAndSettle();
    expect(store.settings.export.format, ExportFormat.png);
    expect(store.settings.export.includePaper, isFalse);
  });
}
