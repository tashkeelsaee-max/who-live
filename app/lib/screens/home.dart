import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'auth.dart';
import 'call.dart';
import 'chat.dart';
import 'live.dart';
import 'profile.dart';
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
          Padding(padding: EdgeInsets.all(48), child: Column(children: [Icon(Icons.live_tv, size: 64, color: Colors.white38), SizedBox(height: 12), Text('Nobody is live yet. Pull down to refresh.')])),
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
                      Row(children: [
                        const Icon(Icons.sensors, size: 18, color: Color(0xFFFF4D4D)),
                        const Text(' LIVE', style: TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        const Icon(Icons.visibility, size: 16),
                        Text(' ${r['viewers']}'),
                      ]),
                      Expanded(child: Center(child: avatar(r['host']['username'], radius: 34))),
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
            leading: avatar(c['peer']['username']),
            title: Text(c['peer']['username']),
            subtitle: Text(c['text'], maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => open(ChatScreen(peerId: c['peer']['id'], name: c['peer']['username'])),
          ),
        const ListTile(leading: Icon(Icons.people), title: Text('People', style: TextStyle(fontWeight: FontWeight.bold))),
        for (final u in users)
          ListTile(
            leading: GestureDetector(onTap: () => visit(u['id']), child: avatar(u['username'], online: u['online'] == true)),
            title: Text(u['username']),
            subtitle: Text('UID ${u['uid']}  •  ${u['callRate']} coins/min'),
            onTap: () => open(ChatScreen(peerId: u['id'], name: u['username'])),
            trailing: IconButton(
              icon: const Icon(Icons.video_call),
              onPressed: u['online'] ? () => open(CallScreen.outgoing(userId: u['id'], name: u['username'])) : null,
            ),
          ),
      ]);

  Future<void> visit(int id) async {
    await showUser(context, id);
    if (mounted) refresh();
  }

  Future<void> search() async {
    final input = TextEditingController();
    final uid = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.search),
        title: const Text('Find by UID'),
        content: TextField(controller: input, autofocus: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '8-digit UID')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, input.text.trim()), child: const Text('Search')),
        ],
      ),
    );
    if (uid == null || !mounted) return;
    if (!RegExp(r'^[0-9]{8}$').hasMatch(uid)) return toast(context, 'A UID has 8 digits');
    await attempt(context, () async {
      final found = await Api.get('/uid/$uid');
      if (mounted) await visit(found['id']);
    });
  }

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
        Center(child: avatar('${me['username'] ?? ''}', radius: 48)),
        const SizedBox(height: 8),
        Text('${me['username'] ?? ''}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        Center(child: UidChip(me['uid'])),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              stat(context, 'Followers', me['followers']),
              stat(context, 'Following', me['following']),
              stat(context, 'Coins', me['coins']),
              stat(context, 'Gold', me['gold']),
            ]),
          ),
        ),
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
        appBar: AppBar(
          title: Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.asset('assets/logo.png', width: 36, height: 36)),
            const SizedBox(width: 10),
            const Text('Who Live', style: TextStyle(fontWeight: FontWeight.bold)),
          ]),
          actions: [IconButton(tooltip: 'Find by UID', onPressed: search, icon: const Icon(Icons.search))],
        ),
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
