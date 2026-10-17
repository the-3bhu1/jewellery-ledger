import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'core/theme.dart';
import 'transaction_math.dart';

/// What the user entered. Amounts are already signed: Paid Back is stored as negative.
class TransactionInput {
  final String type;
  final double metal;
  final double cash;
  final String message;
  final DateTime date;

  const TransactionInput({
    required this.type,
    required this.metal,
    required this.cash,
    required this.message,
    required this.date,
  });

  Map<String, dynamic> toFirestore() => {
        'transactionType': type,
        'metalGivenTaken': metal,
        'cashGivenTaken': cash,
        'customMessage': message,
        'date': date,
      };
}

/// What the sheet was closed with: new values to save, or a request to delete the transaction.
class TransactionSheetResult {
  final TransactionInput? input;
  final bool delete;

  const TransactionSheetResult.save(TransactionInput this.input) : delete = false;
  const TransactionSheetResult.delete()
      : input = null,
        delete = true;
}

/// Add/edit sheet shared by both flows. Pass [initial] (a stored transaction) to edit it.
/// [finalMetal]/[finalCash] are the wholesaler's current balances, for the "after saving" preview.
/// [canDelete] shows a delete button when editing. Returns null if cancelled.
Future<TransactionSheetResult?> showTransactionSheet(
  BuildContext context, {
  required String wholesalerName,
  required double finalMetal,
  required double finalCash,
  Map<String, dynamic>? initial,
  bool canDelete = false,
}) {
  return showModalBottomSheet<TransactionSheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _TransactionSheet(
      initial: initial,
      wholesalerName: wholesalerName,
      finalMetal: finalMetal,
      finalCash: finalCash,
      canDelete: canDelete,
    ),
  );
}

class _TransactionSheet extends StatefulWidget {
  final Map<String, dynamic>? initial;
  final String wholesalerName;
  final double finalMetal;
  final double finalCash;
  final bool canDelete;

  const _TransactionSheet({
    required this.initial,
    required this.wholesalerName,
    required this.finalMetal,
    required this.finalCash,
    required this.canDelete,
  });

  @override
  State<_TransactionSheet> createState() => _TransactionSheetState();
}

class _TransactionSheetState extends State<_TransactionSheet> {
  static const _lend = 'Lend';
  static const _paidBack = 'Paid Back';

  final _formKey = GlobalKey<FormState>();
  late String _type;
  late final TextEditingController _metalController;
  late final TextEditingController _cashController;
  late final TextEditingController _messageController;
  late DateTime _date;

  bool get _isEdit => widget.initial != null;
  bool get _isPaidBack => _type == _paidBack;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _type = initial?['transactionType'] == _paidBack ? _paidBack : _lend;
    // Amounts are shown without their sign; the type decides it.
    _metalController = TextEditingController(
        text: initial == null ? '' : formatAmount(toAmount(initial['metalGivenTaken']).abs(), metalDecimals));
    _cashController = TextEditingController(
        text: initial == null ? '' : formatAmount(toAmount(initial['cashGivenTaken']).abs(), cashDecimals));
    _messageController = TextEditingController(text: initial?['customMessage'] as String? ?? '');
    _date = initial == null ? DateTime.now() : (initial['date'].toDate() as DateTime);
    // Keeps the balance preview current while typing.
    _metalController.addListener(_refresh);
    _cashController.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _metalController.dispose();
    _cashController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2015),
      lastDate: DateTime(2101),
    );
    if (picked == null) return;
    // Keep the time of day, so transactions on the same day stay in the order they were entered.
    setState(() => _date = DateTime(picked.year, picked.month, picked.day, _date.hour, _date.minute, _date.second));
  }

  double get _sign => _isPaidBack ? -1 : 1;
  double _entered(TextEditingController controller) => double.tryParse(controller.text) ?? 0;

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(TransactionSheetResult.save(TransactionInput(
      type: _type,
      metal: roundAmount(_sign * double.parse(_metalController.text), metalDecimals),
      cash: roundAmount(_sign * double.parse(_cashController.text), cashDecimals),
      message: _messageController.text.trim(),
      date: _date,
    )));
  }

  /// "−" in front of Paid Back amounts. Lend gets none, so its text starts with no gap.
  Widget? _signPrefix() => _isPaidBack
      ? const Padding(
          padding: EdgeInsets.only(left: 16, right: 2),
          child: Text('−', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.ink)),
        )
      : null;

  Widget _amountField({
    required TextEditingController controller,
    required String label,
    required int decimals,
    String? prefixUnit,
    String? suffixUnit,
    bool autofocus = false,
  }) {
    const unitStyle = TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.muted);
    final sign = _signPrefix();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          autofocus: autofocus,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.next,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('^\\d*\\.?\\d{0,$decimals}'))],
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, fontFeatures: tabularFigures),
          decoration: InputDecoration(
            hintText: decimals == metalDecimals ? '0.000' : '0.00',
            hintStyle: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.field),
            contentPadding: EdgeInsets.fromLTRB(sign == null && prefixUnit == null ? 16 : 4, 14, 16, 14),
            prefixIcon: sign == null && prefixUnit == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (sign != null) sign,
                      if (prefixUnit != null)
                        Padding(
                          padding: EdgeInsets.only(left: sign == null ? 16 : 2),
                          child: Text(prefixUnit, style: unitStyle),
                        ),
                    ],
                  ),
            prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            suffixIcon: suffixUnit == null
                ? null
                : Padding(padding: const EdgeInsets.only(right: 16), child: Text(suffixUnit, style: unitStyle)),
            suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          ),
          validator: (value) {
            if (value == null || value.isEmpty) return 'Enter an amount (0 if none)';
            if (double.tryParse(value) == null) return 'Enter a valid number';
            return null;
          },
        ),
      ],
    );
  }

  Widget _preview() {
    // The final balance changes by the difference this entry makes, whatever its date.
    final initial = widget.initial;
    final metalAfter = widget.finalMetal +
        roundAmount(_sign * _entered(_metalController), metalDecimals) -
        (initial == null ? 0 : toAmount(initial['metalGivenTaken']));
    final cashAfter = widget.finalCash +
        roundAmount(_sign * _entered(_cashController), cashDecimals) -
        (initial == null ? 0 : toAmount(initial['cashGivenTaken']));
    const small = TextStyle(fontSize: 12, color: AppColors.muted, fontFeatures: tabularFigures);
    const big = TextStyle(fontSize: 18, fontWeight: FontWeight.w700, fontFeatures: tabularFigures);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(color: AppColors.ground, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Final balance after saving',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${formatGrams(widget.finalMetal)} →', style: small),
                  Text('${formatGrams(metalAfter)} gms', style: big),
                ]),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${formatRupees(widget.finalCash)} →', style: small),
                  Text(formatRupees(cashAfter), style: big),
                ]),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: Text('$_type on ${DateFormat('dd MMM yyyy').format(_date)} will be deleted, '
            'and the balances after it will be recalculated.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete', style: TextStyle(color: AppColors.due)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) Navigator.of(context).pop(const TransactionSheetResult.delete());
  }

  @override
  Widget build(BuildContext context) {
    final paidBackColor = _isPaidBack ? AppColors.settled : AppColors.plum;
    return Padding(
      // Keeps the fields above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_isEdit ? 'Edit transaction' : 'Add transaction',
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(widget.wholesalerName, style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  if (_isEdit && widget.canDelete) // Only admins can delete transactions
                    IconButton(
                      tooltip: 'Delete transaction',
                      onPressed: _confirmDelete,
                      icon: const Icon(Icons.delete_outline, color: AppColors.due),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _lend, label: Text('Lend')),
                  ButtonSegment(value: _paidBack, label: Text('Paid back')),
                ],
                selected: {_type},
                // setState rebuilds the amount fields, so the "−" appears/disappears immediately.
                onSelectionChanged: (selection) => setState(() => _type = selection.first),
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: paidBackColor,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 16),
              _amountField(
                controller: _metalController,
                label: 'Metal',
                decimals: metalDecimals,
                suffixUnit: 'gms',
                autofocus: !_isEdit,
              ),
              const SizedBox(height: 14),
              _amountField(controller: _cashController, label: 'Cash', decimals: cashDecimals, prefixUnit: '₹'),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _messageController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Note (optional)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(DateFormat('d MMM yyyy').format(_date)),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _preview(),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: FilledButton(onPressed: _save, child: const Text('Save'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
