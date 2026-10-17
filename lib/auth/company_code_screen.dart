import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/brand.dart';
import '../core/tenant_service.dart';
import 'login_screen.dart';

/// First screen on a new phone: the company code tells the app which client's data to use.
class CompanyCodeScreen extends StatefulWidget {
  const CompanyCodeScreen({super.key});

  @override
  State<CompanyCodeScreen> createState() => _CompanyCodeScreenState();
}

class _CompanyCodeScreenState extends State<CompanyCodeScreen> {
  final TextEditingController _codeController = TextEditingController();
  bool _isLoading = false;
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final tenant = Get.find<TenantService>();
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final client = await tenant.lookupClient(_codeController.text);
      if (client == null) {
        setState(() => _error = 'Company code not found. Check the code and try again.');
        return;
      }
      await tenant.selectClient(client);
      Get.offAll(() => const LoginScreen());
    } catch (e) {
      setState(() => _error = "Couldn't check the code. Check your internet connection and try again.");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClientLogo(width: width * 0.4),
                const SizedBox(height: 16),
                Text(appName, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 32),
                TextField(
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _isLoading ? null : _continue(),
                  decoration: InputDecoration(
                    labelText: 'Company code',
                    helperText: 'Ask your admin for your company code',
                    errorText: _error,
                    errorMaxLines: 3,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isLoading ? null : _continue,
                    child: _isLoading
                        ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Continue'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
