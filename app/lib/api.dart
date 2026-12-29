import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Server ka address: flutter run --dart-define=API=https://aap-ka-server
const apiBase = String.fromEnvironment('API', defaultValue: 'http://10.0.2.2:3000');

/// Demo mode: server ke baghair screens check karne ke liye (sab data farzi)
const demo = bool.fromEnvironment('DEMO');

class Api {
  static String? token;
  static Map<String, dynamic>? user;
  static final _events = StreamController<Map<String, dynamic>>.broadcast();
  static Stream<Map<String, dynamic>> get events => _events.stream;
  static http.Client? _sse;

  static Future<dynamic> _call(String method, String path, [Map<String, dynamic>? body]) async {
    if (demo) return _demo(method, path, body ?? {});
    final req = http.Request(method, Uri.parse('$apiBase$path'));
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 15)));
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode >= 400) throw Exception(data['error']);
    return data;
  }

  static int _coins = 1000;
  static const _gifts = [
    {'id': 'rose', 'name': 'Rose', 'emoji': '🌹', 'coins': 1},
    {'id': 'heart', 'name': 'Heart', 'emoji': '💖', 'coins': 10},
    {'id': 'crown', 'name': 'Crown', 'emoji': '👑', 'coins': 100},
    {'id': 'car', 'name': 'Car', 'emoji': '🏎️', 'coins': 500},
  ];

  static dynamic _demo(String method, String path, Map<String, dynamic> body) {
    final me = {'id': 1, 'username': user?['username'] ?? 'demo', 'callRate': 60};
    const sara = {'id': 2, 'username': 'demo_sara', 'callRate': 60};
    Map<String, dynamic> room(String id, Map host, String title) =>
        {'id': id, 'title': title, 'host': host, 'viewers': 12, 'guests': [], 'pk': null};
    void emit(Map<String, dynamic> e) => Future(() => _events.add(e));
    final parts = path.split('/');

    if (path == '/signup' || path == '/login') {
      return {'token': 'demo', 'user': {'id': 1, 'username': body['username'], 'callRate': 60}};
    }
    if (path == '/me') return {...me, 'coins': _coins, 'diamonds': 0};
    if (path == '/users') return [{...sara, 'online': true}];
    if (path == '/gifts') return _gifts;
    if (path == '/rooms' && method == 'GET') return [room('demo-live', sara, 'Demo live')];
    if (path == '/rooms') {
      return {'room': room('my-live', me, 'Meri demo live'), 'url': '', 'token': ''};
    }
    if (path.endsWith('/join')) {
      return {'room': room(parts[2], sara, 'Demo live'), 'url': '', 'token': ''};
    }
    if (path.endsWith('/chat')) emit({'type': 'chat', 'roomId': parts[2], 'user': me, 'text': body['text']});
    if (path.endsWith('/gift')) {
      final gift = _gifts.firstWhere((g) => g['id'] == body['giftId']);
      if (_coins < (gift['coins'] as int)) throw Exception('Coins kam hain');
      _coins -= gift['coins'] as int;
      emit({'type': 'gift', 'roomId': parts[2], 'user': me, 'gift': gift});
    }
    if (path == '/wallet/dev-topup') _coins += 1000;
    if (path == '/wallet/withdraw') throw Exception('Demo mode mein withdraw nahi hota');
    if (path == '/calls') return {'callId': 'demo-call', 'rate': 60};
    return <String, dynamic>{};
  }

  static Future<dynamic> get(String path) => _call('GET', path);
  static Future<dynamic> post(String path, [Map<String, dynamic>? body]) => _call('POST', path, body ?? {});

  static Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString('token');
    if (token == null) return;
    try {
      user = await get('/me');
      listen();
    } catch (_) {
      token = null;
    }
  }

  static Future<void> login(String path, Map<String, dynamic> body) async {
    final data = await post(path, body);
    token = data['token'];
    user = data['user'];
    (await SharedPreferences.getInstance()).setString('token', token!);
    listen();
  }

  static Future<void> logout() async {
    token = user = null;
    _sse?.close();
    (await SharedPreferences.getInstance()).remove('token');
  }

  /// Server se realtime events (chat, gifts, calls). Toot jaye to dobara jorta hai.
  static Future<void> listen() async {
    if (demo) return;
    _sse?.close();
    final client = _sse = http.Client();
    while (identical(client, _sse) && token != null) {
      try {
        final req = http.Request('GET', Uri.parse('$apiBase/events'))
          ..headers['authorization'] = 'Bearer $token';
        final res = await client.send(req);
        if (res.statusCode != 200) throw Exception('events ${res.statusCode}');
        await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
          if (line.startsWith('data: ')) _events.add(jsonDecode(line.substring(6)));
        }
      } catch (_) {}
      if (!identical(client, _sse) || token == null) return;
      _events.add({'type': 'offline'});
      await Future.delayed(const Duration(seconds: 3));
    }
  }
}
