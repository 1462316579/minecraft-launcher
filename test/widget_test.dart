// Basic smoke tests for the launcher shell.
//
// The Rust bridge is initialized asynchronously and depends on platform
// channels, so these tests only assert on widgets that are always present
// instead of on runtime status text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_app/main.dart';

void main() {
  testWidgets('Launcher shell builds successfully',
      (WidgetTester tester) async {
    await tester.pumpWidget(const McLauncherApp());

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'Minecraft Launcher');
    expect(app.debugShowCheckedModeBanner, isFalse);
    expect(find.byType(Scaffold), findsOneWidget);
  });
}
