import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'geography_cascade_picker.dart';

class GeographyAdminScreen extends StatefulWidget {
  const GeographyAdminScreen({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<GeographyAdminScreen> createState() => _GeographyAdminScreenState();
}

class _GeographyAdminScreenState extends State<GeographyAdminScreen> {
  static const int _pageSize = 60;
  static const List<String> _unitTypes = [
    'country',
    'state',
    'division',
    'district',
    'subdivision',
    'tehsil',
    'sub_tehsil',
    'block',
    'panchayat_samiti',
    'zila_panchayat',
    'block_panchayat',
    'urban_local_body',
    'municipality',
    'municipal_corporation',
    'municipal_council',
    'municipal_board',
    'town_zone',
    'gram_panchayat',
    'village',
    'revenue_village',
    'colony',
    'locality',
    'ilr_circle',
    'patwar_circle',
    'other',
  ];
  static const Map<String, List<String>> _parentTypes = {
    'country': [],
    'state': ['country'],
    'division': ['state'],
    'district': ['state', 'division'],
    'subdivision': ['district'],
    'tehsil': ['district', 'subdivision'],
    'sub_tehsil': ['tehsil'],
    'block': ['district', 'tehsil'],
    'panchayat_samiti': ['district'],
    'zila_panchayat': ['district'],
    'block_panchayat': ['zila_panchayat'],
    'urban_local_body': ['district'],
    'municipality': ['district'],
    'municipal_corporation': ['district'],
    'municipal_council': ['district'],
    'municipal_board': ['district'],
    'town_zone': [
      'urban_local_body',
      'municipality',
      'municipal_corporation',
      'municipal_council',
      'municipal_board',
    ],
    'gram_panchayat': ['block_panchayat', 'block', 'panchayat_samiti'],
    'village': ['tehsil', 'sub_tehsil'],
    'revenue_village': ['tehsil', 'sub_tehsil'],
    'colony': [
      'urban_local_body',
      'municipality',
      'municipal_corporation',
      'municipal_council',
      'municipal_board',
      'town_zone',
      'village',
    ],
    'locality': [
      'district',
      'urban_local_body',
      'municipality',
      'municipal_corporation',
      'municipal_council',
      'municipal_board',
      'town_zone',
      'village',
    ],
    'ilr_circle': ['tehsil'],
    'patwar_circle': ['tehsil', 'sub_tehsil'],
    'other': ['state', 'district', 'tehsil', 'block', 'urban_local_body'],
  };

  final TextEditingController _searchController = TextEditingController();
  bool _loading = true;
  bool _loadingMore = false;
  bool _showInactive = false;
  String? _error;
  String _typeFilter = 'all';
  int _offset = 0;
  bool _hasMore = true;
  List<Map<String, dynamic>> _units = [];
  Map<String, dynamic> _overview = {};

  String _rowId(Map<String, dynamic> row) => row['id'].toString();

  @override
  void initState() {
    super.initState();
    _load(refresh: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (!mounted) return;
    setState(() {
      if (refresh) {
        _loading = true;
        _offset = 0;
        _units = [];
        _hasMore = true;
      } else {
        _loadingMore = true;
      }
      _error = null;
    });
    try {
      final overview = await widget.client.rpc(
        'my_sadhna_admin_geography_overview',
      );
      var query = widget.client
          .from('geographic_units')
          .select(
            'id,parent_id,name,local_name,unit_type,lgd_code,code_source,'
            'source_reference,is_active,is_provisional,valid_from,valid_to,metadata',
          );
      query = query.eq('is_active', !_showInactive).neq('unit_type', 'ward');
      if (_typeFilter != 'all') query = query.eq('unit_type', _typeFilter);
      final search = _searchController.text.trim();
      if (search.isNotEmpty) query = query.ilike('name', '%$search%');
      final result = await query
          .order('name')
          .range(_offset, _offset + _pageSize - 1);
      final rows = (result as List<dynamic>)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() {
        _overview = overview is Map
            ? Map<String, dynamic>.from(overview)
            : <String, dynamic>{};
        if (refresh) {
          _units = rows;
        } else {
          _units.addAll(rows);
        }
        _offset = _units.length;
        _hasMore = rows.length == _pageSize;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = error.toString();
      });
    }
  }

  Future<List<Map<String, dynamic>>> _loadParents(
    String type, {
    String search = '',
  }) async {
    final allowed = _parentTypes[type] ?? const <String>[];
    if (allowed.isEmpty) return <Map<String, dynamic>>[];
    var query = widget.client
        .from('geographic_units')
        .select('id,name,unit_type,lgd_code')
        .inFilter('unit_type', allowed)
        .eq('is_active', true);
    if (search.trim().isNotEmpty) {
      query = query.ilike('name', '%${search.trim()}%');
    }
    final result = await query.order('name').limit(250);
    return (result as List<dynamic>)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _editUnit({Map<String, dynamic>? unit}) async {
    final nameController = TextEditingController(
      text: unit?['name']?.toString() ?? '',
    );
    final localNameController = TextEditingController(
      text: unit?['local_name']?.toString() ?? '',
    );
    final sourceController = TextEditingController(
      text: unit?['source_reference']?.toString() ?? 'Manual Super Admin entry',
    );
    final parentSearchController = TextEditingController();
    var selectedType = unit?['unit_type']?.toString() ?? 'locality';
    var parentId = unit?['parent_id']?.toString();
    var provisional = unit?['is_provisional'] == true || unit == null;
    var parents = <Map<String, dynamic>>[];
    var loadingParents = true;
    var saving = false;
    String? dialogError;

    try {
      parents = await _loadParents(selectedType);
      if (parentId != null && !parents.any((row) => _rowId(row) == parentId)) {
        final currentParent = await widget.client
            .from('geographic_units')
            .select('id,name,unit_type,lgd_code')
            .eq('id', parentId)
            .maybeSingle();
        if (currentParent != null) {
          parents.insert(0, Map<String, dynamic>.from(currentParent));
        }
      }
      loadingParents = false;
    } catch (error) {
      loadingParents = false;
      dialogError = error.toString();
    }

    if (!mounted) {
      nameController.dispose();
      localNameController.dispose();
      sourceController.dispose();
      parentSearchController.dispose();
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(unit == null ? 'Add location' : 'Edit location'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedType,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Administrative level',
                      border: OutlineInputBorder(),
                    ),
                    items: _unitTypes
                        .map(
                          (type) => DropdownMenuItem(
                            value: type,
                            child: Text(geographyUnitTypeLabel(type)),
                          ),
                        )
                        .toList(),
                    onChanged: unit != null || saving
                        ? null
                        : (value) async {
                            if (value == null) return;
                            setDialogState(() {
                              selectedType = value;
                              parentSearchController.clear();
                              parentId = null;
                              loadingParents = true;
                              dialogError = null;
                            });
                            try {
                              final next = await _loadParents(value);
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                parents = next;
                                loadingParents = false;
                              });
                            } catch (error) {
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                loadingParents = false;
                                dialogError = error.toString();
                              });
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Official / display name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: localNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Local name (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_parentTypes[selectedType]?.isNotEmpty == true) ...[
                    TextField(
                      controller: parentSearchController,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: 'Search parent location',
                        hintText: 'Search beyond the first 250 matches',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: IconButton(
                          tooltip: 'Search parent',
                          onPressed: loadingParents || saving
                              ? null
                              : () async {
                                  setDialogState(() {
                                    loadingParents = true;
                                    dialogError = null;
                                  });
                                  try {
                                    final next = await _loadParents(
                                      selectedType,
                                      search: parentSearchController.text,
                                    );
                                    if (!dialogContext.mounted) return;
                                    setDialogState(() {
                                      parents = next;
                                      loadingParents = false;
                                      if (parentId != null &&
                                          !parents.any(
                                            (row) => _rowId(row) == parentId,
                                          )) {
                                        parentId = null;
                                      }
                                    });
                                  } catch (error) {
                                    if (!dialogContext.mounted) return;
                                    setDialogState(() {
                                      loadingParents = false;
                                      dialogError = error.toString();
                                    });
                                  }
                                },
                          icon: const Icon(Icons.search),
                        ),
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) async {
                        setDialogState(() {
                          loadingParents = true;
                          dialogError = null;
                        });
                        try {
                          final next = await _loadParents(
                            selectedType,
                            search: parentSearchController.text,
                          );
                          if (!dialogContext.mounted) return;
                          setDialogState(() {
                            parents = next;
                            loadingParents = false;
                            if (parentId != null &&
                                !parents.any(
                                  (row) => _rowId(row) == parentId,
                                )) {
                              parentId = null;
                            }
                          });
                        } catch (error) {
                          if (!dialogContext.mounted) return;
                          setDialogState(() {
                            loadingParents = false;
                            dialogError = error.toString();
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (loadingParents)
                    const LinearProgressIndicator()
                  else
                    DropdownButtonFormField<String>(
                      initialValue:
                          parentId != null &&
                              parents.any((row) => _rowId(row) == parentId)
                          ? parentId
                          : '',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Parent location',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('No parent / root location'),
                        ),
                        ...parents.map(
                          (row) => DropdownMenuItem<String>(
                            value: _rowId(row),
                            child: Text(
                              '${row['name']} · ${geographyUnitTypeLabel(row['unit_type']?.toString())}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setDialogState(
                              () => parentId = value == null || value.isEmpty
                                  ? null
                                  : value,
                            ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: sourceController,
                    decoration: const InputDecoration(
                      labelText: 'Source / administrative note',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (unit?['code_source'] == 'lgd') ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Official LGD code: ${unit?['lgd_code'] ?? 'Not available'} · kept unchanged',
                        style: Theme.of(dialogContext).textTheme.bodySmall,
                      ),
                    ),
                  ] else
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: provisional,
                      onChanged: saving
                          ? null
                          : (value) => setDialogState(
                              () => provisional = value ?? true,
                            ),
                      title: const Text(
                        'Mark as provisional / awaiting verification',
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  if (dialogError != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving || loadingParents
                  ? null
                  : () async {
                      final name = nameController.text.trim();
                      if (name.isEmpty) {
                        setDialogState(
                          () => dialogError = 'Enter a location name.',
                        );
                        return;
                      }
                      if ((_parentTypes[selectedType]?.isNotEmpty ?? false) &&
                          parentId == null) {
                        setDialogState(
                          () => dialogError =
                              'Select a parent location for this level.',
                        );
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        final isLgd = unit?['code_source'] == 'lgd';
                        final metadata = unit?['metadata'] is Map
                            ? Map<String, dynamic>.from(
                                unit!['metadata'] as Map,
                              )
                            : <String, dynamic>{};
                        await widget.client.rpc(
                          'my_sadhna_admin_upsert_geographic_unit',
                          params: {
                            'p_unit_type': selectedType,
                            'p_name': name,
                            'p_parent_id': parentId,
                            'p_local_name':
                                localNameController.text.trim().isEmpty
                                ? null
                                : localNameController.text.trim(),
                            'p_lgd_code': unit == null
                                ? null
                                : (unit['code_source'] == 'lgd'
                                      ? unit['lgd_code']
                                      : null),
                            'p_code_source': isLgd
                                ? 'lgd'
                                : (unit?['code_source']?.toString() ??
                                      'manual'),
                            'p_source_reference':
                                sourceController.text.trim().isEmpty
                                ? null
                                : sourceController.text.trim(),
                            'p_valid_from': unit?['valid_from'],
                            'p_valid_to': unit?['valid_to'],
                            'p_is_provisional': isLgd ? false : provisional,
                            'p_metadata': metadata,
                            'p_unit_id': unit?['id'],
                          },
                        );
                        GeographyCascadePicker.clearCache();
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          saving = false;
                          dialogError = error.toString();
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save location'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    localNameController.dispose();
    sourceController.dispose();
    parentSearchController.dispose();
    if (mounted) await _load(refresh: true);
  }

  Future<void> _addAlias(Map<String, dynamic> unit) async {
    final controller = TextEditingController();
    var language = 'en';
    var saving = false;
    String? errorText;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Add name alias · ${unit['name']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Alternative name / spelling',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: language,
                decoration: const InputDecoration(
                  labelText: 'Language',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'en', child: Text('English')),
                  DropdownMenuItem(value: 'hi', child: Text('Hindi')),
                  DropdownMenuItem(value: 'raj', child: Text('Rajasthani')),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (value) =>
                    setDialogState(() => language = value ?? 'en'),
              ),
              if (errorText != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    errorText!,
                    style: TextStyle(
                      color: Theme.of(dialogContext).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (controller.text.trim().isEmpty) {
                        setDialogState(() => errorText = 'Enter an alias.');
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await widget.client.rpc(
                          'my_sadhna_admin_upsert_geographic_alias',
                          params: {
                            'p_geographic_unit_id': unit['id'],
                            'p_alias': controller.text.trim(),
                            'p_language_code': language,
                          },
                        );
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      } catch (error) {
                        setDialogState(() {
                          saving = false;
                          errorText = error.toString();
                        });
                      }
                    },
              child: saving
                  ? const CircularProgressIndicator()
                  : const Text('Save alias'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (mounted) await _load(refresh: true);
  }

  Future<void> _addRelationship(Map<String, dynamic> unit) async {
    final searchController = TextEditingController();
    var loadingTargets = false;
    var saving = false;
    var relationshipType = 'administratively_within';
    String? targetId;
    String? errorText;
    List<Map<String, dynamic>> targets = [];

    Future<void> searchTargets(StateSetter setDialogState, String value) async {
      setDialogState(() => loadingTargets = true);
      try {
        var query = widget.client
            .from('geographic_units')
            .select('id,name,unit_type,lgd_code')
            .eq('is_active', true)
            .neq('id', unit['id'])
            .neq('unit_type', 'ward');
        if (value.trim().isNotEmpty) {
          query = query.ilike('name', '%${value.trim()}%');
        }
        final result = await query.order('name').limit(40);
        setDialogState(() {
          targets = (result as List<dynamic>)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
          targetId = targets.isEmpty ? null : _rowId(targets.first);
          loadingTargets = false;
        });
      } catch (error) {
        setDialogState(() {
          loadingTargets = false;
          errorText = error.toString();
        });
      }
    }

    var initialized = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          if (!initialized) {
            initialized = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dialogContext.mounted) {
                unawaited(searchTargets(setDialogState, ''));
              }
            });
          }
          return AlertDialog(
            title: Text('Link area · ${unit['name']}'),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: searchController,
                    decoration: const InputDecoration(
                      labelText: 'Find related location',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (value) =>
                        searchTargets(setDialogState, value),
                  ),
                  const SizedBox(height: 12),
                  if (loadingTargets)
                    const LinearProgressIndicator()
                  else
                    DropdownButtonFormField<String>(
                      initialValue: targetId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Related location',
                        border: OutlineInputBorder(),
                      ),
                      items: targets
                          .map(
                            (row) => DropdownMenuItem(
                              value: _rowId(row),
                              child: Text(
                                '${row['name']} · ${geographyUnitTypeLabel(row['unit_type']?.toString())}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) =>
                          setDialogState(() => targetId = value),
                    ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: relationshipType,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Relationship',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'administratively_within',
                        child: Text('Administratively within'),
                      ),
                      DropdownMenuItem(
                        value: 'governed_by',
                        child: Text('Governed by'),
                      ),
                      DropdownMenuItem(
                        value: 'belongs_to_tehsil',
                        child: Text('Belongs to tehsil'),
                      ),
                      DropdownMenuItem(
                        value: 'belongs_to_block',
                        child: Text('Belongs to block'),
                      ),
                      DropdownMenuItem(
                        value: 'belongs_to_gram_panchayat',
                        child: Text('Belongs to Gram Panchayat'),
                      ),
                      DropdownMenuItem(
                        value: 'served_by_local_body',
                        child: Text('Served by local body'),
                      ),
                      DropdownMenuItem(
                        value: 'revenue_recorded_under',
                        child: Text('Revenue recorded under'),
                      ),
                      DropdownMenuItem(value: 'other', child: Text('Other')),
                    ],
                    onChanged: (value) => setDialogState(
                      () => relationshipType = value ?? 'other',
                    ),
                  ),
                  if (errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        errorText!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving || loadingTargets || targetId == null
                    ? null
                    : () async {
                        setDialogState(() => saving = true);
                        try {
                          await widget.client.rpc(
                            'my_sadhna_admin_add_geography_relationship',
                            params: {
                              'p_unit_id': unit['id'],
                              'p_related_unit_id': targetId,
                              'p_relationship_type': relationshipType,
                              'p_source_system': 'manual',
                              'p_source_reference': 'Super Admin mapping',
                            },
                          );
                          GeographyCascadePicker.clearCache();
                          if (dialogContext.mounted)
                            Navigator.pop(dialogContext);
                        } catch (error) {
                          setDialogState(() {
                            saving = false;
                            errorText = error.toString();
                          });
                        }
                      },
                child: saving
                    ? const CircularProgressIndicator()
                    : const Text('Save relationship'),
              ),
            ],
          );
        },
      ),
    );
    searchController.dispose();
    if (mounted) await _load(refresh: true);
  }

  Future<void> _deactivate(Map<String, dynamic> unit) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Deactivate this location?'),
        content: Text(
          '“${unit['name']}” will be removed from future pickers. Existing profile references and historical records will be preserved. Active child locations must be handled first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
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
      final istNow = DateTime.now().toUtc().add(
        const Duration(hours: 5, minutes: 30),
      );
      final validTo =
          '${istNow.year.toString().padLeft(4, '0')}-${istNow.month.toString().padLeft(2, '0')}-${istNow.day.toString().padLeft(2, '0')}';
      await widget.client.rpc(
        'my_sadhna_admin_deactivate_geographic_unit',
        params: {'p_geographic_unit_id': unit['id'], 'p_valid_to': validTo},
      );
      GeographyCascadePicker.clearCache();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Location deactivated.')));
        await _load(refresh: true);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not deactivate: $error')));
    }
  }

  Widget _metric(String title, dynamic value, IconData icon) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Text(
                value?.toString() ?? '0',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(title, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unitTile(Map<String, dynamic> unit) {
    final isActive = unit['is_active'] == true;
    final isLgd = unit['code_source'] == 'lgd';
    final provisional = unit['is_provisional'] == true;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        title: Text(unit['name']?.toString() ?? ''),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              Chip(
                label: Text(
                  geographyUnitTypeLabel(unit['unit_type']?.toString()),
                ),
                visualDensity: VisualDensity.compact,
              ),
              if (isLgd)
                const Chip(
                  label: Text('LGD verified'),
                  visualDensity: VisualDensity.compact,
                ),
              if (provisional)
                const Chip(
                  label: Text('Provisional'),
                  visualDensity: VisualDensity.compact,
                ),
              if (!isActive)
                const Chip(
                  label: Text('Inactive'),
                  visualDensity: VisualDensity.compact,
                ),
              if (unit['lgd_code'] != null)
                Chip(
                  label: Text('LGD ${unit['lgd_code']}'),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Location actions',
          onSelected: (action) {
            if (action == 'edit') _editUnit(unit: unit);
            if (action == 'alias') _addAlias(unit);
            if (action == 'link') _addRelationship(unit);
            if (action == 'deactivate') _deactivate(unit);
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'edit',
              child: Text('Edit / reparent / activate'),
            ),
            const PopupMenuItem(value: 'alias', child: Text('Add name alias')),
            const PopupMenuItem(value: 'link', child: Text('Add relationship')),
            if (isActive)
              const PopupMenuItem(
                value: 'deactivate',
                child: Text('Deactivate'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Geography Directory'),
        actions: [
          IconButton(
            tooltip: 'Refresh directory',
            onPressed: _loading ? null : () => _load(refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : () => _editUnit(),
        icon: const Icon(Icons.add_location_alt_outlined),
        label: const Text('Add location'),
      ),
      body: _loading && _units.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _units.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => _load(refresh: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _load(refresh: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
                children: [
                  Row(
                    children: [
                      _metric(
                        'Total',
                        overview['total_units'],
                        Icons.map_outlined,
                      ),
                      _metric(
                        'Active',
                        overview['active_units'],
                        Icons.check_circle_outline,
                      ),
                      _metric(
                        'Official LGD',
                        overview['official_lgd_units'],
                        Icons.verified_outlined,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      _metric(
                        'Provisional',
                        overview['provisional_units'],
                        Icons.pending_outlined,
                      ),
                      _metric(
                        'Aliases',
                        overview['active_aliases'],
                        Icons.translate_outlined,
                      ),
                      _metric(
                        'Relationships',
                        overview['active_relationships'],
                        Icons.account_tree_outlined,
                      ),
                    ],
                  ),
                  if (((overview['pending_import_rows'] as num?)?.toInt() ??
                          0) >
                      0)
                    Card(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      child: ListTile(
                        leading: const Icon(Icons.upload_file_outlined),
                        title: Text(
                          '${(overview['pending_import_rows'] as num?)?.toInt() ?? 0} official import rows are pending',
                        ),
                        subtitle: const Text(
                          'Import batches are processed through the approved server-side import workflow.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: 'Search locations',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: 'Search',
                        onPressed: () => _load(refresh: true),
                        icon: const Icon(Icons.search),
                      ),
                    ),
                    onSubmitted: (_) => _load(refresh: true),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _typeFilter,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Filter by level',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: 'all',
                              child: Text('All levels'),
                            ),
                            ..._unitTypes.map(
                              (type) => DropdownMenuItem(
                                value: type,
                                child: Text(geographyUnitTypeLabel(type)),
                              ),
                            ),
                          ],
                          onChanged: (value) {
                            setState(() => _typeFilter = value ?? 'all');
                            _load(refresh: true);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Inactive only'),
                          value: _showInactive,
                          onChanged: (value) {
                            setState(() => _showInactive = value);
                            _load(refresh: true);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (_units.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('No matching locations.')),
                    )
                  else
                    ..._units.map(_unitTile),
                  if (_hasMore)
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: _loadingMore ? null : () => _load(),
                        icon: _loadingMore
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.expand_more),
                        label: Text(
                          _loadingMore ? 'Loading...' : 'Load more locations',
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
