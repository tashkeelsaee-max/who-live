import 'dart:async';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import '../api.dart';
import '../ui.dart';

Future<void> showIncomingCall(BuildContext context, Map e) async {
  BuildContext? dialog;
  final sub = Api.events
      .where((x) => x['type'] == 'call_end' && x['callId'] == e['callId'])
      .listen((_) {
    if (dialog != null && dialog!.mounted) Navigator.pop(dialog!, null);
  });
  final accept = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) {
      dialog = c;
      return AlertDialog(
        title: Text('${e['from']['username']} is calling'),
        content: Text('You earn ${e['rate'] ~/ 2} Gold per minute'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Decline')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Answer')),
        ],
      );
    },
  );
  sub.cancel();
  if (accept == false) Api.post('/calls/${e['callId']}/end').ignore();
  if (accept == true && context.mounted) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen.incoming(callId: e['callId'], name: e['from']['username'])));
  }
}

class CallScreen extends StatefulWidget {
  const CallScreen.outgoing({super.key, required this.userId, required this.name}) : callId = null;
  const CallScreen.incoming({super.key, required this.callId, required this.name}) : userId = null;
  final int? userId;
  final String? callId;
  final String name;
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final room = Room();
  String? callId;
  StreamSubscription? sub;
  bool closed = false, connected = false;
  Timer? clock;
  int seconds = 0;

  @override
  void initState() {
    super.initState();
    sub = Api.events.listen((e) {
      if (e['type'] == 'offline') close('Connection lost');
      if (e['callId'] != callId) return;
      if (e['type'] == 'call_accepted') attempt(context, () => connect(e));
      if (e['type'] == 'call_end') {
        close(e['reason'] == 'no_coins' ? 'Out of coins' : 'Call ended');
      }
    });
    start();
  }

  Future<void> start() async {
    try {
      callId = widget.callId;
      if (callId == null) {
        callId = (await Api.post('/calls', {'userId': widget.userId}))['callId'];
        if (closed) Api.post('/calls/$callId/end').ignore();
      } else {
        await connect(await Api.post('/calls/$callId/accept'));
      }
    } catch (e) {
      if (mounted) {
        toast(context, e);
        close();
      }
    }
  }

  Future<void> connect(Map data) async {
    await room.connect(data['url'], data['token']);
    await room.localParticipant?.setCameraEnabled(true);
    await room.localParticipant?.setMicrophoneEnabled(true);
    if (!mounted) return;
    setState(() => connected = true);
    clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => seconds++));
  }

  void close([String? reason]) {
    if (closed || !mounted) return;
    closed = true;
    if (reason != null) toast(context, reason);
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    closed = true;
    sub?.cancel();
    clock?.cancel();
    if (callId != null) Api.post('/calls/$callId/end').ignore();
    room.disconnect().then((_) => room.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(connected ? '${widget.name}   ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}' : widget.name)),
        body: connected
            ? Stack(children: [
                Positioned.fill(child: VideoGrid(room)),
                Positioned(right: 8, bottom: 90, child: MediaControls(room)),
              ])
            : Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  avatar(widget.name, radius: 56),
                  const SizedBox(height: 16),
                  Text(demo ? 'Demo: video call appears here' : 'Calling…'),
                ]),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        floatingActionButton: FloatingActionButton(
          backgroundColor: Colors.red,
          onPressed: close,
          child: const Icon(Icons.call_end),
        ),
      );
}
