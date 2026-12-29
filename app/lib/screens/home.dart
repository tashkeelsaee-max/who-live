import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'auth.dart';
import 'call.dart';
import 'live.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;
  List rooms = [], users = [];
  Map me = {};

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() => attempt(context, () async {
        final r = await Api.get('/rooms');
        final u = await Api.get('/users');
        final m = await Api.get('/me');
        if (mounted) setState(() { rooms = r; users = u; me = m; });
      });

  Future<void> open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    refresh();
  }

  Future<void> withdraw() async {
    final amount = TextEditingController(), account = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Withdraw'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Diamonds (min 1000)')),
          TextField(controller: account, decoration: const InputDecoration(labelText: 'Account number')),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bhejein'))],
      ),
    );
    if (ok != true || !mounted) return;
    await attempt(context, () async {
      await Api.post('/wallet/withdraw', {'diamonds': int.tryParse(amount.text) ?? 0, 'account': account.text});
      if (mounted) toast(context, 'Request chali gayi');
    });
    refresh();
  }

  Widget liveList() => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        if (rooms.isEmpty) const ListTile(title: Text('Abhi koi live nahi. Neeche khinch kar refresh karein.')),
        for (final r in rooms)
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.videocam)),
            title: Text(r['title']),
            subtitle: Text('${r['host']['username']} • ${r['viewers']} dekh rahe'),
            onTap: () => open(LiveScreen(roomId: r['id'])),
          ),
      ]);

  Widget peopleList() => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        for (final u in users)
          ListTile(
            leading: Icon(Icons.circle, size: 12, color: u['online'] ? Colors.green : Colors.grey),
            title: Text(u['username']),
            subtitle: Text('${u['callRate']} coins / minute'),
            trailing: IconButton(
              icon: const Icon(Icons.video_call),
              onPressed: u['online']
                  ? () => open(CallScreen.outgoing(userId: u['id'], name: u['username']))
                  : null,
            ),
          ),
      ]);

  Widget wallet() => ListView(padding: const EdgeInsets.all(16), children: [
        Text('🪙 ${me['coins'] ?? 0} coins', style: Theme.of(context).textTheme.headlineMedium),
        Text('💎 ${me['diamonds'] ?? 0} diamonds (kamai)', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => attempt(context, () async {
            await Api.post('/wallet/dev-topup');
            refresh();
          }),
          child: const Text('Test coins (+1000)'),
        ),
        OutlinedButton(onPressed: withdraw, child: const Text('Withdraw')),
        TextButton(
          onPressed: () async {
            await Api.logout();
            if (!mounted) return;
            Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
          },
          child: const Text('Logout'),
        ),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Who Live')),
        body: RefreshIndicator(onRefresh: refresh, child: [liveList(), peopleList(), wallet()][tab]),
        floatingActionButton: tab == 0
            ? FloatingActionButton.extended(
                onPressed: () => open(const LiveScreen()),
                icon: const Icon(Icons.sensors),
                label: const Text('Go Live'))
            : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) {
            setState(() => tab = i);
            refresh();
          },
          destinations: const [
            NavigationDestination(icon: Icon(Icons.live_tv), label: 'Live'),
            NavigationDestination(icon: Icon(Icons.people), label: 'Log'),
            NavigationDestination(icon: Icon(Icons.wallet), label: 'Wallet'),
          ],
        ),
      );
}
