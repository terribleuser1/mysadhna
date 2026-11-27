import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'donation_manager_workspace.dart';
import 'donation_receipt_pdf.dart';

/// Scoped care-team workspace. Profile visibility and all writes are enforced
/// again by Supabase RLS; this screen is only the client-side workflow.
class StaffWorkspaceScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const StaffWorkspaceScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<StaffWorkspaceScreen> createState() => _StaffWorkspaceScreenState();
}

class _StaffWorkspaceScreenState extends State<StaffWorkspaceScreen> {
  bool _loading = true;
  bool _saving = false;
  bool _allowed = false;
  bool _canViewDonations = false;
  bool _canAddDonations = false;
  String? _error;
  String _search = '';
  List<Map<String, dynamic>> _profiles = [];
  List<Map<String, dynamic>> _followups = [];
  List<Map<String, dynamic>> _donations = [];
  Map<String, String> _donorNames = {};

  String? get _userId => widget.client.auth.currentUser?.id;
  String get _today => DateFormat('yyyy-MM-dd').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _rows(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _load() async {
    final userId = _userId;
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
      });
    }

    try {
      final permChecks = await Future.wait([
        widget.client.rpc('my_sadhna_is_admin'),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'life_journey.manage'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'followups.view'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'followups.manage'},
        ),
        widget.client.rpc('my_sadhna_can_view_donations'),
        widget.client.rpc('my_sadhna_can_add_donations'),
      ]);
      final isAdmin = permChecks[0] == true;
      final hasStaffPermission =
          permChecks[1] == true ||
          permChecks[2] == true ||
          permChecks[3] == true;
      final canViewDonations = permChecks[4] == true;
      final canAddDonations = permChecks[5] == true;

      var hasAssignment = false;
      if (!isAdmin && !hasStaffPermission) {
        final assignmentRows = await widget.client
            .from('staff_assignments')
            .select('id')
            .eq('user_id', userId)
            .eq('is_active', true)
            .lte('valid_from', _today)
            .or('valid_until.is.null,valid_until.gte.$_today')
            .limit(1);
        hasAssignment = _rows(assignmentRows).isNotEmpty;
      }

      if (!isAdmin && !hasStaffPermission && !hasAssignment) {
        if (mounted) {
          setState(() {
            _allowed = false;
            _canViewDonations = false;
            _canAddDonations = false;
            _loading = false;
          });
        }
        return;
      }

      final profileRows = await widget.client
          .from('profiles')
          .select('id, devotee_id, full_name, city, state, role')
          .order('full_name')
          .limit(500);

      final followupRows = await widget.client
          .from('devotee_followups')
          .select(
            'id, devotee_id, title, notes, due_date, status, completed_at, created_at',
          )
          .eq('assigned_to', userId)
          .order('due_date', ascending: true)
          .limit(200);

      List<Map<String, dynamic>> donationRows = [];
      final donorNames = <String, String>{};
      if (canViewDonations || canAddDonations) {
        final result = await widget.client
            .from('devotee_donations')
            .select(
              'id, devotee_id, amount, donation_date, purpose, receipt_number, primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id',
            )
            .order('donation_date', ascending: false)
            .limit(300);
        donationRows = _rows(result);
        final donorIds = donationRows
            .map((row) => row['devotee_id']?.toString())
            .whereType<String>()
            .toSet()
            .toList();
        for (var start = 0; start < donorIds.length; start += 500) {
          final batch = donorIds.skip(start).take(500).toList();
          try {
            final nameRows = await widget.client.rpc(
              'my_sadhna_get_donation_donor_names',
              params: {'p_devotee_ids': batch},
            );
            for (final row in _rows(nameRows)) {
              final id = row['devotee_id']?.toString();
              final name = row['full_name']?.toString();
              if (id != null && name != null && name.isNotEmpty) {
                donorNames[id] = name;
              }
            }
          } catch (_) {}
        }
      }

      if (!mounted) return;
      setState(() {
        _allowed = true;
        _canViewDonations = canViewDonations;
        _canAddDonations = canAddDonations;
        _profiles = _rows(profileRows);
        _followups = _rows(followupRows);
        _donations = donationRows;
        _donorNames = donorNames;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  List<Map<String, dynamic>> get _visibleProfiles {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return _profiles;
    return _profiles.where((profile) {
      final name = (profile['full_name'] ?? '').toString().toLowerCase();
      final city = (profile['city'] ?? '').toString().toLowerCase();
      final state = (profile['state'] ?? '').toString().toLowerCase();
      return name.contains(query) ||
          city.contains(query) ||
          state.contains(query);
    }).toList();
  }

  String _profileName(String? id) {
    for (final profile in _profiles) {
      if (profile['devotee_id']?.toString() == id) {
        return (profile['full_name'] ?? 'Devotee').toString();
      }
    }
    return 'Devotee';
  }

  Future<void> _recordActivity(Map<String, dynamic> profile) async {
    final userId = _userId;
    final devoteeId = profile['devotee_id']?.toString().trim() ?? '';
    if (userId == null || _saving) return;
    if (devoteeId.isEmpty) {
      _toast(
        'This devotee profile does not have a linked canonical devotee record yet.',
      );
      return;
    }
    final title = TextEditingController();
    final details = TextEditingController();
    final duration = TextEditingController();
    final quantity = TextEditingController();
    final unit = TextEditingController();
    final book = TextEditingController();
    final source = TextEditingController();
    const types = <String, String>{
      'reading': 'Book Reading',
      'hearing': 'Hearing',
      'seva': 'Seva',
      'outreach': 'Outreach',
      'counselling': 'Counselling',
      'other': 'Other',
    };
    var type = 'reading';
    var date = DateTime.now();

    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              'Record activity · ${profile['full_name'] ?? 'Devotee'}',
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: type,
                      decoration: const InputDecoration(
                        labelText: 'Activity type',
                      ),
                      items: types.entries
                          .map(
                            (entry) => DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) setDialogState(() => type = value);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: title,
                      decoration: const InputDecoration(
                        labelText: 'Activity / topic *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: dialogContext,
                            initialDate: date,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null)
                            setDialogState(() => date = picked);
                        },
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text(DateFormat('dd MMM yyyy').format(date)),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: duration,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Minutes',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: quantity,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: unit,
                      decoration: const InputDecoration(
                        labelText: 'Unit (pages, chapters, visits...)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: book,
                      decoration: const InputDecoration(
                        labelText: 'Book / scripture',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: source,
                      decoration: const InputDecoration(
                        labelText: 'Speaker / source / place',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: details,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(labelText: 'Notes'),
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
                  if (title.text.trim().isEmpty) return;
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
      if (save != true || widget.client.auth.currentUser?.id != userId) return;
      setState(() => _saving = true);
      await widget.client.from('devotee_activity_records').insert({
        'devotee_id': devoteeId,
        'activity_type': type,
        'activity_date': DateFormat('yyyy-MM-dd').format(date),
        'title': title.text.trim(),
        'details': _blankToNull(details.text),
        'duration_minutes': int.tryParse(duration.text.trim()),
        'quantity': num.tryParse(quantity.text.trim()),
        'unit': _blankToNull(unit.text),
        'book_title': _blankToNull(book.text),
        'source_name': _blankToNull(source.text),
        'recorded_by': userId,
      });
      if (!mounted || widget.client.auth.currentUser?.id != userId) return;
      _toast('Activity recorded for ${profile['full_name'] ?? 'devotee'}.');
      await _load();
    } catch (error) {
      if (mounted) _toast('Could not record activity: $error');
    } finally {
      title.dispose();
      details.dispose();
      duration.dispose();
      quantity.dispose();
      unit.dispose();
      book.dispose();
      source.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _createFollowup(Map<String, dynamic> profile) async {
    final userId = _userId;
    final devoteeId = profile['devotee_id']?.toString().trim() ?? '';
    if (userId == null || _saving) return;
    if (devoteeId.isEmpty) {
      _toast(
        'This devotee profile does not have a linked canonical devotee record yet.',
      );
      return;
    }
    final title = TextEditingController();
    final notes = TextEditingController();
    DateTime? dueDate;
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text('New follow-up · ${profile['full_name'] ?? 'Devotee'}'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(
                      labelText: 'Follow-up title *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notes,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: DateTime.now().add(
                            const Duration(days: 1),
                          ),
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(
                            const Duration(days: 3650),
                          ),
                        );
                        if (picked != null)
                          setDialogState(() => dueDate = picked);
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        dueDate == null
                            ? 'Set due date (optional)'
                            : DateFormat('dd MMM yyyy').format(dueDate!),
                      ),
                    ),
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'The task will initially be assigned to you.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (title.text.trim().isNotEmpty)
                    Navigator.pop(dialogContext, true);
                },
                child: const Text('Create'),
              ),
            ],
          ),
        ),
      );
      if (save != true || widget.client.auth.currentUser?.id != userId) return;
      setState(() => _saving = true);
      await widget.client.from('devotee_followups').insert({
        'devotee_id': devoteeId,
        'assigned_to': userId,
        'assigned_by': userId,
        'title': title.text.trim(),
        'notes': _blankToNull(notes.text),
        'due_date': dueDate == null
            ? null
            : DateFormat('yyyy-MM-dd').format(dueDate!),
      });
      if (!mounted || widget.client.auth.currentUser?.id != userId) return;
      _toast('Follow-up created.');
      await _load();
    } catch (error) {
      if (mounted) _toast('Could not create follow-up: $error');
    } finally {
      title.dispose();
      notes.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _updateFollowup(Map<String, dynamic> row, String status) async {
    final userId = _userId;
    if (userId == null || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.client
          .from('devotee_followups')
          .update({
            'status': status,
            'completed_at': status == 'completed'
                ? DateTime.now().toUtc().toIso8601String()
                : null,
          })
          .eq('id', row['id'].toString());
      if (!mounted || widget.client.auth.currentUser?.id != userId) return;
      await _load();
    } catch (error) {
      if (mounted) _toast('Could not update follow-up: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openDonationWorkspace() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DonationManagerWorkspaceScreen(
          client: widget.client,
          userRole: widget.userRole,
        ),
      ),
    );
    if (mounted) await _load();
  }

  String _donorName(String? devoteeId) {
    if (devoteeId == null || devoteeId.isEmpty) return 'Anonymous contribution';
    return _donorNames[devoteeId] ?? 'Registered devotee';
  }

  String? _blankToNull(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _peopleTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by name, city or state',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _search = value),
          ),
        ),
        Expanded(
          child: _visibleProfiles.isEmpty
              ? const Center(child: Text('No devotees in your assigned scope.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                  itemCount: _visibleProfiles.length,
                  itemBuilder: (context, index) {
                    final profile = _visibleProfiles[index];
                    final area = [profile['city'], profile['state']]
                        .where(
                          (value) =>
                              value != null &&
                              value.toString().trim().isNotEmpty,
                        )
                        .join(', ');
                    return Card(
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (profile['full_name'] ?? 'Devotee').toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            if (area.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  area,
                                  style: const TextStyle(
                                    color: Colors.black54,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 9),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _saving
                                      ? null
                                      : () => _recordActivity(profile),
                                  icon: const Icon(Icons.add_task, size: 17),
                                  label: const Text('Record activity'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _saving
                                      ? null
                                      : () => _createFollowup(profile),
                                  icon: const Icon(
                                    Icons.event_note_outlined,
                                    size: 17,
                                  ),
                                  label: const Text('Follow-up'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _followupsTab() {
    if (_followups.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No follow-ups are assigned to you.'),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _followups.length,
      itemBuilder: (context, index) {
        final row = _followups[index];
        final due = DateTime.tryParse(row['due_date']?.toString() ?? '');
        final status = (row['status'] ?? 'open').toString();
        return Card(
          margin: const EdgeInsets.only(bottom: 9),
          child: ListTile(
            title: Text(
              (row['title'] ?? 'Follow-up').toString(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${_profileName(row['devotee_id']?.toString())} • ${due == null ? 'No due date' : DateFormat('dd MMM yyyy').format(due)}\n${status.replaceAll('_', ' ')}${(row['notes']?.toString() ?? '').isEmpty ? '' : ' • ${row['notes']}'}',
            ),
            isThreeLine: true,
            trailing: PopupMenuButton<String>(
              tooltip: 'Update status',
              onSelected: (value) => _updateFollowup(row, value),
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'open', child: Text('Open')),
                PopupMenuItem(value: 'in_progress', child: Text('In progress')),
                PopupMenuItem(value: 'completed', child: Text('Completed')),
                PopupMenuItem(value: 'cancelled', child: Text('Cancelled')),
              ],
              child: Chip(label: Text(status.replaceAll('_', ' '))),
            ),
          ),
        );
      },
    );
  }

  Widget _donationsTab() {
    if (_donations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('No donation records available.'),
              if (_canAddDonations) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _saving ? null : _openDonationWorkspace,
                  icon: const Icon(Icons.volunteer_activism_outlined),
                  label: const Text('Open Donation Workspace'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
      itemCount: _donations.length,
      itemBuilder: (context, index) {
        final row = _donations[index];
        final date = DateTime.tryParse(row['donation_date']?.toString() ?? '');
        final amount = (row['amount'] as num?)?.toStringAsFixed(2) ?? '0.00';
        final receipt = (row['receipt_number'] ?? '').toString();
        final donorName = _donorName(row['devotee_id']?.toString());
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: const Icon(
              Icons.volunteer_activism_outlined,
              color: Colors.green,
            ),
            title: Text('INR $amount · $donorName'),
            subtitle: Text(
              '${row['purpose'] ?? 'General'} • ${date == null ? '' : DateFormat('dd MMM yyyy').format(date)}${receipt.isEmpty ? '' : '\nReceipt: $receipt'}',
            ),
            trailing: IconButton(
              tooltip: 'Print donation receipt',
              icon: const Icon(Icons.receipt_long_outlined),
              onPressed: () => printMySadhnaDonationReceipt(
                context: context,
                donorName: donorName,
                receiptNumber: receipt,
                amount: (row['amount'] as num?) ?? 0,
                currency: 'INR',
                purpose: (row['purpose'] ?? 'General').toString(),
                paymentMethod: 'recorded',
                donationDate: date,
                status: 'recorded',
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final showDonationsTab = _canViewDonations || _canAddDonations;
    final tabs = <Tab>[
      const Tab(text: 'Devotees', icon: Icon(Icons.people_outline)),
      const Tab(text: 'My follow-ups', icon: Icon(Icons.event_note_outlined)),
      if (showDonationsTab)
        const Tab(
          text: 'Donations',
          icon: Icon(Icons.volunteer_activism_outlined),
        ),
    ];
    final views = <Widget>[
      _peopleTab(),
      _followupsTab(),
      if (showDonationsTab) _donationsTab(),
    ];

    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Staff Workspace'),
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
            ),
          ],
          bottom: TabBar(tabs: tabs, isScrollable: tabs.length > 2),
        ),
        floatingActionButton: _canAddDonations && _allowed && !_loading
            ? FloatingActionButton.extended(
                onPressed: _saving ? null : _openDonationWorkspace,
                icon: const Icon(Icons.add),
                label: const Text('Record donation'),
              )
            : null,
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : !_allowed
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(28),
                  child: Text(
                    'This workspace is available only to an assigned preacher, mentor, caretaker or administrator.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : TabBarView(children: views),
      ),
    );
  }
}

/// Small app-bar entry point. Local staff remain ordinary counselees in
/// profiles.role, so the active staff_assignments table is checked as well.
class StaffWorkspaceAppBarButton extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const StaffWorkspaceAppBarButton({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<StaffWorkspaceAppBarButton> createState() =>
      _StaffWorkspaceAppBarButtonState();
}

class _StaffWorkspaceAppBarButtonState
    extends State<StaffWorkspaceAppBarButton> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _checkAccess();
  }

  @override
  void didUpdateWidget(covariant StaffWorkspaceAppBarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userRole != widget.userRole) {
      _checkAccess();
    }
  }

  Future<void> _checkAccess() async {
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) {
      if (mounted) setState(() => _visible = false);
      return;
    }
    try {
      final checks = await Future.wait<dynamic>([
        widget.client.rpc('my_sadhna_is_admin'),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'life_journey.manage'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'followups.view'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'followups.manage'},
        ),
      ]);
      if (checks.any((v) => v == true)) {
        if (mounted && widget.client.auth.currentUser?.id == userId) {
          setState(() => _visible = true);
        }
        return;
      }
      final istNow = DateTime.now().toUtc().add(
        const Duration(hours: 5, minutes: 30),
      );
      final today =
          '${istNow.year.toString().padLeft(4, '0')}-${istNow.month.toString().padLeft(2, '0')}-${istNow.day.toString().padLeft(2, '0')}';
      final rows = await widget.client
          .from('staff_assignments')
          .select('id')
          .eq('user_id', userId)
          .eq('is_active', true)
          .lte('valid_from', today)
          .or('valid_until.is.null,valid_until.gte.$today')
          .limit(1);
      if (mounted && widget.client.auth.currentUser?.id == userId) {
        setState(() => _visible = rows.isNotEmpty);
      }
    } catch (_) {
      if (mounted) setState(() => _visible = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return IconButton(
      icon: const Icon(Icons.volunteer_activism_outlined),
      tooltip: 'Staff Workspace',
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => StaffWorkspaceScreen(
              client: widget.client,
              userRole: widget.userRole,
            ),
          ),
        );
      },
    );
  }
}
