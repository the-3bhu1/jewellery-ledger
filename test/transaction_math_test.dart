import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komarla_jewellers/transaction_math.dart';

Map<String, dynamic> tx(String id, DateTime date, num metal, num cash) => {
      'id': id,
      'date': Timestamp.fromDate(date),
      'metalGivenTaken': metal,
      'cashGivenTaken': cash,
    };

void main() {
  test('running balances follow Lend (+) and Paid Back (−) in date order', () {
    // The Kalpana Ornaments example from the app: 832 + 104 − 780 = 156 gms.
    final list = [
      tx('c', DateTime(2026, 3, 3), -780.0, -0.0),
      tx('a', DateTime(2026, 1, 1), 832.0, 2732.0),
      tx('b', DateTime(2026, 2, 2), 104.0, 472.0),
    ];
    applyRunningBalances(list);
    expect(list.map((t) => t['id']), ['a', 'b', 'c']);
    expect(list.map((t) => t['metalBalance']), [832.0, 936.0, 156.0]);
    expect(list.map((t) => t['cashBalance']), [2732.0, 3204.0, 3204.0]);
  });

  test('same date and time: ordered by id, like Firestore', () {
    final same = DateTime(2026, 5, 5, 10, 30);
    final list = [tx('z', same, 1, 0), tx('m', same, 2, 0), tx('a', same, 3, 0)];
    applyRunningBalances(list);
    expect(list.map((t) => t['id']), ['a', 'm', 'z']);
    expect(list.map((t) => t['metalBalance']), [3.0, 5.0, 6.0]);
  });

  test('whole-number amounts (int in Firestore) do not crash', () {
    final list = [tx('a', DateTime(2026), 100, 500), tx('b', DateTime(2027), -40, -200)];
    applyRunningBalances(list);
    expect(list.last['metalBalance'], 60.0);
    expect(list.last['cashBalance'], 300.0);
  });

  test('missing amounts count as zero', () {
    final list = [
      {'id': 'a', 'date': Timestamp.fromDate(DateTime(2026))},
      tx('b', DateTime(2027), 5, 5),
    ];
    applyRunningBalances(list);
    expect(list.first['metalBalance'], 0.0);
    expect(list.last['metalBalance'], 5.0);
  });

  test('no floating-point drift: 0.1 + 0.2 gms is 0.3', () {
    final list = [tx('a', DateTime(2026), 0.1, 0.1), tx('b', DateTime(2027), 0.2, 0.2)];
    applyRunningBalances(list);
    expect(list.last['metalBalance'], 0.3);
    expect(list.last['cashBalance'], 0.3);
  });

  test('balances that return to zero show 0, never -0', () {
    final list = [tx('a', DateTime(2026), 12.345, 99.99), tx('b', DateTime(2027), -12.345, -99.99)];
    applyRunningBalances(list);
    expect(formatAmount(toAmount(list.last['metalBalance']), metalDecimals), '0.000');
    expect(formatAmount(toAmount(list.last['cashBalance']), cashDecimals), '0.00');
    expect(formatAmount(-0.0, cashDecimals), '0.00');
  });

  test('rounding: metal to 3 decimals, cash to 2', () {
    expect(roundAmount(1.23456, metalDecimals), 1.235);
    expect(roundAmount(10.005, cashDecimals), 10.01);
    expect(roundAmount(-0.0001, metalDecimals), 0.0);
  });

  test('Indian number format for rupees and grams', () {
    expect(formatRupees(361804), '₹3,61,804.00');
    expect(formatRupees(12345678.5), '₹1,23,45,678.50');
    expect(formatRupees(-600), '−₹600.00');
    expect(formatRupees(-0.001), '₹0.00');
    expect(formatGrams(1071.35), '1,071.350');
    expect(formatGrams(-780), '−780.000');
    expect(formatGrams(0.1 + 0.2), '0.300');
  });
}
