import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../admin/activity_screen.dart';
import '../admin/company_logo_dialog.dart';
import '../admin/users_screen.dart';
import 'about_dialog.dart';
import 'tenant_service.dart';
import 'theme.dart';

/// App bar menu: who is signed in, user management (admins), password, logout and company switch.
class AccountMenu extends StatelessWidget {
  const AccountMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final tenant = Get.find<TenantService>();
    return Obx(() {
      final user = tenant.currentUser.value;
      return PopupMenuButton<String>(
        tooltip: 'Account',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _Avatar(name: user?.name ?? ''),
        ),
        onSelected: (value) {
          switch (value) {
            case 'users':
              Get.to(() => const UsersScreen());
            case 'activity':
              Get.to(() => const ActivityScreen());
            case 'logo':
              showDialog(context: context, builder: (context) => const CompanyLogoDialog());
            case 'password':
              _showChangePasswordDialog(context);
            case 'logout':
              tenant.signOut();
            case 'switch':
              _confirmSwitchCompany(context, tenant);
            case 'about':
              showDialog(context: context, builder: (context) => const AboutAppDialog());
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            enabled: false,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(user?.name ?? ''),
              subtitle: Text('${tenant.client.name} · ${user?.isAdmin == true ? 'Admin' : 'Staff'}'),
            ),
          ),
          const PopupMenuDivider(),
          if (user?.isAdmin == true)
            const PopupMenuItem(value: 'users', child: ListTile(leading: Icon(Icons.group), title: Text('Users'))),
          if (user?.isAdmin == true)
            const PopupMenuItem(value: 'activity', child: ListTile(leading: Icon(Icons.history), title: Text('Activity'))),
          if (user?.isAdmin == true)
            const PopupMenuItem(value: 'logo', child: ListTile(leading: Icon(Icons.image), title: Text('Company logo'))),
          const PopupMenuItem(value: 'password', child: ListTile(leading: Icon(Icons.lock), title: Text('Change password'))),
          const PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Log out'))),
          const PopupMenuItem(value: 'switch', child: ListTile(leading: Icon(Icons.swap_horiz), title: Text('Switch company'))),
          const PopupMenuItem(value: 'about', child: ListTile(leading: Icon(Icons.info_outline), title: Text('About app'))),
        ],
      );
    });
  }

  Future<void> _confirmSwitchCompany(BuildContext context, TenantService tenant) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Switch company?'),
        content: const Text("You'll be logged out and asked for a new company code."),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Switch')),
        ],
      ),
    );
    if (confirmed == true) await tenant.switchCompany();
  }

  void _showChangePasswordDialog(BuildContext context) {
    showDialog(context: context, builder: (context) => const _ChangePasswordDialog());
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_newController.text.length < 6) {
      setState(() => _error = 'New password must be at least 6 characters');
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await Get.find<TenantService>().changePassword(_currentController.text, _newController.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Password changed')));
    } on FirebaseAuthException catch (e) {
      setState(() => _error = e.code == 'invalid-credential' || e.code == 'wrong-password'
          ? 'Current password is wrong'
          : "Couldn't change password: ${e.message}");
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _currentController,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Current password'),
          ),
          TextField(
            controller: _newController,
            obscureText: true,
            decoration: InputDecoration(labelText: 'New password', errorText: _error, errorMaxLines: 2),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _isSaving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}

/// The signed-in person's initials in a circle, the same size as the company logo beside it.
class _Avatar extends StatelessWidget {
  final String name;

  const _Avatar({required this.name});

  static String initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    return words.take(2).map((w) => w[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final letters = initials(name);
    return Container(
      width: 44,
      height: 44,
      decoration: const BoxDecoration(color: AppColors.plumTint, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: letters.isEmpty
          ? const Icon(Icons.person_outline, color: AppColors.plum)
          : Text(letters, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.plum)),
    );
  }
}
