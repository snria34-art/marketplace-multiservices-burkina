import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/widgets/secure_screen.dart';

const _channel = MethodChannel('marketplace/secure_screen');

void main() {
  testWidgets('active le mode sécurisé à l’affichage et le coupe à la sortie', (tester) async {
    final calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (call) async {
        calls.add(call.arguments as bool);
        return null;
      },
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(const SecureScreen(child: SizedBox(width: 10, height: 10)));
      expect(calls, [true]);

      await tester.pumpWidget(const SizedBox());
      expect(calls, [true, false]);
    } finally {
      // Remise à zéro dans le corps du test : Flutter vérifie ces variables avant les addTearDown.
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    }
  });
}
