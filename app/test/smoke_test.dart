// Walks through the app in demo mode, fails on any error or layout overflow,
// and saves a picture of each screen (flutter test --update-goldens).
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:who_live/main.dart' as app;

Future<void> loadFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final font in {'Roboto': 'Roboto-Regular.ttf', 'MaterialIcons': 'MaterialIcons-Regular.otf'}.entries) {
    final loader = FontLoader(font.key)
      ..addFont(File('$dir/${font.value}').readAsBytes().then((b) => ByteData.view(b.buffer)));
    await loader.load();
  }
}

void main() {
  testWidgets('every main screen opens', timeout: const Timeout(Duration(minutes: 3)), (tester) async {
    print('loading fonts');
    await tester.runAsync(loadFonts);
    print('starting app');
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;

    // Animations never stop on some screens, so wait a fixed time
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) async {
      // ignore: avoid_print
      print('screen: $name');
      // give real file reading and image decoding a moment
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await settle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await settle();
      await tester.tap(finder);
      await settle();
    }

    await app.main();
    print('app started');
    await settle();
    await shot('1_login');

    await tap(find.text('Use username instead'));
    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'tester');
    await tap(find.text('Log in'));
    await shot('2_home');

    await tap(find.text('Sara is chatting'));
    await shot('3_live');
    await tap(find.byIcon(Icons.card_giftcard));
    await shot('4_gifts');
    await tap(find.text('Surprise Box'));
    await shot('5_gift_sent');
    await tester.pump(const Duration(seconds: 6));
    await tap(find.byIcon(Icons.close));

    await tap(find.text('Chats'));
    await shot('6_chats');
    await tap(find.byIcon(Icons.search));
    await tester.enterText(find.byType(TextField), '20481234');
    await tap(find.text('Search'));
    await shot('7_profile_by_uid');
    await tap(find.text('Message'));
    await tester.enterText(find.byType(TextField), 'Hello');
    await tap(find.byIcon(Icons.send));
    await shot('8_private_chat');
    await tester.pageBack();
    await settle();

    await tap(find.text('Wallet'));
    await shot('9_wallet');
    await tap(find.text('Profile'));
    await shot('10_my_profile');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    tester.view.reset();
  });
}
