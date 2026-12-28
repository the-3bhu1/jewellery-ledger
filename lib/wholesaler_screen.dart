import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'core/audit.dart';
import 'core/tenant_service.dart';
import 'core/theme.dart';
import 'ledger_store.dart';
import 'transaction_dialog.dart';
import 'transaction_math.dart';
import 'transactions_pdf.dart';

/// A wholesaler's ledger, passbook style: oldest at the top, newest at the bottom. It opens
/// on the latest entries; scrolling up shows older ones.
class WholesalerDetails extends StatefulWidget {
  final String wholesalerName;
  final String wholesalerId;

  const WholesalerDetails({required this.wholesalerName, required this.wholesalerId, super.key});

  @override
  State<WholesalerDetails> createState() => _WholesalerDetails();
}

enum _Filter { all, lend, paidBack }

class _WholesalerDetails extends State<WholesalerDetails> {
  final FirebaseFirestore _firestore = Get.find<TenantService>().firestore;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  List<Map<String, dynamic>> _transactions = [];

  double _latestMetalBalance = 0;
  double _latestCashBalance = 0;
  _Filter _filter = _Filter.all;
  bool _searching = false;
  bool _showJumpToLatest = false;

  CollectionReference<Map<String, dynamic>> get _transactionsRef =>
      _firestore.collection('wholesalers').doc(widget.wholesalerId).collection('transactions');
  // Metadata changes too, so the screen hears when cached data is confirmed by the server
  // (by default Firestore only reports changed documents).
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _transactionsStream =
      _transactionsRef.snapshots(includeMetadataChanges: true);

  // Keep the stored balances and the list's totals in step with this ledger, on every change
  // (including ones saved offline and ones from other phones).
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _syncSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _totalsSubscription;
  Map<String, dynamic>? _storedTotals;
  List<QueryDocumentSnapshot<Map<String, dynamic>>>? _latestDocs;

  void _sync() {
    final docs = _latestDocs;
    if (docs == null || _storedTotals == null) return;
    syncLedger(_firestore, widget.wholesalerId, docs, _storedTotals);
  }

  @override
  void initState() {
    super.initState();
    // The list is reversed, so offset 0 is the latest entry at the bottom.
    _scrollController.addListener(() {
      final show = _scrollController.offset > 400;
      if (show != _showJumpToLatest) setState(() => _showJumpToLatest = show);
    });
    _searchController.addListener(() => setState(() {}));
    _totalsSubscription = _firestore.collection('wholesalers').doc(widget.wholesalerId).snapshots().listen((doc) {
      _storedTotals = doc.data() ?? {};
      _sync();
    }, onError: (_) {});
    _syncSubscription = _transactionsRef.snapshots(includeMetadataChanges: true).listen((snapshot) {
      // A phone that can't reach the server answers from its cache, which may hold only some
      // of this ledger, or none of it. Syncing from that would store zeros ("Settled").
      // Changes saved offline are synced once the server's copy arrives, which only raises an
      // event when metadata changes are included.
      if (snapshot.metadata.isFromCache) return;
      _latestDocs = snapshot.docs;
      _sync();
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _syncSubscription?.cancel();
    _totalsSubscription?.cancel();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Applies [write] without waiting for the server (stored balances follow via [_sync]).
  ///
  /// Firestore shows the change on screen straight away (even offline) and sends it when
  /// there's a connection. Waiting for the server instead would leave the screen stuck on
  /// weak internet, and people would enter the same transaction twice.
  void _applyWrite(Future<void> write, String errorMessage) {
    final messenger = ScaffoldMessenger.of(context); // Still works if this screen is closed
    write.catchError((e) => messenger.showSnackBar(SnackBar(content: Text('$errorMessage: $e'))));
  }

  Map<String, dynamic> _logDetails(String transactionId) => {
        'wholesalerId': widget.wholesalerId,
        'wholesalerName': widget.wholesalerName,
        'transactionId': transactionId,
      };

  Future<void> _addTransaction() async {
    final result = await showTransactionSheet(
      context,
      wholesalerName: widget.wholesalerName,
      finalMetal: _latestMetalBalance,
      finalCash: _latestCashBalance,
    );
    final input = result?.input;
    if (input == null || !mounted) return;
    final doc = _transactionsRef.doc();
    final batch = _firestore.batch()..set(doc, {...input.toFirestore(), 'id': doc.id, ...Audit.created()});
    Audit.log(batch, 'transaction.add', {..._logDetails(doc.id), 'after': input.toFirestore()});
    _applyWrite(batch.commit(), "Couldn't save transaction");
    if (_scrollController.hasClients) {
      _scrollController.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  Future<void> _openTransaction(Map<String, dynamic> transaction) async {
    final result = await showTransactionSheet(
      context,
      wholesalerName: widget.wholesalerName,
      finalMetal: _latestMetalBalance,
      finalCash: _latestCashBalance,
      initial: transaction,
      canDelete: Get.find<TenantService>().isAdmin, // Only admins can delete transactions
    );
    if (result == null || !mounted) return;
    final id = transaction['id'] as String;
    final input = result.input;
    if (result.delete) {
      final batch = _firestore.batch()..delete(_transactionsRef.doc(id));
      // The log keeps the full transaction, so a deleted one can be put back if needed.
      Audit.log(batch, 'transaction.delete', {
        ..._logDetails(id),
        'before': {...transaction}..remove('id'),
      });
      _applyWrite(batch.commit(), "Couldn't delete transaction");
    } else if (input != null) {
      final batch = _firestore.batch()..update(_transactionsRef.doc(id), {...input.toFirestore(), ...Audit.edited()});
      Audit.log(batch, 'transaction.edit', {
        ..._logDetails(id),
        'before': Audit.transactionValues(transaction),
        'after': input.toFirestore(),
      });
      _applyWrite(batch.commit(), "Couldn't save transaction");
    }
  }

  void _showDownloadOptions() {
    if (_transactions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No transactions to download')),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Download PDF', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('All transactions'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _downloadPdf();
              },
            ),
            ListTile(
              leading: const Icon(Icons.date_range),
              title: const Text('Choose from and to dates'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                final firstDate = _transactions.first['date'].toDate() as DateTime;
                final lastDate = _transactions.last['date'].toDate() as DateTime;
                final now = DateTime.now();
                final range = await showDateRangePicker(
                  context: context,
                  firstDate: firstDate.isBefore(DateTime(2015)) ? firstDate : DateTime(2015),
                  lastDate: lastDate.isAfter(now) ? lastDate : now,
                  initialDateRange: DateTimeRange(start: firstDate, end: lastDate),
                  helpText: 'Select From & To Dates',
                );
                if (range != null) {
                  _downloadPdf(from: range.start, to: range.end);
                }
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  String get _pdfName => widget.wholesalerName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');

  Future<void> _downloadPdf({DateTime? from, DateTime? to}) async {
    try {
      final bytes = await buildTransactionsPdf(
        wholesalerName: widget.wholesalerName,
        transactions: _transactions,
        from: from,
        to: to,
      );
      final dateFormat = DateFormat('dd-MM-yyyy');
      final suffix = from == null ? 'all' : '${dateFormat.format(from)}_to_${dateFormat.format(to!)}';
      final filename = '${_pdfName}_transactions_$suffix.pdf';
      // Opens the system "Save to" dialog so the user can pick a folder on the device (e.g. Downloads).
      final savedUri = await FilePicker.saveFile(
        fileName: filename,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Save Transactions PDF',
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved $filename'),
            // Snackbars with an action persist by default; auto-dismiss instead.
            persist: false,
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'Share',
              onPressed: () => Printing.sharePdf(bytes: bytes, filename: filename),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to create PDF: $e')),
        );
      }
    }
  }

  /// Shares the full statement (e.g. on WhatsApp) straight from the share sheet.
  Future<void> _shareStatement() async {
    if (_transactions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No transactions to share')));
      return;
    }
    try {
      final bytes = await buildTransactionsPdf(wholesalerName: widget.wholesalerName, transactions: _transactions);
      await Printing.sharePdf(bytes: bytes, filename: '${_pdfName}_statement.pdf');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't share the statement: $e")));
      }
    }
  }

  bool _matches(Map<String, dynamic> t) {
    final isPaidBack = t['transactionType'] == 'Paid Back';
    if (_filter == _Filter.lend && isPaidBack) return false;
    if (_filter == _Filter.paidBack && !isPaidBack) return false;
    final query = _searchController.text.trim().toLowerCase();
    if (!_searching || query.isEmpty) return true;
    final date = t['date'].toDate() as DateTime;
    final metal = toAmount(t['metalGivenTaken']).abs();
    final cash = toAmount(t['cashGivenTaken']).abs();
    return [
      t['customMessage'] as String? ?? '',
      DateFormat('d MMM yyyy').format(date),
      formatGrams(metal),
      formatAmount(metal, metalDecimals),
      formatRupees(cash),
      formatAmount(cash, cashDecimals),
    ].any((text) => text.toLowerCase().contains(query));
  }

  @override
  Widget build(BuildContext context) {
    // One live stream feeds the list and the balance bar, so they always agree.
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _transactionsStream,
      builder: (context, snapshot) {
        _transactions = [
          for (final doc in snapshot.data?.docs ?? <QueryDocumentSnapshot<Map<String, dynamic>>>[])
            {...doc.data(), 'id': doc.id},
        ];
        // Balances are computed from the amounts on every update, so they're always right,
        // even while another phone is still rewriting the stored ones.
        applyRunningBalances(_transactions);
        _latestMetalBalance = _transactions.isEmpty ? 0 : toAmount(_transactions.last['metalBalance']);
        _latestCashBalance = _transactions.isEmpty ? 0 : toAmount(_transactions.last['cashBalance']);

        return Scaffold(
          appBar: _searching ? _searchBar() : _titleBar(),
          body: Column(
            children: [
              if (_transactions.isNotEmpty) _filterChips(),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: _buildBody(snapshot)),
                    if (_showJumpToLatest)
                      Positioned(
                        bottom: 12,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: FilledButton.icon(
                            onPressed: () => _scrollController.animateTo(0,
                                duration: const Duration(milliseconds: 400), curve: Curves.easeOut),
                            icon: const Icon(Icons.arrow_downward, size: 18),
                            label: const Text('Jump to latest'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.ink,
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                  fontFamily: appFontFamily, fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: _BalanceBar(
            metal: _latestMetalBalance,
            cash: _latestCashBalance,
            // Until the list has loaded, the "after saving" preview wouldn't know the balance.
            onAdd: snapshot.hasData && !(_transactions.isEmpty && snapshot.data!.metadata.isFromCache)
                ? _addTransaction
                : null,
          ),
        );
      },
    );
  }

  PreferredSizeWidget _titleBar() => AppBar(
        title: Text(widget.wholesalerName, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Search transactions',
            icon: const Icon(Icons.search),
            onPressed: () => setState(() => _searching = true),
          ),
          IconButton(tooltip: 'Share statement', icon: const Icon(Icons.share_outlined), onPressed: _shareStatement),
          IconButton(
              tooltip: 'Download PDF', icon: const Icon(Icons.file_download_outlined), onPressed: _showDownloadOptions),
        ],
      );

  PreferredSizeWidget _searchBar() => AppBar(
        leading: IconButton(
          tooltip: 'Close search',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => setState(() {
            _searching = false;
            _searchController.clear();
          }),
        ),
        title: TextField(
          controller: _searchController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          // Otherwise it keeps the cursor, and closing a dialog or screen reopens the keyboard.
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          decoration: const InputDecoration(
            hintText: 'Note, amount or date',
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
        ),
      );

  Widget _filterChips() {
    Widget chip(String label, _Filter value) => ChoiceChip(
          label: Text(label),
          selected: _filter == value,
          onSelected: (_) => setState(() => _filter = value),
          labelStyle: TextStyle(
            fontFamily: appFontFamily,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: _filter == value ? Colors.white : AppColors.ink,
          ),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Wrap(
        spacing: 8,
        children: [chip('All', _Filter.all), chip('Lend', _Filter.lend), chip('Paid back', _Filter.paidBack)],
      ),
    );
  }

  /// Messages fill the body so they're centred on screen; only the list scrolls.
  Widget _buildBody(AsyncSnapshot<QuerySnapshot<Map<String, dynamic>>> snapshot) {
    if (snapshot.hasError) {
      return Center(child: Text("Couldn't load transactions: ${snapshot.error}", textAlign: TextAlign.center));
    }
    if (!snapshot.hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_transactions.isEmpty && snapshot.data!.metadata.isFromCache) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text("Couldn't reach the server. Check the internet connection.",
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
        ),
      );
    }
    if (_transactions.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('No transactions yet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            SizedBox(height: 6),
            Text('Tap Add to record the first one.', style: TextStyle(color: AppColors.muted)),
          ],
        ),
      );
    }
    final shown = _transactions.where(_matches).toList();
    if (shown.isEmpty) {
      return const Center(child: Text('No matching transactions', style: TextStyle(color: AppColors.muted)));
    }

    // Month groups, newest first: the list is reversed so it starts at the bottom (latest).
    final groups = <({String label, List<Map<String, dynamic>> items})>[];
    for (final t in shown.reversed) {
      final label = DateFormat('MMMM yyyy').format(t['date'].toDate() as DateTime).toUpperCase();
      if (groups.isEmpty || groups.last.label != label) groups.add((label: label, items: []));
      groups.last.items.insert(0, t); // Oldest first within the month
    }
    // A short ledger starts at the top (shrinkWrap sizes the list to its content); once it
    // fills the screen, the list takes the full height and opens at the latest entries.
    return Align(
      alignment: Alignment.topCenter,
      child: ListView.builder(
        controller: _scrollController,
        reverse: true,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        itemCount: groups.length,
        itemBuilder: (context, index) {
          final group = groups[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                child: Text(group.label,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.muted, letterSpacing: 0.4)),
              ),
              Card(
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.line),
                ),
                child: Column(
                  children: [
                    for (final (i, t) in group.items.indexed) ...[
                      if (i > 0) const Divider(),
                      _TransactionRow(transaction: t, onTap: () => _openTransaction(t)),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One compact passbook line: date, type and note on the left; amount and balance after it on the right.
class _TransactionRow extends StatelessWidget {
  final Map<String, dynamic> transaction;
  final VoidCallback onTap;

  const _TransactionRow({required this.transaction, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = transaction;
    final date = t['date'].toDate() as DateTime;
    final isPaidBack = t['transactionType'] == 'Paid Back';
    final metal = toAmount(t['metalGivenTaken']);
    final cash = toAmount(t['cashGivenTaken']);
    final amount = [
      '${formatGrams(metal)} gms',
      if (roundAmount(cash, cashDecimals) != 0) formatRupees(cash),
    ].join(' · ');
    final balance = '${formatGrams(toAmount(t['metalBalance']))} · ${formatRupees(toAmount(t['cashBalance']))}';
    final message = t['customMessage'] as String? ?? '';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Column(
                children: [
                  Text(DateFormat('dd').format(date),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.1)),
                  Text(DateFormat('MMM').format(date),
                      style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.1)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(isPaidBack ? 'Paid back' : 'Lend',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isPaidBack ? AppColors.settled : AppColors.plum)),
                  if (message.isNotEmpty)
                    Text(message,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(amount,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: tabularFigures)),
                Text('Bal $balance',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.muted, fontFeatures: tabularFigures)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Due (positive) in red, in credit (negative) in green, zero in grey.
Color _amountColor(double value) => roundAmount(value, metalDecimals) > 0
    ? AppColors.due
    : roundAmount(value, metalDecimals) < 0
        ? AppColors.settled
        : AppColors.muted;

/// Pinned at the bottom, next to the latest entries: the current balance and the Add button.
class _BalanceBar extends StatelessWidget {
  final double metal;
  final double cash;
  final VoidCallback? onAdd;

  const _BalanceBar({required this.metal, required this.cash, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final settled = roundAmount(metal, metalDecimals) == 0 && roundAmount(cash, cashDecimals) == 0;
    final due = roundAmount(metal, metalDecimals) > 0 || roundAmount(cash, cashDecimals) > 0;
    final color = due ? AppColors.due : AppColors.settled;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Text('Balance',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: due ? AppColors.dueTint : AppColors.settledTint,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(due ? 'Due' : (settled ? 'Settled' : 'In credit'),
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: '${formatGrams(metal)} gms', style: TextStyle(color: _amountColor(metal))),
                          const TextSpan(text: ' · ', style: TextStyle(color: AppColors.muted)),
                          TextSpan(text: formatRupees(cash), style: TextStyle(color: _amountColor(cash))),
                        ]),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFeatures: tabularFigures),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add'),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 18)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
