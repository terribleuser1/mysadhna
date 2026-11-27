import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The deepest official location selected by the devotee.
/// The selected unit remains a single, stable database identity.
class GeographySelection {
  const GeographySelection({
    required this.unitId,
    this.stateId = '',
    this.stateName = '',
    required this.districtName,
    required this.selectedName,
    required this.path,
    required this.unitType,
    required this.depth,
  });

  final String unitId;
  final String stateId;
  final String stateName;
  final String districtName;
  final String selectedName;
  final String path;
  final String? unitType;
  final int depth;
}

const String _geoSelectColumns =
    'id,parent_id,name,local_name,unit_type,lgd_code,code_source,is_active,is_provisional';

String geographyUnitTypeLabel(String? raw) {
  switch (raw) {
    case 'country':
      return 'Country';
    case 'state':
      return 'State';
    case 'division':
      return 'Division';
    case 'district':
      return 'District';
    case 'subdivision':
      return 'Subdivision';
    case 'tehsil':
      return 'Tehsil';
    case 'sub_tehsil':
      return 'Sub-tehsil';
    case 'block':
      return 'Development Block';
    case 'panchayat_samiti':
      return 'Panchayat Samiti';
    case 'zila_panchayat':
      return 'Zila Panchayat';
    case 'block_panchayat':
      return 'Block Panchayat';
    case 'urban_local_body':
      return 'Urban Local Body';
    case 'municipality':
      return 'Municipality';
    case 'municipal_corporation':
      return 'Municipal Corporation';
    case 'municipal_council':
      return 'Municipal Council';
    case 'municipal_board':
      return 'Municipal Board';
    case 'town_zone':
      return 'Town Zone';
    case 'gram_panchayat':
      return 'Gram Panchayat';
    case 'village':
      return 'Village';
    case 'revenue_village':
      return 'Revenue Village';
    case 'colony':
      return 'Colony';
    case 'locality':
      return 'Locality';
    case 'ilr_circle':
      return 'ILR Circle';
    case 'patwar_circle':
      return 'Patwar Circle';
    case 'other':
      return 'Other Area';
    default:
      return 'Area';
  }
}

const Set<String> _urbanSettlementTypes = {
  'town',
  'urban_local_body',
  'municipality',
  'municipal_council',
  'municipal_corporation',
  'municipal_board',
};

const Set<String> _excludedAddressTypes = {
  'ward',
  'block',
  'panchayat_samiti',
  'block_panchayat',
  'zila_panchayat',
  'gram_panchayat',
  'ilr_circle',
  'patwar_circle',
};

class _AreaOption {
  const _AreaOption({
    required this.id,
    required this.name,
    required this.rawName,
    required this.localName,
    required this.unitType,
    required this.lgdCode,
  });

  final String id;
  final String name;
  final String rawName;
  final String? localName;
  final String? unitType;
  final String? lgdCode;

  String get key => id;
}

class _GeographyLevel {
  _GeographyLevel({
    required this.parentName,
    required this.label,
    required this.options,
    this.selectedKey,
  });

  final String parentName;
  final String label;
  final List<_AreaOption> options;
  String? selectedKey;

  _AreaOption? get selectedOption {
    final key = selectedKey;
    if (key == null) return null;
    for (final option in options) {
      if (option.key == key) return option;
    }
    return null;
  }
}

/// Records-only location cascade picker, expandable across any active verified state.
///
/// Navigation follows direct official parent_id links. The only allowed
/// parallel relationship used for residential navigation is the specifically
/// verified `belongs_to_tehsil` town-to-tehsil link. Block and Gram Panchayat
/// coverage relationships are intentionally not treated as address parents.
///
/// Current residential path: State -> District -> Tehsil -> Settlement.
/// Further levels are loaded recursively only from direct official children;
/// there is no hard-coded maximum depth.
class GeographyCascadePicker extends StatefulWidget {
  const GeographyCascadePicker({
    super.key,
    required this.client,
    required this.onChanged,
    this.initialUnitId,
    this.onSelectionChanged,
    this.title = 'Choose your location',
    this.helperText = 'Choose your state, district, sub-district, and officially recorded place of residence. Only verified parent-child records and town-to-Tehsil links are shown.',
  });

  final SupabaseClient client;
  final String? initialUnitId;
  final ValueChanged<String?> onChanged;
  final ValueChanged<GeographySelection?>? onSelectionChanged;
  final String title;
  final String helperText;

  static void clearCache() => _GeographyCascadePickerState.clearCache();

  @override
  State<GeographyCascadePicker> createState() => _GeographyCascadePickerState();
}

class _GeographyCascadePickerState extends State<GeographyCascadePicker> {
  static List<Map<String, dynamic>>? _cachedStates;
  static final Map<String, Map<String, dynamic>?> _cachedUnits = {};
  static final Map<String, List<Map<String, dynamic>>> _cachedRows = {};

  bool _loading = true;
  bool _initialPathUnavailable = false;
  String? _error;
  List<_AreaOption> _states = [];
  List<_AreaOption> _districts = [];
  List<_GeographyLevel> _levels = [];
  String? _selectedStateKey;
  String? _selectedDistrictKey;

  static void clearCache() {
    _cachedStates = null;
    _cachedUnits.clear();
    _cachedRows.clear();
  }

  String _id(Map<String, dynamic> row) => row['id'].toString();

  _AreaOption _optionFromRow(Map<String, dynamic> row) => _AreaOption(
    id: _id(row),
    name: (row['name'] ?? '').toString().trim(),
    rawName: (row['name'] ?? '').toString().trim(),
    localName: row['local_name']?.toString().trim(),
    unitType: row['unit_type']?.toString(),
    lgdCode: row['lgd_code']?.toString(),
  );

  Future<List<Map<String, dynamic>>> _fetchActiveStates() async {
    if (_cachedStates != null) return _cachedStates!;
    final result = await widget.client
        .from('geographic_units')
        .select(_geoSelectColumns)
        .eq('unit_type', 'state')
        .eq('is_active', true)
        .order('name')
        .limit(100);
    final rows = (result as List<dynamic>)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .where((row) {
          if (row['is_provisional'] == true) return false;
          final source = row['code_source']?.toString();
          return source == 'lgd' || source == 'manual';
        })
        .toList();
    if (rows.isEmpty) {
      throw StateError(
        'No active verified states are available in the location directory.',
      );
    }
    _cachedStates = rows;
    return rows;
  }

  Future<Map<String, dynamic>?> _fetchUnit(String unitId) async {
    if (_cachedUnits.containsKey(unitId)) return _cachedUnits[unitId];
    final result = await widget.client
        .from('geographic_units')
        .select(_geoSelectColumns)
        .eq('id', unitId)
        .eq('is_active', true)
        .maybeSingle();
    final row = result == null ? null : Map<String, dynamic>.from(result);
    _cachedUnits[unitId] = row;
    return row;
  }

  Future<List<Map<String, dynamic>>> _fetchDirectChildren(
    String parentId, {
    required List<String> allowedTypes,
  }) async {
    if (allowedTypes.isEmpty) return <Map<String, dynamic>>[];
    final cacheKey = 'direct:$parentId:${allowedTypes.join(',')}';
    final cached = _cachedRows[cacheKey];
    if (cached != null) return cached;

    final result = await widget.client
        .from('geographic_units')
        .select(_geoSelectColumns)
        .eq('parent_id', parentId)
        .eq('is_active', true)
        .inFilter('unit_type', allowedTypes)
        .order('name')
        .limit(3000);
    final rows = (result as List<dynamic>)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .where((row) => row['is_provisional'] != true)
        .toList();
    _cachedRows[cacheKey] = rows;
    return rows;
  }

  Future<List<Map<String, dynamic>>> _fetchTehsilTownChildren(
    String tehsilId,
  ) async {
    const relationshipType = 'belongs_to_tehsil';
    final cacheKey = 'tehsil-towns:$tehsilId';
    final cached = _cachedRows[cacheKey];
    if (cached != null) return cached;

    final links = await widget.client
        .from('geographic_unit_relationships')
        .select('unit_id,related_unit_id')
        .eq('related_unit_id', tehsilId)
        .eq('relationship_type', relationshipType)
        .eq('is_active', true)
        .limit(250);
    final ids = (links as List<dynamic>)
        .whereType<Map>()
        .map((row) => row['unit_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    if (ids.isEmpty) {
      _cachedRows[cacheKey] = <Map<String, dynamic>>[];
      return _cachedRows[cacheKey]!;
    }

    // A town linked to more than one Tehsil has no single residential parent
    // path. Keep its official relationships in the database, but don't show the
    // same destination in multiple dropdown branches until it is resolved.
    final allTownLinks = await widget.client
        .from('geographic_unit_relationships')
        .select('unit_id,related_unit_id')
        .inFilter('unit_id', ids)
        .eq('relationship_type', relationshipType)
        .eq('is_active', true)
        .limit(500);
    final tehsilsPerTown = <String, Set<String>>{};
    for (final link in (allTownLinks as List<dynamic>).whereType<Map>()) {
      final townId = link['unit_id']?.toString();
      final parentId = link['related_unit_id']?.toString();
      if (townId == null || parentId == null) continue;
      tehsilsPerTown.putIfAbsent(townId, () => <String>{}).add(parentId);
    }
    final unambiguousIds = ids
        .where(
          (id) =>
              tehsilsPerTown[id]?.length == 1 &&
              tehsilsPerTown[id]?.contains(tehsilId) == true,
        )
        .toList();
    if (unambiguousIds.isEmpty) {
      _cachedRows[cacheKey] = <Map<String, dynamic>>[];
      return _cachedRows[cacheKey]!;
    }

    final rows = <Map<String, dynamic>>[];
    for (var start = 0; start < unambiguousIds.length; start += 100) {
      final end = (start + 100 < unambiguousIds.length)
          ? start + 100
          : unambiguousIds.length;
      final result = await widget.client
          .from('geographic_units')
          .select(_geoSelectColumns)
          .inFilter('id', unambiguousIds.sublist(start, end))
          .eq('is_active', true)
          .eq('is_provisional', false)
          .inFilter('code_source', const ['lgd', 'manual'])
          .inFilter('unit_type', _urbanSettlementTypes.toList())
          .order('name')
          .limit(100);
      rows.addAll(
        (result as List<dynamic>).whereType<Map>().map(
          (row) => Map<String, dynamic>.from(row),
        ),
      );
    }

    final unique = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      unique[_id(row)] = row;
    }
    final resultRows = unique.values.toList()
      ..sort(
        (a, b) => a['name'].toString().toLowerCase().compareTo(
          b['name'].toString().toLowerCase(),
        ),
      );
    _cachedRows[cacheKey] = resultRows;
    return resultRows;
  }

  List<_AreaOption> _toOptions(List<Map<String, dynamic>> rows) {
    // Deduplicate only identical official unit IDs. Same-name records are never
    // merged: a village, town or another official entity retains its own ID.
    final unique = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final type = row['unit_type']?.toString();
      final codeSource = row['code_source']?.toString();
      if (type == null || _excludedAddressTypes.contains(type)) continue;
      if (row['is_provisional'] == true) continue;
      if (codeSource != 'lgd' && codeSource != 'manual') continue;
      final name = row['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      unique[_id(row)] = row;
    }

    final cleanRows = unique.values.toList()
      ..sort(
        (a, b) => a['name'].toString().toLowerCase().compareTo(
          b['name'].toString().toLowerCase(),
        ),
      );
    final nameCounts = <String, int>{};
    for (final row in cleanRows) {
      final key = row['name'].toString().trim().toLowerCase();
      nameCounts[key] = (nameCounts[key] ?? 0) + 1;
    }

    return cleanRows.map((row) {
      var displayName = row['name'].toString().trim();
      final key = displayName.toLowerCase();
      if ((nameCounts[key] ?? 0) > 1) {
        final type = row['unit_type']?.toString();
        final typeLabel = switch (type) {
          'village' || 'revenue_village' => 'Village',
          'town' ||
          'urban_local_body' ||
          'municipality' ||
          'municipal_council' ||
          'municipal_corporation' ||
          'municipal_board' => 'Town',
          _ => geographyUnitTypeLabel(type),
        };
        displayName = '$displayName · $typeLabel';
        final sameNameSameType = cleanRows
            .where(
              (other) =>
                  other['name'].toString().trim().toLowerCase() == key &&
                  other['unit_type'] == row['unit_type'],
            )
            .length;
        final lgdCode = row['lgd_code']?.toString().trim() ?? '';
        if (sameNameSameType > 1 && lgdCode.isNotEmpty) {
          displayName = '$displayName · LGD $lgdCode';
        }
      }
      final option = _optionFromRow(row);
      return _AreaOption(
        id: option.id,
        name: displayName,
        rawName: option.rawName,
        localName: option.localName,
        unitType: option.unitType,
        lgdCode: option.lgdCode,
      );
    }).toList();
  }

  Future<List<_AreaOption>> _fetchDistricts(String stateId) async {
    final rows = await _fetchDirectChildren(
      stateId,
      allowedTypes: const ['district'],
    );
    return _toOptions(rows);
  }

  String _levelLabel(String parentType) {
    switch (parentType) {
      case 'district':
        return 'Sub-district (Tehsil)';
      case 'tehsil':
        return 'Village / Town';
      default:
        return 'Place / Sub-area';
    }
  }

  Future<List<_AreaOption>> _fetchNextOptions(
    Map<String, dynamic> parent,
  ) async {
    final parentId = _id(parent);
    final parentType = parent['unit_type']?.toString();
    List<Map<String, dynamic>> rows = [];

    if (parentType == 'district') {
      // Never place blocks, Panchayats, Zila Panchayats or ULBs beside Tehsils.
      rows = await _fetchDirectChildren(
        parentId,
        allowedTypes: const ['tehsil'],
      );
    } else if (parentType == 'tehsil') {
      // Revenue villages are direct Tehsil children. Towns enter this same
      // settlement tier only through an explicit, vetted belongs_to_tehsil link.
      // These two independent lookups can run concurrently. Both retain
      // their existing official-parent and verified-relationship filters.
      final settlementResults = await Future.wait<List<Map<String, dynamic>>>([
        _fetchDirectChildren(
          parentId,
          allowedTypes: const ['village', 'revenue_village'],
        ),
        _fetchTehsilTownChildren(parentId),
      ]);
      rows = [...settlementResults[0], ...settlementResults[1]];
    } else {
      // Future official sublevels are allowed only through a direct LGD parent_id
      // edge. Do not traverse parallel block/GP/ward/coverage relationships.
      // A single field must never combine different official child types. If
      // source data puts unlike child types directly under one parent, leave
      // that unresolved for administrator review instead of guessing a level.
      final direct = await _fetchDirectChildren(
        parentId,
        allowedTypes: const [
          'subdivision',
          'sub_tehsil',
          'tehsil',
          'village',
          'revenue_village',
          'town',
          'locality',
          'colony',
        ],
      );
      final childTypes = direct
          .map((row) => row['unit_type']?.toString())
          .whereType<String>()
          .toSet();
      rows = childTypes.length == 1 ? direct : <Map<String, dynamic>>[];
    }
    return _toOptions(rows);
  }

  Future<String?> _fetchAddressParentId(Map<String, dynamic> unit) async {
    final type = unit['unit_type']?.toString();
    if (type != null && _urbanSettlementTypes.contains(type)) {
      final links = await widget.client
          .from('geographic_unit_relationships')
          .select('related_unit_id')
          .eq('unit_id', _id(unit))
          .eq('relationship_type', 'belongs_to_tehsil')
          .eq('is_active', true)
          .limit(2);
      final rows = (links as List<dynamic>).whereType<Map>().toList();
      if (rows.length == 1) return rows.first['related_unit_id']?.toString();
      // A town with no unique, verified Tehsil mapping is not placed under a
      // guessed parent. Fall back to its existing parent so the picker simply
      // restores the highest valid ancestor, never the unverified town record.
    }
    return unit['parent_id']?.toString();
  }

  _AreaOption? _findOption(List<_AreaOption> options, String unitId) {
    for (final option in options) {
      if (option.id == unitId) return option;
    }
    return null;
  }

  Future<void> _initialise() async {
    try {
      final stateRows = await _fetchActiveStates();
      final states = _toOptions(stateRows);
      final chain = <Map<String, dynamic>>[];
      final visited = <String>{};
      var currentId = widget.initialUnitId;
      while (currentId != null &&
          currentId.isNotEmpty &&
          visited.add(currentId)) {
        final unit = await _fetchUnit(currentId);
        if (unit == null) break;
        chain.add(unit);
        currentId = await _fetchAddressParentId(unit);
      }
      chain.setAll(0, chain.reversed.toList());

      String? stateKey;
      final stateIndex = chain.indexWhere(
        (row) => row['unit_type']?.toString() == 'state',
      );
      if (stateIndex >= 0) {
        final matchedState = _findOption(states, _id(chain[stateIndex]));
        stateKey = matchedState?.key;
      } else if (widget.initialUnitId == null && states.length == 1) {
        stateKey = states.first.key;
      }

      final districts = stateKey == null
          ? <_AreaOption>[]
          : await _fetchDistricts(stateKey);
      String? districtKey;
      final levels = <_GeographyLevel>[];
      var initialPathRestored = widget.initialUnitId == null;
      final districtIndex = chain.indexWhere(
        (row) => row['unit_type']?.toString() == 'district',
      );
      if (stateKey != null && districtIndex >= 0) {
        final districtId = _id(chain[districtIndex]);
        final district = _findOption(districts, districtId);
        if (district != null) {
          districtKey = district.key;
          var parent = chain[districtIndex];
          var allDescendantsMatched = true;
          for (var i = districtIndex + 1; i < chain.length; i++) {
            final options = await _fetchNextOptions(parent);
            final selected = _findOption(options, _id(chain[i]));
            if (selected == null) {
              allDescendantsMatched = false;
              break;
            }
            levels.add(
              _GeographyLevel(
                parentName: parent['name'].toString(),
                label: _levelLabel(parent['unit_type'].toString()),
                options: options,
                selectedKey: selected.key,
              ),
            );
            parent = chain[i];
          }
          initialPathRestored =
              widget.initialUnitId == null ||
              (allDescendantsMatched &&
                  _id(chain.last) == widget.initialUnitId);
          final next = await _fetchNextOptions(parent);
          if (next.isNotEmpty) {
            levels.add(
              _GeographyLevel(
                parentName: parent['name'].toString(),
                label: _levelLabel(parent['unit_type'].toString()),
                options: next,
              ),
            );
          }
        }
      }
      if (widget.initialUnitId != null &&
          (stateKey == null || districtIndex < 0)) {
        initialPathRestored = false;
      }

      if (!mounted) return;
      setState(() {
        _states = states;
        _selectedStateKey = stateKey;
        _districts = districts;
        _levels = levels;
        _selectedDistrictKey = districtKey;
        _initialPathUnavailable = !initialPathRestored;
        _loading = false;
        _error = null;
      });
      // Do not silently replace a historic/unmapped ID with its district.
      // The profile keeps its existing value until the user explicitly selects
      // a new official path.
      if (initialPathRestored && widget.initialUnitId != null) {
        _notifySelection();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _initialise();
  }

  @override
  void didUpdateWidget(covariant GeographyCascadePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialUnitId != widget.initialUnitId) _initialise();
  }

  _AreaOption? get _selectedStateOption =>
      _findOption(_states, _selectedStateKey ?? '');

  _AreaOption? get _selectedDistrictOption =>
      _findOption(_districts, _selectedDistrictKey ?? '');

  GeographySelection? _selectionSnapshot() {
    final state = _selectedStateOption;
    final district = _selectedDistrictOption;
    if (state == null || district == null) return null;
    final selected = _levels
        .map((level) => level.selectedOption)
        .whereType<_AreaOption>()
        .toList();
    final deepest = selected.isEmpty ? null : selected.last;
    final path = <String>[state.name, district.name]
      ..addAll(selected.map((option) => option.name));
    return GeographySelection(
      unitId: deepest?.id ?? district.id,
      stateId: state.id,
      stateName: state.rawName,
      districtName: district.name,
      selectedName: deepest?.rawName ?? district.rawName,
      path: path.join(' › '),
      unitType: deepest?.unitType ?? 'district',
      depth: selected.length,
    );
  }

  void _notifySelection() {
    final selection = _selectionSnapshot();
    widget.onChanged(selection?.unitId);
    widget.onSelectionChanged?.call(selection);
  }

  Future<void> _selectState(String? key) async {
    final state = key == null ? null : _findOption(_states, key);
    setState(() {
      _selectedStateKey = state?.key;
      _selectedDistrictKey = null;
      _initialPathUnavailable = false;
      _districts = [];
      _levels = [];
      _loading = state != null;
      _error = null;
    });
    _notifySelection();
    if (state == null) return;
    try {
      final stateRow = await _fetchUnit(state.id);
      if (stateRow == null) throw StateError('Selected state is inactive.');
      final districts = await _fetchDistricts(state.id);
      if (!mounted) return;
      setState(() {
        _districts = districts;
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

  Future<void> _selectDistrict(String? key) async {
    final district = key == null ? null : _findOption(_districts, key);
    setState(() {
      _selectedDistrictKey = district?.key;
      _initialPathUnavailable = false;
      _levels = [];
      _loading = district != null;
      _error = null;
    });
    _notifySelection();
    if (district == null) return;
    try {
      final districtRow = await _fetchUnit(district.id);
      if (districtRow == null)
        throw StateError('Selected district is inactive.');
      final next = await _fetchNextOptions(districtRow);
      if (!mounted) return;
      setState(() {
        if (next.isNotEmpty) {
          _levels = [
            _GeographyLevel(
              parentName: district.name,
              label: 'Sub-district',
              options: next,
            ),
          ];
        }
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

  Future<void> _selectChild(int index, String? key) async {
    if (index >= _levels.length) return;
    final option = key == null
        ? null
        : _findOption(_levels[index].options, key);
    setState(() {
      _initialPathUnavailable = false;
      _levels[index].selectedKey = option?.key;
      if (_levels.length > index + 1) {
        _levels.removeRange(index + 1, _levels.length);
      }
      _loading = option != null;
      _error = null;
    });
    _notifySelection();
    if (option == null) return;

    try {
      final row = await _fetchUnit(option.id);
      if (row == null) throw StateError('Selected area is inactive.');
      final next = await _fetchNextOptions(row);
      if (!mounted) return;
      setState(() {
        if (next.isNotEmpty) {
          _levels.add(
            _GeographyLevel(
              parentName: option.name,
              label: _levelLabel(row['unit_type']?.toString() ?? ''),
              options: next,
            ),
          );
        }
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

  String _selectedPath() {
    final path = <String>[];
    final state = _selectedStateOption;
    if (state != null) path.add(state.name);
    final district = _selectedDistrictOption;
    if (district != null) path.add(district.name);
    for (final level in _levels) {
      final selected = level.selectedOption;
      if (selected != null) path.add(selected.name);
    }
    return path.join(' › ');
  }

  Future<String?> _showAreaSearchDialog({
    required String label,
    required List<_AreaOption> options,
    required String? selectedKey,
  }) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        var search = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final query = search.trim().toLowerCase();
            final filtered = options.where((option) {
              if (query.isEmpty) return true;
              final english = option.name.toLowerCase().contains(query);
              final raw = option.rawName.toLowerCase().contains(query);
              final local =
                  option.localName?.toLowerCase().contains(query) ?? false;
              final type = geographyUnitTypeLabel(option.unitType)
                  .toLowerCase()
                  .contains(query);
              return english || raw || local || type;
            }).toList();
            return AlertDialog(
              title: Text('Select $label'),
              content: SizedBox(
                width: double.maxFinite,
                height: MediaQuery.of(context).size.height * 0.65,
                child: Column(
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: false,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: search.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  controller.clear();
                                  setDialogState(() => search = '');
                                },
                              ),
                        hintText: 'Search place name or Hindi name',
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (value) =>
                          setDialogState(() => search = value),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        query.isEmpty
                            ? 'Showing all ${filtered.length} places at this level'
                            : 'Showing ${filtered.length} of ${options.length} places',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('No matching place names.'),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final option = filtered[index];
                                final selected = option.key == selectedKey;
                                final hasLocal =
                                    option.localName != null &&
                                    option.localName!.trim().isNotEmpty &&
                                    option.localName!.trim() !=
                                        option.rawName.trim();
                                final subtitleParts = <String>[
                                  geographyUnitTypeLabel(option.unitType),
                                  if (hasLocal) option.localName!.trim(),
                                ];
                                return ListTile(
                                  dense: true,
                                  title: Text(option.name),
                                  subtitle: Text(subtitleParts.join(' · ')),
                                  trailing: selected
                                      ? const Icon(
                                          Icons.check_circle,
                                          color: Colors.green,
                                        )
                                      : null,
                                  onTap: () =>
                                      Navigator.of(dialogContext)
                                          .pop(option.key),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
    return result;
  }

  Widget _stateField() {
    final selected = _selectedStateOption;
    if (_states.length <= 1) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: InputDecorator(
          decoration: const InputDecoration(
            labelText: 'State',
            border: OutlineInputBorder(),
            suffixIcon: Icon(Icons.public_outlined),
          ),
          child: Text(selected?.name ?? 'Unavailable'),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () async {
          final key = await _showAreaSearchDialog(
            label: 'Choose state',
            options: _states,
            selectedKey: _selectedStateKey,
          );
          if (key != null) await _selectState(key);
        },
        child: InputDecorator(
          decoration: const InputDecoration(
            labelText: 'State',
            border: OutlineInputBorder(),
            suffixIcon: Icon(Icons.arrow_drop_down),
          ),
          child: Text(selected?.name ?? 'Choose state'),
        ),
      ),
    );
  }

  Widget _districtField() {
    final selected = _selectedDistrictOption;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _districts.isEmpty
            ? null
            : () async {
                final key = await _showAreaSearchDialog(
                  label: 'Choose district',
                  options: _districts,
                  selectedKey: _selectedDistrictKey,
                );
                if (key != null) await _selectDistrict(key);
              },
        child: InputDecorator(
          decoration: const InputDecoration(
            labelText: 'District',
            border: OutlineInputBorder(),
            suffixIcon: Icon(Icons.arrow_drop_down),
          ),
          child: Text(selected?.name ?? 'Choose district'),
        ),
      ),
    );
  }

  Widget _areaField(int index, _GeographyLevel level) {
    final selected = level.selectedOption;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: level.options.isEmpty
            ? null
            : () async {
                final key = await _showAreaSearchDialog(
                  label: level.label,
                  options: level.options,
                  selectedKey: level.selectedKey,
                );
                if (key != null) await _selectChild(index, key);
              },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: level.label,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.arrow_drop_down),
          ),
          child: Text(
            selected?.name ?? 'Choose ${level.label.toLowerCase()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedPath = _selectedPath();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 5),
            Text(
              widget.helperText,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_loading && _states.isEmpty)
              const Center(child: CircularProgressIndicator())
            else if (_error != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      clearCache();
                      setState(() => _loading = true);
                      _initialise();
                    },
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              )
            else if (_states.isEmpty)
              const Text(
                'No active states are available in the location directory.',
              )
            else ...[
              _stateField(),
              _districtField(),
              for (var i = 0; i < _levels.length; i++)
                _areaField(i, _levels[i]),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (_initialPathUnavailable) ...[
                const SizedBox(height: 4),
                Text(
                  'Your previously saved location does not have a verified path in the current official directory. It has not been changed. Select a new district and place only when you are ready to update it.',
                  style: TextStyle(color: Colors.deepOrange),
                ),
              ],
              if (_selectedDistrictKey != null && selectedPath.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Selected: $selectedPath',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed:
                      (_selectedDistrictKey == null &&
                          (_states.length <= 1 || _selectedStateKey == null))
                      ? null
                      : () {
                          setState(() {
                            if (_states.length > 1) {
                              _selectedStateKey = null;
                              _districts = [];
                            }
                            _selectedDistrictKey = null;
                            _levels = [];
                          });
                          _notifySelection();
                        },
                  icon: const Icon(Icons.clear),
                  label: const Text('Clear area'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
