// Basic Flutter widget test for KV4P-HT

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/main.dart';

void main() {
  testWidgets('App loads and shows connection screen', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(
      const ProviderScope(
        child: KV4PHtApp(),
      ),
    );

    // Verify the app loads (connection screen should show)
    expect(find.text('Connect to KV4P-HT'), findsOneWidget);
  });
}
