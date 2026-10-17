import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

double _num(dynamic value) => (value as num?)?.toDouble() ?? 0.0;

/// Builds a PDF statement of [transactions] for [wholesalerName].
///
/// [transactions] must be sorted by date (oldest first). When [from] and [to] are
/// given, only transactions within them (inclusive of both days) are listed, and the
/// balances carried in from before [from] are shown as the opening balance.
Future<Uint8List> buildTransactionsPdf({
  required String wholesalerName,
  required List<Map<String, dynamic>> transactions,
  DateTime? from,
  DateTime? to,
}) async {
  final dateFormat = DateFormat('dd MMM yyyy');

  bool inRange(DateTime date) {
    if (from != null && date.isBefore(DateTime(from.year, from.month, from.day))) return false;
    if (to != null && !date.isBefore(DateTime(to.year, to.month, to.day + 1))) return false;
    return true;
  }

  final before = transactions.where((t) {
    final date = t['date'].toDate() as DateTime;
    return from != null && date.isBefore(DateTime(from.year, from.month, from.day));
  }).toList();
  final selected = transactions.where((t) => inRange(t['date'].toDate() as DateTime)).toList();

  final openingMetal = before.isEmpty ? 0.0 : _num(before.last['metalBalance']);
  final openingCash = before.isEmpty ? 0.0 : _num(before.last['cashBalance']);
  final closingMetal = selected.isEmpty ? openingMetal : _num(selected.last['metalBalance']);
  final closingCash = selected.isEmpty ? openingCash : _num(selected.last['cashBalance']);
  final totalMetal = selected.fold<double>(0, (sum, t) => sum + _num(t['metalGivenTaken']));
  final totalCash = selected.fold<double>(0, (sum, t) => sum + _num(t['cashGivenTaken']));
  // The note column is left out when none of the listed transactions has a note.
  final hasNotes = selected.any((t) => (t['customMessage'] as String? ?? '').trim().isNotEmpty);

  final period = (from == null && to == null)
      ? 'All transactions'
      : '${dateFormat.format(from!)} to ${dateFormat.format(to!)}';

  final doc = pw.Document(title: '$wholesalerName - Transactions');

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(28),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(wholesalerName, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Transactions: $period', style: const pw.TextStyle(fontSize: 11)),
              pw.Text('Generated: ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now())}',
                  style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
            ],
          ),
          pw.Divider(),
        ],
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ),
      build: (context) => [
        if (from != null)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Text(
              'Opening Balance: ${openingMetal.toStringAsFixed(3)} gms  |  ${openingCash.toStringAsFixed(2)} Rs',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
        if (selected.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 20),
            child: pw.Text('No transactions in this period.'),
          )
        else
          pw.TableHelper.fromTextArray(
            headers: [
              'S.No',
              'Date',
              'Transaction Type',
              'Metal Given/Taken',
              'Metal Balance',
              'Cash Given/Taken',
              'Cash Balance',
              if (hasNotes) 'Custom Message',
            ],
            data: [
              for (var i = 0; i < selected.length; i++)
                [
                  '${i + 1}',
                  dateFormat.format(selected[i]['date'].toDate()),
                  selected[i]['transactionType'] ?? '',
                  '${_num(selected[i]['metalGivenTaken']).toStringAsFixed(3)} gms',
                  '${_num(selected[i]['metalBalance']).toStringAsFixed(3)} gms',
                  '${_num(selected[i]['cashGivenTaken']).toStringAsFixed(2)} Rs',
                  '${_num(selected[i]['cashBalance']).toStringAsFixed(2)} Rs',
                  if (hasNotes) selected[i]['customMessage'] ?? '',
                ],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellAlignments: {
              0: pw.Alignment.center,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
              5: pw.Alignment.centerRight,
              6: pw.Alignment.centerRight,
            },
            columnWidths: {
              0: const pw.FixedColumnWidth(40),
              if (hasNotes) 7: const pw.FlexColumnWidth(2),
            },
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
          ),
        pw.SizedBox(height: 12),
        pw.Container(
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey600)),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Transactions: ${selected.length}'),
              pw.Text('Net Metal Given/Taken: ${totalMetal.toStringAsFixed(3)} gms'),
              pw.Text('Net Cash Given/Taken: ${totalCash.toStringAsFixed(2)} Rs'),
              pw.SizedBox(height: 4),
              pw.Text('Final Metal Balance: ${closingMetal.toStringAsFixed(3)} gms',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: closingMetal > 0 ? PdfColors.red : PdfColors.green)),
              pw.Text('Final Cash Balance: ${closingCash.toStringAsFixed(2)} Rs',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: closingCash > 0 ? PdfColors.red : PdfColors.green)),
            ],
          ),
        ),
      ],
    ),
  );

  return doc.save();
}
