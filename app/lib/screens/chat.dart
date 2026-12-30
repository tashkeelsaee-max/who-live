import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

/// Private one-to-one chat
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.peerId, required this.name});
  final int peerId;
  final String name;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final input = TextEditingController();
  List messages = []; // newest first
  StreamSubscription? sub;

  @override
  void initState() {
    super.initState();
    sub = Api.events.listen((e) {
      if (e['type'] == 'dm' && e['message']['from'] == widget.peerId && mounted) {
        setState(() => messages = [e['message'], ...messages]);
      }
    });
    load();
  }

  Future<void> load() => attempt(context, () async {
        final data = await Api.get('/dm/${widget.peerId}');
        if (mounted) setState(() => messages = data);
      });

  Future<void> send() async {
    final text = input.text.trim();
    if (text.isEmpty) return;
    input.clear();
    await attempt(context, () async {
      final message = await Api.post('/dm/${widget.peerId}', {'text': text});
      if (mounted) setState(() => messages = [message, ...messages]);
    });
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.name), actions: [
          PopupMenuButton<String>(
            onSelected: (action) => attempt(context, () async {
              await Api.post('/users/${widget.peerId}/$action', {'reason': 'private chat'});
              if (context.mounted) toast(context, action == 'block' ? 'User blocked' : 'Report sent');
            }),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'block', child: Text('Block')),
              PopupMenuItem(value: 'report', child: Text('Report')),
            ],
          ),
        ]),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: ListView(reverse: true, padding: const EdgeInsets.all(12), children: [
                for (final m in messages)
                  Align(
                    alignment: m['to'] == widget.peerId ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      constraints: const BoxConstraints(maxWidth: 300),
                      decoration: BoxDecoration(
                        color: m['to'] == widget.peerId ? const Color(0xFF7C3AED) : Colors.white12,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(m['text']),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(child: TextField(controller: input, onSubmitted: (_) => send(), decoration: const InputDecoration(hintText: 'Message'))),
                IconButton(onPressed: send, icon: const Icon(Icons.send)),
              ]),
            ),
          ]),
        ),
      );
}
