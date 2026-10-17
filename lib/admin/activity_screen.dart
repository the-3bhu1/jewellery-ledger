import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../core/audit.dart';
import '../core/tenant_service.dart';
import '../transaction_math.dart';

/// Admin-only: the latest changes made by everyone in the company, newest first.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  static const _limit = 200;

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream = Get.find<TenantService>()
      .firestore
      .collection(Audit.activityCollection)
      .orderBy('at', descending: true)
      .limit(_limit)
      .snapshots();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text("Couldn't load activity: ${snapshot.error}"));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final entries = snapshot.data!.docs.map((doc) => _Entry(doc.data())).toList();
          if (entries.isEmpty) {
            return const Center(child: Text('No activity yet', style: TextStyle(fontSize: 16)));
          }
          return ListView.separated(
            itemCount: entries.length + (entries.length == _limit ? 1 : 0),
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) {
              if (index == entries.length) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Showing the latest $_limit changes', textAlign: TextAlign.center),
                );
              }
              final entry = entries[index];
              return ListTile(
                leading: Icon(entry.icon, color: entry.color),
                title: Text(entry.title),
                subtitle: Text([...entry.details, entry.footer].join('\n')),
                isThreeLine: entry.details.isNotEmpty,
              );
            },
          );
        },
      ),
    );
  }
}

/// One activity log entry, worded for people.
class _Entry {
  final Map<String, dynamic> data;

  _Entry(this.data);

  String get _action => data['action'] as String? ?? '';
  Map<String, dynamic> get _before => (data['before'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get _after => (data['after'] as Map?)?.cast<String, dynamic>() ?? {};
  String get _wholesaler => data['wholesalerName'] as String? ?? 'a wholesaler';
  String get _userName => data['userName'] as String? ?? 'a user';

  IconData get icon => switch (_action) {
        'transaction.add' || 'wholesaler.add' => Icons.add_circle_outline,
        'transaction.edit' || 'wholesaler.rename' => Icons.edit_outlined,
        'transaction.delete' || 'wholesaler.delete' => Icons.delete_outline,
        _ => Icons.person_outline,
      };

  Color get color => switch (_action) {
        'transaction.add' || 'wholesaler.add' => Colors.green,
        'transaction.edit' || 'wholesaler.rename' => Colors.blue,
        'transaction.delete' || 'wholesaler.delete' => Colors.red,
        _ => Colors.grey,
      };

  String get title => switch (_action) {
        'transaction.add' => 'Added ${_describe(_after)} for $_wholesaler',
        'transaction.edit' => 'Edited a transaction of $_wholesaler',
        'transaction.delete' => 'Deleted ${_describe(_before)} of $_wholesaler',
        'wholesaler.add' => 'Added wholesaler $_wholesaler',
        'wholesaler.rename' => 'Renamed wholesaler ${_before['name']} to ${_after['name']}',
        'wholesaler.delete' => switch ((_before['transactions'] as List?)?.length ?? 0) {
            0 => 'Deleted wholesaler $_wholesaler',
            1 => 'Deleted wholesaler $_wholesaler and its 1 transaction',
            final count => 'Deleted wholesaler $_wholesaler and its $count transactions',
          },
        'user.add' => 'Added user $_userName (${_after['role']})',
        'user.role' => 'Made $_userName ${_after['role']}',
        'user.active' => '${_after['active'] == true ? 'Reactivated' : 'Deactivated'} $_userName',
        _ => _action,
      };

  /// For edits: one line per changed field, e.g. "Metal: 10.500 → 12.000 gms".
  List<String> get details {
    if (_action != 'transaction.edit') return [];
    String show(String key, dynamic value) => switch (key) {
          'metalGivenTaken' => '${formatAmount(toAmount(value), metalDecimals)} gms',
          'cashGivenTaken' => '${formatAmount(toAmount(value), cashDecimals)} Rs',
          'date' => value is Timestamp ? _day.format(value.toDate()) : '',
          _ => '${value ?? ''}'.isEmpty ? '(none)' : '$value',
        };
    const labels = {
      'transactionType': 'Type',
      'metalGivenTaken': 'Metal',
      'cashGivenTaken': 'Cash',
      'customMessage': 'Message',
      'date': 'Date',
    };
    return [
      for (final MapEntry(:key, value: label) in labels.entries)
        if (show(key, _before[key]) != show(key, _after[key]))
          '$label: ${show(key, _before[key])} → ${show(key, _after[key])}',
    ];
  }

  String get footer {
    final at = data['at'];
    final when = at is Timestamp ? _time.format(at.toDate()) : '';
    return '${data['byName'] ?? 'Someone'} · $when';
  }

  static final _day = DateFormat('dd MMM yyyy');
  static final _time = DateFormat('dd MMM yyyy, h:mm a');

  static String _describe(Map<String, dynamic> t) {
    final metal = formatAmount(toAmount(t['metalGivenTaken']).abs(), metalDecimals);
    final cash = formatAmount(toAmount(t['cashGivenTaken']).abs(), cashDecimals);
    final date = t['date'] is Timestamp ? ' on ${_day.format((t['date'] as Timestamp).toDate())}' : '';
    return '${t['transactionType'] ?? 'transaction'} $metal gms, $cash Rs$date';
  }
}
