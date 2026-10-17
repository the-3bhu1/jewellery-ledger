import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komarla_jewellers/transaction_math.dart';
import 'package:komarla_jewellers/transactions_pdf.dart';

void main() {
  test('PDF builds with and without notes', () async {
    List<Map<String, dynamic>> ledger(String note) {
      final list = [
        {'id': 'a', 'date': Timestamp.fromDate(DateTime(2026, 1, 1)), 'transactionType': 'Lend', 'metalGivenTaken': 10.0, 'cashGivenTaken': 100.0, 'customMessage': note},
        {'id': 'b', 'date': Timestamp.fromDate(DateTime(2026, 2, 1)), 'transactionType': 'Paid Back', 'metalGivenTaken': -4.0, 'cashGivenTaken': 0.0, 'customMessage': ''},
      ];
      applyRunningBalances(list);
      return list;
    }
    final out = Platform.environment['PDF_OUT'];
    for (final note in ['', 'Old gold']) {
      final bytes = await buildTransactionsPdf(wholesalerName: 'Test', transactions: ledger(note));
      expect(bytes.length, greaterThan(1000));
      if (out != null) File('$out/${note.isEmpty ? 'no_notes' : 'with_notes'}.pdf').writeAsBytesSync(bytes);
    }
  });
}
