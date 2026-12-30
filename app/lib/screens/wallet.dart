import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

class WalletView extends StatefulWidget {
  const WalletView({super.key});
  @override
  State<WalletView> createState() => _WalletViewState();
}

class _WalletViewState extends State<WalletView> {
  Map? wallet;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() => attempt(context, () async {
        final data = await Api.get('/wallet');
        if (mounted) setState(() => wallet = data);
      });

  /// Real purchase: pay to the shown account, then submit the transaction ID
  Future<void> buy(Map pack) async {
    final List methods = wallet!['methods'];
    if (methods.isEmpty) return toast(context, 'Payments are not set up yet');
    var method = methods.first;
    final txn = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: Text('${pack['coins']} coins for ${wallet!['currency']} ${pack['price']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, children: [
              for (final m in methods)
                ChoiceChip(label: Text(m['name']), selected: m == method, onSelected: (_) => setDialog(() => method = m)),
            ]),
            const SizedBox(height: 12),
            const Text('Send the exact amount to:'),
            SelectableText('${method['account']}', style: Theme.of(c).textTheme.titleMedium),
            TextField(controller: txn, decoration: const InputDecoration(labelText: 'Transaction ID from your receipt')),
            const SizedBox(height: 8),
            const Text('Coins are added after the payment is checked.'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Submit')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await attempt(context, () async {
      await Api.post('/wallet/topup', {'packId': pack['id'], 'method': method['id'], 'txnId': txn.text});
      if (mounted) toast(context, 'Sent for checking');
    });
    load();
  }

  Future<void> withdraw() async {
    final amount = TextEditingController(), account = TextEditingController();
    var method = 'easypaisa';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: const Text('Withdraw Gold'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, children: [
              for (final m in const {'easypaisa': 'Easypaisa', 'jazzcash': 'JazzCash', 'bank': 'Bank'}.entries)
                ChoiceChip(label: Text(m.value), selected: m.key == method, onSelected: (_) => setDialog(() => method = m.key)),
            ]),
            TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Gold (minimum ${wallet!['minWithdraw']})')),
            TextField(controller: account, decoration: const InputDecoration(labelText: 'Account number')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Request')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await attempt(context, () async {
      await Api.post('/wallet/withdraw', {'gold': int.tryParse(amount.text) ?? 0, 'method': method, 'account': account.text});
      if (mounted) toast(context, 'Withdrawal requested');
    });
    load();
  }

  Widget balance(String emoji, String label, Object? value, Color color) => Expanded(
        child: Card(
          color: color,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Text(emoji, style: const TextStyle(fontSize: 32)),
              Text('$value', style: Theme.of(context).textTheme.headlineMedium),
              Text(label),
            ]),
          ),
        ),
      );

  String date(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);
  String signed(int n, String unit) => n == 0 ? '' : '${n > 0 ? '+' : ''}$n $unit ';

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    if (w == null) return Center(child: TextButton(onPressed: load, child: const Text('Load wallet')));
    final title = Theme.of(context).textTheme.titleLarge;
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          balance('🪙', 'Coins', w['coins'], const Color(0xFF4C1D95)),
          balance('🥇', 'Gold', w['gold'], const Color(0xFF854D0E)),
        ]),
        const SizedBox(height: 16),
        Text('Buy coins', style: title),
        for (final p in w['packs'])
          ListTile(
            leading: const Text('🪙', style: TextStyle(fontSize: 24)),
            title: Text('${p['coins']} coins'),
            trailing: FilledButton(onPressed: () => buy(p), child: Text('${w['currency']} ${p['price']}')),
          ),
        if (w['devTopup'])
          TextButton(
            onPressed: () => attempt(context, () async {
              await Api.post('/wallet/dev-topup');
              load();
            }),
            child: const Text('Free test coins (+1000)'),
          ),
        OutlinedButton(onPressed: withdraw, child: const Text('Withdraw Gold')),
        const SizedBox(height: 16),
        Text('Requests', style: title),
        for (final p in w['purchases'])
          ListTile(dense: true, title: Text('Buy ${p['coins']} coins'), subtitle: Text(date(p['at'])), trailing: Text(p['status'])),
        for (final x in w['withdrawals'])
          ListTile(dense: true, title: Text('Withdraw ${x['gold']} Gold'), subtitle: Text(date(x['at'])), trailing: Text(x['status'])),
        Text('History', style: title),
        for (final h in w['history'])
          ListTile(
            dense: true,
            title: Text('${signed(h['coins'], 'coins')}${signed(h['gold'], 'Gold')}'),
            subtitle: Text('${'${h['reason']}'.split(':').take(2).join(' ').replaceAll('_', ' ')}  •  ${date(h['at'])}'),
          ),
      ]),
    );
  }
}
