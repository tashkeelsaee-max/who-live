import 'package:flutter/material.dart';
import 'api.dart';
import 'screens/auth.dart';
import 'screens/call.dart';
import 'screens/home.dart';

final navigator = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.restore();

  // Incoming call kisi bhi screen par aa sakti hai
  Api.events.where((e) => e['type'] == 'call_invite').listen((e) {
    final context = navigator.currentContext;
    if (context != null) showIncomingCall(context, e);
  });

  runApp(MaterialApp(
    title: 'Who Live',
    navigatorKey: navigator,
    debugShowCheckedModeBanner: false,
    builder: (context, child) => demo
        ? Banner(message: 'DEMO', location: BannerLocation.topEnd, child: child!)
        : child!,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF7C3AED), brightness: Brightness.dark),
    home: Api.token == null ? const AuthScreen() : const HomeScreen(),
  ));
}
