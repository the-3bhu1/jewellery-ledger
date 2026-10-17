import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

/// Metal is tracked to 3 decimals (milligrams), cash to 2 (paise).
const int metalDecimals = 3;
const int cashDecimals = 2;

/// Reads a stored amount whether Firestore holds it as a whole number or a decimal.
double toAmount(dynamic value) => (value as num?)?.toDouble() ?? 0.0;

/// Rounds away floating-point noise (0.1 + 0.2) and turns -0.0 into 0.0.
double roundAmount(double value, int decimals) {
  final rounded = double.parse(value.toStringAsFixed(decimals));
  return rounded == 0 ? 0.0 : rounded;
}

String formatAmount(double value, int decimals) => roundAmount(value, decimals).toStringAsFixed(decimals);

// Indian digit grouping: 3,61,804.00
final _rupeeFormat = NumberFormat('#,##,##0.00', 'en_IN');
final _gramFormat = NumberFormat('#,##,##0.000', 'en_IN');

/// e.g. ₹3,61,804.00, or −₹600.00 for a negative amount.
String formatRupees(double value) {
  final rounded = roundAmount(value, cashDecimals);
  return '${rounded < 0 ? '−' : ''}₹${_rupeeFormat.format(rounded.abs())}';
}

/// e.g. 1,071.350, or −780.000 (the unit is added by the caller).
String formatGrams(double value) {
  final rounded = roundAmount(value, metalDecimals);
  return '${rounded < 0 ? '−' : ''}${_gramFormat.format(rounded.abs())}';
}

/// Oldest first. Ties (same date and time) are broken by document id, which is also how
/// Firestore orders them, so every phone computes the same order.
int compareTransactions(Map<String, dynamic> a, Map<String, dynamic> b) {
  final byDate = (a['date'] as Timestamp).compareTo(b['date'] as Timestamp);
  return byDate != 0 ? byDate : (a['id'] as String).compareTo(b['id'] as String);
}

/// Sorts [transactions] and sets each one's running 'metalBalance' and 'cashBalance'
/// from the amounts alone, so displayed balances never depend on stored ones being current.
void applyRunningBalances(List<Map<String, dynamic>> transactions) {
  transactions.sort(compareTransactions);
  var metal = 0.0;
  var cash = 0.0;
  for (final transaction in transactions) {
    metal = roundAmount(metal + toAmount(transaction['metalGivenTaken']), metalDecimals);
    cash = roundAmount(cash + toAmount(transaction['cashGivenTaken']), cashDecimals);
    transaction['metalBalance'] = metal;
    transaction['cashBalance'] = cash;
  }
}
