import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'home.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final username = TextEditingController();
  final password = TextEditingController();
  final age = TextEditingController();
  bool signup = false;

  Future<void> submit() => attempt(context, () async {
        await Api.login(signup ? '/signup' : '/login', {
          'username': username.text,
          'password': password.text,
          if (signup) 'age': int.tryParse(age.text) ?? 0,
        });
        if (!mounted) return;
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeScreen()));
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(32), children: [
            Text('Who Live', textAlign: TextAlign.center, style: Theme.of(context).textTheme.displaySmall),
            const SizedBox(height: 32),
            TextField(controller: username, decoration: const InputDecoration(labelText: 'Username')),
            TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
            if (signup)
              TextField(controller: age, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Umar (18+)')),
            const SizedBox(height: 24),
            FilledButton(onPressed: submit, child: Text(signup ? 'Account banayein' : 'Login')),
            TextButton(
              onPressed: () => setState(() => signup = !signup),
              child: Text(signup ? 'Account hai? Login' : 'Naya account'),
            ),
          ]),
        ),
      );
}
