import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'geography_admin_screen.dart';
import 'donation_manager_workspace.dart';
import 'donation_receipt_pdf.dart';

/// Central governance workspace. Authorization is enforced by Supabase RLS;
/// this screen only exposes the corresponding workflows to admin roles.
class AdminControlCenterScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const AdminControlCenterScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<AdminControlCenterScreen> createState() =>
      _AdminControlCenterScreenState();
}

class _AdminControlCenterScreenState extends State<AdminControlCenterScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _donationError;
  List<Map<String, dynamic>> _profiles = [];
  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _preachers = [];
  List<Map<String, dynamic>> _circleLinks = [];
  List<Map<String, dynamic>> _donations = [];
  Map<String, String> _donorNames = {};
  bool _verifiedAdmin = false;
  bool _verifiedSuperAdmin = false;
  bool _canViewDonations = false;

  /// Profile IDs (auth user IDs) that currently hold an active super_admin
  /// role assignment in the canonical devotee_role_assignments table.
  /// Used in [_createStaffAssignment] to filter ineligible accounts without
  /// relying solely on the legacy profiles.role string.
  Set<String> _superAdminProfileIds = {};

  bool get _isAdmin => _verifiedAdmin;
  bool get _isSuperAdmin => _verifiedSuperAdmin;
  String? get _userId => widget.client.auth.currentUser?.id;

  static const Map<String, String> _unitLabels = {
    'country': 'Country',
    'state': 'State',
    'district': 'District',
    'subdivision': 'Subdivision',
    'tehsil': 'Tehsil',
    'block': 'Block',
    'urban_local_body': 'Urban Local Body',
    'town_zone': 'Town Zone',
    'gram_panchayat': 'Gram Panchayat',
    'village': 'Village',
    'colony': 'Colony',
  };

  static const List<String> _assignmentRoles = [
    'district_admin',
    'subdivision_admin',
    'tehsil_admin',
    'block_admin',
    'town_zone_admin',
    'gram_panchayat_admin',
    'mentor',
    'caretaker',
  ];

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
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _donationError = null;
      });
    }
    try {
      final accessChecks = await Future.wait([
        widget.client.rpc('my_sadhna_is_admin'),
        widget.client.rpc('my_sadhna_is_super_admin'),
        widget.client.rpc('my_sadhna_can_view_donations'),
      ]);
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      final isAdmin = accessChecks[0] == true;
      final isSuperAdmin = accessChecks[1] == true;
      final canViewDonations = accessChecks[2] == true;
      if (!isAdmin) {
        if (!mounted) return;
        setState(() {
          _verifiedAdmin = false;
          _verifiedSuperAdmin = false;
          _canViewDonations = false;
          _loading = false;
          _error = 'Administrator access is required.';
        });
        return;
      }

      final profileRows = await widget.client
          .from('profiles')
          .select('id, full_name, role, city, state')
          .order('full_name')
          .limit(1000);
      final unitRows = await widget.client
          .from('geographic_units')
          .select('id, name, unit_type, parent_id, is_active')
          .eq('is_active', true)
          .neq('unit_type', 'ward')
          .order('name')
          .limit(1500);
      final assignmentRows = await widget.client
          .from('staff_assignments')
          .select(
            'id, user_id, assignment_role, geography_unit_id, preacher_circle_id, is_active, valid_from, valid_until, notes',
          )
          .order('created_at', ascending: false)
          .limit(500);
      final preacherRows = await widget.client
          .from('preachers')
          .select('id, display_title, code_suffix, is_active')
          .eq('is_active', true)
          .order('display_title')
          .limit(500);
      final linkRows = await widget.client
          .from('preacher_circle_geography')
          .select(
            'id, preacher_circle_id, geography_unit_id, coverage_type, is_active',
          )
          .eq('is_active', true)
          .limit(1000);

      List<Map<String, dynamic>> donationRows = [];
      final donorNames = <String, String>{};
      if (canViewDonations) {
        try {
          final rows = await widget.client
              .from('devotee_donations')
              .select(
                'id, devotee_id, amount, donation_date, purpose, receipt_number, primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id',
              )
              .order('donation_date', ascending: false)
              .limit(1000);
          donationRows = _rows(rows);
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
        } catch (error) {
          _donationError = 'Donation ledger unavailable: $error';
        }
      } else {
        _donationError = 'Donation ledger access requires donations.view or donations.manage permission.';
      }

      if (!mounted) return;

      // Load canonical super_admin role holders so _createStaffAssignment can
      // exclude them without relying on the legacy profiles.role string alone.
      Set<String> superAdminProfileIds = {};
      try {
        // devotee_role_assignments links devotee_id -> role_code. We join
        // devotees.account_user_id to map back to the profile (auth user) id.
        final saRows = await widget.client
            .from('devotee_role_assignments')
            .select('devotee_id, devotees!inner(account_user_id)')
            .eq('role_code', 'super_admin')
            .eq('is_active', true);
        for (final row in _rows(saRows)) {
          final devoteeMap = row['devotees'];
          final uid = (devoteeMap is Map ? devoteeMap['account_user_id'] : null)
              ?.toString();
          if (uid != null) superAdminProfileIds.add(uid);
        }
      } catch (_) {
        // Fall back to legacy profiles.role == 'super_admin' check below.
      }

      if (!mounted) return;
      setState(() {
        _verifiedAdmin = isAdmin;
        _verifiedSuperAdmin = isSuperAdmin;
        _canViewDonations = canViewDonations;
        _profiles = _rows(profileRows);
        _units = _rows(unitRows);
        _assignments = _rows(assignmentRows);
        _preachers = _rows(preacherRows);
        _circleLinks = _rows(linkRows);
        _donations = donationRows;
        _donorNames = donorNames;
        _superAdminProfileIds = superAdminProfileIds;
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

  String _nameForUser(String? id) {
    for (final row in _profiles) {
      if (row['id']?.toString() == id) {
        return (row['full_name'] ?? 'Unnamed account').toString();
      }
    }
    return 'Unknown account';
  }

  Map<String, dynamic>? _unitForId(String? id) {
    for (final row in _units) {
      if (row['id']?.toString() == id) return row;
    }
    return null;
  }

  String _nameForUnit(String? id) {
    for (final row in _units) {
      if (row['id']?.toString() == id) {
        return (row['name'] ?? 'Geographic unit').toString();
      }
    }
    return 'Unassigned area';
  }

  String _nameForCircle(String? id) {
    for (final row in _preachers) {
      if (row['id']?.toString() == id) {
        final title = (row['display_title'] ?? '').toString().trim();
        final suffix = (row['code_suffix'] ?? '').toString().trim();
        if (title.isNotEmpty) return title;
        return suffix.isNotEmpty ? 'Circle $suffix' : 'Preacher circle';
      }
    }
    return 'Unassigned circle';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _createStaffAssignment() async {
    if (!_isSuperAdmin || _saving || _profiles.isEmpty) return;
    final userOptions = _profiles.where((row) {
      final profileId = row['id']?.toString() ?? '';
      // Exclude accounts that hold an active super_admin role in the
      // canonical devotee_role_assignments table (loaded at screen init).
      if (_superAdminProfileIds.contains(profileId)) return false;
      // Fall back to the legacy profiles.role guard as a safety net for
      // any super_admin not yet in the canonical role system.
      if (row['role']?.toString() == 'super_admin') return false;
      return true;
    }).toList();
    if (userOptions.isEmpty) {
      _toast('No eligible user accounts found.');
      return;
    }
    String userId = userOptions.first['id'].toString();
    String assignmentRole = 'mentor';
    String scopeType = 'geography';
    String? geographyId = _units.isEmpty ? null : _units.first['id'].toString();
    String? circleId = _preachers.isEmpty
        ? null
        : _preachers.first['id'].toString();
    final notes = TextEditingController();

    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Assign staff responsibility'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: userId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'User account',
                    ),
                    items: userOptions
                        .map(
                          (row) => DropdownMenuItem(
                            value: row['id'].toString(),
                            child: Text(
                              '${row['full_name'] ?? 'Unnamed'} · ${row['role'] ?? 'counselee'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) setDialogState(() => userId = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: assignmentRole,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Assignment role',
                    ),
                    items: _assignmentRoles
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(value.replaceAll('_', ' ')),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => assignmentRole = value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: scopeType,
                    decoration: const InputDecoration(
                      labelText: 'Responsibility scope',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'geography',
                        child: Text('Geographic area'),
                      ),
                      DropdownMenuItem(
                        value: 'circle',
                        child: Text('Preacher circle'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null)
                        setDialogState(() => scopeType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (scopeType == 'geography')
                    DropdownButtonFormField<String>(
                      initialValue: geographyId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Geographic unit',
                      ),
                      items: _units
                          .map(
                            (row) => DropdownMenuItem(
                              value: row['id'].toString(),
                              child: Text(
                                '${_unitLabels[row['unit_type']] ?? row['unit_type']} · ${row['name']}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null)
                          setDialogState(() => geographyId = value);
                      },
                    )
                  else
                    DropdownButtonFormField<String>(
                      initialValue: circleId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Preacher circle',
                      ),
                      items: _preachers
                          .map(
                            (row) => DropdownMenuItem(
                              value: row['id'].toString(),
                              child: Text(
                                (row['display_title'] ?? 'Preacher circle')
                                    .toString(),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null)
                          setDialogState(() => circleId = value);
                      },
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notes,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                    minLines: 1,
                    maxLines: 3,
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
                final scopeValid = scopeType == 'geography'
                    ? geographyId != null
                    : circleId != null;
                if (scopeValid) Navigator.pop(dialogContext, true);
              },
              child: const Text('Create assignment'),
            ),
          ],
        ),
      ),
    );

    if (save != true) {
      notes.dispose();
      return;
    }
    try {
      setState(() => _saving = true);
      await widget.client.from('staff_assignments').insert({
        'user_id': userId,
        'assignment_role': assignmentRole,
        'geography_unit_id': scopeType == 'geography' ? geographyId : null,
        'preacher_circle_id': scopeType == 'circle' ? circleId : null,
        'assigned_by': _userId,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
      });
      _toast('Staff assignment created.');
      await _load();
    } catch (error) {
      _toast('Could not create assignment: $error');
    } finally {
      notes.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deactivateAssignment(Map<String, dynamic> row) async {
    if (!_isSuperAdmin || _saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Deactivate assignment?'),
        content: Text(
          'This will end ${_nameForUser(row['user_id']?.toString())}’s ${row['assignment_role']} assignment. Past activity records will remain.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep active'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Deactivate'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      setState(() => _saving = true);
      await widget.client
          .from('staff_assignments')
          .update({
            'is_active': false,
            'valid_until': DateFormat('yyyy-MM-dd').format(DateTime.now()),
          })
          .eq('id', row['id'].toString());
      _toast('Assignment deactivated.');
      await _load();
    } catch (error) {
      _toast('Could not deactivate assignment: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _linkCircleToGeography() async {
    if (!_isAdmin || _saving || _preachers.isEmpty || _units.isEmpty) {
      _toast(
        'Add at least one active geography unit and preacher circle first.',
      );
      return;
    }
    String circleId = _preachers.first['id'].toString();
    String unitId = _units.first['id'].toString();
    String coverage = 'primary';
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Map preacher circle to area'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: circleId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Preacher circle',
                  ),
                  items: _preachers
                      .map(
                        (row) => DropdownMenuItem(
                          value: row['id'].toString(),
                          child: Text(
                            (row['display_title'] ?? 'Preacher circle')
                                .toString(),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => circleId = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: unitId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Area'),
                  items: _units
                      .map(
                        (row) => DropdownMenuItem(
                          value: row['id'].toString(),
                          child: Text(
                            '${_unitLabels[row['unit_type']] ?? row['unit_type']} · ${row['name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => unitId = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: coverage,
                  decoration: const InputDecoration(labelText: 'Coverage type'),
                  items: const [
                    DropdownMenuItem(value: 'primary', child: Text('Primary')),
                    DropdownMenuItem(
                      value: 'secondary',
                      child: Text('Secondary'),
                    ),
                    DropdownMenuItem(
                      value: 'outreach',
                      child: Text('Outreach'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => coverage = value);
                  },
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save mapping'),
            ),
          ],
        ),
      ),
    );
    if (save != true) return;
    try {
      setState(() => _saving = true);
      await widget.client.from('preacher_circle_geography').upsert({
        'preacher_circle_id': circleId,
        'geography_unit_id': unitId,
        'coverage_type': coverage,
        'assigned_by': _userId,
        'is_active': true,
      }, onConflict: 'preacher_circle_id,geography_unit_id');
      _toast('Preacher circle area mapping saved.');
      await _load();
    } catch (error) {
      _toast('Could not save area mapping: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _metricCard(String label, String value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, size: 26, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overviewTab() {
    final activeAssignments = _assignments
        .where((row) => row['is_active'] == true)
        .length;
    final activeUnits = _units.where((row) => row['is_active'] == true).length;
    final recorded = _donations
        .where((row) => row['status'] == null || row['status'] == 'recorded')
        .toList();
    final totals = <String, double>{};
    for (final row in recorded) {
      final currency = (row['currency'] ?? 'INR').toString();
      totals[currency] =
          (totals[currency] ?? 0) + ((row['amount'] as num?)?.toDouble() ?? 0);
    }
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth > 760 ? 4 : 2;
            return GridView.count(
              crossAxisCount: columns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: constraints.maxWidth > 760 ? 2.0 : 1.75,
              children: [
                _metricCard(
                  'Devotee profiles visible',
                  _profiles.length.toString(),
                  Icons.people_outline,
                ),
                _metricCard(
                  'Active geography units',
                  activeUnits.toString(),
                  Icons.map_outlined,
                ),
                _metricCard(
                  'Active staff assignments',
                  activeAssignments.toString(),
                  Icons.badge_outlined,
                ),
                _metricCard(
                  'Preacher circles',
                  _preachers.length.toString(),
                  Icons.groups_outlined,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Donation summary',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (_donationError != null)
                  Text(
                    _donationError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  )
                else if (totals.isEmpty)
                  const Text('No recorded donations yet.')
                else
                  ...totals.entries.map(
                    (entry) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        '${entry.key} ${entry.value.toStringAsFixed(2)}',
                      ),
                    ),
                  ),
                Text('${recorded.length} recorded donation entries'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Use the official Geography Directory to manage location names, aliases, hierarchy and status. Use this tab to connect preacher circles to areas. Staff assignments remain time-bound and Super Admin controlled.',
            ),
          ),
        ),
      ],
    );
  }

  Widget _geographyTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_isSuperAdmin)
                FilledButton.icon(
                  onPressed: _saving
                      ? null
                      : () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  GeographyAdminScreen(client: widget.client),
                            ),
                          );
                        },
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Manage official directory'),
                ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _linkCircleToGeography,
                icon: const Icon(Icons.link_outlined),
                label: const Text('Map preacher circle'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _units.isEmpty
              ? const Center(
                  child: Text('No geography units are available in this list.'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
                  itemCount: _units.length,
                  itemBuilder: (context, index) {
                    final unit = _units[index];
                    final parent = _unitForId(unit['parent_id']?.toString());
                    final type =
                        _unitLabels[unit['unit_type']] ??
                        unit['unit_type'].toString();
                    return Card(
                      margin: const EdgeInsets.only(bottom: 7),
                      child: ListTile(
                        leading: const Icon(Icons.location_on_outlined),
                        title: Text(
                          unit['name'].toString(),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          parent == null
                              ? type
                              : '$type · under ${parent['name']}',
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_circleLinks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${_circleLinks.length} active preacher-circle area links',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
      ],
    );
  }

  Widget _assignmentsTab() {
    return Column(
      children: [
        if (_isSuperAdmin)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _saving ? null : _createStaffAssignment,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Assign staff'),
              ),
            ),
          ),
        if (!_isSuperAdmin)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Only Super Admin can grant or revoke staff assignments.',
            ),
          ),
        Expanded(
          child: _assignments.isEmpty
              ? const Center(child: Text('No staff assignments recorded.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
                  itemCount: _assignments.length,
                  itemBuilder: (context, index) {
                    final row = _assignments[index];
                    final active = row['is_active'] == true;
                    final geographyId = row['geography_unit_id']?.toString();
                    final circleId = row['preacher_circle_id']?.toString();
                    final scope = geographyId != null
                        ? _nameForUnit(geographyId)
                        : _nameForCircle(circleId);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(
                          _nameForUser(row['user_id']?.toString()),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${row['assignment_role'] ?? 'staff'} · $scope\n${active ? 'Active' : 'Inactive'} · from ${row['valid_from'] ?? '—'}${row['valid_until'] == null ? '' : ' to ${row['valid_until']}'}',
                        ),
                        isThreeLine: true,
                        trailing: _isSuperAdmin && active
                            ? IconButton(
                                tooltip: 'Deactivate assignment',
                                onPressed: _saving
                                    ? null
                                    : () => _deactivateAssignment(row),
                                icon: const Icon(Icons.person_off_outlined),
                              )
                            : Icon(
                                active
                                    ? Icons.check_circle_outline
                                    : Icons.pause_circle_outline,
                              ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _donorName(String? devoteeId) {
    if (devoteeId == null || devoteeId.isEmpty) return 'Anonymous contribution';
    return _donorNames[devoteeId] ?? 'Registered devotee';
  }

  Widget _donationsTab() {
    if (!_canViewDonations || _donations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _donationError ?? 'No donation records available.',
                textAlign: TextAlign.center,
              ),
              if (_canViewDonations) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DonationManagerWorkspaceScreen(
                        client: widget.client,
                        userRole: widget.userRole,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.volunteer_activism_outlined),
                  label: const Text('Open Donation Workspace'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DonationManagerWorkspaceScreen(
                    client: widget.client,
                    userRole: widget.userRole,
                  ),
                ),
              ),
              icon: const Icon(Icons.volunteer_activism_outlined),
              label: const Text('Manage in Donation Workspace'),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: _donations.length,
            itemBuilder: (context, index) {
              final row = _donations[index];
              final amount =
                  (row['amount'] as num?)?.toStringAsFixed(2) ?? '0.00';
              final date = DateTime.tryParse(
                row['donation_date']?.toString() ?? '',
              );
              final receipt = (row['receipt_number'] ?? '').toString();
              final donorName = _donorName(row['devotee_id']?.toString());
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.volunteer_activism_outlined),
                  title: Text('INR $amount · $donorName'),
                  subtitle: Text(
                    '${row['purpose'] ?? 'General'} · ${date == null ? '—' : DateFormat('dd MMM yyyy').format(date)}${receipt.isEmpty ? '' : '\nReceipt: $receipt'}',
                  ),
                  isThreeLine: receipt.isNotEmpty,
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
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Central Admin Control Center')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(_error!, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    final tabs = <Tab>[
      const Tab(text: 'Overview', icon: Icon(Icons.dashboard_outlined)),
      const Tab(text: 'Geography', icon: Icon(Icons.map_outlined)),
      const Tab(text: 'Staff assignments', icon: Icon(Icons.badge_outlined)),
      const Tab(
        text: 'Donations',
        icon: Icon(Icons.volunteer_activism_outlined),
      ),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Central Admin Control Center'),
          actions: [
            IconButton(
              onPressed: _loading || _saving ? null : _load,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: TabBar(tabs: tabs, isScrollable: true),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _overviewTab(),
                  _geographyTab(),
                  _assignmentsTab(),
                  _donationsTab(),
                ],
              ),
      ),
    );
  }
}
