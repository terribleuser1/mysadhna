import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'offline_life_journey_sync.dart';

class LifeJourneyScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const LifeJourneyScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<LifeJourneyScreen> createState() => _LifeJourneyScreenState();
}

class _LifeJourneyScreenState extends State<LifeJourneyScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _activities = [];
  List<Map<String, dynamic>> _followups = [];
  List<Map<String, dynamic>> _donations = [];
  bool _canViewFollowups = false;
  bool _canViewDonations = false;
  String? _followupsPermissionError;
  String? _donationsPermissionError;
  String _activityFilter = 'all';
  String? _offlineNotice;
  int _pendingSyncCount = 0;
  bool _syncingPending = false;
  String? _devoteeId;
  String? _devoteeOwnerUserId;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  static const Map<String, String> _activityLabels = {
    'reading': 'Book Reading',
    'hearing': 'Hearing',
    'seva': 'Seva',
    'outreach': 'Outreach',
    'counselling': 'Counselling',
    'other': 'Other',
  };

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadRecords().then((_) => _syncPendingActivities());
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      (results) {
        if (results.any((result) => result != ConnectivityResult.none)) {
          _syncPendingActivities(showMessage: true);
        }
      },
      onError: (Object error) =>
          debugPrint('Life Journey connectivity error: $error'),
    );
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  String? get _userId => widget.client.auth.currentUser?.id;

  bool _isCurrentSession(String userId) => mounted && _userId == userId;

  Future<void> _loadRecords() async {
    final userId = _userId;
    if (_devoteeOwnerUserId != userId && mounted) {
      setState(() {
        _activities = [];
        _followups = [];
        _donations = [];
        _devoteeId = null;
        _devoteeOwnerUserId = null;
        _pendingSyncCount = 0;
        _canViewFollowups = false;
        _canViewDonations = false;
        _followupsPermissionError = null;
        _donationsPermissionError = null;
      });
    }
    if (userId == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Please sign in again.';
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _offlineNotice = null;
      });
    }

    final resolvedDevoteeId =
        await OfflineLifeJourneySyncManager.resolveCanonicalDevoteeId(
          widget.client,
        );
    if (!_isCurrentSession(userId)) return;
    if (resolvedDevoteeId == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Your canonical devotee profile link could not be loaded.';
      });
      return;
    }
    final devoteeId = resolvedDevoteeId;
    _devoteeId = devoteeId;
    _devoteeOwnerUserId = userId;

    final localPending = await OfflineLifeJourneySyncManager.pendingForDevotee(
      devoteeId,
      authUserId: userId,
    );
    if (!_isCurrentSession(userId)) return;
    List<Map<String, dynamic>> activityRows = [];
    List<Map<String, dynamic>> followupRows = [];
    List<Map<String, dynamic>> donationRows = [];
    final loadErrors = <String>[];
    var canViewFollowups = false;
    var canViewDonations = false;
    String? followupsPermissionError;
    String? donationsPermissionError;

    // These permission RPCs mirror the database's existing RLS policies.
    // A failed permission check is treated as restricted, never as an empty ledger.
    try {
      final permission = await widget.client.rpc(
        'my_sadhna_has_permission',
        params: {'p_permission_code': 'followups.view'},
      );
      canViewFollowups = permission == true;
    } catch (_) {
      followupsPermissionError = 'Permission could not be verified. Follow-ups are hidden until access can be confirmed.';
    }
    if (!_isCurrentSession(userId)) return;

    try {
      final permission = await widget.client.rpc(
        'my_sadhna_can_view_donations',
      );
      canViewDonations = permission == true;
    } catch (_) {
      donationsPermissionError = 'Permission could not be verified. Donation records are hidden until access can be confirmed.';
    }
    if (!_isCurrentSession(userId)) return;

    var attemptedQueries = 1;
    try {
      final rows = await widget.client
          .from('devotee_activity_records')
          .select(
            'id, activity_type, activity_date, title, details, duration_minutes, quantity, unit, book_title, source_name, is_verified, created_at',
          )
          .eq('devotee_id', devoteeId)
          .order('activity_date', ascending: false)
          .order('created_at', ascending: false)
          .limit(150);
      activityRows = (rows as List<dynamic>)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (error) {
      loadErrors.add('activities: $error');
    }
    if (!_isCurrentSession(userId)) return;

    if (canViewFollowups) {
      attemptedQueries++;
      try {
        final rows = await widget.client
            .from('devotee_followups')
            .select(
              'id, title, notes, due_date, status, completed_at, assigned_to, created_at',
            )
            .eq('devotee_id', devoteeId)
            .order('due_date', ascending: true)
            .limit(100);
        followupRows = (rows as List<dynamic>)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      } catch (error) {
        loadErrors.add('follow-ups: $error');
      }
      if (!_isCurrentSession(userId)) return;
    }

    if (canViewDonations) {
      attemptedQueries++;
      try {
        final rows = await widget.client
            .from('devotee_donations')
            .select('id, amount, donation_date, purpose, receipt_number')
            .eq('devotee_id', devoteeId)
            .order('donation_date', ascending: false)
            .limit(100);
        donationRows = (rows as List<dynamic>)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      } catch (error) {
        loadErrors.add('donations: $error');
      }
      if (!_isCurrentSession(userId)) return;
    }

    final activityById = <String, Map<String, dynamic>>{
      for (final row in activityRows) row['id']?.toString() ?? '': row,
    };
    for (final row in localPending) {
      final id = row['id']?.toString() ?? '';
      if (id.isNotEmpty && !activityById.containsKey(id))
        activityById[id] = row;
    }
    final mergedActivities = activityById.values.toList()
      ..sort(
        (a, b) => (b['activity_date']?.toString() ?? '').compareTo(
          a['activity_date']?.toString() ?? '',
        ),
      );

    if (!mounted) return;
    setState(() {
      _activities = mergedActivities;
      _followups = followupRows;
      _donations = donationRows;
      _canViewFollowups = canViewFollowups;
      _canViewDonations = canViewDonations;
      _followupsPermissionError = followupsPermissionError;
      _donationsPermissionError = donationsPermissionError;
      _pendingSyncCount = localPending.length;
      _loading = false;
      _error =
          attemptedQueries > 0 &&
              loadErrors.length >= attemptedQueries &&
              localPending.isEmpty
          ? loadErrors.join('\n')
          : null;
      _offlineNotice = loadErrors.isEmpty
          ? null
          : (localPending.isNotEmpty
                ? 'Some records could not be refreshed. Your pending activities remain on this device.'
                : 'Some records could not be refreshed. Check your connection and refresh.');
    });
  }

  Future<bool> _syncPendingActivities({bool showMessage = false}) async {
    final userId = _userId;
    final devoteeId = _devoteeId;
    if (_syncingPending ||
        userId == null ||
        devoteeId == null ||
        _devoteeOwnerUserId != userId) {
      return false;
    }
    _syncingPending = true;
    try {
      final count = await OfflineLifeJourneySyncManager.syncCachedRecords(
        widget.client,
        devoteeId: devoteeId,
        expectedAuthUserId: userId,
      );
      // Do not let an earlier account's async sync refresh or message a
      // screen that now belongs to a different authenticated session.
      if (!_isCurrentSession(userId) ||
          _devoteeId != devoteeId ||
          _devoteeOwnerUserId != userId) {
        return false;
      }
      if (count > 0) {
        await _loadRecords();
        if (showMessage && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$count offline activity record(s) synchronized.'),
            ),
          );
        }
        return true;
      } else {
        final pending =
            await OfflineLifeJourneySyncManager.pendingCountForDevotee(
              devoteeId,
              authUserId: userId,
            );
        if (!_isCurrentSession(userId) ||
            _devoteeId != devoteeId ||
            _devoteeOwnerUserId != userId) {
          return false;
        }
        if (mounted && pending != _pendingSyncCount) {
          setState(() => _pendingSyncCount = pending);
        }
      }
    } catch (error) {
      debugPrint('Life Journey offline sync failed: $error');
    } finally {
      _syncingPending = false;
    }
    return false;
  }

  Future<void> _refreshJourney({bool showSyncMessage = false}) async {
    final syncedAndReloaded = await _syncPendingActivities(
      showMessage: showSyncMessage,
    );
    if (!syncedAndReloaded && mounted) {
      await _loadRecords();
    }
  }

  Future<void> _addActivity() async {
    final userId = _userId;
    final devoteeId = _devoteeId;
    if (userId == null || devoteeId == null || _saving) return;

    final titleController = TextEditingController();
    final detailsController = TextEditingController();
    final durationController = TextEditingController();
    final quantityController = TextEditingController();
    final unitController = TextEditingController();
    final bookController = TextEditingController();
    final sourceController = TextEditingController();
    String activityType = 'reading';
    DateTime activityDate = DateTime.now();

    try {
      final shouldSave = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Record devotional activity'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: activityType,
                      decoration: const InputDecoration(
                        labelText: 'Activity type',
                        border: OutlineInputBorder(),
                      ),
                      items: _activityLabels.entries
                          .map(
                            (entry) => DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => activityType = value);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: titleController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Activity / topic *',
                        hintText: 'e.g. Bhagavad-gita Chapter 2',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: dialogContext,
                            initialDate: activityDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null) {
                            setDialogState(() => activityDate = picked);
                          }
                        },
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text(
                          DateFormat('dd MMM yyyy').format(activityDate),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: durationController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Duration (minutes)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: quantityController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: unitController,
                      decoration: const InputDecoration(
                        labelText: 'Quantity unit (pages, chapters, visits...)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: bookController,
                      decoration: const InputDecoration(
                        labelText: 'Book / scripture (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: sourceController,
                      decoration: const InputDecoration(
                        labelText: 'Speaker / source / place (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: detailsController,
                      minLines: 2,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Notes (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '* Required. These entries are stored separately from daily Sadhana scores.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (titleController.text.trim().isEmpty) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(content: Text('Enter an activity title.')),
                    );
                    return;
                  }
                  final durationText = durationController.text.trim();
                  final parsedDuration = durationText.isEmpty
                      ? null
                      : int.tryParse(durationText);
                  if (durationText.isNotEmpty &&
                      (parsedDuration == null || parsedDuration < 0)) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Duration must be zero or a positive whole number.',
                        ),
                      ),
                    );
                    return;
                  }
                  final quantityText = quantityController.text.trim();
                  final parsedQuantity = quantityText.isEmpty
                      ? null
                      : num.tryParse(quantityText);
                  if (quantityText.isNotEmpty &&
                      (parsedQuantity == null || parsedQuantity < 0)) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text('Quantity cannot be negative.'),
                      ),
                    );
                    return;
                  }
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Save activity'),
              ),
            ],
          ),
        ),
      );

      if (shouldSave != true) return;

      // The dialog may remain open while the user signs out or switches
      // accounts. Never submit its captured identity under a new session.
      if (!_isCurrentSession(userId) ||
          _devoteeId != devoteeId ||
          _devoteeOwnerUserId != userId) {
        return;
      }
      if (mounted) setState(() => _saving = true);

      final payload = <String, dynamic>{
        'id': OfflineLifeJourneySyncManager.newUuidV4(),
        'devotee_id': devoteeId,
        'activity_type': activityType,
        'activity_date': DateFormat('yyyy-MM-dd').format(activityDate),
        'title': titleController.text.trim(),
        'details': _nullable(detailsController.text),
        'duration_minutes': int.tryParse(durationController.text.trim()),
        'quantity': num.tryParse(quantityController.text.trim()),
        'unit': _nullable(unitController.text),
        'book_title': _nullable(bookController.text),
        'source_name': _nullable(sourceController.text),
        'recorded_by': userId,
      };

      var savedOffline = false;
      try {
        await widget.client.from('devotee_activity_records').insert(payload);
      } on PostgrestException {
        // Database, RLS and validation errors must be shown, not hidden in the offline queue.
        rethrow;
      } catch (error) {
        if (!OfflineLifeJourneySyncManager.isLikelyNetworkFailure(error)) {
          rethrow;
        }
        // Preserve the record under its original recorded_by identity.
        // Queue ownership checks prevent another account from syncing it.
        await OfflineLifeJourneySyncManager.saveLocalActivity(payload);
        savedOffline = true;
      }

      if (!_isCurrentSession(userId)) return;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedOffline
                  ? 'Saved on this device. It will sync when internet returns.'
                  : 'Activity saved to your life journey.',
            ),
          ),
        );
      }
      await _loadRecords();
    } catch (error) {
      if (_isCurrentSession(userId)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save activity: $error')),
        );
      }
    } finally {
      titleController.dispose();
      detailsController.dispose();
      durationController.dispose();
      quantityController.dispose();
      unitController.dispose();
      bookController.dispose();
      sourceController.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _nullable(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  List<Map<String, dynamic>> get _filteredActivities {
    if (_activityFilter == 'all') return _activities;
    return _activities
        .where((row) => row['activity_type']?.toString() == _activityFilter)
        .toList();
  }

  Widget _buildActivities() {
    final totalMinutes = _activities.fold<int>(
      0,
      (sum, row) => sum + ((row['duration_minutes'] as num?)?.toInt() ?? 0),
    );
    return Column(
      children: [
        if (_pendingSyncCount > 0)
          Card(
            color: const Color(0xFFFFF7E6),
            child: ListTile(
              dense: true,
              leading: const Icon(
                Icons.cloud_upload_outlined,
                color: Color(0xFF9A6700),
              ),
              title: Text(
                '$_pendingSyncCount activity record(s) waiting to sync',
              ),
              subtitle: const Text(
                'Stored on this device. Keep this app installed until synchronization completes.',
              ),
              trailing: IconButton(
                tooltip: 'Sync now',
                onPressed: _syncingPending
                    ? null
                    : () => _syncPendingActivities(showMessage: true),
                icon: _syncingPending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
              ),
            ),
          ),
        if (_offlineNotice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _offlineNotice!,
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(child: _metric('Activities', '${_activities.length}')),
                Expanded(
                  child: _metric(
                    'Hours recorded',
                    (totalMinutes / 60).toStringAsFixed(1),
                  ),
                ),
                Expanded(
                  child: _metric(
                    'Verified',
                    '${_activities.where((e) => e['is_verified'] == true).length}',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _filterChip('all', 'All'),
              ..._activityLabels.entries.map(
                (entry) => _filterChip(entry.key, entry.value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_filteredActivities.isEmpty)
          const _EmptyLifeState(
            icon: Icons.auto_stories_outlined,
            title: 'No activities recorded yet',
            subtitle: 'Add reading, hearing, seva or outreach activities to build your lifetime record.',
          )
        else
          ..._filteredActivities.map(_activityCard),
      ],
    );
  }

  Widget _metric(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    ),
  );

  Widget _filterChip(String value, String label) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: _activityFilter == value,
      onSelected: (_) => setState(() => _activityFilter = value),
    ),
  );

  Widget _activityCard(Map<String, dynamic> row) {
    final type = row['activity_type']?.toString() ?? 'other';
    final date = DateTime.tryParse(row['activity_date']?.toString() ?? '');
    final minutes = (row['duration_minutes'] as num?)?.toInt();
    final quantity = row['quantity']?.toString();
    final unit = row['unit']?.toString() ?? '';
    final verified = row['is_verified'] == true;
    final metadata = <String>[];
    if (minutes != null && minutes > 0) metadata.add('$minutes min');
    if (quantity != null && quantity != '0' && unit.isNotEmpty)
      metadata.add('$quantity $unit');
    final book = row['book_title']?.toString();
    if (book != null && book.isNotEmpty) metadata.add(book);
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFFFF1DF),
          child: Icon(_activityIcon(type), color: const Color(0xFFB45309)),
        ),
        title: Text(
          row['title']?.toString() ?? 'Activity',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_activityLabels[type] ?? 'Other'} • ${date == null ? '' : DateFormat('dd MMM yyyy').format(date)}',
            ),
            if (metadata.isNotEmpty) Text(metadata.join(' • ')),
            if ((row['details']?.toString() ?? '').isNotEmpty)
              Text(
                row['details'].toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: row['_sync_pending'] == true
            ? const Tooltip(
                message: 'Waiting for internet sync',
                child: Icon(
                  Icons.cloud_upload_outlined,
                  color: Color(0xFF9A6700),
                  size: 20,
                ),
              )
            : Icon(
                verified ? Icons.verified : Icons.pending_outlined,
                color: verified ? Colors.green : Colors.blueGrey,
                size: 20,
              ),
      ),
    );
  }

  IconData _activityIcon(String type) {
    switch (type) {
      case 'reading':
        return Icons.menu_book_outlined;
      case 'hearing':
        return Icons.headphones_outlined;
      case 'seva':
        return Icons.volunteer_activism_outlined;
      case 'outreach':
        return Icons.groups_2_outlined;
      case 'counselling':
        return Icons.diversity_3_outlined;
      default:
        return Icons.auto_awesome_outlined;
    }
  }

  Widget _buildFollowups() {
    if (!_canViewFollowups) {
      return _RestrictedLifeState(
        icon: Icons.lock_outline,
        title: _followupsPermissionError == null
            ? 'Staff-only counselling information'
            : 'Access could not be verified',
        subtitle: _followupsPermissionError ?? 'Follow-ups are visible only to staff whose assigned permissions include follow-up viewing. Your access to Sadhana and personal activities is unaffected.',
      );
    }
    if (_followups.isEmpty) {
      return const _EmptyLifeState(
        icon: Icons.event_note_outlined,
        title: 'No follow-ups assigned',
        subtitle:
            'Counselling follow-up tasks assigned to you will appear here.',
      );
    }
    return Column(
      children: _followups.map((row) {
        final due = DateTime.tryParse(row['due_date']?.toString() ?? '');
        final status = row['status']?.toString() ?? 'open';
        return Card(
          margin: const EdgeInsets.only(bottom: 9),
          child: ListTile(
            leading: Icon(
              status == 'completed'
                  ? Icons.task_alt
                  : Icons.notifications_active_outlined,
              color: status == 'completed' ? Colors.green : Colors.orange,
            ),
            title: Text(
              row['title']?.toString() ?? 'Follow-up',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${due == null ? 'No due date' : 'Due ${DateFormat('dd MMM yyyy').format(due)}'} • ${status.replaceAll('_', ' ')}${(row['notes']?.toString() ?? '').isEmpty ? '' : '\n${row['notes']}'}',
            ),
            isThreeLine: (row['notes']?.toString() ?? '').isNotEmpty,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDonations() {
    if (!_canViewDonations) {
      return _RestrictedLifeState(
        icon: Icons.lock_outline,
        title: _donationsPermissionError == null
            ? 'Private donation records'
            : 'Access could not be verified',
        subtitle: _donationsPermissionError ?? 'Donation records are restricted to accounts with donation viewing permission. They are not part of the devotee-facing Life Journey.',
      );
    }
    if (_donations.isEmpty) {
      return const _EmptyLifeState(
        icon: Icons.volunteer_activism_outlined,
        title: 'No donation history available',
        subtitle: 'Verified contribution receipts recorded by the centre will appear here.',
      );
    }
    return Column(
      children: _donations.map((row) {
        final date = DateTime.tryParse(row['donation_date']?.toString() ?? '');
        final amount = (row['amount'] as num?)?.toStringAsFixed(2) ?? '0.00';
        final receipt = row['receipt_number']?.toString();
        return Card(
          margin: const EdgeInsets.only(bottom: 9),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFFE8F5E9),
              child: Icon(Icons.volunteer_activism, color: Colors.green),
            ),
            title: Text(
              'INR $amount',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              '${row['purpose'] ?? 'Contribution'} • ${date == null ? '' : DateFormat('dd MMM yyyy').format(date)}${receipt == null || receipt.isEmpty ? '' : '\nReceipt: $receipt'}',
            ),
            trailing: const Text(
              'recorded',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ),
        );
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Life Journey'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => _refreshJourney(showSyncMessage: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Activities', icon: Icon(Icons.auto_stories_outlined)),
            Tab(text: 'Follow-ups', icon: Icon(Icons.event_note_outlined)),
            Tab(
              text: 'Donations',
              icon: Icon(Icons.volunteer_activism_outlined),
            ),
          ],
        ),
      ),
      floatingActionButton: _tabController.index == 0
          ? FloatingActionButton.extended(
              onPressed: _saving ? null : _addActivity,
              icon: const Icon(Icons.add),
              label: Text(_saving ? 'Saving...' : 'Add activity'),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off_outlined, size: 36),
                    const SizedBox(height: 10),
                    const Text(
                      'Life Journey data could not be loaded',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _loadRecords,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadRecords,
              child: TabBarView(
                controller: _tabController,
                children: [
                  ListView(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
                    children: [_buildActivities()],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(14),
                    children: [_buildFollowups()],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(14),
                    children: [_buildDonations()],
                  ),
                ],
              ),
            ),
    );
  }
}

class _RestrictedLifeState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _RestrictedLifeState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 18),
      child: Column(
        children: [
          Icon(icon, size: 42, color: Colors.black38),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(color: Colors.black54),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _EmptyLifeState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyLifeState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 18),
      child: Column(
        children: [
          Icon(icon, size: 42, color: Colors.black38),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(color: Colors.black54),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
