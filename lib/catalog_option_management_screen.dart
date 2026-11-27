import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CatalogOptionManagementScreen extends StatefulWidget {
  final SupabaseClient client;
  final String userRole;
  const CatalogOptionManagementScreen({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  State<CatalogOptionManagementScreen> createState() =>
      _CatalogOptionManagementScreenState();
}

class _CatalogOptionManagementScreenState
    extends State<CatalogOptionManagementScreen> {
  bool _loading = true;
  String? _error;
  String? _selectedSet;
  List<Map<String, dynamic>> _sets = [];
  List<Map<String, dynamic>> _values = [];
  final TextEditingController _newValue = TextEditingController();
  final TextEditingController _scopeKey = TextEditingController();
  bool _saving = false;
  bool _verifiedSuperAdmin = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newValue.dispose();
    _scopeKey.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(dynamic value) {
    if (value is! List) return [];
    return value
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> _load() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final isSuperAdmin =
          (await widget.client.rpc('my_sadhna_is_super_admin')) == true;
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      if (!isSuperAdmin) {
        setState(() {
          _verifiedSuperAdmin = false;
          _loading = false;
        });
        return;
      }
      final sets = _rows(
        await widget.client
            .from('option_sets')
            .select(
              'option_set_key,display_name,description,allow_user_additions,is_active',
            )
            .order('display_name'),
      );
      final chosen =
          _selectedSet != null &&
              sets.any((s) => s['option_set_key'] == _selectedSet)
          ? _selectedSet
          : (sets.isEmpty ? null : sets.first['option_set_key'].toString());
      final values = chosen == null
          ? <Map<String, dynamic>>[]
          : _rows(
              await widget.client
                  .from('option_values')
                  .select(
                    'id,option_set_key,scope_key,label,source,is_active,is_system,created_at',
                  )
                  .eq('option_set_key', chosen)
                  .order('is_active', ascending: false)
                  .order('label'),
            );
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() {
        _verifiedSuperAdmin = true;
        _sets = sets;
        _selectedSet = chosen;
        _values = values;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _selectSet(String? value) async {
    if (value == null) return;
    setState(() {
      _selectedSet = value;
      _loading = true;
    });
    try {
      final values = _rows(
        await widget.client
            .from('option_values')
            .select(
              'id,option_set_key,scope_key,label,source,is_active,is_system,created_at',
            )
            .eq('option_set_key', value)
            .order('is_active', ascending: false)
            .order('label'),
      );
      if (!mounted) return;
      setState(() {
        _values = values;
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

  Future<void> _add() async {
    final label = _newValue.text.trim();
    if (label.isEmpty || _selectedSet == null) return;
    if (_selectedSet == 'city' && _scopeKey.text.trim().isEmpty) {
      _toast('Enter the parent State for this city.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.client.rpc(
        'my_sadhna_add_catalog_option',
        params: {
          'p_option_set_key': _selectedSet,
          'p_label': label,
          'p_scope_key': _selectedSet == 'city' ? _scopeKey.text.trim() : '',
        },
      );
      _newValue.clear();
      if (_selectedSet == 'city') _scopeKey.clear();
      await _load();
      _toast('Option added. It is now available to everyone in this field.');
    } catch (error) {
      _toast('Could not add option: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(Map<String, dynamic> row) async {
    final controller = TextEditingController(
      text: row['label']?.toString() ?? '',
    );
    final active = row['is_active'] == true;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit catalogue option'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 140,
          decoration: const InputDecoration(labelText: 'Option name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'label': controller.text.trim(),
              'active': active,
            }),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    await _apply(row, result['label'] as String, result['active'] as bool);
  }

  Future<void> _toggle(Map<String, dynamic> row) async {
    final isActive = row['is_active'] == true;
    await _apply(row, row['label'].toString(), !isActive);
  }

  Future<void> _apply(
    Map<String, dynamic> row,
    String label,
    bool active,
  ) async {
    setState(() => _saving = true);
    try {
      await widget.client.rpc(
        'my_sadhna_admin_set_catalog_option',
        params: {
          'p_option_value_id': row['id'],
          'p_label': label,
          'p_is_active': active,
        },
      );
      await _load();
      _toast(
        active ? 'Option updated/restored.' : 'Option removed from future selections. Existing history is preserved.',
      );
    } catch (error) {
      _toast('Could not update option: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && !_verifiedSuperAdmin && _error == null)
      return Scaffold(
        appBar: AppBar(title: const Text('Option Catalogues')),
        body: const Center(child: Text('Super Admin access is required.')),
      );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Global Option Catalogues'),
        actions: [
          IconButton(
            onPressed: _loading || _saving ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Every value added through “Other” becomes a shared option immediately. Retiring an option hides it from future selection but preserves historical Sadhana and reports.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _selectedSet,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Field / option group',
                    border: OutlineInputBorder(),
                  ),
                  items: _sets
                      .map(
                        (s) => DropdownMenuItem<String>(
                          value: s['option_set_key'].toString(),
                          child: Text(s['display_name'].toString()),
                        ),
                      )
                      .toList(),
                  onChanged: _saving ? null : _selectSet,
                ),
                if (_selectedSet == 'city') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _scopeKey,
                    decoration: const InputDecoration(
                      labelText: 'Parent state',
                      hintText: 'Example: Rajasthan',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _newValue,
                        maxLength: 140,
                        decoration: const InputDecoration(
                          labelText: 'Add a new global option',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _saving ? null : _add,
                      tooltip: 'Add option',
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${_values.length} options',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                ..._values.map((row) {
                  final active = row['is_active'] == true;
                  return Card(
                    child: ListTile(
                      leading: Icon(
                        active
                            ? Icons.check_circle_outline
                            : Icons.remove_circle_outline,
                        color: active ? Colors.green : Colors.grey,
                      ),
                      title: Text(
                        row['label'].toString(),
                        style: TextStyle(
                          decoration: active
                              ? null
                              : TextDecoration.lineThrough,
                          color: active ? null : Colors.grey,
                        ),
                      ),
                      subtitle: Text(
                        [
                          if ((row['scope_key']?.toString() ?? '').isNotEmpty)
                            'Scope: ${row['scope_key']}',
                          '${row['source'] ?? 'option'}${row['is_system'] == true ? ' • system option' : ''}',
                        ].join(' • '),
                      ),
                      trailing: Wrap(
                        spacing: 0,
                        children: [
                          IconButton(
                            tooltip: 'Rename',
                            onPressed: _saving ? null : () => _edit(row),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          IconButton(
                            tooltip: active
                                ? 'Remove from future selection'
                                : 'Restore',
                            onPressed: _saving ? null : () => _toggle(row),
                            icon: Icon(
                              active
                                  ? Icons.visibility_off_outlined
                                  : Icons.restore,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
    );
  }
}
