import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AchievementStudioScreen extends StatefulWidget {
  final SupabaseClient client;
  const AchievementStudioScreen({super.key, required this.client});

  @override
  State<AchievementStudioScreen> createState() =>
      _AchievementStudioScreenState();
}

class _AchievementStudioScreenState extends State<AchievementStudioScreen> {
  late Future<_AchievementStudioData> _dataFuture;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _dataFuture = _load();
  }

  Future<_AchievementStudioData> _load() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    final isSuperAdmin =
        (await widget.client.rpc('my_sadhna_is_super_admin')) == true;
    if (widget.client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Signed-in account changed.');
    }
    if (!isSuperAdmin) {
      throw StateError('Super Admin access is required.');
    }
    final results = await Future.wait<dynamic>([
      widget.client
          .from('my_sadhna_achievement_definitions')
          .select(
            'id,code,title,description,icon,award_type,metric_code,threshold,is_active,display_order,created_at,updated_at',
          )
          .order('display_order')
          .order('title'),
      widget.client
          .from('my_sadhna_achievement_awards')
          .select(
            'id,achievement_id,devotee_id,award_type,status,awarded_at,event_reference,notes,revoked_at,revoke_reason',
          )
          .order('awarded_at', ascending: false)
          .limit(300),
      widget.client
          .from('devotees')
          .select('id,full_name,devotee_code,is_active,is_approved')
          .order('full_name')
          .limit(2000),
      widget.client.rpc(
        'my_sadhna_admin_list_achievement_audit',
        params: {'p_limit': 100},
      ),
    ]);
    if (widget.client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Signed-in account changed.');
    }
    final definitions = (results[0] as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final awards = (results[1] as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final allDevotees = (results[2] as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final audit = (results[3] as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final eligibleDevotees = allDevotees
        .where((d) => d['is_active'] == true && d['is_approved'] == true)
        .toList();
    return _AchievementStudioData(
      definitions: definitions,
      awards: awards,
      devotees: eligibleDevotees,
      allDevotees: allDevotees,
      audit: audit,
    );
  }

  void _refresh() {
    setState(() => _dataFuture = _load());
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Action failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDefinition([Map<String, dynamic>? definition]) async {
    final code = TextEditingController(
      text: definition?['code']?.toString() ?? '',
    );
    final title = TextEditingController(
      text: definition?['title']?.toString() ?? '',
    );
    final description = TextEditingController(
      text: definition?['description']?.toString() ?? '',
    );
    final icon = TextEditingController(
      text: definition?['icon']?.toString() ?? '🏆',
    );
    final threshold = TextEditingController(
      text: definition?['threshold']?.toString() ?? '7',
    );
    var awardType = definition?['award_type']?.toString() ?? 'automatic';
    var metric =
        definition?['metric_code']?.toString() ?? 'consecutive_sadhana_days';
    var active = definition?['is_active'] as bool? ?? true;
    var order = definition?['display_order'] as int? ?? 0;
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            definition == null ? 'Create achievement' : 'Edit achievement',
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: code,
                      enabled: definition == null,
                      decoration: const InputDecoration(
                        labelText: 'Unique code',
                      ),
                      validator: (v) =>
                          (v == null ||
                              !RegExp(r'^[a-z0-9_]+$').hasMatch(v.trim()))
                          ? 'Use lowercase letters, numbers and underscores'
                          : null,
                    ),
                    TextFormField(
                      controller: title,
                      decoration: const InputDecoration(labelText: 'Title'),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Required' : null,
                    ),
                    TextFormField(
                      controller: description,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                      ),
                      maxLines: 2,
                    ),
                    TextFormField(
                      controller: icon,
                      decoration: const InputDecoration(
                        labelText: 'Icon / emoji',
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      value: awardType,
                      decoration: const InputDecoration(
                        labelText: 'Award type',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'automatic',
                          child: Text('Automatic'),
                        ),
                        DropdownMenuItem(
                          value: 'manual',
                          child: Text('Manual'),
                        ),
                        DropdownMenuItem(value: 'event', child: Text('Event')),
                      ],
                      onChanged:
                          definition == null ||
                              (definition['award_type'] == null)
                          ? (v) => setDialogState(
                              () => awardType = v ?? 'automatic',
                            )
                          : null,
                    ),
                    if (awardType == 'automatic') ...[
                      DropdownButtonFormField<String>(
                        value: metric,
                        decoration: const InputDecoration(labelText: 'Metric'),
                        items: const [
                          DropdownMenuItem(
                            value: 'consecutive_sadhana_days',
                            child: Text('Consecutive Sadhana days'),
                          ),
                          DropdownMenuItem(
                            value: 'lifetime_chanting_rounds',
                            child: Text('Lifetime chanting rounds'),
                          ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => metric = v ?? metric),
                      ),
                      TextFormField(
                        controller: threshold,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Threshold',
                        ),
                        validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0
                            ? 'Enter a positive whole number'
                            : null,
                      ),
                    ],
                    TextFormField(
                      initialValue: order.toString(),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Display order',
                      ),
                      validator: (v) => int.tryParse((v ?? '').trim()) == null
                          ? 'Enter a whole number'
                          : null,
                      onChanged: (v) {
                        final parsed = int.tryParse(v.trim());
                        if (parsed != null) order = parsed;
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Active and visible'),
                      value: active,
                      onChanged: (v) => setDialogState(() => active = v),
                    ),
                    if (definition != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Award type cannot be changed after awards have been issued.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                  ],
                ),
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
                if (formKey.currentState?.validate() ?? false)
                  Navigator.pop(dialogContext, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _run(() async {
        await widget.client.rpc(
          'my_sadhna_admin_save_achievement',
          params: {
            'p_id': definition?['id'],
            'p_code': code.text.trim(),
            'p_title': title.text.trim(),
            'p_description': description.text.trim(),
            'p_icon': icon.text.trim().isEmpty ? '🏆' : icon.text.trim(),
            'p_award_type': awardType,
            'p_metric_code': awardType == 'automatic' ? metric : null,
            'p_threshold': awardType == 'automatic'
                ? int.parse(threshold.text.trim())
                : null,
            'p_is_active': active,
            'p_display_order': order,
          },
        );
      });
    }
    code.dispose();
    title.dispose();
    description.dispose();
    icon.dispose();
    threshold.dispose();
  }

  Future<void> _award(
    Map<String, dynamic> definition,
    List<Map<String, dynamic>> devotees,
  ) async {
    if (devotees.isEmpty) return;
    String? selectedDevoteeId = devotees.first['id'].toString();
    final searchController = TextEditingController();
    final eventReference = TextEditingController();
    final notes = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final query = searchController.text.trim().toLowerCase();
          final filteredDevotees = query.isEmpty
              ? devotees
              : devotees.where((d) {
                  final name = d['full_name']?.toString().toLowerCase() ?? '';
                  final code =
                      d['devotee_code']?.toString().toLowerCase() ?? '';
                  return name.contains(query) || code.contains(query);
                }).toList();
          if (selectedDevoteeId != null &&
              !filteredDevotees.any(
                (d) => d['id'].toString() == selectedDevoteeId,
              )) {
            selectedDevoteeId = filteredDevotees.isEmpty
                ? null
                : filteredDevotees.first['id'].toString();
          }
          return AlertDialog(
            title: Text('Award ${definition['title']}'),
            content: SizedBox(
              width: 440,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: searchController,
                      decoration: const InputDecoration(
                        labelText: 'Search devotee name or code',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      key: ValueKey<String>(
                        'award-dev-${selectedDevoteeId ?? ''}-${filteredDevotees.length}',
                      ),
                      initialValue: selectedDevoteeId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Approved active devotee',
                      ),
                      items: filteredDevotees.map((d) {
                        final id = d['id'].toString();
                        final code = d['devotee_code']?.toString();
                        final label =
                            '${d['full_name'] ?? 'Unnamed'}${code == null || code.isEmpty ? '' : ' • $code'}';
                        return DropdownMenuItem(
                          value: id,
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (id) =>
                          setDialogState(() => selectedDevoteeId = id),
                      validator: (v) =>
                          v == null || v.isEmpty ? 'Select a devotee' : null,
                    ),
                    if (definition['award_type'] == 'event')
                      TextFormField(
                        controller: eventReference,
                        decoration: const InputDecoration(
                          labelText: 'Event reference (required)',
                        ),
                        validator: (v) => v == null || v.trim().isEmpty
                            ? 'Required for event awards'
                            : null,
                      ),
                    TextFormField(
                      controller: notes,
                      decoration: const InputDecoration(
                        labelText: 'Notes (optional)',
                      ),
                      maxLines: 2,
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
                  if (formKey.currentState?.validate() ?? false)
                    Navigator.pop(dialogContext, true);
                },
                child: const Text('Award'),
              ),
            ],
          );
        },
      ),
    );
    searchController.dispose();
    if (saved == true) {
      await _run(() async {
        await widget.client.rpc(
          'my_sadhna_admin_award_achievement',
          params: {
            'p_achievement_id': definition['id'],
            'p_target_devotee_id':
                selectedDevoteeId ?? devotees.first['id'].toString(),
            'p_event_reference': definition['award_type'] == 'event'
                ? eventReference.text.trim()
                : null,
            'p_notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
          },
        );
      });
    }
    eventReference.dispose();
    notes.dispose();
  }

  Future<void> _revoke(Map<String, dynamic> award) async {
    final reason = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Revoke achievement award'),
        content: TextField(
          controller: reason,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Reason (required)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, reason.text.trim().isNotEmpty),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _run(() async {
        await widget.client.rpc(
          'my_sadhna_admin_revoke_achievement',
          params: {'p_award_id': award['id'], 'p_reason': reason.text.trim()},
        );
      });
    }
    reason.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Achievement Studio'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _editDefinition(),
        icon: const Icon(Icons.add),
        label: const Text('New achievement'),
      ),
      body: FutureBuilder<_AchievementStudioData>(
        future: _dataFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting)
            return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError)
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load Achievement Studio: ${snapshot.error}',
                ),
              ),
            );
          final data = snapshot.data!;
          final definitionsById = {
            for (final d in data.definitions) d['id'].toString(): d,
          };
          final devoteesById = {
            for (final d in data.allDevotees) d['id'].toString(): d,
          };
          return AbsorbPointer(
            absorbing: _busy,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                if (_busy) const LinearProgressIndicator(),
                Text(
                  'Definitions (${data.definitions.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                for (final d in data.definitions)
                  Card(
                    child: ListTile(
                      leading: Text(
                        d['icon']?.toString() ?? '🏆',
                        style: const TextStyle(fontSize: 26),
                      ),
                      title: Text(d['title']?.toString() ?? ''),
                      subtitle: Text(
                        '${d['code']} • ${d['award_type']} • ${d['is_active'] == true ? 'Active' : 'Inactive'}${d['award_type'] == 'automatic' ? ' • ${d['metric_code']} ≥ ${d['threshold']}' : ''}\n${d['description'] ?? ''}',
                      ),
                      isThreeLine: true,
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'edit') _editDefinition(d);
                          if (v == 'award' && d['award_type'] != 'automatic')
                            _award(d, data.devotees);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit'),
                          ),
                          if (d['is_active'] == true &&
                              d['award_type'] != 'automatic')
                            const PopupMenuItem(
                              value: 'award',
                              child: Text('Award to devotee'),
                            ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 18),
                Text(
                  'Award history (latest 300)',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (data.awards.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No awards have been issued yet.'),
                    ),
                  ),
                for (final a in data.awards)
                  Builder(
                    builder: (context) {
                      final d =
                          definitionsById[a['achievement_id']?.toString()];
                      final devotee = devoteesById[a['devotee_id']?.toString()];
                      final status = a['status']?.toString() ?? '';
                      final automatic = a['award_type'] == 'automatic';
                      return Card(
                        child: ListTile(
                          leading: Text(
                            d?['icon']?.toString() ?? '🏆',
                            style: const TextStyle(fontSize: 24),
                          ),
                          title: Text(
                            '${d?['title'] ?? 'Achievement'} • ${devotee?['full_name'] ?? 'Devotee record'}',
                          ),
                          subtitle: Text(
                            '${a['award_type']} • $status • ${a['awarded_at'] == null ? '' : DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.parse(a['awarded_at'].toString()).toLocal())}${a['event_reference'] == null ? '' : '\n${a['event_reference']}'}${a['revoke_reason'] == null ? '' : '\nRevocation: ${a['revoke_reason']}'}',
                          ),
                          isThreeLine: true,
                          trailing: status == 'active' && !automatic
                              ? IconButton(
                                  tooltip: 'Revoke',
                                  icon: const Icon(
                                    Icons.block,
                                    color: Colors.red,
                                  ),
                                  onPressed: () => _revoke(a),
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 18),
                Text(
                  'Audit history (latest 100)',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (data.audit.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No audit events recorded yet.'),
                    ),
                  ),
                for (final event in data.audit)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(
                        (event['action'] ?? 'achievement event')
                            .toString()
                            .replaceAll('_', ' '),
                      ),
                      subtitle: Text(
                        '${event['created_at'] == null ? '' : DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.parse(event['created_at'].toString()).toLocal())}\n${event['details'] ?? ''}',
                      ),
                      isThreeLine: true,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AchievementStudioData {
  final List<Map<String, dynamic>> definitions;
  final List<Map<String, dynamic>> awards;
  final List<Map<String, dynamic>> devotees;
  final List<Map<String, dynamic>> allDevotees;
  final List<Map<String, dynamic>> audit;
  const _AchievementStudioData({
    required this.definitions,
    required this.awards,
    required this.devotees,
    required this.allDevotees,
    required this.audit,
  });
}
