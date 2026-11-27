import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Super Admin workspace for the independent Diksha Guru directory.
/// All mutations go through audited, admin-only database RPCs.
class DikshaGuruAdminScreen extends StatefulWidget {
  final SupabaseClient client;

  const DikshaGuruAdminScreen({super.key, required this.client});

  @override
  State<DikshaGuruAdminScreen> createState() => _DikshaGuruAdminScreenState();
}

class _DikshaGuruAdminScreenState extends State<DikshaGuruAdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final TextEditingController _searchController = TextEditingController();
  bool _loadingGurus = true;
  bool _loadingDevotees = false;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _gurus = [];
  List<Map<String, dynamic>> _devotees = [];
  int _devoteeOffset = 0;
  int _devoteeTotalCount = 0;
  bool _hasMoreDevotees = true;
  String _devoteeSearch = '';
  Timer? _searchDebounce;
  int _searchRequest = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _loadGurus();
    _loadDevotees(reset: true);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadGurus() async {
    if (mounted) {
      setState(() {
        _loadingGurus = true;
        _error = null;
      });
    }
    try {
      final rows = await widget.client
          .from('diksha_gurus')
          .select('id,full_name,display_suffix,is_active,display_order')
          .order('display_order')
          .order('full_name');
      if (!mounted) return;
      setState(() {
        _gurus = (rows as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        _loadingGurus = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingGurus = false;
        _error = 'Could not load the Diksha Guru directory: $error';
      });
    }
  }

  Future<void> _loadDevotees({bool reset = false}) async {
    if (!reset && (_loadingDevotees || !_hasMoreDevotees)) return;

    final request = reset ? ++_searchRequest : _searchRequest;
    final start = reset ? 0 : _devoteeOffset;

    setState(() {
      _loadingDevotees = true;
      if (reset) {
        _devoteeOffset = 0;
        _devoteeTotalCount = 0;
        _hasMoreDevotees = true;
        _devotees = [];
        _error = null;
      }
    });

    try {
      final result = await widget.client.rpc(
        'my_sadhna_admin_search_guru_devotees',
        params: {
          'p_search': _devoteeSearch.trim(),
          'p_limit': 50,
          'p_offset': start,
        },
      );

      final batch = (result as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

      if (!mounted || request != _searchRequest) return;

      final total = batch.isEmpty
          ? (reset ? 0 : _devoteeTotalCount)
          : int.tryParse(batch.first['total_count'].toString()) ?? 0;

      setState(() {
        if (reset) {
          _devotees = batch;
        } else {
          _devotees.addAll(batch);
        }
        _devoteeOffset = start + batch.length;
        _devoteeTotalCount = total;
        _hasMoreDevotees = batch.isNotEmpty && _devoteeOffset < total;
        _loadingDevotees = false;
      });
    } catch (error) {
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _loadingDevotees = false;
        _error = 'Could not search devotee assignments: $error';
      });
    }
  }

  void _onDevoteeSearchChanged(String value) {
    setState(() => _devoteeSearch = value);
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      _loadDevotees(reset: true);
    });
  }

  Future<void> _editGuru([Map<String, dynamic>? guru]) async {
    final name = TextEditingController(
      text: guru?['full_name']?.toString() ?? '',
    );
    final suffix = TextEditingController(
      text: guru?['display_suffix']?.toString() ?? '',
    );
    final order = TextEditingController(
      text: (guru?['display_order'] ?? 100).toString(),
    );
    var active = guru?['is_active'] != false;
    bool? saved;
    saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(guru == null ? 'Add Diksha Guru' : 'Edit Diksha Guru'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Guru full name',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: suffix,
                  decoration: const InputDecoration(
                    labelText: 'Diksha Guru suffix',
                    helperText:
                        'Displayed beside devotee names on the leaderboard.',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: order,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Display order'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active for new assignments'),
                  subtitle: const Text(
                    'Deactivation preserves existing historical assignments.',
                  ),
                  value: active,
                  onChanged: (value) => setDialogState(() => active = value),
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
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) {
      name.dispose();
      suffix.dispose();
      order.dispose();
      return;
    }
    final guruName = name.text.trim();
    final guruSuffix = suffix.text.trim();
    final parsedOrder = int.tryParse(order.text.trim());
    name.dispose();
    suffix.dispose();
    order.dispose();
    if (guruName.isEmpty ||
        guruSuffix.isEmpty ||
        parsedOrder == null ||
        parsedOrder < 0) {
      _showMessage('Enter a Guru name, suffix and valid display order.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.client.rpc(
        'my_sadhna_admin_save_diksha_guru',
        params: {
          'p_id': guru?['id'],
          'p_full_name': guruName,
          'p_display_suffix': guruSuffix,
          'p_is_active': active,
          'p_display_order': parsedOrder,
        },
      );
      await _loadGurus();
      _showMessage('Diksha Guru directory updated.');
    } catch (error) {
      _showMessage('Could not save Diksha Guru: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _assignGuru(Map<String, dynamic> devotee, String? guruId) async {
    setState(() => _saving = true);
    try {
      await widget.client.rpc(
        'my_sadhna_admin_assign_diksha_guru',
        params: {
          'p_target_devotee_id': devotee['id'],
          'p_diksha_guru_id': guruId,
        },
      );
      if (!mounted) return;
      setState(() {
        final index = _devotees.indexWhere((row) => row['id'] == devotee['id']);
        if (index >= 0) {
          _devotees[index] = {..._devotees[index], 'diksha_guru_id': guruId};
        }
      });
      _showMessage('Diksha Guru assignment updated.');
    } catch (error) {
      _showMessage('Could not update assignment: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _guruLabel(String? id) {
    if (id == null || id.isEmpty) return 'Not assigned';
    for (final guru in _gurus) {
      if (guru['id']?.toString() == id) {
        final state = guru['is_active'] == true
            ? ''
            : ' • Inactive (historical)';
        return '${guru['full_name']} (${guru['display_suffix']})$state';
      }
    }
    return 'Assigned Guru unavailable';
  }

  @override
  Widget build(BuildContext context) {
    final activeGurus = _gurus
        .where((guru) => guru['is_active'] == true)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Diksha Guru Management'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Guru Directory'),
            Tab(text: 'Devotee Assignments'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _saving
                ? null
                : () {
                    _loadGurus();
                    _loadDevotees(reset: true);
                  },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabs,
        builder: (context, _) => _tabs.index == 0
            ? FloatingActionButton.extended(
                onPressed: _saving ? null : () => _editGuru(),
                icon: const Icon(Icons.add),
                label: const Text('Add Guru'),
              )
            : const SizedBox.shrink(),
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() => _error = null);
                    _loadGurus();
                    _loadDevotees(reset: true);
                  },
                  child: const Text('Retry'),
                ),
              ],
            ),
          if (_saving) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [_buildDirectory(), _buildAssignments(activeGurus)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectory() {
    if (_loadingGurus) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_gurus.isEmpty) {
      return const Center(child: Text('No Diksha Gurus added yet.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      itemCount: _gurus.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final guru = _gurus[index];
        final suffix = guru['display_suffix']?.toString() ?? '';
        final active = guru['is_active'] == true;
        return ListTile(
          leading: CircleAvatar(
            child: Text(suffix.isEmpty ? 'G' : suffix.substring(0, 1)),
          ),
          title: Text(guru['full_name']?.toString() ?? 'Unnamed Guru'),
          subtitle: Text(
            '$suffix • Order ${guru['display_order']}${active ? '' : ' • Inactive'}',
          ),
          trailing: IconButton(
            tooltip: 'Edit Guru',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _saving ? null : () => _editGuru(guru),
          ),
        );
      },
    );
  }

  Widget _buildAssignments(List<Map<String, dynamic>> activeGurus) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Search devotee name or code',
              border: OutlineInputBorder(),
            ),
            onChanged: _onDevoteeSearchChanged,
          ),
        ),
        if (!_loadingDevotees && _devoteeTotalCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Showing ${_devotees.length} of $_devoteeTotalCount matching devotees',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        Expanded(
          child: _devotees.isEmpty && _loadingDevotees
              ? const Center(child: CircularProgressIndicator())
              : _devotees.isEmpty
              ? Center(
                  child: Text(
                    _devoteeSearch.trim().isEmpty
                        ? 'No active approved devotees found.'
                        : 'No matching active devotees found.',
                  ),
                )
              : ListView.builder(
                  itemCount: _devotees.length + (_hasMoreDevotees ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= _devotees.length) {
                      return Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: OutlinedButton(
                            onPressed: _loadingDevotees
                                ? null
                                : () => _loadDevotees(),
                            child: Text(
                              _loadingDevotees
                                  ? 'Loading…'
                                  : 'Load more devotees',
                            ),
                          ),
                        ),
                      );
                    }
                    final devotee = _devotees[index];
                    final current = devotee['diksha_guru_id']?.toString();
                    Map<String, dynamic>? currentGuru;
                    for (final guru in _gurus) {
                      if (guru['id']?.toString() == current) {
                        currentGuru = guru;
                        break;
                      }
                    }
                    final currentIsActive = currentGuru?['is_active'] == true;
                    final menuGurus = <Map<String, dynamic>>[
                      ...activeGurus,
                      if (current != null &&
                          current.isNotEmpty &&
                          !currentIsActive)
                        currentGuru ??
                            <String, dynamic>{
                              'id': current,
                              'full_name': 'Assigned Guru',
                              'display_suffix': '',
                              'is_active': false,
                            },
                    ];
                    return ListTile(
                      title: Text(
                        devotee['full_name']?.toString() ?? 'Devotee',
                      ),
                      subtitle: Text(
                        '${devotee['devotee_code'] ?? ''} • ${_guruLabel(current)}',
                      ),
                      trailing: SizedBox(
                        width: 205,
                        child: DropdownButtonFormField<String?>(
                          key: ValueKey<String>(
                            'guru-${devotee['id']}-${current ?? ''}',
                          ),
                          initialValue: current,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('Not assigned'),
                            ),
                            ...menuGurus.map((guru) {
                              final active = guru['is_active'] == true;
                              return DropdownMenuItem<String?>(
                                value: guru['id'].toString(),
                                enabled: active,
                                child: Text(
                                  '${guru['full_name']} (${guru['display_suffix']})${active ? '' : ' • Inactive'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }),
                          ],
                          onChanged: _saving
                              ? null
                              : (value) => _assignGuru(devotee, value),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
