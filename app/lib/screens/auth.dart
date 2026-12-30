import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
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
  bool adult = false, useUsername = false, signup = false, busy = false;

  void enter() {
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const HomeScreen()), (_) => false);
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, action);
    if (mounted) setState(() => busy = false);
  }

  /// Google and TikTok: sign in in the browser, then type the code shown there
  Future<void> oauth(String provider, String label) => run(() async {
        final data = await Api.post('/auth/oauth/start', {'provider': provider, 'adult': adult});
        if (!mounted) return;
        final code = TextEditingController();
        final done = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('Continue with $label'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('1. Open the sign-in page\n2. Sign in\n3. Type the 6-digit code shown there'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open sign-in page'),
                onPressed: () {
                  if (demo) {
                    code.text = '123456';
                  } else {
                    launchUrl(Uri.parse(data['url']), mode: LaunchMode.externalApplication);
                  }
                },
              ),
              TextField(controller: code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Code')),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: () async {
                  try {
                    await Api.login('/auth/oauth/finish', {'ticket': data['ticket'], 'code': code.text});
                    if (c.mounted) Navigator.pop(c, true);
                  } catch (e) {
                    if (c.mounted) toast(c, e);
                  }
                },
                child: const Text('Sign in'),
              ),
            ],
          ),
        );
        if (done == true) enter();
      });

  Future<void> phone() async {
    final number = TextEditingController(text: '+92'), code = TextEditingController();
    var sent = false;
    final done = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: const Text('Phone number'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: number, enabled: !sent, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Number with country code')),
            if (sent)
              TextField(controller: code, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: demo ? 'SMS code (demo: any)' : 'SMS code')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                try {
                  if (!sent) {
                    await Api.post('/auth/phone/start', {'phone': number.text});
                    setDialog(() => sent = true);
                  } else {
                    await Api.login('/auth/phone/verify', {'phone': number.text, 'code': code.text, 'adult': adult});
                    if (c.mounted) Navigator.pop(c, true);
                  }
                } catch (e) {
                  if (c.mounted) toast(c, e);
                }
              },
              child: Text(sent ? 'Verify' : 'Send code'),
            ),
          ],
        ),
      ),
    );
    if (done == true) enter();
  }

  Future<void> submit() => run(() async {
        await Api.login(signup ? '/signup' : '/login', {
          'username': username.text,
          'password': password.text,
          'adult': adult,
        });
        enter();
      });

  Widget provider(String label, IconData icon, Color background, Color foreground, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: background, foregroundColor: foreground, minimumSize: const Size.fromHeight(50)),
          onPressed: busy ? null : onTap,
          icon: Icon(icon),
          label: Text(label),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(32), children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(32),
                  child: Image.asset('assets/logo.png', width: 220, height: 220, semanticLabel: 'Who Live'),
                ),
              ),
              const SizedBox(height: 32),
              provider('Continue with Google', Icons.g_mobiledata, Colors.white, Colors.black, () => oauth('google', 'Google')),
              provider('Continue with TikTok', Icons.music_note, Colors.black, Colors.white, () => oauth('tiktok', 'TikTok')),
              provider('Continue with phone number', Icons.phone, const Color(0xFF16A34A), Colors.white, phone),
              CheckboxListTile(
                value: adult,
                onChanged: (v) => setState(() => adult = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('I am 18 or older (needed for a new account)'),
              ),
              if (useUsername) ...[
                TextField(controller: username, decoration: const InputDecoration(labelText: 'Username')),
                TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password (8+ characters)')),
                const SizedBox(height: 12),
                FilledButton(onPressed: busy ? null : submit, child: Text(signup ? 'Create account' : 'Log in')),
                TextButton(
                  onPressed: () => setState(() => signup = !signup),
                  child: Text(signup ? 'I already have an account' : 'Create a new account'),
                ),
              ] else
                TextButton(onPressed: () => setState(() => useUsername = true), child: const Text('Use username instead')),
              if (busy) const Center(child: CircularProgressIndicator()),
            ]),
          ),
        ),
      );
}
