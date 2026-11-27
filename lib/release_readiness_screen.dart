import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'offline_life_journey_sync.dart';

/// Read-only integration checks for administrators before a wider rollout.
/// These checks verify the signed-in session's real PostgREST/RPC permissions;
/// they do not insert, update, delete, or send notifications.
class ReleaseReadinessScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const ReleaseReadinessScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<ReleaseReadinessScreen> createState() => _ReleaseReadinessScreenState();
}

class _ReadinessCheck {
  final String title;
  final bool passed;
  final String detail;

  const _ReadinessCheck({
    required this.title,
    required this.passed,
    required this.detail,
  });
}

class _ReleaseReadinessScreenState extends State<ReleaseReadinessScreen> {
  bool _running = false;
  bool _verifiedAdmin = false;
  DateTime? _lastRun;
  List<_ReadinessCheck> _checks = const [];
  String? _profileSummary;

  @override
  void initState() {
    super.initState();
    _runChecks();
  }

  String _safeError(Object error) {
    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > 220 ? '${text.substring(0, 220)}…' : text;
  }

  Future<void> _addCheck(
    List<_ReadinessCheck> results,
    String title,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      results.add(
        _ReadinessCheck(
          title: title,
          passed: true,
          detail: 'Accessible for this signed-in administrator.',
        ),
      );
    } catch (error) {
      results.add(
        _ReadinessCheck(title: title, passed: false, detail: _safeError(error)),
      );
    }
  }

  Future<void> _runChecks() async {
    if (_running) return;
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) {
      setState(() {
        _verifiedAdmin = false;
        _checks = const [
          _ReadinessCheck(
            title: 'Signed-in session',
            passed: false,
            detail: 'No authenticated user. Sign in again.',
          ),
        ];
        _lastRun = DateTime.now();
      });
      return;
    }

    setState(() => _running = true);
    var isAdmin = false;
    try {
      isAdmin = (await widget.client.rpc('my_sadhna_is_admin')) == true;
    } catch (_) {
      isAdmin = false;
    }
    if (!mounted || widget.client.auth.currentUser?.id != userId) return;
    if (!isAdmin) {
      setState(() {
        _verifiedAdmin = false;
        _running = false;
        _lastRun = DateTime.now();
      });
      return;
    }
    _verifiedAdmin = true;

    final results = <_ReadinessCheck>[];
    Map<String, dynamic>? profile;

    await _addCheck(results, 'Authenticated profile', () async {
      final row = await widget.client
          .from('profiles')
          .select('id, devotee_id, role, preacher_id, geography_unit_id')
          .eq('id', userId)
          .maybeSingle();
      if (row == null)
        throw StateError('No public.profiles row for the signed-in account.');
      profile = Map<String, dynamic>.from(row);
      final actualRole = profile!['role']?.toString() ?? 'unknown';
      if (actualRole.isEmpty) {
        throw StateError('Profile role is empty (${widget.userRole}).');
      }
    });

    final canonicalDevoteeId = profile?['devotee_id']?.toString();
    if (profile != null && mounted) {
      final circle = profile!['preacher_id']?.toString();
      final geography = profile!['geography_unit_id']?.toString();
      _profileSummary =
          'Role: ${profile!['role']} · '
          'Devotee identity: ${canonicalDevoteeId == null || canonicalDevoteeId.isEmpty ? 'missing' : 'linked'} · '
          'Preacher circle: ${circle == null ? 'not assigned' : 'assigned'} · '
          'Service area: ${geography == null ? 'not assigned' : 'assigned'}';
    }

    await _addCheck(results, 'Daily Sadhana entries', () async {
      await widget.client
          .from('sadhana_entries')
          .select('id')
          .eq('user_id', userId)
          .limit(1);
    });

    await _addCheck(results, 'Life Journey activities', () async {
      if (canonicalDevoteeId == null || canonicalDevoteeId.isEmpty) {
        throw StateError('The signed-in profile has no canonical devotee_id.');
      }
      await widget.client
          .from('devotee_activity_records')
          .select('id')
          .eq('devotee_id', canonicalDevoteeId)
          .limit(1);
    });

    await _addCheck(results, 'Counselling follow-ups', () async {
      if (canonicalDevoteeId == null || canonicalDevoteeId.isEmpty) {
        throw StateError('The signed-in profile has no canonical devotee_id.');
      }
      await widget.client
          .from('devotee_followups')
          .select('id')
          .eq('devotee_id', canonicalDevoteeId)
          .limit(1);
    });

    await _addCheck(
      results,
      'Private donation ledger query (RLS-scoped)',
      () async {
        if (canonicalDevoteeId == null || canonicalDevoteeId.isEmpty) {
          throw StateError(
            'The signed-in profile has no canonical devotee_id.',
          );
        }
        await widget.client
            .from('devotee_donations')
            .select('id')
            .eq('devotee_id', canonicalDevoteeId)
            .limit(1);
      },
    );

    await _addCheck(results, 'Geographic directory', () async {
      await widget.client
          .from('geographic_units')
          .select('id')
          .eq('is_active', true)
          .limit(1);
    });

    await _addCheck(results, 'Staff assignment directory', () async {
      await widget.client
          .from('staff_assignments')
          .select('id')
          .eq('user_id', userId)
          .limit(1);
    });

    await _addCheck(results, 'Preacher circle geography', () async {
      await widget.client
          .from('preacher_circle_geography')
          .select('id')
          .limit(1);
    });

    await _addCheck(results, 'Announcements', () async {
      await widget.client
          .from('announcements')
          .select('id')
          .eq('is_active', true)
          .limit(1);
    });

    await _addCheck(results, 'Personal Sadhana summary RPC', () async {
      await widget.client.rpc('get_my_personal_sadhana_summary');
    });

    await _addCheck(results, 'Notification feed RPC', () async {
      await widget.client.rpc('get_user_notification_feed');
    });

    try {
      if (canonicalDevoteeId == null || canonicalDevoteeId.isEmpty) {
        throw StateError('The signed-in profile has no canonical devotee_id.');
      }
      final pending =
          await OfflineLifeJourneySyncManager.pendingCountForDevotee(
            canonicalDevoteeId,
            authUserId: userId,
          );
      results.add(
        _ReadinessCheck(
          title: 'Offline Life Journey queue',
          passed: true,
          detail:
              '$pending pending record(s) on this device. This check does not upload them.',
        ),
      );
    } catch (error) {
      results.add(
        _ReadinessCheck(
          title: 'Offline Life Journey queue',
          passed: false,
          detail: _safeError(error),
        ),
      );
    }

    if (!mounted) return;
    setState(() {
      _checks = results;
      _lastRun = DateTime.now();
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_running && !_verifiedAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('System readiness')),
        body: const Center(child: Text('Administrator access is required.')),
      );
    }

    final failures = _checks.where((check) => !check.passed).length;
    final passed = _checks.length - failures;
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('System readiness'),
        actions: [
          IconButton(
            tooltip: 'Run checks again',
            onPressed: _running ? null : _runChecks,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _running && _checks.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _runChecks,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Read-only integration audit',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Checks the signed-in administrator’s access to the installed app modules and database RPCs. No records are changed.',
                          ),
                          if (_lastRun != null) ...[
                            const SizedBox(height: 8),
                            Text('Last run: ${_lastRun!.toLocal()}'),
                          ],
                          if (_profileSummary != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _profileSummary!,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '$passed passed',
                                  style: TextStyle(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  '$failures failed',
                                  style: TextStyle(
                                    color: failures == 0
                                        ? colors.primary
                                        : colors.error,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              FilledButton.icon(
                                onPressed: _running ? null : _runChecks,
                                icon: _running
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.play_arrow),
                                label: const Text('Run'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final check in _checks)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          check.passed
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          color: check.passed ? colors.primary : colors.error,
                        ),
                        title: Text(check.title),
                        subtitle: Text(check.detail),
                        trailing: Icon(
                          check.passed
                              ? Icons.done
                              : Icons.warning_amber_outlined,
                        ),
                      ),
                    ),
                  if (_checks.isNotEmpty && failures > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        'A failed check may indicate a missing table/function or a permission mismatch. Review the exact error before changing RLS policies.',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
