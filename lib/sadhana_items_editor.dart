import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SadhanaItemDraft {
  final String itemType;
  final String optionValueId;
  final String label;
  final int durationMinutes;
  final String? savedItemId;

  const SadhanaItemDraft({
    required this.itemType,
    required this.optionValueId,
    required this.label,
    required this.durationMinutes,
    this.savedItemId,
  });

  Map<String, dynamic> toJson() => {
    'item_type': itemType,
    'option_value_id': optionValueId,
    'label_snapshot': label,
    'duration_minutes': durationMinutes,
  };
}

/// Reusable editor for book/seva rows in the daily Sadhana form.
/// A typed "Other" is published to the field's global catalogue when the user
/// confirms Add, then saved to this devotee's reusable list for future Sadhana.
class SadhanaItemsEditor extends StatefulWidget {
  final SupabaseClient client;
  final String? devoteeId;
  final String? sadhanaEntryId;
  final ValueChanged<List<SadhanaItemDraft>> onChanged;

  const SadhanaItemsEditor({
    super.key,
    required this.client,
    required this.devoteeId,
    required this.onChanged,
    this.sadhanaEntryId,
  });

  @override
  State<SadhanaItemsEditor> createState() => _SadhanaItemsEditorState();
}

class _SadhanaItemsEditorState extends State<SadhanaItemsEditor> {
  static String _savedItemsCacheKey(String devoteeId) =>
      'my_sadhna_saved_items_cache_v1_$devoteeId';

  bool _loading = true;
  String? _error;
  int _loadGeneration = 0;
  List<Map<String, dynamic>> _books = [];
  List<Map<String, dynamic>> _sevas = [];
  List<Map<String, dynamic>> _bookOptions = [];
  List<Map<String, dynamic>> _sevaOptions = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SadhanaItemsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.devoteeId != widget.devoteeId ||
        oldWidget.sadhanaEntryId != widget.sadhanaEntryId) {
      _load();
    }
  }

  List<Map<String, dynamic>> _asRows(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _cacheSavedItems(
    String devoteeId,
    List<Map<String, dynamic>> saved,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_savedItemsCacheKey(devoteeId), jsonEncode(saved));
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> _readCachedSavedItems(
    String devoteeId,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedItemsCacheKey(devoteeId));
      if (raw == null || raw.isEmpty) return <Map<String, dynamic>>[];
      return _asRows(jsonDecode(raw));
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _load() async {
    final devoteeId = widget.devoteeId?.trim();
    final requestGeneration = ++_loadGeneration;
    if (devoteeId == null || devoteeId.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = null;
        });
      }
      _notifyParent();
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        widget.client
            .from('option_values')
            .select('id,label,option_set_key')
            .eq('option_set_key', 'book')
            .eq('is_active', true)
            .order('label')
            .limit(1000),
        widget.client
            .from('option_values')
            .select('id,label,option_set_key')
            .eq('option_set_key', 'seva')
            .eq('is_active', true)
            .order('label')
            .limit(1000),
        widget.client
            .from('devotee_saved_sadhana_items')
            .select('id,item_type,option_value_id,label_snapshot,sort_order')
            .eq('devotee_id', devoteeId)
            .eq('is_active', true)
            .order('sort_order')
            .limit(500),
      ]);
      final bookOptions = _asRows(results[0]);
      final sevaOptions = _asRows(results[1]);
      final saved = _asRows(results[2]);
      await _cacheSavedItems(devoteeId, saved);
      final existing = widget.sadhanaEntryId == null
          ? <Map<String, dynamic>>[]
          : _asRows(
              await widget.client
                  .from('devotee_sadhana_entry_items')
                  .select(
                    'id,item_type,option_value_id,label_snapshot,duration_minutes',
                  )
                  .eq('sadhana_entry_id', widget.sadhanaEntryId!),
            );
      if (!mounted || requestGeneration != _loadGeneration) return;

      final existingByKey = <String, Map<String, dynamic>>{};
      for (final row in existing) {
        existingByKey['${row['item_type']}|${row['option_value_id']}'] = row;
      }
      final activeBookOptionIds = bookOptions
          .map((option) => option['id']?.toString())
          .whereType<String>()
          .toSet();
      final activeSevaOptionIds = sevaOptions
          .map((option) => option['id']?.toString())
          .whereType<String>()
          .toSet();

      final bookRows = <Map<String, dynamic>>[];
      final sevaRows = <Map<String, dynamic>>[];
      for (final row in saved) {
        final type = row['item_type']?.toString() ?? '';
        final optionId = row['option_value_id']?.toString() ?? '';
        final activeOptionIds = type == 'book'
            ? activeBookOptionIds
            : activeSevaOptionIds;
        final daily = existingByKey['$type|$optionId'];
        // Preserve already-recorded items for this entry even if the global option
        // was retired, while skipping unrecorded retired saved options.
        if (!activeOptionIds.contains(optionId) && daily == null) continue;
        final merged = <String, dynamic>{
          'saved_item_id': row['id'],
          'option_value_id': optionId,
          'label':
              daily?['label_snapshot'] ??
              row['label_snapshot'] ??
              'Unnamed item',
          'duration_minutes':
              (daily?['duration_minutes'] as num?)?.toInt() ?? 0,
        };
        if (type == 'book') bookRows.add(merged);
        if (type == 'seva') sevaRows.add(merged);
      }
      // Retain a historical item in the currently opened day even if its global
      // option has since been retired from future selection.
      for (final row in existing) {
        final type = row['item_type']?.toString() ?? '';
        final optionId = row['option_value_id']?.toString() ?? '';
        final already = saved.any(
          (s) =>
              s['item_type'] == type &&
              s['option_value_id']?.toString() == optionId,
        );
        if (!already) {
          final historical = <String, dynamic>{
            'saved_item_id': null,
            'option_value_id': optionId,
            'label': row['label_snapshot'] ?? 'Historical item',
            'duration_minutes': (row['duration_minutes'] as num?)?.toInt() ?? 0,
            'historical': true,
          };
          if (type == 'book') bookRows.add(historical);
          if (type == 'seva') sevaRows.add(historical);
        }
      }
      if (!mounted || requestGeneration != _loadGeneration) return;
      setState(() {
        _bookOptions = bookOptions;
        _sevaOptions = sevaOptions;
        _books = bookRows;
        _sevas = sevaRows;
        _loading = false;
      });
      _notifyParent();
    } catch (error) {
      final cachedSaved = await _readCachedSavedItems(devoteeId);
      if (!mounted || requestGeneration != _loadGeneration) return;
      final cachedBooks = <Map<String, dynamic>>[];
      final cachedSevas = <Map<String, dynamic>>[];
      for (final row in cachedSaved) {
        final type = row['item_type']?.toString() ?? '';
        final item = <String, dynamic>{
          'saved_item_id': row['id'],
          'option_value_id': row['option_value_id']?.toString() ?? '',
          'label': row['label_snapshot'] ?? 'Saved item',
          'duration_minutes': 0,
        };
        if (type == 'book') cachedBooks.add(item);
        if (type == 'seva') cachedSevas.add(item);
      }
      setState(() {
        _books = cachedBooks;
        _sevas = cachedSevas;
        _loading = false;
        _error = cachedBooks.isEmpty && cachedSevas.isEmpty
            ? error.toString()
            : null;
      });
      // Notify parent even when offline/unavailable so daily Sadhana saving is not blocked.
      _notifyParent();
    }
  }

  void _notifyParent() {
    final all = <SadhanaItemDraft>[];
    for (final row in [..._books, ..._sevas]) {
      final id = row['option_value_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      all.add(
        SadhanaItemDraft(
          itemType: _books.contains(row) ? 'book' : 'seva',
          optionValueId: id,
          label: row['label']?.toString() ?? '',
          durationMinutes: (row['duration_minutes'] as num?)?.toInt() ?? 0,
          savedItemId: row['saved_item_id']?.toString(),
        ),
      );
    }
    widget.onChanged(all);
  }

  Future<void> _addItem(String type) async {
    final options = type == 'book' ? _bookOptions : _sevaOptions;
    if (options.isEmpty) {
      _toast(
        'No active options are available. Check your connection or ask Super Admin.',
      );
      return;
    }
    String? selected = options.first['id']?.toString();
    final custom = TextEditingController();
    bool other = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(type == 'book' ? 'Add a book' : 'Add a seva'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Choose from shared options',
                ),
                items: [
                  ...options.map(
                    (row) => DropdownMenuItem<String>(
                      value: row['id'].toString(),
                      child: Text(
                        row['label'].toString(),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const DropdownMenuItem<String>(
                    value: '__other__',
                    child: Text('Other — add a new option'),
                  ),
                ],
                onChanged: (value) => setDialogState(() {
                  selected = value;
                  other = value == '__other__';
                }),
              ),
              if (other) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: custom,
                  maxLength: 140,
                  decoration: const InputDecoration(
                    labelText: 'Type the new name',
                    helperText: 'After adding, it becomes available to everyone in this field.',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Add to my Sadhana'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) {
      custom.dispose();
      return;
    }
    try {
      String optionId;
      String label;
      if (other) {
        final typed = custom.text.trim();
        if (typed.length < 2) throw StateError('Enter at least 2 characters.');
        final result = await widget.client.rpc(
          'my_sadhna_add_catalog_option',
          params: {'p_option_set_key': type, 'p_label': typed},
        );
        optionId = result.toString();
        label = typed;
      } else {
        optionId = selected ?? '';
        final matches = options
            .where((row) => row['id'].toString() == optionId)
            .toList();
        if (matches.isEmpty) throw StateError('Select an option.');
        label = matches.first['label'].toString();
      }
      final savedItemId = await widget.client.rpc(
        'my_sadhna_save_personal_sadhana_item',
        params: {
          'p_item_type': type,
          'p_option_value_id': optionId,
          'p_devotee_id': widget.devoteeId,
        },
      );
      if (!mounted) return;
      final target = type == 'book' ? _books : _sevas;
      if (!target.any(
        (row) => row['option_value_id']?.toString() == optionId,
      )) {
        setState(
          () => target.add({
            'saved_item_id': savedItemId.toString(),
            'option_value_id': optionId,
            'label': label,
            'duration_minutes': 0,
          }),
        );
      }
      if (other) {
        await _refreshOptions(type);
        _toast('Added "$label" to the shared catalogue for everyone.');
      }
      _notifyParent();
    } catch (error) {
      _toast('Could not add this item: $error');
    } finally {
      custom.dispose();
    }
  }

  Future<void> _refreshOptions(String type) async {
    final rows = _asRows(
      await widget.client
          .from('option_values')
          .select('id,label,option_set_key')
          .eq('option_set_key', type)
          .eq('is_active', true)
          .order('label')
          .limit(1000),
    );
    if (!mounted) return;
    setState(() {
      if (type == 'book') {
        _bookOptions = rows;
      } else {
        _sevaOptions = rows;
      }
    });
  }

  Future<void> _removeSaved(String type, Map<String, dynamic> row) async {
    final id = row['saved_item_id']?.toString();
    if (id == null || id.isEmpty) {
      _toast(
        'This historical item cannot be removed from its saved list here.',
      );
      return;
    }
    try {
      await widget.client.rpc(
        'my_sadhna_remove_personal_sadhana_item',
        params: {'p_saved_item_id': id, 'p_devotee_id': widget.devoteeId},
      );
      if (!mounted) return;
      setState(() => (type == 'book' ? _books : _sevas).remove(row));
      _notifyParent();
    } catch (error) {
      _toast('Could not remove the saved item: $error');
    }
  }

  void _changeDuration(String type, Map<String, dynamic> row, int minutes) {
    setState(() => row['duration_minutes'] = minutes);
    _notifyParent();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _section(
    String type,
    String title,
    IconData icon,
    List<Map<String, dynamic>> rows,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE8DED2)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: const Color(0xFFB45309)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _addItem(type),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
              ],
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'No saved items yet. Add the books or sevas you regularly perform.',
                ),
              ),
            ...rows.map(
              (row) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row['label']?.toString() ?? '',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (row['historical'] == true)
                            const Text(
                              'Historical entry',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 5,
                      child: _SadhanaDurationInput(
                        minutes:
                            (row['duration_minutes'] as num?)?.toInt() ?? 0,
                        onChanged: (value) => _changeDuration(type, row, value),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove from my saved daily list',
                      visualDensity: VisualDensity.compact,
                      onPressed:
                          row['saved_item_id'] == null ||
                              widget.sadhanaEntryId != null
                          ? null
                          : () => _removeSaved(type, row),
                      icon: const Icon(Icons.remove_circle_outline, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    if (_error != null)
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Book/seva options are unavailable: $_error'),
        ),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            'BOOK READING & SEVA',
            style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: .6),
          ),
        ),
        _section('book', 'Books read today', Icons.menu_book_outlined, _books),
        const SizedBox(height: 10),
        _section(
          'seva',
          'Seva performed today',
          Icons.volunteer_activism_outlined,
          _sevas,
        ),
      ],
    );
  }
}

class _SadhanaDurationInput extends StatefulWidget {
  final int minutes;
  final ValueChanged<int> onChanged;
  const _SadhanaDurationInput({required this.minutes, required this.onChanged});

  @override
  State<_SadhanaDurationInput> createState() => _SadhanaDurationInputState();
}

class _SadhanaDurationInputState extends State<_SadhanaDurationInput> {
  late final TextEditingController _hours;
  late final TextEditingController _minutes;

  @override
  void initState() {
    super.initState();
    _hours = TextEditingController(text: (widget.minutes ~/ 60).toString());
    _minutes = TextEditingController(text: (widget.minutes % 60).toString());
  }

  @override
  void didUpdateWidget(covariant _SadhanaDurationInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.minutes != widget.minutes) {
      final nextHours = (widget.minutes ~/ 60).toString();
      final nextMinutes = (widget.minutes % 60).toString();
      if (_hours.text != nextHours) _hours.text = nextHours;
      if (_minutes.text != nextMinutes) _minutes.text = nextMinutes;
    }
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  void _send() {
    final h = int.tryParse(_hours.text) ?? 0;
    final m = int.tryParse(_minutes.text) ?? 0;
    widget.onChanged((h * 60) + m.clamp(0, 59).toInt());
  }

  @override
  Widget build(BuildContext context) {
    final decoration = const InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 9),
      border: OutlineInputBorder(),
    );
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _hours,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: decoration.copyWith(labelText: 'Hr'),
            onChanged: (_) => _send(),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(':'),
        ),
        Expanded(
          child: TextField(
            controller: _minutes,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: decoration.copyWith(labelText: 'Min'),
            onChanged: (_) => _send(),
          ),
        ),
      ],
    );
  }
}
