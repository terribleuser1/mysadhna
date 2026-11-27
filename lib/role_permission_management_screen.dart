import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Super Admin-only role catalogue, permission template and assignment manager.
/// All mutations are performed by SQL SECURITY DEFINER RPCs that independently
/// verify my_sadhna_is_super_admin(); UI visibility is not an authorization boundary.
class RolePermissionManagementScreen extends StatefulWidget {
  final SupabaseClient client;

  const RolePermissionManagementScreen({super.key, required this.client});

  @override
  State<RolePermissionManagementScreen> createState() =>
      _RolePermissionManagementScreenState();
}

class _RolePermissionManagementScreenState
    extends State<RolePermissionManagementScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;

  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _permissions = [];
  List<Map<String, dynamic>> _rolePermissions = [];
  List<Map<String, dynamic>> _devotees = [];
  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _circles = [];
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _audit = [];

  /// Pagination state for the role assignments list.
  static const int _assignmentPageSize = 500;
  bool _assignmentsHasMore = false;
  bool _assignmentsLoadingMore = false;

  String? _selectedDevoteeId;
  String? _selectedRoleCode;
  String? _selectedGeoId;
  String? _selectedCircleId;
  String? _selectedSupervisorId;
  final TextEditingController _assignmentNotes = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _assignmentNotes.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final allowed = await widget.client.rpc('my_sadhna_is_super_admin');
      if (allowed != true) {
        throw Exception('Super Admin access is required.');
      }

      final roles = await widget.client
          .from('app_roles')
          .select(
            'role_code,display_name,role_kind,hierarchy_level,is_system_role,is_active',
          )
          .order('hierarchy_level', ascending: false);
      final permissions = await widget.client
          .from('app_permissions')
          .select('permission_code,display_name,description,is_sensitive')
          .order('display_name');
      final rolePermissions = await widget.client
          .from('app_role_permissions')
          .select('role_code,permission_code');
      final devotees = await widget.client
          .from('devotees')
          .select('id,full_name,devotee_code')
          .eq('is_active', true)
          .order('full_name')
          .limit(3000);
      final units = await widget.client
          .from('geographic_units')
          .select('id,name,unit_type,parent_id')
          .eq('is_active', true)
          .order('name')
          .limit(3000);
      final circles = await widget.client
          .from('preachers')
          .select('id,display_title,code_suffix')
          .eq('is_active', true)
          .order('display_title')
          .limit(1000);
      final assignments = await widget.client
          .from('devotee_role_assignments')
          .select(
            'id,devotee_id,role_code,supervisor_assignment_id,geography_unit_id,preacher_circle_id,is_active,starts_on,ends_on,created_at,notes',
          )
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(_assignmentPageSize);
      final audit = await widget.client
          .from('app_role_admin_audit')
          .select(
            'id,actor_user_id,action_code,role_code,target_devotee_id,target_assignment_id,details,created_at',
          )
          .order('created_at', ascending: false)
          .limit(300);

      if (!mounted) return;
      final parsedAssignments = _rows(assignments);
      setState(() {
        _roles = _rows(roles);
        _permissions = _rows(permissions);
        _rolePermissions = _rows(rolePermissions);
        _devotees = _rows(devotees);
        _units = _rows(units);
        _circles = _rows(circles);
        _assignments = parsedAssignments;
        _assignmentsHasMore = parsedAssignments.length >= _assignmentPageSize;
        _assignmentsLoadingMore = false;
        _audit = _rows(audit);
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

  /// Appends the next page of role assignments using stable deterministic
  /// ordering (`created_at` DESC, `id` DESC) and range pagination with ID
  /// deduplication.
  Future<void> _loadMoreAssignments() async {
    if (_assignmentsLoadingMore || !_assignmentsHasMore) return;
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (expectedUserId == null) return;
    if (!mounted) return;
    setState(() => _assignmentsLoadingMore = true);
    try {
      final start = _assignments.length;
      final more = await widget.client
          .from('devotee_role_assignments')
          .select(
            'id,devotee_id,role_code,supervisor_assignment_id,geography_unit_id,preacher_circle_id,is_active,starts_on,ends_on,created_at,notes',
          )
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(start, start + _assignmentPageSize - 1);
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      final parsedMore = _rows(more);
      setState(() {
        final existingIds = _assignments.map((r) => r['id']).toSet();
        _assignments = [
          ..._assignments,
          ...parsedMore.where((r) => !existingIds.contains(r['id'])),
        ];
        _assignmentsHasMore = parsedMore.length >= _assignmentPageSize;
        _assignmentsLoadingMore = false;
      });
    } catch (error) {
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() => _assignmentsLoadingMore = false);
      _toast('Could not load more assignments: $error');
    }
  }

  String _text(dynamic value, [String fallback = '—']) {
    final result = value?.toString().trim() ?? '';
    return result.isEmpty ? fallback : result;
  }

  Map<String, dynamic>? _role(String? code) {
    for (final row in _roles) {
      if (row['role_code']?.toString() == code) return row;
    }
    return null;
  }

  String _devoteeName(String? id) {
    for (final row in _devotees) {
      if (row['id']?.toString() == id) {
        final name = _text(row['full_name'], 'Unnamed devotee');
        final code = _text(row['devotee_code'], '');
        return code.isEmpty ? name : '$name · $code';
      }
    }
    return 'Unknown devotee';
  }

  String _unitName(String? id) {
    for (final row in _units) {
      if (row['id']?.toString() == id) return _text(row['name']);
    }
    return 'No geographic area';
  }

  String _circleName(String? id) {
    for (final row in _circles) {
      if (row['id']?.toString() == id) {
        return _text(
          row['display_title'],
          _text(row['code_suffix'], 'Preacher circle'),
        );
      }
    }
    return 'No preacher circle';
  }

  String _assignmentLabel(Map<String, dynamic> assignment) {
    final role = _role(assignment['role_code']?.toString());
    final roleName = _text(
      role?['display_name'],
      _text(assignment['role_code']),
    );
    final area = assignment['geography_unit_id'] == null
        ? ''
        : _unitName(assignment['geography_unit_id']?.toString());
    final circle = assignment['preacher_circle_id'] == null
        ? ''
        : _circleName(assignment['preacher_circle_id']?.toString());
    final scope = [area, circle].where((s) => s.isNotEmpty).join(' / ');
    return '${_devoteeName(assignment['devotee_id']?.toString())} — $roleName${scope.isEmpty ? '' : ' · $scope'}';
  }

  List<Map<String, dynamic>> get _assignableRoles => _roles.where((role) {
    final code = role['role_code']?.toString();
    return role['is_active'] == true &&
        role['role_kind'] != 'base' &&
        code != 'super_admin' &&
        code != 'devotee';
  }).toList();

  List<Map<String, dynamic>> get _eligibleSupervisors {
    final selectedRole = _role(_selectedRoleCode);
    final childLevel = (selectedRole?['hierarchy_level'] as num?)?.toInt() ?? 0;
    return _assignments.where((assignment) {
      if (assignment['is_active'] != true) return false;
      final parentRole = _role(assignment['role_code']?.toString());
      final parentLevel =
          (parentRole?['hierarchy_level'] as num?)?.toInt() ?? 0;
      return parentRole?['role_kind'] == 'hierarchical' &&
          parentLevel > childLevel;
    }).toList();
  }

  Future<void> _withSaving(Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Saved successfully.')));
      }
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _createRole() async {
    final codeController = TextEditingController();
    final nameController = TextEditingController();
    final levelController = TextEditingController(text: '400');
    String kind = 'hierarchical';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create custom role'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: codeController,
                    decoration: const InputDecoration(
                      labelText: 'Role code (e.g. area_coordinator)',
                      helperText: 'Lowercase letters, numbers and underscores.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: kind,
                    decoration: const InputDecoration(labelText: 'Role type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'hierarchical',
                        child: Text('Hierarchical — part of reporting tree'),
                      ),
                      DropdownMenuItem(
                        value: 'special',
                        child: Text('Special — independent responsibility'),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => kind = value ?? 'hierarchical'),
                  ),
                  if (kind == 'hierarchical') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: levelController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Hierarchy level (1–949)',
                        helperText:
                            'Higher numbers represent more senior roles.',
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    const Text('Special roles use hierarchy level 0.'),
                  ],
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final level = kind == 'special'
          ? 0
          : int.tryParse(levelController.text.trim());
      await _withSaving(() async {
        await widget.client.rpc(
          'my_sadhna_admin_create_role',
          params: {
            'p_role_code': codeController.text.trim().toLowerCase(),
            'p_display_name': nameController.text.trim(),
            'p_role_kind': kind,
            'p_hierarchy_level': level,
          },
        );
      });
    }
    codeController.dispose();
    nameController.dispose();
    levelController.dispose();
  }

  Future<void> _createPermission() async {
    final codeController = TextEditingController();
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    bool isSensitive = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add permission to catalogue'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: codeController,
                    textCapitalization: TextCapitalization.none,
                    decoration: const InputDecoration(
                      labelText: 'Permission code',
                      hintText: 'reports.export',
                      helperText: 'Use lowercase module.action notation.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descriptionController,
                    maxLines: 3,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isSensitive,
                    title: const Text('Sensitive permission'),
                    subtitle: const Text(
                      'Mark permissions that should be granted sparingly.',
                    ),
                    onChanged: (value) =>
                        setDialogState(() => isSensitive = value ?? true),
                  ),
                  const Text(
                    'Adding a permission only creates its catalogue definition. It does not grant access or implement feature authorization.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Create permission'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final code = codeController.text.trim().toLowerCase();
      final name = nameController.text.trim();
      if (!RegExp(r'^[a-z][a-z0-9_]{1,47}(\.[a-z][a-z0-9_]{1,47})+$')
          .hasMatch(code)) {
        _toast('Use lowercase module.action notation, such as reports.export.');
      } else if (name.isEmpty || name.length > 100) {
        _toast('Enter a display name between 1 and 100 characters.');
      } else {
        await _withSaving(() async {
          await widget.client.rpc(
            'my_sadhna_admin_create_permission',
            params: {
              'p_permission_code': code,
              'p_display_name': name,
              'p_description': descriptionController.text.trim().isEmpty
                  ? null
                  : descriptionController.text.trim(),
              'p_is_sensitive': isSensitive,
            },
          );
        });
      }
    }
    codeController.dispose();
    nameController.dispose();
    descriptionController.dispose();
  }

  Future<void> _setRoleActive(Map<String, dynamic> role, bool isActive) async {
    final code = role['role_code'].toString();
    if (code == 'super_admin' || code == 'devotee') return;
    final roleName = _text(role['display_name'], code);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isActive ? 'Activate this role?' : 'Deactivate this role?'),
        content: Text(
          isActive
              ? 'The $roleName role will be available for new assignments. Existing historical assignments will be retained.'
              : 'The $roleName role will immediately stop granting permission-based access. Its assignments and audit history will be retained. Users who rely only on this role may lose access to related features.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(isActive ? 'Activate role' : 'Deactivate role'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _withSaving(() async {
        await widget.client.rpc(
          'my_sadhna_admin_set_role_active',
          params: {'p_role_code': code, 'p_is_active': isActive},
        );
      });
    }
  }

  Future<void> _editRole(Map<String, dynamic> role) async {
    final nameController = TextEditingController(
      text: _text(role['display_name'], ''),
    );
    final levelController = TextEditingController(
      text: _text(role['hierarchy_level'], '0'),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Edit ${_text(role['display_name'])}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Display name'),
              ),
              if (role['role_kind'] == 'hierarchical') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: levelController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Hierarchy level (1–949)',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text('A role rank is locked after its first assignment.'),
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
    );
    if (confirmed == true) {
      await _withSaving(() async {
        await widget.client.rpc(
          'my_sadhna_admin_update_custom_role',
          params: {
            'p_role_code': role['role_code'],
            'p_display_name': nameController.text.trim(),
            'p_hierarchy_level': int.tryParse(levelController.text.trim()) ?? 0,
          },
        );
      });
    }
    nameController.dispose();
    levelController.dispose();
  }

  Future<void> _editPermissions(Map<String, dynamic> role) async {
    final roleCode = role['role_code'].toString();
    final selected = _rolePermissions
        .where((row) => row['role_code']?.toString() == roleCode)
        .map((row) => row['permission_code'].toString())
        .toSet();
    final isSystemFullAccess = roleCode == 'super_admin';
    if (isSystemFullAccess) return;

    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Permissions · ${_text(role['display_name'])}'),
          content: SizedBox(
            width: 560,
            height: MediaQuery.sizeOf(context).height * 0.65,
            child: ListView(
              children: [
                const Text(
                  'Select the capabilities granted to every active assignment of this role. Sensitive permissions should be granted sparingly.',
                ),
                const SizedBox(height: 12),
                ..._permissions.map((permission) {
                  final code = permission['permission_code'].toString();
                  final locked =
                      code == 'system.full_access' ||
                      code == 'roles.manage_catalogue';
                  return CheckboxListTile(
                    dense: true,
                    value: selected.contains(code),
                    title: Text(_text(permission['display_name'], code)),
                    subtitle: Text(code),
                    secondary: permission['is_sensitive'] == true
                        ? const Icon(Icons.lock_outline, size: 18)
                        : null,
                    onChanged: locked
                        ? null
                        : (checked) => setDialogState(() {
                            if (checked == true) {
                              selected.add(code);
                            } else {
                              selected.remove(code);
                            }
                          }),
                  );
                }),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected),
              child: const Text('Save permissions'),
            ),
          ],
        ),
      ),
    );

    if (result != null) {
      await _withSaving(() async {
        await widget.client.rpc(
          'my_sadhna_admin_save_role_permissions',
          params: {
            'p_role_code': roleCode,
            'p_permission_codes': result.toList(),
          },
        );
      });
    }
  }

  String _istTodayString() {
    final ist = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return '${ist.year.toString().padLeft(4, '0')}-'
        '${ist.month.toString().padLeft(2, '0')}-'
        '${ist.day.toString().padLeft(2, '0')}';
  }

  Future<void> _createAssignment() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (expectedUserId == null) return;
    final role = _role(_selectedRoleCode);
    if (_selectedDevoteeId == null || role == null) {
      _toast('Select a devotee and a role.');
      return;
    }
    final hierarchical = role['role_kind'] == 'hierarchical';
    if (hierarchical &&
        (_selectedGeoId == null || _selectedGeoId!.isEmpty) &&
        (_selectedCircleId == null || _selectedCircleId!.isEmpty)) {
      _toast(
        'A hierarchical role requires a geographic area or preacher circle.',
      );
      return;
    }
    await _withSaving(() async {
      await widget.client.rpc(
        'my_sadhna_admin_assign_role',
        params: {
          'p_devotee_id': _selectedDevoteeId,
          'p_role_code': _selectedRoleCode,
          'p_geography_unit_id': (_selectedGeoId?.isEmpty ?? true)
              ? null
              : _selectedGeoId,
          'p_preacher_circle_id': (_selectedCircleId?.isEmpty ?? true)
              ? null
              : _selectedCircleId,
          'p_supervisor_assignment_id': (_selectedSupervisorId?.isEmpty ?? true)
              ? null
              : _selectedSupervisorId,
          'p_starts_on': _istTodayString(),
          'p_notes': _assignmentNotes.text.trim(),
        },
      );
    });
    if (mounted && widget.client.auth.currentUser?.id == expectedUserId) {
      setState(() {
        _selectedDevoteeId = null;
        _selectedRoleCode = null;
        _selectedGeoId = null;
        _selectedCircleId = null;
        _selectedSupervisorId = null;
        _assignmentNotes.clear();
      });
    }
  }

  Future<void> _deactivateAssignment(Map<String, dynamic> assignment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('End this role assignment?'),
        content: Text(_assignmentLabel(assignment)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('End assignment'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _withSaving(() async {
        await widget.client.rpc(
          'my_sadhna_admin_deactivate_role_assignment',
          params: {'p_assignment_id': assignment['id']},
        );
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildRolesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Role catalogue and permission templates',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _saving ? null : _createRole,
              icon: const Icon(Icons.add),
              label: const Text('Create role'),
            ),
            OutlinedButton.icon(
              onPressed: _saving ? null : _createPermission,
              icon: const Icon(Icons.add_moderator_outlined),
              label: const Text('Add permission'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'System roles keep their identity and rank. Their permissions can be adjusted except for the Super Admin template. Custom role ranks lock after first assignment.',
          style: TextStyle(color: Colors.black54, fontSize: 12),
        ),
        const SizedBox(height: 12),
        ..._roles.map((role) {
          final code = role['role_code'].toString();
          final permissionCount = _rolePermissions
              .where((row) => row['role_code']?.toString() == code)
              .length;
          final isSuper = code == 'super_admin';
          final isSystem = role['is_system_role'] == true;
          final isActive = role['is_active'] == true;
          final canToggle = code != 'super_admin' && code != 'devotee';
          final activeAssignmentCount = _assignments
              .where(
                (assignment) =>
                    assignment['role_code']?.toString() == code &&
                    assignment['is_active'] == true,
              )
              .length;
          return Card(
            child: ListTile(
              title: Row(
                children: [
                  Expanded(child: Text(_text(role['display_name']))),
                  const SizedBox(width: 8),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(isActive ? 'Active' : 'Inactive'),
                    avatar: Icon(
                      isActive
                          ? Icons.check_circle_outline
                          : Icons.pause_circle_outline,
                      size: 16,
                    ),
                  ),
                ],
              ),
              subtitle: Text(
                '$code · ${_text(role['role_kind'])} · Level ${_text(role['hierarchy_level'], '0')} · $permissionCount permissions · $activeAssignmentCount active assignments',
              ),
              trailing: Wrap(
                spacing: 0,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Edit permissions',
                    onPressed: isSuper || _saving
                        ? null
                        : () => _editPermissions(role),
                    icon: const Icon(Icons.checklist),
                  ),
                  IconButton(
                    tooltip: isSystem
                        ? 'System role identity is locked'
                        : 'Edit custom role',
                    onPressed: isSystem || _saving
                        ? null
                        : () => _editRole(role),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  Tooltip(
                    message: canToggle
                        ? (isActive ? 'Deactivate role' : 'Activate role')
                        : 'Protected system role',
                    child: Switch.adaptive(
                      value: isActive,
                      onChanged: !canToggle || _saving
                          ? null
                          : (value) => _setRoleActive(role, value),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildAssignmentForm() {
    final role = _role(_selectedRoleCode);
    final hierarchical = role?['role_kind'] == 'hierarchical';
    final supervisors = _eligibleSupervisors;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Assign another role',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedDevoteeId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Canonical devotee',
                border: OutlineInputBorder(),
              ),
              items: _devotees.map((devotee) {
                final id = devotee['id'].toString();
                return DropdownMenuItem<String>(
                  value: id,
                  child: Text(
                    _devoteeName(id),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (value) => setState(() => _selectedDevoteeId = value),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedRoleCode,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Role to assign',
                border: OutlineInputBorder(),
              ),
              items: _assignableRoles.map((roleRow) {
                final code = roleRow['role_code'].toString();
                return DropdownMenuItem<String>(
                  value: code,
                  child: Text('${_text(roleRow['display_name'])} · $code'),
                );
              }).toList(),
              onChanged: (value) => setState(() {
                _selectedRoleCode = value;
                _selectedSupervisorId = null;
                final selectedRole = _role(value);
                if (selectedRole?['role_kind'] != 'hierarchical') {
                  _selectedGeoId = null;
                  _selectedCircleId = null;
                }
              }),
            ),
            if (hierarchical) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _selectedGeoId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Geographic scope (select if applicable)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('No geographic area'),
                  ),
                  ..._units.map(
                    (unit) => DropdownMenuItem<String>(
                      value: unit['id'].toString(),
                      child: Text(
                        '${_text(unit['name'])} · ${_text(unit['unit_type'])}',
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _selectedGeoId = value),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _selectedCircleId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Preacher circle (optional)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('No preacher circle'),
                  ),
                  ..._circles.map(
                    (circle) => DropdownMenuItem<String>(
                      value: circle['id'].toString(),
                      child: Text(
                        _text(
                          circle['display_title'],
                          _text(circle['code_suffix']),
                        ),
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _selectedCircleId = value),
              ),
              const SizedBox(height: 12),
            ],
            if (supervisors.isNotEmpty && hierarchical) ...[
              DropdownButtonFormField<String>(
                value: _selectedSupervisorId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText:
                      'Reporting superior (optional for top-level scope)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('No reporting superior'),
                  ),
                  ...supervisors.map(
                    (assignment) => DropdownMenuItem<String>(
                      value: assignment['id'].toString(),
                      child: Text(
                        _assignmentLabel(assignment),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _selectedSupervisorId = value),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _assignmentNotes,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Internal notes (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _saving ? null : _createAssignment,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Assign role'),
              ),
            ),
            const Text(
              'A devotee may hold multiple active roles. The Super Admin account and base devotee role are protected from this general assignment tool.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAssignmentsTab() {
    final active = _assignments
        .where((row) => row['is_active'] == true)
        .toList();
    final inactive = _assignments
        .where((row) => row['is_active'] != true)
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildAssignmentForm(),
        const SizedBox(height: 16),
        Text(
          'Active assignments (${active.length})',
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
        ),
        const SizedBox(height: 8),
        ...active.map((assignment) {
          final protected =
              assignment['role_code'] == 'super_admin' ||
              assignment['role_code'] == 'devotee';
          return Card(
            child: ListTile(
              title: Text(_assignmentLabel(assignment)),
              subtitle: Text(
                'Starts ${_text(assignment['starts_on'])}${assignment['supervisor_assignment_id'] == null ? '' : ' · Has reporting superior'}',
              ),
              trailing: protected
                  ? const Icon(Icons.lock_outline, color: Colors.black45)
                  : IconButton(
                      tooltip: 'End assignment',
                      onPressed: _saving
                          ? null
                          : () => _deactivateAssignment(assignment),
                      icon: const Icon(Icons.person_remove_alt_1_outlined),
                    ),
            ),
          );
        }),
        if (inactive.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Inactive / historical assignments (${inactive.length})',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          ...inactive
              .take(100)
              .map(
                (assignment) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.history, size: 18),
                  title: Text(_assignmentLabel(assignment)),
                  subtitle: Text('Ended ${_text(assignment['ends_on'])}'),
                ),
              ),
        ],
        // Load-more button for the paginated assignment list.
        if (_assignmentsHasMore || _assignmentsLoadingMore) ...[
          const SizedBox(height: 16),
          Center(
            child: _assignmentsLoadingMore
                ? const CircularProgressIndicator.adaptive()
                : OutlinedButton.icon(
                    onPressed: _loadMoreAssignments,
                    icon: const Icon(Icons.expand_more),
                    label: const Text('Load more assignments'),
                  ),
          ),
        ],
      ],
    );
  }

  Widget _buildAuditTab() {
    if (_audit.isEmpty) {
      return const Center(
        child: Text('No role-management changes recorded yet.'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _audit.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final row = _audit[index];
        final details = row['details'] is Map
            ? Map<String, dynamic>.from(row['details'] as Map)
            : <String, dynamic>{};
        final targetId = row['target_devotee_id']?.toString();
        return ListTile(
          leading: const Icon(Icons.history),
          title: Text(_text(row['action_code']).replaceAll('_', ' ')),
          subtitle: Text(
            [
              if (row['role_code'] != null) 'Role: ${row['role_code']}',
              if (targetId != null) 'Devotee: ${_devoteeName(targetId)}',
              'Actor: ${_text(row['actor_user_id'])}',
              if (details.isNotEmpty)
                'Details: ${details.entries.take(3).map((e) => '${e.key}: ${e.value}').join(' · ')}',
              'At: ${_text(row['created_at'])}',
            ].join('\n'),
          ),
          isThreeLine: true,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Roles & Permissions'),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading || _saving ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(
                icon: Icon(Icons.admin_panel_settings_outlined),
                text: 'Roles',
              ),
              Tab(icon: Icon(Icons.account_tree_outlined), text: 'Assignments'),
              Tab(icon: Icon(Icons.history), text: 'Audit'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 36),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            : Stack(
                children: [
                  TabBarView(
                    children: [
                      _buildRolesTab(),
                      _buildAssignmentsTab(),
                      _buildAuditTab(),
                    ],
                  ),
                  if (_saving)
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                ],
              ),
      ),
    );
  }
}
