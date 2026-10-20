import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'transaction_math.dart';

/// Rewrites a wholesaler's stored running balances and totals where they differ from what
/// [docs] (all its transactions) add up to. Returns without writing when everything matches.
///
/// The app always shows balances it computes itself (see applyRunningBalances); the stored
/// copies are for the wholesaler list (`metalBalance`, `cashBalance`, `transactionCount`,
/// `lastTransactionAt` on the wholesaler), other phones and older app versions. Writes go in
/// atomic batches of 450 and are not waited on: Firestore sends them when there's a
/// connection. If one fails, the copies stay stale until the next sync corrects them.
///
/// [storedTotals] is the wholesaler document's data, or null to always write the totals.
void syncLedger(
  FirebaseFirestore firestore,
  String wholesalerId,
  List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  Map<String, dynamic>? storedTotals,
) {
  final transactions = [
    for (final doc in docs) {...doc.data(), 'id': doc.id},
  ];
  final byId = {for (final doc in docs) doc.id: doc};
  applyRunningBalances(transactions);

  final changed = transactions.where((t) {
    final old = byId[t['id']]!.data();
    return toAmount(old['metalBalance']) != t['metalBalance'] || toAmount(old['cashBalance']) != t['cashBalance'];
  }).toList();

  final totals = {
    'metalBalance': transactions.isEmpty ? 0.0 : transactions.last['metalBalance'],
    'cashBalance': transactions.isEmpty ? 0.0 : transactions.last['cashBalance'],
    'transactionCount': transactions.length,
    'lastTransactionAt': transactions.isEmpty ? null : transactions.last['date'],
  };
  final totalsChanged = storedTotals == null ||
      toAmount(storedTotals['metalBalance']) != totals['metalBalance'] ||
      toAmount(storedTotals['cashBalance']) != totals['cashBalance'] ||
      storedTotals['transactionCount'] != totals['transactionCount'] ||
      storedTotals['lastTransactionAt'] != totals['lastTransactionAt'];
  if (changed.isEmpty && !totalsChanged) return;

  final wholesalerRef = firestore.collection('wholesalers').doc(wholesalerId);
  // The totals go in the last batch.
  for (var start = 0; start == 0 || start < changed.length; start += 450) {
    final batch = firestore.batch();
    for (final t in changed.skip(start).take(450)) {
      batch.update(byId[t['id']]!.reference, {
        'metalBalance': t['metalBalance'],
        'cashBalance': t['cashBalance'],
      });
    }
    if (start + 450 >= changed.length && totalsChanged) batch.update(wholesalerRef, totals);
    batch.commit().catchError((e) => debugPrint('Stored balances not updated: $e'));
  }
}

/// Reads all of a wholesaler's transactions and syncs its stored balances and totals.
/// Used for wholesalers saved before totals were kept. Reads from the server only (fails
/// offline), since the cache may hold only part of the ledger.
Future<void> recalculateLedger(FirebaseFirestore firestore, String wholesalerId) async {
  final snapshot = await firestore
      .collection('wholesalers')
      .doc(wholesalerId)
      .collection('transactions')
      .get(const GetOptions(source: Source.server));
  syncLedger(firestore, wholesalerId, snapshot.docs, null);
}
