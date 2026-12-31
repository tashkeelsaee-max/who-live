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

  Widget provider(String label, Widget icon, Color background, Color foreground, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: background, foregroundColor: foreground, minimumSize: const Size.fromHeight(52)),
          onPressed: busy ? null : onTap,
          icon: icon,
          label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      );

  Widget feature(IconData icon, String label) => Column(children: [
        CircleAvatar(radius: 22, backgroundColor: Colors.white10, child: Icon(icon, color: pink)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        body: LiveBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
                  Center(
                    child: Container(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(34), boxShadow: const [BoxShadow(color: Color(0x883B82F6), blurRadius: 40)]),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(34),
                        child: Image.asset('assets/logo.png', width: 190, height: 190, semanticLabel: 'Who Live'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    feature(Icons.live_tv, 'Live'),
                    feature(Icons.chat_bubble, 'Chat'),
                    feature(Icons.videocam, 'Video call'),
                    feature(Icons.card_giftcard, 'Gifts'),
                  ]),
                  const SizedBox(height: 24),
                  provider('Continue with Google', const Text('G', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)), Colors.white, Colors.black87, () => oauth('google', 'Google')),
                  provider('Continue with TikTok', const Icon(Icons.music_note), Colors.black, Colors.white, () => oauth('tiktok', 'TikTok')),
                  provider('Continue with phone number', const Icon(Icons.phone_android), const Color(0xFF16A34A), Colors.white, phone),
                  CheckboxListTile(
                    value: adult,
                    onChanged: (v) => setState(() => adult = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('I am 18 or older (needed for a new account)'),
                  ),
                  if (useUsername) ...[
                    TextField(controller: username, decoration: const InputDecoration(labelText: 'Username', prefixIcon: Icon(Icons.person))),
                    const SizedBox(height: 8),
                    TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password (8+ characters)', prefixIcon: Icon(Icons.lock))),
                    const SizedBox(height: 12),
                    FilledButton.icon(onPressed: busy ? null : submit, icon: const Icon(Icons.login), label: Text(signup ? 'Create account' : 'Log in')),
                    TextButton(
                      onPressed: () => setState(() => signup = !signup),
                      child: Text(signup ? 'I already have an account' : 'Create a new account'),
                    ),
                  ] else
                    TextButton.icon(onPressed: () => setState(() => useUsername = true), icon: const Icon(Icons.person), label: const Text('Use username instead')),
                  if (busy) const Center(child: CircularProgressIndicator()),
                ]),
              ),
            ),
          ),
        ),
      );
}
