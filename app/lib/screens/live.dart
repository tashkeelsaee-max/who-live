import 'dart:async';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import '../api.dart';
import '../ui.dart';
import 'profile.dart';

/// Without a roomId you are the host of a new live
class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key, this.roomId});
  final String? roomId;
  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  late final bool isHost = widget.roomId == null;
  Room room = Room(), opponent = Room();
  String? id, url, pkOpponentName;
  Map score = {};
  int viewers = 0;
  final messages = <Map>[];
  final input = TextEditingController();
  StreamSubscription? sub;
  bool closed = false;
  String hostName = '';
  int? hostId;
  bool guest = false;
  Map? flying; // the gift being animated
  int flight = 0;

  @override
  void initState() {
    super.initState();
    sub = Api.events.listen(onEvent);
    start();
  }

  Future<void> start() async {
    try {
      final data = await Api.post(isHost ? '/rooms' : '/rooms/${widget.roomId}/join');
      id = data['room']['id'];
      url = data['url'];
      hostName = data['room']['host']['username'];
      hostId = data['room']['host']['id'];
      viewers = data['room']['viewers'];
      if (closed) {
        Api.post('/rooms/$id/leave').ignore();
        return;
      }
      if (!demo) {
        await room.connect(url!, data['token']);
        if (isHost) await publish();
      }
      final pk = data['room']['pk'];
      if (pk != null && data['opponentToken'] != null) {
        pkOpponentName = 'Opponent';
        score = pk['score'];
        await opponent.connect(url!, data['opponentToken']);
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        toast(context, e);
        close();
      }
    }
  }

  Future<void> publish() async {
    await room.localParticipant?.setCameraEnabled(true);
    await room.localParticipant?.setMicrophoneEnabled(true);
  }

  Future<void> onEvent(Map<String, dynamic> e) async {
    if (e['type'] == 'offline') {
      close('Connection lost');
      return;
    }
    if (e['roomId'] != id || !mounted) return;
    switch (e['type']) {
      case 'chat':
        add(e['user'], e['text']);
      case 'gift':
        add(e['user'], 'sent ${e['gift']['emoji']} ${e['gift']['name']}');
        final current = ++flight;
        setState(() => flying = e);
        Future.delayed(Duration(seconds: e['gift']['animated'] == true ? 5 : 3), () {
          if (mounted && current == flight) setState(() => flying = null);
        });
      case 'join':
        add(e['user'], 'joined 👋');
        setState(() => viewers = e['viewers']);
      case 'muted':
        toast(context, 'The host muted you');
      case 'leave':
        setState(() => viewers = e['viewers']);
      case 'room_end':
        close('The live has ended');
      case 'kicked':
        close('The host removed you');
      case 'guest_request':
        if (await confirm('${e['user']['username']} wants to join as a guest', 'Allow')) {
          act('/approve', {'userId': e['user']['id']});
        }
      case 'guest_approved':
        await attempt(context, () async {
          await room.disconnect();
          await room.dispose();
          room = Room();
          if (mounted) setState(() {});
          await room.connect(url!, e['token']);
          await publish();
          if (mounted) setState(() => guest = true);
        });
      case 'pk_invite':
        if (await confirm('${e['from']['host']['username']} invites you to a PK battle', 'Accept')) {
          act('/pk/accept');
        }
      case 'pk_start':
        setState(() {
          pkOpponentName = e['opponent']['username'];
          score = e['score'];
        });
        await attempt(context, () => opponent.connect(url!, e['opponentToken']));
      case 'pk_score':
        setState(() => score = e['score']);
      case 'pk_end':
        final winner = e['winner'];
        toast(context, winner == null ? 'PK draw' : (winner == id ? 'You won the PK!' : 'You lost the PK'));
        await opponent.disconnect();
        if (mounted) setState(() => pkOpponentName = null);
    }
  }

  void add(Map user, String text) => setState(() {
        messages.insert(0, {'user': user, 'text': text});
        if (messages.length > 100) messages.removeLast();
      });

  Future<void> act(String path, [Map<String, dynamic>? body]) =>
      attempt(context, () async => await Api.post('/rooms/$id$path', body));

  Future<bool> confirm(String title, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(title), actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ]),
      ) ??
      false;

  void close([String? reason]) {
    if (closed || !mounted) return;
    closed = true;
    if (reason != null) toast(context, reason);
    final mine = ModalRoute.of(context)!;
    Navigator.of(context).popUntil((r) => r == mine); // close any open dialogs
    Navigator.of(context).pop();
  }

  Future<void> gifts() => attempt(context, () async {
        final List list = await Api.get('/gifts');
        final me = await Api.get('/me');
        if (!mounted) return;
        showModalBottomSheet(
          context: context,
          builder: (c) => Column(children: [
            Padding(padding: const EdgeInsets.all(12), child: Text('Send a gift   •   🪙 ${me['coins']} coins')),
            Expanded(
              child: GridView.extent(maxCrossAxisExtent: 110, childAspectRatio: 0.85, children: [
                for (final g in list)
                  InkWell(
                    onTap: () {
                      Navigator.pop(c);
                      act('/gift', {'giftId': g['id']});
                    },
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      giftArt(g, 56),
                      Text(g['name'], maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text('🪙 ${g['coins']}', style: const TextStyle(color: Colors.amber)),
                    ]),
                  ),
              ]),
            ),
          ]),
        );
      });

  Future<void> invitePk() => attempt(context, () async {
        final List rooms = await Api.get('/rooms');
        if (!mounted) return;
        showModalBottomSheet(
          context: context,
          builder: (c) => ListView(children: [
            const ListTile(title: Text('Start a PK battle with')),
            for (final r in rooms.where((r) => r['id'] != id && r['pk'] == null))
              ListTile(
                title: Text(r['host']['username']),
                onTap: () {
                  Navigator.pop(c);
                  act('/pk/invite', {'roomId': r['id']});
                },
              ),
          ]),
        );
      });

  void userMenu(Map user) {
    if (user['id'] == Api.user!['id']) return;
    Widget item(BuildContext c, String label, Future<void> Function() action) => ListTile(
          title: Text(label),
          onTap: () {
            Navigator.pop(c);
            attempt(context, action);
          },
        );
    showModalBottomSheet(
      context: context,
      builder: (c) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: avatar(user['username']), title: Text(user['username']), subtitle: Text('UID ${user['uid'] ?? ''}')),
        item(c, 'View profile', () async => await showUser(context, user['id'])),
        if (isHost) item(c, 'Mute', () async => await Api.post('/rooms/$id/mute', {'userId': user['id']})),
        if (isHost) item(c, 'Remove from live', () async => await Api.post('/rooms/$id/kick', {'userId': user['id']})),
        item(c, 'Block', () async => await Api.post('/users/${user['id']}/block')),
        item(c, 'Report', () async => await Api.post('/users/${user['id']}/report', {'reason': 'live chat, room $id'})),
      ]),
    );
  }

  Future<void> askClose() async {
    if (!isHost || await confirm('End your live?', 'End live')) close();
  }

  void sendChat() {
    final text = input.text.trim();
    if (text.isEmpty) return;
    input.clear();
    act('/chat', {'text': text});
  }

  @override
  void dispose() {
    closed = true;
    sub?.cancel();
    if (id != null) Api.post('/rooms/$id/leave').ignore();
    room.disconnect().then((_) => room.dispose());
    opponent.disconnect().then((_) => opponent.dispose());
    super.dispose();
  }

  Widget round(IconData icon, VoidCallback onPressed, [Color color = Colors.black45]) => Padding(
        padding: const EdgeInsets.all(3),
        child: IconButton.filled(style: IconButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white), onPressed: onPressed, icon: Icon(icon)),
      );

  Widget pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(20)),
        child: Text(text),
      );

  Widget video() => Row(children: [
        Expanded(
          child: demo
              ? Container(
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF4C1D95), Color(0xFF111111)])),
                  alignment: const Alignment(0, -0.4),
                  child: const Text('Demo: live video appears here'),
                )
              : VideoGrid(room),
        ),
        if (pkOpponentName != null) Expanded(child: VideoGrid(opponent)),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          Positioned.fill(child: video()),
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: GestureDetector(
                      onTap: () {
                        if (!isHost && hostId != null) showUser(context, hostId!);
                      },
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
                        decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(30)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          avatar(hostName, radius: 17),
                          const SizedBox(width: 8),
                          Flexible(child: Text(hostName, overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 10),
                          const Icon(Icons.visibility, size: 16),
                          Text(' $viewers'),
                        ]),
                      ),
                    ),
                    ),
                  ),
                  if (pkOpponentName != null)
                    pill('PK  ${score[id] ?? 0} : ${score.entries.where((s) => s.key != id).map((s) => s.value).join()}'),
                  round(Icons.close, askClose),
                ]),
              ),
              const Spacer(),
              if (isHost || guest)
                Align(alignment: Alignment.centerRight, child: MediaControls(room, key: ObjectKey(room))),
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.28,
                child: ListView(reverse: true, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                  for (final m in messages)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: GestureDetector(
                        onTap: () => userMenu(m['user']),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: pill('${m['user']['username']}: ${m['text']}'),
                        ),
                      ),
                    ),
                ]),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final emoji in const ['👋', '❤️', '😂', '🔥', '👏', '😍', '🎉'])
                    TextButton(onPressed: () => act('/chat', {'text': emoji}), child: Text(emoji, style: const TextStyle(fontSize: 22))),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      onSubmitted: (_) => sendChat(),
                      decoration: InputDecoration(
                        hintText: 'Say something…',
                        filled: true,
                        fillColor: Colors.black45,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)),
                      ),
                    ),
                  ),
                  round(Icons.send, sendChat),
                  if (isHost) round(Icons.sports_mma, invitePk, Colors.deepOrange),
                  if (!isHost) round(Icons.person_add, () => act('/request')),
                  if (!isHost) round(Icons.card_giftcard, gifts, Colors.pink),
                ]),
              ),
            ]),
          ),
          if (flying != null)
            Positioned.fill(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(flight),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.elasticOut,
                  builder: (context, t, child) => Transform.scale(scale: t, child: child),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    giftArt(flying!['gift'], flying!['gift']['animated'] == true ? (MediaQuery.sizeOf(context).shortestSide * 0.85).clamp(0, 414).toDouble() : 160),
                    pill('${flying!['user']['username']} sent ${flying!['gift']['name']}'),
                  ]),
                ),
              ),
            ),
        ]),
      );
}
