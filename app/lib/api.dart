import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'demo.dart';

/// Server address: flutter run --dart-define=API=https://your-server
const apiBase = String.fromEnvironment('API', defaultValue: 'http://10.0.2.2:3000');

/// Demo mode: try the screens without a server (all data is fake)
const demo = bool.fromEnvironment('DEMO');

class Api {
  static String? token;
  static Map<String, dynamic>? user;
  static final _events = StreamController<Map<String, dynamic>>.broadcast();
  static Stream<Map<String, dynamic>> get events => _events.stream;
  static http.Client? _sse;

  static Future<dynamic> _call(String method, String path, [Map<String, dynamic>? body]) async {
    if (demo) return demoCall(method, path, body ?? {}, user, (e) => Future(() => _events.add(e)));
    final req = http.Request(method, Uri.parse('$apiBase$path'));
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 70)));
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode >= 400) throw Exception(data['error']);
    return data;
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

  /// Realtime events from the server (chat, gifts, calls). Reconnects by itself.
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
