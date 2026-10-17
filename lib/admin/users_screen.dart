import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/audit.dart';
import '../core/tenant_service.dart';

/// Admin-only: add staff, change roles, and deactivate people who should no longer have access.
class UsersScreen extends StatelessWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tenant = Get.find<TenantService>();
    final users = tenant.firestore.collection('users');
    return Scaffold(
      appBar: AppBar(title: const Text('Users')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: users.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text("Couldn't load users: ${snapshot.error}"));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());

          final list = snapshot.data!.docs.map(AppUser.fromDoc).toList()
            ..sort((a, b) {
              if (a.active != b.active) return a.active ? -1 : 1; // Active people first
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });

          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, index) {
              final user = list[index];
              final isMe = user.uid == tenant.currentUser.value?.uid;
              return ListTile(
                leading: CircleAvatar(child: Icon(user.isAdmin ? Icons.admin_panel_settings : Icons.person)),
                title: Text(isMe ? '${user.name} (you)' : user.name,
                    style: TextStyle(color: user.active ? null : Colors.grey)),
                subtitle: Text([user.login, user.isAdmin ? 'Admin' : 'Staff', if (!user.active) 'Deactivated'].join(' · ')),
                // Admins can't demote or deactivate themselves, so a company is never left without an admin.
                trailing: isMe
                    ? null
                    : PopupMenuButton<String>(
                        onSelected: (value) => _updateUser(context, users.doc(user.uid), value, user),
                        itemBuilder: (context) => [
                          PopupMenuItem(value: 'role', child: Text(user.isAdmin ? 'Make staff' : 'Make admin')),
                          PopupMenuItem(value: 'active', child: Text(user.active ? 'Deactivate' : 'Reactivate')),
                        ],
                      ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showDialog(context: context, builder: (context) => const _AddUserDialog()),
        icon: const Icon(Icons.person_add),
        label: const Text('Add user'),
      ),
    );
  }

  Future<void> _updateUser(
    BuildContext context,
    DocumentReference<Map<String, dynamic>> doc,
    String action,
    AppUser user,
  ) async {
    if (action == 'active' && user.active) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Deactivate ${user.name}?'),
          content: const Text("They'll be logged out on every phone and won't be able to sign in. You can reactivate them later."),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Deactivate', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      final before = action == 'role' ? {'role': user.role} : {'active': user.active};
      final after = action == 'role' ? {'role': user.isAdmin ? 'staff' : 'admin'} : {'active': !user.active};
      final batch = Get.find<TenantService>().firestore.batch()..update(doc, after);
      Audit.log(batch, 'user.$action', {'userId': user.uid, 'userName': user.name, 'before': before, 'after': after});
      await batch.commit();
    } on FirebaseException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't update user: ${e.message}")));
    }
  }
}

class _AddUserDialog extends StatefulWidget {
  const _AddUserDialog();

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _loginController = TextEditingController();
  final _passwordController = TextEditingController();
  String _role = 'staff';
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _loginController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await Get.find<TenantService>().createUser(
        name: _nameController.text,
        login: _loginController.text,
        password: _passwordController.text,
        role: _role,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('${_nameController.text.trim()} can now sign in as ${_loginController.text.trim().toLowerCase()}')),
      );
    } on FirebaseAuthException catch (e) {
      setState(() => _error = switch (e.code) {
            'email-already-in-use' => 'That username or email is already taken',
            'weak-password' => 'Password must be at least 6 characters',
            'invalid-email' => 'That username or email is not valid',
            _ => "Couldn't add user: ${e.message}",
          });
    } on FirebaseException catch (e) {
      setState(() => _error = "Couldn't add user: ${e.message}");
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add user'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) => value == null || value.trim().isEmpty ? 'Enter a name' : null,
              ),
              TextFormField(
                controller: _loginController,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Username or email', helperText: 'Used to sign in'),
                validator: (value) {
                  final login = value?.trim() ?? '';
                  if (login.isEmpty) return 'Enter a username or email';
                  if (!login.contains('@') && !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(login)) {
                    return 'Use only letters, numbers, dots, dashes or underscores';
                  }
                  return null;
                },
              ),
              TextFormField(
                controller: _passwordController,
                decoration: const InputDecoration(labelText: 'Password', helperText: 'They can change it after signing in'),
                validator: (value) => (value?.length ?? 0) < 6 ? 'At least 6 characters' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: const [
                  DropdownMenuItem(value: 'staff', child: Text('Staff')),
                  DropdownMenuItem(value: 'admin', child: Text('Admin')),
                ],
                onChanged: (value) => _role = value!,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(
          onPressed: _isSaving ? null : _save,
          child: _isSaving
              ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Add'),
        ),
      ],
    );
  }
}
