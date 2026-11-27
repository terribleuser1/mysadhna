import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// District-authorised assignment of a second counsellor or mentor.
/// Primary automatic preacher_id assignment is intentionally untouched.
class AdditionalGuidanceScreen extends StatefulWidget {
  final SupabaseClient client;
  const AdditionalGuidanceScreen({super.key, required this.client});
  @override
  State<AdditionalGuidanceScreen> createState() =>
      _AdditionalGuidanceScreenState();
}

class _AdditionalGuidanceScreenState extends State<AdditionalGuidanceScreen> {
  bool _loading = true, _saving = false;
  String? _error, _devoteeId, _guideAssignmentId;
  String _kind = 'additional_mentor';
  List<Map<String, dynamic>> _devotees = [], _guides = [], _assignments = [];
  final _notes = TextEditingController();
  List<Map<String, dynamic>> _rows(dynamic v) => v is List
      ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final allowed = await widget.client.rpc(
        'my_sadhna_can_manage_additional_guidance',
      );
      if (allowed != true)
        throw Exception(
          'This facility is restricted to District Counsellors and Super Admin.',
        );
      final devotees = await widget.client.rpc(
        'my_sadhna_list_manageable_devotees',
      );
      if (!mounted) return;
      setState(() {
        _devotees = _rows(devotees);
        if (_devoteeId == null ||
            !_devotees.any((e) => e['id'].toString() == _devoteeId)) {
          _devoteeId = _devotees.isEmpty
              ? null
              : _devotees.first['id'].toString();
        }
      });
      await _loadSelected();
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
        });
    } finally {
      if (mounted)
        setState(() {
          _loading = false;
        });
    }
  }

  Future<void> _loadSelected() async {
    final id = _devoteeId;
    if (id == null) {
      setState(() {
        _guides = [];
        _assignments = [];
      });
      return;
    }
    final results = await Future.wait<dynamic>([
      widget.client.rpc(
        'my_sadhna_list_additional_guidance_candidates',
        params: {'p_devotee_id': id},
      ),
      widget.client.rpc(
        'my_sadhna_list_devotee_additional_guidance',
        params: {'p_devotee_id': id},
      ),
    ]);
    if (!mounted) return;
    setState(() {
      _guides = _rows(results[0])
          .where(
            (e) =>
                e['guide_role'] ==
                (_kind == 'additional_counsellor' ? 'counsellor' : 'mentor'),
          )
          .toList();
      _assignments = _rows(results[1]);
      _guideAssignmentId = _guides.isEmpty
          ? null
          : _guides.first['role_assignment_id'].toString();
    });
  }

  Future<void> _save() async {
    if (_devoteeId == null || _guideAssignmentId == null) return;
    setState(() => _saving = true);
    try {
      await widget.client.rpc(
        'my_sadhna_assign_additional_guidance',
        params: {
          'p_devotee_id': _devoteeId,
          'p_guide_role_assignment_id': _guideAssignmentId,
          'p_relationship_type': _kind,
          'p_notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        },
      );
      _notes.clear();
      await _loadSelected();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Additional guidance assigned.')),
        );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _end(String id) async {
    try {
      await widget.client.rpc(
        'my_sadhna_end_additional_guidance',
        params: {'p_assignment_id': id},
      );
      await _loadSelected();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null)
      return Scaffold(
        appBar: AppBar(title: const Text('Additional Guidance')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(_error!, textAlign: TextAlign.center),
          ),
        ),
      );
    final selected = _devotees.where((e) => e['id'].toString() == _devoteeId);
    final name = selected.isEmpty
        ? null
        : (selected.first['full_name']?.toString() ?? 'Devotee');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Additional Guidance'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Primary automatic counsellor assignment remains unchanged. This section adds a separate mentor or additional counsellor relationship.',
              ),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _devoteeId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Devotee'),
            items: _devotees
                .map(
                  (e) => DropdownMenuItem(
                    value: e['id'].toString(),
                    child: Text(
                      e['full_name']?.toString() ?? 'Devotee',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) async {
              setState(() => _devoteeId = v);
              await _loadSelected();
            },
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'additional_mentor', label: Text('Mentor')),
              ButtonSegment(
                value: 'additional_counsellor',
                label: Text('Counsellor'),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (v) async {
              setState(() => _kind = v.first);
              await _loadSelected();
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey<String>(
              'guide-$_devoteeId-$_kind-$_guideAssignmentId',
            ),
            initialValue: _guideAssignmentId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _kind == 'additional_mentor'
                  ? 'Assign additional mentor'
                  : 'Assign additional counsellor',
            ),
            items: _guides
                .map(
                  (e) => DropdownMenuItem(
                    value: e['role_assignment_id'].toString(),
                    child: Text(
                      e['guide_name']?.toString() ?? 'Guide',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() => _guideAssignmentId = v),
          ),
          if (_guides.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No eligible active guide found in this district.'),
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _notes,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Notes (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed:
                _saving || _guideAssignmentId == null || _devoteeId == null
                ? null
                : _save,
            icon: const Icon(Icons.person_add_alt_1),
            label: Text(_saving ? 'Assigning…' : 'Assign guidance'),
          ),
          const SizedBox(height: 22),
          Text(
            'Guidance history${name == null ? '' : ' — $name'}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (_assignments.isEmpty)
            const Text('No additional guidance assignments yet.'),
          ..._assignments.map((e) {
            final storedActive = e['is_active'] == true;
            final active = e['effective_is_active'] == true;
            final roleUnavailable = storedActive && !active;
            final status = active
                ? 'Active'
                : roleUnavailable
                ? 'Inactive — guide role unavailable'
                : 'Ended: ${e['ended_on'] ?? '-'} · By: ${e['ended_by_name'] ?? '-'}';
            final closureTime = e['ended_at'] == null
                ? ''
                : ' · Time: ${e['ended_at']}';
            return Card(
              child: ListTile(
                leading: Icon(
                  active ? Icons.verified_user_outlined : Icons.history,
                ),
                title: Text(
                  '${e['guide_name'] ?? 'Guide'} · ${e['relationship_type'] == 'additional_mentor' ? 'Mentor' : 'Counsellor'}',
                ),
                subtitle: Text(
                  'Role: ${e['guide_role'] ?? '-'} · Assigned: ${e['assigned_on'] ?? '-'} · By: ${e['assigned_by_name'] ?? '-'} · $status$closureTime',
                ),
                trailing: storedActive
                    ? IconButton(
                        tooltip: roleUnavailable
                            ? 'Close inactive assignment'
                            : 'End assignment',
                        onPressed: () => _end(e['id'].toString()),
                        icon: const Icon(Icons.link_off),
                      )
                    : null,
              ),
            );
          }),
        ],
      ),
    );
  }
}
