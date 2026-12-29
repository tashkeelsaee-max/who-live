import 'dart:async';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import '../api.dart';
import '../ui.dart';

/// roomId null ho to aap host hain (nayi live)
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
      close('Internet toot gaya');
      return;
    }
    if (e['roomId'] != id || !mounted) return;
    switch (e['type']) {
      case 'chat':
        add(e['user'], e['text']);
      case 'gift':
        add(e['user'], 'ne ${e['gift']['emoji']} ${e['gift']['name']} bheja');
      case 'join':
        setState(() => viewers = e['viewers']);
      case 'leave':
        setState(() => viewers = e['viewers']);
      case 'room_end':
        close('Live khatam');
      case 'kicked':
        close('Host ne aap ko nikal diya');
      case 'guest_request':
        if (await confirm('${e['user']['username']} guest banna chahta hai', 'Ijazat dein')) {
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
          if (mounted) setState(() {});
        });
      case 'pk_invite':
        if (await confirm('${e['from']['host']['username']} ne PK ke liye bulaya', 'Qabool')) {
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
        toast(context, winner == null ? 'PK barabar' : (winner == id ? 'PK jeet gaye!' : 'PK haar gaye'));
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
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Nahi')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
        ]),
      ) ??
      false;

  void close([String? reason]) {
    if (closed || !mounted) return;
    closed = true;
    if (reason != null) toast(context, reason);
    final mine = ModalRoute.of(context)!;
    Navigator.of(context).popUntil((r) => r == mine); // khule dialogs band
    Navigator.of(context).pop();
  }

  Future<void> gifts() => attempt(context, () async {
        final List list = await Api.get('/gifts');
        if (!mounted) return;
        showModalBottomSheet(
          context: context,
          builder: (c) => Wrap(children: [
            for (final g in list)
              TextButton(
                onPressed: () {
                  Navigator.pop(c);
                  act('/gift', {'giftId': g['id']});
                },
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('${g['emoji']}\n${g['coins']} coins', textAlign: TextAlign.center),
                ),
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
            const ListTile(title: Text('Kis se PK?')),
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
        ListTile(title: Text(user['username'])),
        if (isHost) item(c, 'Live se nikalein', () async => await Api.post('/rooms/$id/kick', {'userId': user['id']})),
        item(c, 'Block', () async => await Api.post('/users/${user['id']}/block')),
        item(c, 'Report', () async => await Api.post('/users/${user['id']}/report', {'reason': 'live chat, room $id'})),
      ]),
    );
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

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(children: [
            Row(children: [
              IconButton(onPressed: close, icon: const Icon(Icons.close)),
              Text('👁 $viewers'),
              const Spacer(),
              if (pkOpponentName != null)
                Text('PK  ${score[id] ?? 0} : ${score.entries.where((s) => s.key != id).map((s) => s.value).join()}'),
              const Spacer(),
              if (isHost) IconButton(onPressed: invitePk, icon: const Icon(Icons.sports_mma)),
              if (!isHost) IconButton(onPressed: () => act('/request'), icon: const Icon(Icons.person_add)),
            ]),
            Expanded(
              flex: 3,
              child: Row(children: [
                Expanded(child: demo ? const Center(child: Text('Demo: yahan live video aayegi')) : VideoGrid(room)),
                if (pkOpponentName != null) Expanded(child: VideoGrid(opponent)),
              ]),
            ),
            Expanded(
              flex: 2,
              child: ListView(reverse: true, children: [
                for (final m in messages)
                  ListTile(
                    dense: true,
                    title: Text('${m['user']['username']}: ${m['text']}'),
                    onLongPress: () => userMenu(m['user']),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    onSubmitted: (_) => sendChat(),
                    decoration: const InputDecoration(hintText: 'Kuch likhein…'),
                  ),
                ),
                IconButton(onPressed: sendChat, icon: const Icon(Icons.send)),
                if (!isHost) IconButton(onPressed: gifts, icon: const Icon(Icons.card_giftcard)),
              ]),
            ),
          ]),
        ),
      );
}
