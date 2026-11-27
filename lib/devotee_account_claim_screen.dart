import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DevoteeAccountClaimScreen extends StatefulWidget {
  final SupabaseClient client;

  const DevoteeAccountClaimScreen({super.key, required this.client});

  @override
  State<DevoteeAccountClaimScreen> createState() =>
      _DevoteeAccountClaimScreenState();
}

class _DevoteeAccountClaimScreenState extends State<DevoteeAccountClaimScreen> {
  final _codeController = TextEditingController();
  bool _working = false;
  Map<String, dynamic>? _claimed;
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _claimRecord() async {
    final code = _codeController.text.trim().toUpperCase();
    final normalized = code.replaceAll('-', '').replaceAll(' ', '');
    if (!RegExp(r'^[0-9A-F]{32}$').hasMatch(normalized)) {
      setState(
        () => _error =
            'Enter the complete claim code supplied by your counsellor.',
      );
      return;
    }
    final user = widget.client.auth.currentUser;
    if (user == null || user.email == null) {
      setState(
        () => _error = 'Sign in to My Sadhna before claiming a devotee record.',
      );
      return;
    }

    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final response = await widget.client.functions.invoke(
        'devotee-account-claim',
        body: {'action': 'claim', 'code': normalized},
      );
      if (widget.client.auth.currentUser?.id != user.id) {
        throw StateError('Signed-in account changed. Sign in again to claim.');
      }
      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
      if (response.status < 200 ||
          response.status >= 300 ||
          data['success'] != true) {
        throw StateError(
          data['error']?.toString() ??
              'The account claim could not be completed.',
        );
      }
      if (!mounted || widget.client.auth.currentUser?.id != user.id) return;
      setState(() => _claimed = data);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.client.auth.currentUser;
    final email = user?.email ?? 'No email on this account';
    final claimed = _claimed;
    return Scaffold(
      appBar: AppBar(title: const Text('Link Existing Devotee Record')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Icon(
                  Icons.link_rounded,
                  size: 48,
                  color: Color(0xFFD97706),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Connect your existing My Sadhna identity',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Use this when your counsellor has already created a login-free devotee record for you. Your existing Sadhana, book and seva history will remain with that record. This only links records; it does not grant a role or additional permissions.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54, height: 1.45),
                ),
                const SizedBox(height: 22),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Signed-in email',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 5),
                        SelectableText(
                          email,
                          style: const TextStyle(fontSize: 15),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'This must be the same email address for which your counsellor generated the code. It must be verified in your My Sadhna account.',
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (claimed == null) ...[
                  TextField(
                    controller: _codeController,
                    enabled: !_working,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 39,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'[0-9a-fA-F- ]'),
                      ),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'One-time claim code',
                      hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.password_outlined),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(color: Colors.red, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: _working ? null : _claimRecord,
                      icon: _working
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.verified_user_outlined),
                      label: Text(
                        _working
                            ? 'Verifying code…'
                            : 'Verify & link my record',
                      ),
                    ),
                  ),
                ] else ...[
                  Card(
                    color: const Color(0xFFEAF6EE),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.check_circle,
                            color: Colors.green,
                            size: 42,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Account linked successfully',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 18,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            claimed['devotee_name']?.toString() ?? 'Devotee',
                          ),
                          if ((claimed['devotee_code']?.toString() ?? '')
                              .isNotEmpty)
                            Text(
                              'My Sadhna ID: ${claimed['devotee_code']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          const SizedBox(height: 8),
                          const Text(
                            'Your existing record is now connected to this login. Your Sadhana history and saved items have been preserved.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
