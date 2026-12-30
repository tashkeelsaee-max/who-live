import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';

void toast(BuildContext context, Object message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text('$message'.replaceFirst('Exception: ', ''))));
}

/// A gift's picture: its animation if it has one, otherwise the emoji
Widget giftArt(Map gift, double size) {
  final emoji = Text('${gift['emoji']}', style: TextStyle(fontSize: size * 0.7));
  if (gift['animated'] != true) return SizedBox(height: size, child: Center(child: emoji));
  return ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.12),
    child: Image.asset('assets/gifts/${gift['id']}.gif', width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => emoji),
  );
}

/// Runs a server action and shows its error as a message
Future<void> attempt(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) toast(context, e);
  }
}

/// Everyone publishing video in the room, in equal tiles
class VideoGrid extends StatelessWidget {
  const VideoGrid(this.room, {super.key});
  final Room room;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: room,
        builder: (context, _) {
          final tracks = <VideoTrack>[
            for (final Participant p in [
              if (room.localParticipant != null) room.localParticipant!,
              ...room.remoteParticipants.values,
            ])
              for (final pub in p.videoTrackPublications)
                if (pub.track != null && !pub.muted) pub.track as VideoTrack,
          ];
          if (tracks.isEmpty) return const Center(child: CircularProgressIndicator());
          final columns = tracks.length > 4 ? 3 : (tracks.length > 2 ? 2 : 1);
          final rows = (tracks.length / columns).ceil();
          return Column(children: [
            for (var r = 0; r < rows; r++)
              Expanded(
                child: Row(children: [
                  for (final t in tracks.skip(r * columns).take(columns))
                    Expanded(child: VideoTrackRenderer(t, key: ValueKey(t.sid), fit: VideoViewFit.cover)),
                ]),
              ),
          ]);
        },
      );
}
