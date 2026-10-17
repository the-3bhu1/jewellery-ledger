import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:get/get.dart';

import 'tenant_service.dart';

/// Records who changed what.
///
/// Changed documents carry `createdBy…` / `editedBy…` fields, and every change also adds an
/// entry to the append-only `activity` log (admins see it under Account → Activity). The
/// entry is written in the same batch as the change, so neither is saved without the other.
/// The security rules check that the recorded person is the one signed in.
class Audit {
  Audit._();

  static TenantService get _tenant => Get.find<TenantService>();
  static AppUser get _user => _tenant.currentUser.value!;

  static const activityCollection = 'activity';

  /// Fields for a new document.
  static Map<String, dynamic> created() => {
        'createdBy': _user.uid,
        'createdByName': _user.name,
        'createdAt': Timestamp.now(),
      };

  /// Fields for an edited document.
  static Map<String, dynamic> edited() => {
        'editedBy': _user.uid,
        'editedByName': _user.name,
        'editedAt': Timestamp.now(),
      };

  /// Adds an activity entry to [batch]. [action] is e.g. 'transaction.add'; [details] says
  /// what was changed (wholesaler, transaction, the values before and after).
  static void log(WriteBatch batch, String action, Map<String, dynamic> details) {
    batch.set(_tenant.firestore.collection(activityCollection).doc(), {
      'action': action,
      ...details,
      'by': _user.uid,
      'byName': _user.name,
      'at': Timestamp.now(),
    });
  }

  /// The user-entered fields of a transaction, as kept in the log.
  static Map<String, dynamic> transactionValues(Map<String, dynamic> transaction) => {
        for (final key in const ['transactionType', 'metalGivenTaken', 'cashGivenTaken', 'customMessage', 'date'])
          if (transaction.containsKey(key)) key: transaction[key],
      };
}
