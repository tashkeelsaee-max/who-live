import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'auth.dart';
import 'call.dart';
import 'chat.dart';
import 'live.dart';
import 'wallet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;
  List rooms = [], users = [], chats = [];
  Map me = {};
  StreamSubscription? sub;

  @override
  void initState() {
    super.initState();
    sub = Api.events.where((e) => e['type'] == 'dm').listen((e) {
      if (!mounted) return;
      if (ModalRoute.of(context)!.isCurrent) toast(context, 'New message from ${e['peer']['username']}');
      refresh();
    });
    refresh();
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  Future<void> refresh() => attempt(context, () async {
        final r = await Api.get('/rooms');
        final u = await Api.get('/users');
        final c = await Api.get('/dm');
        final m = await Api.get('/me');
        if (mounted) setState(() { rooms = r; users = u; chats = c; me = m; });
      });

  Future<void> open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) refresh();
  }

  Widget liveGrid() => rooms.isEmpty
      ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
          ListTile(title: Text('Nobody is live yet. Pull down to refresh.')),
        ])
      : GridView.extent(
          maxCrossAxisExtent: 260,
          padding: const EdgeInsets.all(8),
          childAspectRatio: 0.8,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            for (final r in rooms)
              Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => open(LiveScreen(roomId: r['id'])),
                  child: Container(
                    decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF7C3AED), Color(0xFFDB2777)])),
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('🔴 LIVE   👁 ${r['viewers']}'),
                      const Expanded(child: Center(child: Icon(Icons.videocam, size: 48))),
                      Text(r['host']['username'], style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(r['title'], maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ),
              ),
          ],
        );

  Widget chatList() => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        for (final c in chats)
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.chat_bubble)),
            title: Text(c['peer']['username']),
            subtitle: Text(c['text'], maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => open(ChatScreen(peerId: c['peer']['id'], name: c['peer']['username'])),
          ),
        const ListTile(title: Text('People', style: TextStyle(fontWeight: FontWeight.bold))),
        for (final u in users)
          ListTile(
            leading: Icon(Icons.circle, size: 12, color: u['online'] ? Colors.green : Colors.grey),
            title: Text(u['username']),
            subtitle: Text('Video call: ${u['callRate']} coins/min'),
            onTap: () => open(ChatScreen(peerId: u['id'], name: u['username'])),
            trailing: IconButton(
              icon: const Icon(Icons.video_call),
              onPressed: u['online'] ? () => open(CallScreen.outgoing(userId: u['id'], name: u['username'])) : null,
            ),
          ),
      ]);

  Future<void> edit(String title, String initial, Future<void> Function(String) save) async {
    final input = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(controller: input, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await attempt(context, () => save(input.text));
    refresh();
  }

  Widget profile() => ListView(padding: const EdgeInsets.all(16), children: [
        const CircleAvatar(radius: 44, child: Icon(Icons.person, size: 44)),
        const SizedBox(height: 8),
        Text('${me['username'] ?? ''}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        Text('ID ${me['id'] ?? ''}', textAlign: TextAlign.center),
        ListTile(
          leading: const Icon(Icons.edit),
          title: const Text('Change username'),
          onTap: () => edit('Username', '${me['username'] ?? ''}', (v) async {
            final updated = await Api.post('/me/name', {'username': v});
            Api.user = Map<String, dynamic>.from(updated);
          }),
        ),
        ListTile(
          leading: const Icon(Icons.video_call),
          title: const Text('My video call rate'),
          subtitle: Text('${me['callRate'] ?? ''} coins per minute'),
          onTap: () => edit('Coins per minute', '${me['callRate'] ?? ''}', (v) async {
            await Api.post('/me/call-rate', {'rate': int.tryParse(v) ?? 0});
          }),
        ),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Log out'),
          onTap: () async {
            await Api.logout();
            if (!mounted) return;
            Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
          },
        ),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Who Live')),
        body: switch (tab) {
          0 => RefreshIndicator(onRefresh: refresh, child: liveGrid()),
          1 => RefreshIndicator(onRefresh: refresh, child: chatList()),
          2 => const WalletView(),
          _ => profile(),
        },
        floatingActionButton: tab == 0
            ? FloatingActionButton.extended(onPressed: () => open(const LiveScreen()), icon: const Icon(Icons.sensors), label: const Text('Go Live'))
            : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) {
            setState(() => tab = i);
            refresh();
          },
          destinations: const [
            NavigationDestination(icon: Icon(Icons.live_tv), label: 'Live'),
            NavigationDestination(icon: Icon(Icons.chat), label: 'Chats'),
            NavigationDestination(icon: Icon(Icons.account_balance_wallet), label: 'Wallet'),
            NavigationDestination(icon: Icon(Icons.person), label: 'Profile'),
          ],
        ),
      );
}
