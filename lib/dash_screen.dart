import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:komarla_jewellers/wholesaler_screen.dart';

import 'core/account_menu.dart';
import 'core/audit.dart';
import 'core/brand.dart';
import 'core/tenant_service.dart';
import 'core/theme.dart';
import 'ledger_store.dart';
import 'transaction_math.dart';

class DashScreen extends StatefulWidget {
  const DashScreen({super.key});
  @override
  State<DashScreen> createState() => _DashScreen();
}

class _DashScreen extends State<DashScreen> {
  final FirebaseFirestore _firestore = Get.find<TenantService>().firestore;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  _Sort _sort = _Sort.highestDue;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // Metadata changes too, so the offline banner hears when the server confirms the list.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _wholesalersStream =
      _firestore.collection('wholesalers').snapshots(includeMetadataChanges: true);

  CollectionReference<Map<String, dynamic>> get _wholesalersRef => _firestore.collection('wholesalers');

  void _showError(ScaffoldMessengerState messenger, String message) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  // Writes aren't awaited: Firestore shows them in the list straight away (even offline)
  // and syncs them in the background, so the screen never waits on the network.
  Future<void> _addWholesaler() async {
    final messenger = ScaffoldMessenger.of(context);
    final name = await showDialog<String>(context: context, builder: (context) => const _WholesalerNameDialog());
    if (name == null) return;
    final doc = _wholesalersRef.doc();
    final batch = _firestore.batch()..set(doc, {'name': name, ...Audit.created()});
    Audit.log(batch, 'wholesaler.add', {'wholesalerId': doc.id, 'wholesalerName': name});
    batch.commit().catchError((e) => _showError(messenger, "Couldn't add wholesaler: $e"));
  }

  Future<void> _renameWholesaler(String id, String currentName) async {
    final messenger = ScaffoldMessenger.of(context);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _WholesalerNameDialog(initialName: currentName),
    );
    if (name == null || name == currentName) return;
    final batch = _firestore.batch()..update(_wholesalersRef.doc(id), {'name': name, ...Audit.edited()});
    Audit.log(batch, 'wholesaler.rename', {
      'wholesalerId': id,
      'wholesalerName': name,
      'before': {'name': currentName},
      'after': {'name': name},
    });
    batch.commit().catchError((e) => _showError(messenger, "Couldn't rename wholesaler: $e"));
  }

  /// Deletes the wholesaler together with all its transactions (Firestore doesn't delete
  /// subcollections by itself, which would leave the ledger hidden in the database).
  Future<void> _deleteWholesaler(String id, String name) async {
    final messenger = ScaffoldMessenger.of(context);
    final transactionsRef = _wholesalersRef.doc(id).collection('transactions');
    final QuerySnapshot<Map<String, dynamic>> transactions;
    try {
      // From the server, so no transaction is missed because this phone hasn't cached it.
      transactions = await transactionsRef.get(const GetOptions(source: Source.server));
    } catch (_) {
      _showError(messenger, 'Connect to the internet to delete a wholesaler.');
      return;
    }
    if (!mounted) return;

    final count = transactions.size;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text(count == 0
            ? 'This wholesaler has no transactions. This cannot be undone.'
            : '${count == 1 ? 'Its 1 transaction' : 'All $count of its transactions'} will be deleted '
                'for everyone. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete', style: TextStyle(color: AppColors.due)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    // A batch holds at most 500 writes. The wholesaler goes in the last batch, so if a
    // batch fails it stays listed and the delete can simply be tried again.
    final refs = [for (final doc in transactions.docs) doc.reference, _wholesalersRef.doc(id)];
    for (var start = 0; start < refs.length; start += 450) {
      final batch = _firestore.batch();
      if (start == 0) {
        // Logged first, with every transaction in it, so the ledger can be put back if needed.
        Audit.log(batch, 'wholesaler.delete', {
          'wholesalerId': id,
          'wholesalerName': name,
          'before': {
            'name': name,
            'transactions': [for (final doc in transactions.docs) {...doc.data(), 'id': doc.id}],
          },
        });
      }
      for (final ref in refs.skip(start).take(450)) {
        batch.delete(ref);
      }
      batch.commit().catchError((e) => _showError(messenger, "Couldn't delete $name: $e"));
    }
  }

  // Wholesalers saved before totals were kept get them computed once, in the background.
  static final Set<String> _totalsRequested = {};

  void _ensureTotals(List<_Wholesaler> wholesalers) {
    for (final w in wholesalers.where((w) => !w.hasTotals && _totalsRequested.add(w.id))) {
      recalculateLedger(_firestore, w.id).catchError((e) => debugPrint('Totals not computed for ${w.id}: $e'));
    }
  }

  List<_Wholesaler> _visible(List<_Wholesaler> all) {
    final query = _search.trim().toLowerCase();
    final list = [for (final w in all) if (query.isEmpty || w.name.toLowerCase().contains(query)) w];
    switch (_sort) {
      case _Sort.highestDue:
        list.sort((a, b) {
          final byMetal = b.metal.compareTo(a.metal);
          return byMetal != 0 ? byMetal : b.cash.compareTo(a.cash);
        });
      case _Sort.name:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return list;
  }

  void _showWholesalerActions(_Wholesaler w) {
    final isAdmin = Get.find<TenantService>().isAdmin;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(w.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _renameWholesaler(w.id, w.name);
              },
            ),
            if (isAdmin) // Only admins can delete wholesalers
              ListTile(
                leading: const Icon(Icons.delete_outline, color: AppColors.due),
                title: const Text('Delete', style: TextStyle(color: AppColors.due)),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _deleteWholesaler(w.id, w.name);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tenant = Get.find<TenantService>();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _wholesalersStream,
          builder: (context, snapshot) {
            final all = [for (final doc in snapshot.data?.docs ?? const []) _Wholesaler.fromDoc(doc)];
            _ensureTotals(all);
            final visible = _visible(all);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(name: tenant.client.name, client: tenant.client, count: all.length, loaded: snapshot.hasData),
                _OfflineBanner(offline: snapshot.data?.metadata.isFromCache ?? false),
                if (all.isNotEmpty) _TotalCard(wholesalers: all),
                if (all.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) => setState(() => _search = value),
                            textInputAction: TextInputAction.search,
                            // Otherwise it keeps the cursor, and coming back from a wholesaler
                            // reopens the keyboard.
                            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                            decoration: InputDecoration(
                              hintText: 'Search wholesalers',
                              prefixIcon: const Icon(Icons.search, color: AppColors.muted),
                              suffixIcon: _search.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear search',
                                      icon: const Icon(Icons.close),
                                      onPressed: () => setState(() {
                                        _searchController.clear();
                                        _search = '';
                                      }),
                                    ),
                              contentPadding: const EdgeInsets.symmetric(vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: AppColors.line),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<_Sort>(
                          tooltip: 'Sort',
                          initialValue: _sort,
                          onSelected: (sort) => setState(() => _sort = sort),
                          itemBuilder: (context) => const [
                            PopupMenuItem(value: _Sort.highestDue, child: Text('Highest due first')),
                            PopupMenuItem(value: _Sort.name, child: Text('Name (A–Z)')),
                          ],
                          child: Container(
                            height: 48,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              border: Border.all(color: AppColors.line),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Text(_sort == _Sort.highestDue ? 'Highest due' : 'A–Z',
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                                const SizedBox(width: 4),
                                const Icon(Icons.expand_more, size: 20),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(child: _buildList(snapshot, all, visible)),
              ],
            );
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addWholesaler,
        icon: const Icon(Icons.add),
        label: const Text('Add wholesaler'),
      ),
    );
  }

  Widget _buildList(AsyncSnapshot<QuerySnapshot<Map<String, dynamic>>> snapshot, List<_Wholesaler> all,
      List<_Wholesaler> visible) {
    if (snapshot.hasError) {
      return Center(child: Text("Couldn't load wholesalers: ${snapshot.error}", textAlign: TextAlign.center));
    }
    if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) {
      return const _EmptyMessage(title: 'No wholesalers yet', subtitle: 'Tap Add wholesaler to start a ledger.');
    }
    if (visible.isEmpty) {
      return _EmptyMessage(title: 'No match', subtitle: 'No wholesaler is called "${_search.trim()}".');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96), // Room for the add button
      itemCount: visible.length,
      separatorBuilder: (context, index) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final w = visible[index];
        return _WholesalerTile(
          wholesaler: w,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (context) => WholesalerDetails(wholesalerName: w.name, wholesalerId: w.id)),
          ),
          onLongPress: () => _showWholesalerActions(w),
        );
      },
    );
  }
}

enum _Sort { highestDue, name }

/// A wholesaler with the totals stored on it (see ledger_store.dart).
class _Wholesaler {
  final String id;
  final String name;
  final double metal;
  final double cash;
  final int? count; // null: totals not computed yet
  final DateTime? lastEntry;

  _Wholesaler.fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc)
      : id = doc.id,
        name = doc.data()['name'] as String? ?? '',
        metal = toAmount(doc.data()['metalBalance']),
        cash = toAmount(doc.data()['cashBalance']),
        count = (doc.data()['transactionCount'] as num?)?.toInt(),
        lastEntry = (doc.data()['lastTransactionAt'] as Timestamp?)?.toDate();

  bool get hasTotals => count != null;
  bool get isSettled => hasTotals && roundAmount(metal, metalDecimals) == 0 && roundAmount(cash, cashDecimals) == 0;
}

/// Positive balances are due (red); a negative one is shown with its sign, in green; zero is grey.
Color _balanceColor(double value) => value > 0
    ? AppColors.due
    : value < 0
        ? AppColors.settled
        : AppColors.muted;

class _Header extends StatelessWidget {
  final String name;
  final ClientInfo client;
  final int count;
  final bool loaded;

  const _Header({required this.name, required this.client, required this.count, required this.loaded});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(12), child: ClientLogo(client: client, width: 44)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                if (loaded)
                  Text(count == 1 ? '1 wholesaler' : '$count wholesalers',
                      style: const TextStyle(fontSize: 13, color: AppColors.muted)),
              ],
            ),
          ),
          const AccountMenu(),
        ],
      ),
    );
  }
}

/// Says the list is the copy saved on this phone when the server can't be reached. Waits a few
/// seconds first, since every launch briefly shows saved data before the server answers.
class _OfflineBanner extends StatefulWidget {
  final bool offline;

  const _OfflineBanner({required this.offline});

  @override
  State<_OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<_OfflineBanner> {
  Timer? _timer;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(_OfflineBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.offline != oldWidget.offline) _update();
  }

  void _update() {
    _timer?.cancel();
    if (widget.offline) {
      _timer = Timer(const Duration(seconds: 5), () => setState(() => _shown = true));
    } else {
      _shown = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: AppColors.plumTint, borderRadius: BorderRadius.circular(10)),
      child: const Row(
        children: [
          Icon(Icons.cloud_off, size: 18, color: AppColors.plum),
          SizedBox(width: 8),
          Expanded(
            child: Text('Offline – showing saved data. Try mobile data if this stays.',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.plum)),
          ),
        ],
      ),
    );
  }
}

class _TotalCard extends StatelessWidget {
  final List<_Wholesaler> wholesalers;

  const _TotalCard({required this.wholesalers});

  @override
  Widget build(BuildContext context) {
    final metal = wholesalers.fold<double>(0, (total, w) => total + w.metal);
    final cash = wholesalers.fold<double>(0, (total, w) => total + w.cash);
    Widget amount(String label, String value, String? unit) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12, color: AppColors.plumOnDark)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: value),
                    if (unit != null)
                      TextSpan(text: ' $unit', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                  ]),
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white, fontFeatures: tabularFigures),
                ),
              ),
            ],
          ),
        );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(color: AppColors.plum, borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Total due from all wholesalers',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.plumOnDark)),
              ),
              Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(color: AppColors.gold, shape: BoxShape.circle)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              amount('Metal', formatGrams(metal), 'gms'),
              const SizedBox(width: 12),
              amount('Cash', formatRupees(cash), null),
            ],
          ),
        ],
      ),
    );
  }
}

class _WholesalerTile extends StatelessWidget {
  final _Wholesaler wholesaler;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _WholesalerTile({required this.wholesaler, required this.onTap, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final w = wholesaler;
    final subtitle = !w.hasTotals
        ? ' '
        : w.lastEntry == null
            ? 'No entries yet'
            : 'Last entry ${DateFormat('d MMM yyyy').format(w.lastEntry!)}';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                  ],
                ),
              ),
              if (w.isSettled)
                const _Pill(text: 'Settled', color: AppColors.settled, background: AppColors.settledTint)
              else if (w.hasTotals)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${formatGrams(w.metal)} gms',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: _balanceColor(w.metal),
                            fontFeatures: tabularFigures)),
                    const SizedBox(height: 2),
                    Text(formatRupees(w.cash),
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: _balanceColor(w.cash),
                            fontFeatures: tabularFigures)),
                  ],
                ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;
  final Color background;

  const _Pill({required this.text, required this.color, required this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  final String title;
  final String subtitle;

  const _EmptyMessage({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
          ],
        ),
      ),
    );
  }
}

/// Asks for a wholesaler's name. Returns the trimmed name, or null if cancelled.
class _WholesalerNameDialog extends StatefulWidget {
  final String? initialName;

  const _WholesalerNameDialog({this.initialName});

  @override
  State<_WholesalerNameDialog> createState() => _WholesalerNameDialogState();
}

class _WholesalerNameDialogState extends State<_WholesalerNameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialName);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initialName == null ? 'Add Wholesaler' : 'Edit Wholesaler'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: 'Wholesaler Name',
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _save, child: const Text('OK')),
      ],
    );
  }
}
