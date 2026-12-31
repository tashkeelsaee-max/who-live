/// A tiny fake backend for demo mode. Nothing here is real or saved.
const _names = [
  ['rose', 'Rose', '🌹', 1], ['lollipop', 'Lollipop', '🍭', 5], ['heart', 'Heart', '💖', 10],
  ['icecream', 'Ice Cream', '🍦', 20], ['coffee', 'Coffee', '☕', 30], ['cake', 'Cake', '🎂', 50],
  ['teddy', 'Teddy', '🧸', 99], ['crown', 'Crown', '👑', 199], ['ring', 'Diamond Ring', '💍', 299],
  ['fireworks', 'Fireworks', '🎆', 399], ['car', 'Sports Car', '🏎️', 500], ['yacht', 'Yacht', '🛥️', 999],
  ['rocket', 'Rocket', '🚀', 1500], ['castle', 'Castle', '🏰', 2999], ['lion', 'Lion King', '🦁', 4999],
  ['galaxy', 'Galaxy', '🌌', 9999],
  ['giftbox', 'Surprise Box', '🎁', 99],
  ['teddyfamily', 'Teddy Family', '🧸', 999],
  ['helicopter', 'Royal Helicopter', '🚁', 2999],
  ['royalcar', 'Royal Car', '🚘', 4999],
  ['goldmountain', 'Gold Mountain', '💎', 9999],
  ['jets', 'Jet Squadron', '✈️', 19999],
  ['coronation', 'Coronation', '🤴', 29999],
];
const _animated = ['giftbox', 'teddyfamily', 'helicopter', 'royalcar', 'goldmountain', 'jets', 'coronation'];
final _gifts = [
  for (final g in _names)
    <String, dynamic>{'id': g[0], 'name': g[1], 'emoji': g[2], 'coins': g[3], 'animated': _animated.contains(g[0])},
]..sort((a, b) => (a['coins'] as int).compareTo(b['coins'] as int));
int _coins = 100000; // enough to try every gift
String? _name;
final _history = <Map<String, dynamic>>[];
final _purchases = <Map<String, dynamic>>[];
final _dms = <Map<String, dynamic>>[];
const _sara = {'id': 2, 'uid': 20481234, 'username': 'sara_demo', 'callRate': 60};
const _ali = {'id': 3, 'uid': 30915678, 'username': 'ali_demo', 'callRate': 100};
final _following = <int>{};

Map<String, dynamic> _profile(Map<String, dynamic> u) => {
      ...u, 'online': u['id'] == 2, 'followers': _following.contains(u['id']) ? 129 : 128, 'following': 12,
      'isFollowing': _following.contains(u['id']),
    };

dynamic demoCall(String method, String path, Map<String, dynamic> body, Map<String, dynamic>? user,
    void Function(Map<String, dynamic>) emit) {
  final Map<String, dynamic> me = {'id': 1, 'uid': 10042024, 'username': _name ?? user?['username'] ?? 'demo_user', 'callRate': 60};
  Map<String, dynamic> room(String id, Map host, String title) =>
      {'id': id, 'title': title, 'host': host, 'viewers': 12, 'guests': [], 'pk': null};
  final parts = path.split('/');
  final now = DateTime.now().millisecondsSinceEpoch;

  if (path == '/signup' || path == '/login') {
    _name = body['username'];
    return {'token': 'demo', 'user': {...me, 'username': _name}};
  }
  if (path == '/auth/oauth/start') return {'ticket': '${body['provider']}', 'url': ''};
  if (path == '/auth/oauth/finish') return {'token': 'demo', 'user': me};
  if (path == '/auth/phone/start') return <String, dynamic>{};
  if (path == '/auth/phone/verify') return {'token': 'demo', 'user': me};
  if (path == '/me') return {...me, 'coins': _coins, 'gold': 1500, 'followers': 24, 'following': _following.length};
  if (parts.length > 2 && (parts[1] == 'users' || parts[1] == 'uid')) {
    final found = [_sara, _ali].where((u) => '${u[parts[1] == 'uid' ? 'uid' : 'id']}' == parts[2]);
    if (found.isEmpty) throw Exception('User not found');
    final id = found.first['id'] as int;
    if (path.endsWith('/follow') && !_following.remove(id)) _following.add(id);
    if (path.endsWith('/block') || path.endsWith('/report')) return <String, dynamic>{};
    return _profile(found.first);
  }
  if (path == '/me/name') {
    _name = body['username'];
    return {...me, 'username': _name};
  }
  if (path == '/users') return [{..._sara, 'online': true}, {..._ali, 'online': false}];
  if (path == '/gifts') return _gifts;
  if (path == '/rooms' && method == 'GET') {
    return [room('demo-1', _sara, 'Sara is chatting'), room('demo-2', _ali, 'Music night')];
  }
  if (path == '/rooms') return {'room': room('my-live', me, 'My demo live'), 'url': '', 'token': ''};
  if (path.endsWith('/join')) return {'room': room(parts[2], _sara, 'Demo live'), 'url': '', 'token': ''};
  if (path.endsWith('/chat')) emit({'type': 'chat', 'roomId': parts[2], 'user': me, 'text': body['text']});
  if (path.endsWith('/gift')) {
    final gift = _gifts.firstWhere((g) => g['id'] == body['giftId']);
    if (_coins < (gift['coins'] as int)) throw Exception('Not enough coins');
    _coins -= gift['coins'] as int;
    _history.insert(0, {'coins': -(gift['coins'] as int), 'gold': 0, 'reason': 'gift:${gift['id']}', 'at': now});
    emit({'type': 'gift', 'roomId': parts[2], 'user': me, 'gift': gift});
  }
  if (path == '/wallet') {
    return {
      'coins': _coins, 'gold': 1500, 'currency': 'PKR', 'minWithdraw': 1000, 'devTopup': true,
      'packs': [
        for (final p in const [[100, 150], [500, 700], [1000, 1350], [5000, 6500], [10000, 12500]])
          {'id': 'c${p[0]}', 'coins': p[0], 'price': p[1]},
      ],
      'methods': [
        {'id': 'easypaisa', 'name': 'Easypaisa', 'account': 'DEMO - do not send money'},
        {'id': 'jazzcash', 'name': 'JazzCash', 'account': 'DEMO - do not send money'},
      ],
      'history': _history, 'purchases': _purchases, 'withdrawals': [],
    };
  }
  if (path == '/wallet/dev-topup') {
    _coins += 1000;
    _history.insert(0, {'coins': 1000, 'gold': 0, 'reason': 'dev_topup', 'at': now});
  }
  if (path == '/wallet/topup') {
    _purchases.insert(0, {'coins': int.parse('${body['packId']}'.substring(1)), 'price': '-', 'currency': 'PKR', 'status': 'pending', 'at': now});
  }
  if (path == '/wallet/withdraw') throw Exception('Withdrawals are off in demo mode');
  if (path == '/dm') {
    return _dms.isEmpty ? [] : [{..._dms.first, 'peer': _sara}];
  }
  if (parts.length == 3 && parts[1] == 'dm') {
    final peer = int.parse(parts[2]);
    if (method == 'GET') return _dms.where((m) => m['from'] == peer || m['to'] == peer).toList();
    final Map<String, dynamic> message = {'id': _dms.length + 1, 'from': 1, 'to': peer, 'text': body['text'], 'at': now};
    _dms.insert(0, message);
    return message;
  }
  if (path == '/calls') return {'callId': 'demo-call', 'rate': 60};
  return <String, dynamic>{};
}
