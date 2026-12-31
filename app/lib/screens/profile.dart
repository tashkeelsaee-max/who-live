import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'call.dart';
import 'chat.dart';

Widget stat(BuildContext context, String label, Object? value) => Column(children: [
      Text('${value ?? 0}', style: Theme.of(context).textTheme.titleLarge),
      Text(label, style: const TextStyle(color: Colors.white60)),
    ]);

/// Another person's profile: follow, message, video call, block, report
Future<void> showUser(BuildContext context, int userId) => attempt(context, () async {
      var user = await Api.get('/users/$userId');
      if (!context.mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
          void push(Widget screen) {
            Navigator.pop(sheet);
            Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
          }

          Future<void> moderate(String action, String done) => attempt(context, () async {
                Navigator.pop(sheet);
                await Api.post('/users/$userId/$action', {'reason': 'profile'});
                if (context.mounted) toast(context, done);
              });

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                avatar(user['username'], radius: 40, online: user['online'] == true),
                const SizedBox(height: 8),
                Text(user['username'], style: Theme.of(sheet).textTheme.headlineSmall),
                UidChip(user['uid']),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  stat(sheet, 'Followers', user['followers']),
                  stat(sheet, 'Following', user['following']),
                ]),
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                  FilledButton.icon(
                    icon: Icon(user['isFollowing'] == true ? Icons.check : Icons.person_add),
                    label: Text(user['isFollowing'] == true ? 'Following' : 'Follow'),
                    onPressed: () => attempt(context, () async {
                      final updated = await Api.post('/users/$userId/follow');
                      if (sheet.mounted) setSheet(() => user = updated);
                    }),
                  ),
                  OutlinedButton.icon(icon: const Icon(Icons.chat), label: const Text('Message'), onPressed: () => push(ChatScreen(peerId: userId, name: user['username']))),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.video_call),
                    label: Text('${user['callRate']} coins/min'),
                    onPressed: user['online'] == true ? () => push(CallScreen.outgoing(userId: userId, name: user['username'])) : null,
                  ),
                ]),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  TextButton.icon(icon: const Icon(Icons.block), label: const Text('Block'), onPressed: () => moderate('block', 'User blocked')),
                  TextButton.icon(icon: const Icon(Icons.flag), label: const Text('Report'), onPressed: () => moderate('report', 'Report sent')),
                ]),
              ]),
            ),
          );
        }),
      );
    });
