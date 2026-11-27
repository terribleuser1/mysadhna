import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// D1-private donation workspace. The server-side function and RLS policies
/// are the authority; this widget only exposes the permitted workflows.
class DonationManagerAppBarButton extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const DonationManagerAppBarButton({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<DonationManagerAppBarButton> createState() =>
      _DonationManagerAppBarButtonState();
}

class _DonationManagerAppBarButtonState
    extends State<DonationManagerAppBarButton> {
  late Future<bool> _accessFuture;

  @override
  void initState() {
    super.initState();
    _accessFuture = _checkAccess();
  }

  @override
  void didUpdateWidget(covariant DonationManagerAppBarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userRole != widget.userRole) {
      _accessFuture = _checkAccess();
    }
  }

  Future<bool> _checkAccess() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    try {
      final capabilities = await Future.wait([
        widget.client.rpc('my_sadhna_can_view_donations'),
        widget.client.rpc('my_sadhna_can_add_donations'),
        widget.client.rpc('my_sadhna_can_edit_donations'),
      ]);
      if (widget.client.auth.currentUser?.id != expectedUserId) return false;
      return capabilities.any((capability) => capability == true);
    } catch (_) {
      return false;
    }
  }

  void _openWorkspace() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DonationManagerWorkspaceScreen(
          client: widget.client,
          userRole: widget.userRole,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _accessFuture,
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return IconButton(
          tooltip: 'Private donation workspace',
          icon: const Icon(Icons.volunteer_activism_outlined),
          onPressed: _openWorkspace,
        );
      },
    );
  }
}

class DonationManagerWorkspaceScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;

  const DonationManagerWorkspaceScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<DonationManagerWorkspaceScreen> createState() =>
      _DonationManagerWorkspaceScreenState();
}

class _DonationManagerWorkspaceScreenState
    extends State<DonationManagerWorkspaceScreen> {
  bool _loading = true;
  bool _saving = false;
  bool _canView = false;
  bool _canAdd = false;
  bool _canEdit = false;
  bool _isVerifiedSuperAdmin = false;
  String? _error;
  List<Map<String, dynamic>> _donations = [];
  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _purposes = [];
  List<Map<String, dynamic>> _circles = [];
  String? _areaFilter;
  String? _circleFilter;
  Map<String, dynamic>? _manager;
  Map<String, String> _donorNames = {};

  bool get _isSuperAdmin => _isVerifiedSuperAdmin;
  String? get _userId => widget.client.auth.currentUser?.id;

  static const Set<String> _primaryUnitTypes = {
    'district',
    'subdivision',
    'tehsil',
    'urban_local_body',
    'town_zone',
  };

  List<Map<String, dynamic>> _rows(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final capabilityResults = await Future.wait([
        widget.client.rpc('my_sadhna_can_view_donations'),
        widget.client.rpc('my_sadhna_can_add_donations'),
        widget.client.rpc('my_sadhna_can_edit_donations'),
        widget.client.rpc('my_sadhna_is_super_admin'),
      ]);
      final canView = capabilityResults[0] == true;
      final canAdd = capabilityResults[1] == true;
      final canEdit = capabilityResults[2] == true;
      final isSuperAdmin = capabilityResults[3] == true;
      if (!canView && !canAdd && !canEdit) {
        throw StateError('This account does not have donation access.');
      }

      // Fetch in deterministic pages. The default PostgREST row cap can be
      // lower than the old 1,500-row request; stable secondary ordering keeps
      // records from shifting between pages when dates are identical.
      final donationData = <Map<String, dynamic>>[];
      const pageSize = 500;
      var offset = 0;
      while (true) {
        final page = await widget.client
            .from('devotee_donations')
            .select(
              'id, devotee_id, amount, donation_date, purpose, receipt_number, primary_geography_unit_id, detail_geography_unit_id, preacher_circle_id',
            )
            .order('donation_date', ascending: false)
            .order('id', ascending: true)
            .range(offset, offset + pageSize - 1);
        final pageRows = _rows(page);
        donationData.addAll(pageRows);
        if (pageRows.length < pageSize) break;
        offset += pageSize;
      }
      final unitRows = await widget.client
          .from('geographic_units')
          .select('id, name, unit_type, parent_id, is_active')
          .eq('is_active', true)
          .order('name')
          .limit(2000);
      final purposeRows = await widget.client
          .from('donation_purposes')
          .select('id, purpose_name, is_active')
          .eq('is_active', true)
          .order('purpose_name')
          .limit(300);

      final donorIds = donationData
          .map((row) => row['devotee_id']?.toString())
          .whereType<String>()
          .toSet()
          .toList();
      Map<String, String> donorNames = {};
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
        } catch (_) {
          // One failed batch must not prevent later donor labels from loading.
        }
      }

      List<Map<String, dynamic>> circleRows = [];
      try {
        circleRows = _rows(
          await widget.client
              .from('preachers')
              .select('id, display_title, is_active')
              .eq('is_active', true)
              .order('display_title')
              .limit(500),
        );
      } catch (_) {
        // The donation ledger remains usable when circle labels are unavailable.
      }

      Map<String, dynamic>? manager;
      if (isSuperAdmin) {
        try {
          final managerRows = _rows(
            await widget.client.rpc(
              'my_sadhna_get_donation_manager_assignment',
            ),
          );
          if (managerRows.isNotEmpty) manager = managerRows.first;
        } catch (_) {
          // SQL17 adds the optional manager-assignment controls.
        }
      }

      if (!mounted) return;
      setState(() {
        _canView = canView;
        _canAdd = canAdd;
        _canEdit = canEdit;
        _isVerifiedSuperAdmin = isSuperAdmin;
        _donations = donationData;
        _units = _rows(unitRows);
        _purposes = _rows(purposeRows);
        _circles = circleRows;
        _manager = manager;
        _donorNames = donorNames;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  String _unitName(String? id) {
    if (id == null) return '—';
    for (final row in _units) {
      if (row['id']?.toString() == id) return (row['name'] ?? '—').toString();
    }
    return '—';
  }

  String _circleName(String? id) {
    if (id == null) return 'Unassigned circle';
    for (final row in _circles) {
      if (row['id']?.toString() == id) {
        return (row['display_title'] ?? 'Preacher circle').toString();
      }
    }
    return 'Preacher circle';
  }

  String _donorName(String? id) {
    if (id == null) return 'Anonymous contribution';
    // Donor identities are resolved through the private server-side search
    // when recording. The donation row stores only the canonical devotee ID.
    return _donorNames[id] ?? 'Registered devotee';
  }

  List<Map<String, dynamic>> get _visibleDonations {
    return _donations.where((row) {
      if (_areaFilter != null &&
          row['primary_geography_unit_id']?.toString() != _areaFilter) {
        return false;
      }
      if (_circleFilter != null &&
          row['preacher_circle_id']?.toString() != _circleFilter) {
        return false;
      }
      return true;
    }).toList();
  }

  double get _visibleTotal => _visibleDonations.fold<double>(
    0,
    (sum, row) => sum + ((row['amount'] as num?)?.toDouble() ?? 0),
  );

  List<Map<String, dynamic>> get _primaryUnits => _units
      .where((row) => _primaryUnitTypes.contains(row['unit_type']?.toString()))
      .toList();

  Future<Map<String, dynamic>?> _chooseDonor() async {
    final searchController = TextEditingController();
    List<Map<String, dynamic>> results = [];
    bool searching = false;
    String? searchError;

    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> search() async {
            final query = searchController.text.trim();
            if (query.length < 2) {
              setDialogState(
                () => searchError = 'Enter at least two characters.',
              );
              return;
            }
            setDialogState(() {
              searching = true;
              searchError = null;
            });
            try {
              final response = await widget.client.rpc(
                'my_sadhna_search_donation_devotees',
                params: {'p_query': query},
              );
              setDialogState(() {
                results = _rows(response);
                searching = false;
                if (results.isEmpty)
                  searchError = 'No active matching devotee found.';
              });
            } catch (error) {
              setDialogState(() {
                searching = false;
                searchError = error.toString();
              });
            }
          }

          return AlertDialog(
            title: const Text('Find donor'),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: searchController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Name or devotee code',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onSubmitted: (_) => search(),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      onPressed: searching ? null : search,
                      icon: const Icon(Icons.search),
                      label: const Text('Search'),
                    ),
                  ),
                  if (searching) const LinearProgressIndicator(),
                  if (searchError != null)
                    Text(
                      searchError!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 260,
                    child: results.isEmpty
                        ? const Center(
                            child: Text(
                              'Search active devotees by name or code.',
                            ),
                          )
                        : ListView.builder(
                            itemCount: results.length,
                            itemBuilder: (_, index) {
                              final row = results[index];
                              final name = (row['full_name'] ?? 'Devotee')
                                  .toString();
                              final code = (row['devotee_code'] ?? '')
                                  .toString();
                              return ListTile(
                                dense: true,
                                title: Text(name),
                                subtitle: Text(code),
                                onTap: () => Navigator.pop(dialogContext, row),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
    searchController.dispose();
    return selected;
  }

  Future<void> _recordDonation({Map<String, dynamic>? existing}) async {
    if (existing == null && !_canAdd) return;
    if (existing != null && !_canEdit) return;
    final draft = await showDialog<_DonationDraft>(
      context: context,
      builder: (_) => _DonationEntryDialog(
        units: _units,
        primaryUnits: _primaryUnits,
        purposes: _purposes,
        existing: existing,
        onChooseDonor: _chooseDonor,
      ),
    );
    if (draft == null) return;

    setState(() => _saving = true);
    try {
      final values = <String, dynamic>{
        'amount': draft.amount,
        'donation_date': DateFormat('yyyy-MM-dd').format(draft.date),
        'purpose': draft.purpose,
        'primary_geography_unit_id': draft.primaryAreaId,
        'detail_geography_unit_id': draft.detailAreaId,
      };
      if (existing == null) {
        values.addAll({
          'devotee_id': draft.donor?['devotee_id'],
          'recorded_by': _userId,
        });
        await widget.client.from('devotee_donations').insert(values);
      } else {
        // D1's granted UPDATE columns exclude preacher_circle_id and
        // recorded_by. Donor identity is kept immutable while editing.
        await widget.client
            .from('devotee_donations')
            .update(values)
            .eq('id', existing['id'].toString());
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing == null ? 'Donation saved.' : 'Donation updated.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save donation: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showManagerAssignment() async {
    final result = await showDialog<_ManagerSelection>(
      context: context,
      builder: (_) => _DonationManagerAssignmentDialog(
        client: widget.client,
        currentManager: _manager,
      ),
    );
    if (result == null) return;
    try {
      if (result.remove) {
        await widget.client.rpc('my_sadhna_remove_donation_manager');
      } else if (result.devoteeId != null) {
        await widget.client.rpc(
          'my_sadhna_set_donation_manager',
          params: {'p_devotee_id': result.devoteeId},
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Donation Manager assignment updated.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Assignment failed: $error')));
      }
    }
  }

  Future<void> _printReceipt(Map<String, dynamic> row) async {
    final amount = (row['amount'] as num?)?.toDouble() ?? 0;
    final date = DateTime.tryParse(row['donation_date']?.toString() ?? '');
    final receipt = (row['receipt_number'] ?? 'Not assigned').toString();
    final purpose = (row['purpose'] ?? 'General').toString();
    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(
                    'MY SADHNA',
                    style: pw.TextStyle(
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Donation Receipt',
                    style: const pw.TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 22),
            pw.Text('Receipt No.: $receipt'),
            pw.Text(
              'Date: ${date == null ? '—' : DateFormat('dd MMM yyyy').format(date)}',
            ),
            pw.Divider(),
            pw.Text(
              'Received with gratitude from: ${_donorName(row['devotee_id']?.toString())}',
            ),
            pw.SizedBox(height: 10),
            pw.Text('Purpose: $purpose'),
            pw.SizedBox(height: 10),
            pw.Text(
              'Amount: INR ${amount.toStringAsFixed(2)}',
              style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
            ),
            pw.Spacer(),
            pw.Text(
              'Thank you for your contribution.',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ),
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Private Donation Workspace')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Private Donation Workspace')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 42),
                const SizedBox(height: 12),
                const Text(
                  'Donation access could not be verified.',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(_error!, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      );
    }
    final visible = _visibleDonations;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Private Donation Workspace'),
        actions: [
          if (_isSuperAdmin)
            IconButton(
              tooltip: 'Appoint Donation Manager',
              onPressed: _saving ? null : _showManagerAssignment,
              icon: const Icon(Icons.manage_accounts_outlined),
            ),
          IconButton(
            tooltip: 'Refresh donations',
            onPressed: _saving ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: _canAdd
          ? FloatingActionButton.extended(
              onPressed: _saving ? null : () => _recordDonation(),
              icon: const Icon(Icons.add),
              label: const Text('Record donation'),
            )
          : null,
      body: Column(
        children: [
          if (_isSuperAdmin)
            ListTile(
              dense: true,
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(
                _manager == null
                    ? 'No Donation Manager appointed'
                    : 'Donation Manager: ${_manager!['full_name'] ?? 'Assigned devotee'}',
              ),
              subtitle: const Text(
                'This assignment is separate from ordinary staff roles.',
              ),
              trailing: IconButton(
                tooltip: 'Change assignment',
                onPressed: _showManagerAssignment,
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.account_balance_wallet_outlined, size: 30),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _canView
                                ? 'Filtered donation total'
                                : 'Your recorded donations',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '₹ ${_visibleTotal.toStringAsFixed(2)}',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _canView
                                ? '${visible.length} records'
                                : '${visible.length} records recorded by your account',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 230,
                  child: DropdownButtonFormField<String?>(
                    value: _areaFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Filter by area',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All primary areas'),
                      ),
                      ..._primaryUnits.map(
                        (unit) => DropdownMenuItem<String?>(
                          value: unit['id'].toString(),
                          child: Text(
                            (unit['name'] ?? '').toString(),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) => setState(() => _areaFilter = value),
                  ),
                ),
                SizedBox(
                  width: 230,
                  child: DropdownButtonFormField<String?>(
                    value: _circleFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Filter by circle',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All preacher circles'),
                      ),
                      ..._circles.map(
                        (circle) => DropdownMenuItem<String?>(
                          value: circle['id'].toString(),
                          child: Text(
                            (circle['display_title'] ?? '').toString(),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) => setState(() => _circleFilter = value),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      _canView
                          ? 'No donations match these filters.'
                          : 'No donations recorded by your account yet.',
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final row = visible[index];
                      final amount = (row['amount'] as num?)?.toDouble() ?? 0;
                      final date = DateTime.tryParse(
                        row['donation_date']?.toString() ?? '',
                      );
                      final receipt = (row['receipt_number'] ?? '').toString();
                      final primary = _unitName(
                        row['primary_geography_unit_id']?.toString(),
                      );
                      final detail = _unitName(
                        row['detail_geography_unit_id']?.toString(),
                      );
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.volunteer_activism_outlined),
                          ),
                          title: Text(
                            '₹ ${amount.toStringAsFixed(2)} · ${_donorName(row['devotee_id']?.toString())}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${row['purpose'] ?? 'General'} · ${date == null ? '—' : DateFormat('dd MMM yyyy').format(date)}\n$primary${detail == '—' ? '' : ' · $detail'} · ${_circleName(row['preacher_circle_id']?.toString())}\n${receipt.isEmpty ? 'Receipt pending' : 'Receipt: $receipt'}',
                          ),
                          isThreeLine: true,
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) {
                              if (action == 'receipt') _printReceipt(row);
                              if (action == 'edit') {
                                _recordDonation(existing: row);
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'receipt',
                                child: Text('Print receipt'),
                              ),
                              if (_canEdit)
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Edit entry'),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _DonationDraft {
  final double amount;
  final DateTime date;
  final String purpose;
  final String primaryAreaId;
  final String? detailAreaId;
  final Map<String, dynamic>? donor;

  const _DonationDraft({
    required this.amount,
    required this.date,
    required this.purpose,
    required this.primaryAreaId,
    required this.detailAreaId,
    required this.donor,
  });
}

class _DonationEntryDialog extends StatefulWidget {
  final List<Map<String, dynamic>> units;
  final List<Map<String, dynamic>> primaryUnits;
  final List<Map<String, dynamic>> purposes;
  final Map<String, dynamic>? existing;
  final Future<Map<String, dynamic>?> Function() onChooseDonor;

  const _DonationEntryDialog({
    required this.units,
    required this.primaryUnits,
    required this.purposes,
    required this.existing,
    required this.onChooseDonor,
  });

  @override
  State<_DonationEntryDialog> createState() => _DonationEntryDialogState();
}

class _DonationEntryDialogState extends State<_DonationEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _customPurpose;
  DateTime _date = DateTime.now();
  String? _purpose;
  String? _primaryArea;
  String? _detailArea;
  Map<String, dynamic>? _donor;

  @override
  void initState() {
    super.initState();
    final row = widget.existing;
    _amount = TextEditingController(text: (row?['amount'] ?? '').toString());
    _customPurpose = TextEditingController();
    _date =
        DateTime.tryParse(row?['donation_date']?.toString() ?? '') ??
        DateTime.now();
    final currentPurpose = row?['purpose']?.toString();
    final purposes = widget.purposes
        .map((e) => e['purpose_name']?.toString())
        .whereType<String>()
        .toSet();
    if (currentPurpose != null && purposes.contains(currentPurpose)) {
      _purpose = currentPurpose;
    } else if (currentPurpose != null && currentPurpose.isNotEmpty) {
      _purpose = 'Other';
      _customPurpose.text = currentPurpose;
    } else {
      _purpose = purposes.contains('General')
          ? 'General'
          : (purposes.isNotEmpty ? purposes.first : null);
    }
    _primaryArea = row?['primary_geography_unit_id']?.toString();
    _detailArea = row?['detail_geography_unit_id']?.toString();
  }

  Set<String> _descendantIds(String? parentId) {
    if (parentId == null) return <String>{};
    final result = <String>{};
    var frontier = <String>{parentId};
    while (frontier.isNotEmpty) {
      final next = <String>{};
      for (final row in widget.units) {
        final id = row['id']?.toString();
        final parent = row['parent_id']?.toString();
        if (id != null && parent != null && frontier.contains(parent)) {
          if (result.add(id)) next.add(id);
        }
      }
      frontier = next;
    }
    return result;
  }

  @override
  void dispose() {
    _amount.dispose();
    _customPurpose.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.primaryUnits;
    final descendants = _descendantIds(_primaryArea);
    final detailOptions = widget.units
        .where((unit) => descendants.contains(unit['id']?.toString()))
        .toList();
    final purposeNames = widget.purposes
        .map((e) => e['purpose_name']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    if (!purposeNames.contains('Other')) purposeNames.add('Other');
    if (_purpose != null && !purposeNames.contains(_purpose))
      _purpose = 'Other';

    return AlertDialog(
      title: Text(
        widget.existing == null ? 'Record donation' : 'Edit donation',
      ),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.existing == null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _donor == null
                          ? 'Anonymous contribution'
                          : (_donor!['full_name'] ?? 'Selected devotee')
                                .toString(),
                    ),
                    subtitle: Text(
                      _donor == null
                          ? 'No donor identity will be attached.'
                          : (_donor!['devotee_code'] ?? '').toString(),
                    ),
                    trailing: IconButton(
                      tooltip: 'Find registered donor',
                      onPressed: () async {
                        final selected = await widget.onChooseDonor();
                        if (mounted && selected != null)
                          setState(() => _donor = selected);
                      },
                      icon: const Icon(Icons.person_search_outlined),
                    ),
                  )
                else
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Donor identity is unchanged during an edit.'),
                    subtitle: Text(
                      'Create a new entry to correct donor attribution.',
                    ),
                  ),
                TextFormField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount (₹)',
                    prefixText: '₹ ',
                  ),
                  validator: (value) {
                    final amount = double.tryParse((value ?? '').trim());
                    if (amount == null || amount <= 0)
                      return 'Enter an amount greater than zero.';
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _purpose,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Donation purpose',
                  ),
                  items: purposeNames
                      .map(
                        (name) =>
                            DropdownMenuItem(value: name, child: Text(name)),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => _purpose = value),
                  validator: (value) =>
                      value == null ? 'Select a purpose.' : null,
                ),
                if (_purpose == 'Other')
                  TextFormField(
                    controller: _customPurpose,
                    decoration: const InputDecoration(
                      labelText: 'Enter new purpose',
                    ),
                    validator: (value) =>
                        _purpose == 'Other' && (value ?? '').trim().isEmpty
                        ? 'Enter the purpose.'
                        : null,
                  ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _primaryArea,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Primary area (required)',
                  ),
                  items: primary
                      .map(
                        (unit) => DropdownMenuItem(
                          value: unit['id'].toString(),
                          child: Text(
                            '${unit['name']} · ${unit['unit_type']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() {
                    _primaryArea = value;
                    _detailArea = null;
                  }),
                  validator: (value) =>
                      value == null ? 'Select the primary area.' : null,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  value: _detailArea,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Detailed area (optional)',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('No detailed area'),
                    ),
                    ...detailOptions.map(
                      (unit) => DropdownMenuItem<String?>(
                        value: unit['id'].toString(),
                        child: Text(
                          (unit['name'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() => _detailArea = value),
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Donation date'),
                  subtitle: Text(DateFormat('dd MMMM yyyy').format(_date)),
                  trailing: IconButton(
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: () async {
                      final selected = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (selected != null) setState(() => _date = selected);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Save'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_primaryArea == null) return;
    final purpose = _purpose == 'Other'
        ? _customPurpose.text.trim()
        : (_purpose ?? 'General');
    if (purpose.isEmpty) return;
    Navigator.pop(
      context,
      _DonationDraft(
        amount: double.parse(_amount.text.trim()),
        date: _date,
        purpose: purpose,
        primaryAreaId: _primaryArea!,
        detailAreaId: _detailArea,
        donor: _donor,
      ),
    );
  }
}

class _ManagerSelection {
  final String? devoteeId;
  final bool remove;
  const _ManagerSelection({this.devoteeId, this.remove = false});
}

class _DonationManagerAssignmentDialog extends StatefulWidget {
  final SupabaseClient client;
  final Map<String, dynamic>? currentManager;

  const _DonationManagerAssignmentDialog({
    required this.client,
    required this.currentManager,
  });

  @override
  State<_DonationManagerAssignmentDialog> createState() =>
      _DonationManagerAssignmentDialogState();
}

class _DonationManagerAssignmentDialogState
    extends State<_DonationManagerAssignmentDialog> {
  final _query = TextEditingController();
  List<Map<String, dynamic>> _results = [];
  bool _searching = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final rows = await widget.client.rpc(
        'my_sadhna_list_donation_manager_candidates',
        params: {'p_query': query.isEmpty ? null : query},
      );
      setState(() {
        _results = rows is List
            ? rows
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
            : [];
        _searching = false;
        if (_results.isEmpty)
          _error = 'No verified active login accounts match this search.';
      });
    } catch (error) {
      setState(() {
        _searching = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.currentManager;
    return AlertDialog(
      title: const Text('Appoint Donation Manager'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (current != null)
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: Text(
                  (current['full_name'] ?? 'Current manager').toString(),
                ),
                subtitle: Text((current['devotee_code'] ?? '').toString()),
              ),
            TextField(
              controller: _query,
              decoration: const InputDecoration(
                labelText: 'Search devotee name or code',
              ),
              onSubmitted: (_) => _search(),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: _searching ? null : _search,
                icon: const Icon(Icons.search),
                label: const Text('Search verified accounts'),
              ),
            ),
            if (_searching) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.red)),
            SizedBox(
              height: 220,
              child: ListView.builder(
                itemCount: _results.length,
                itemBuilder: (_, index) {
                  final row = _results[index];
                  return ListTile(
                    dense: true,
                    title: Text((row['full_name'] ?? '').toString()),
                    subtitle: Text(
                      '${row['devotee_code'] ?? ''} · ${row['email'] ?? ''}',
                    ),
                    onTap: () => Navigator.pop(
                      context,
                      _ManagerSelection(
                        devoteeId: row['devotee_id'].toString(),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (current != null)
          TextButton.icon(
            onPressed: () =>
                Navigator.pop(context, const _ManagerSelection(remove: true)),
            icon: const Icon(Icons.person_remove_alt_1_outlined),
            label: const Text('Remove manager'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
