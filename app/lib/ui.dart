import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart';

const purple = Color(0xFF7C3AED);
const pink = Color(0xFFEC4899);
const night = Color(0xFF0B0720);

final appTheme = ThemeData(
  brightness: Brightness.dark,
  colorScheme: ColorScheme.fromSeed(seedColor: purple, brightness: Brightness.dark, surface: night),
  scaffoldBackgroundColor: night,
  appBarTheme: const AppBarTheme(backgroundColor: night, centerTitle: false),
  navigationBarTheme: const NavigationBarThemeData(backgroundColor: Color(0xFF15102E)),
  cardTheme: CardThemeData(color: const Color(0xFF19123A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white10,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
  ),
);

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

/// Round picture with the first letter of the name
Widget avatar(String name, {double radius = 22, bool online = false}) => Stack(children: [
      Container(
        width: radius * 2,
        height: radius * 2,
        alignment: Alignment.center,
        decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [purple, pink])),
        child: Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: TextStyle(fontSize: radius * 0.9, fontWeight: FontWeight.bold, color: Colors.white)),
      ),
      if (online)
        const Positioned(right: 0, bottom: 0, child: Icon(Icons.circle, size: 13, color: Color(0xFF22C55E))),
    ]);

/// "UID 12345678" with a copy button
class UidChip extends StatelessWidget {
  const UidChip(this.uid, {super.key});
  final Object? uid;
  @override
  Widget build(BuildContext context) => ActionChip(
        avatar: const Icon(Icons.badge, size: 18),
        label: Row(mainAxisSize: MainAxisSize.min, children: [Text('UID ${uid ?? ''}  '), const Icon(Icons.copy, size: 14)]),
        onPressed: () {
          Clipboard.setData(ClipboardData(text: '$uid'));
          toast(context, 'UID copied');
        },
      );
}

/// Purple night sky with chat, video and gift icons floating upwards
class LiveBackground extends StatefulWidget {
  const LiveBackground({super.key, required this.child});
  final Widget child;
  @override
  State<LiveBackground> createState() => _LiveBackgroundState();
}

class _LiveBackgroundState extends State<LiveBackground> with SingleTickerProviderStateMixin {
  late final controller = AnimationController(vsync: this, duration: const Duration(seconds: 24))..repeat();
  static const icons = [
    Icons.chat_bubble_rounded, Icons.videocam_rounded, Icons.favorite_rounded, Icons.card_giftcard_rounded,
    Icons.mic_rounded, Icons.live_tv_rounded, Icons.video_call_rounded, Icons.star_rounded,
  ];

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2E1065), night, Color(0xFF500A3C)]),
        ),
        child: LayoutBuilder(
          builder: (context, box) => Stack(children: [
            AnimatedBuilder(
              animation: controller,
              builder: (context, _) => Stack(children: [
                for (var i = 0; i < 16; i++)
                  Positioned(
                    left: (i * 0.618 % 1) * max(0, box.maxWidth - 60) + 8 * sin((controller.value + i / 16) * 2 * pi),
                    top: (1 - (controller.value + i * 0.381) % 1) * (box.maxHeight + 80) - 60,
                    child: Icon(icons[i % icons.length], size: 24.0 + (i % 4) * 9, color: (i.isEven ? pink : const Color(0xFF38BDF8)).withAlpha(70)),
                  ),
              ]),
            ),
            Positioned.fill(child: widget.child),
          ]),
        ),
      );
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

/// Mic, camera and flip buttons for whoever is on video
class MediaControls extends StatefulWidget {
  const MediaControls(this.room, {super.key});
  final Room room;
  @override
  State<MediaControls> createState() => _MediaControlsState();
}

class _MediaControlsState extends State<MediaControls> {
  bool mic = true, camera = true, front = true;

  Widget button(IconData icon, String tip, Future<void> Function() action) => Padding(
        padding: const EdgeInsets.all(3),
        child: IconButton.filled(
          tooltip: tip,
          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
          icon: Icon(icon),
          onPressed: () => attempt(context, action),
        ),
      );

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        button(mic ? Icons.mic : Icons.mic_off, 'Microphone', () async {
          await widget.room.localParticipant?.setMicrophoneEnabled(!mic);
          if (mounted) setState(() => mic = !mic);
        }),
        button(camera ? Icons.videocam : Icons.videocam_off, 'Camera', () async {
          await widget.room.localParticipant?.setCameraEnabled(!camera);
          if (mounted) setState(() => camera = !camera);
        }),
        button(Icons.cameraswitch, 'Flip camera', () async {
          for (final pub in widget.room.localParticipant?.videoTrackPublications ?? []) {
            final track = pub.track;
            if (track is LocalVideoTrack) {
              await track.setCameraPosition(front ? CameraPosition.back : CameraPosition.front);
              front = !front;
            }
          }
        }),
      ]);
}
