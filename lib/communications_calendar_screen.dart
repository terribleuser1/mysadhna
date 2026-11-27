import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Area communications and location-specific Vaishnava calendar.
/// Mutations use SECURITY DEFINER RPCs; the database remains the authorization boundary.
class CommunicationsCalendarScreen extends StatefulWidget {
  final SupabaseClient client;

  const CommunicationsCalendarScreen({super.key, required this.client});

  @override
  State<CommunicationsCalendarScreen> createState() =>
      _CommunicationsCalendarScreenState();
}

class _CommunicationsCalendarScreenState
    extends State<CommunicationsCalendarScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _capabilities = <String, dynamic>{};
  List<Map<String, dynamic>> _geographiesForAnnouncements = [];
  List<Map<String, dynamic>> _announcementSubordinates = [];
  List<Map<String, dynamic>> _geographiesForEvents = [];
  List<Map<String, dynamic>> _commentableDevotees = [];
  List<Map<String, dynamic>> _announcements = [];
  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _calendarDays = [];
  List<Map<String, dynamic>> _comments = [];
  String? _selectedCommentDevoteeId;
  DateTime _selectedDate = DateTime.now();
  DateTime _loadedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String? _regionCode;
  String? _regionName;
  bool _calendarDataAvailable = false;
  String? _adminRegionOverride;
  List<String> _knownRegionCodes = const <String>[];
  int _loadGeneration = 0;
  int _monthLoadGeneration = 0;
  RealtimeChannel? _locationDataSubscription;

  String? get _effectiveCalendarRegionCode {
    if (!_canManageCalendar) return _regionCode;
    if (_adminRegionOverride != null) return _adminRegionOverride;
    if (_regionCode != null) return _regionCode;
    if (_knownRegionCodes.contains('IN-RJ')) return 'IN-RJ';
    return _knownRegionCodes.isNotEmpty ? _knownRegionCodes.first : 'IN-RJ';
  }

  bool get _isSuperAdmin => _capabilities['is_super_admin'] == true;
  bool get _canCreateComments => _capabilities['can_create_comments'] == true;
  bool get _canCreateAnnouncements =>
      _capabilities['can_create_announcements'] == true;
  bool get _canCreateEvents => _capabilities['can_create_events'] == true;
  bool get _canManageCalendar => _capabilities['can_manage_calendar'] == true;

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
    _loadAll();
    _subscribeToProfileLocation();
  }

  void _subscribeToProfileLocation() {
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) return;
    _locationDataSubscription = widget.client
        .channel('my-sadhna-profile-location-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted || widget.client.auth.currentUser?.id != userId)
              return;
            _loadedMonth = _monthStart(_selectedDate);
            _loadAll();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_area_events',
          callback: (payload) {
            if (!mounted || widget.client.auth.currentUser?.id != userId)
              return;
            _loadedMonth = _monthStart(_selectedDate);
            _loadAll();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_vaishnava_calendar_days',
          callback: (payload) {
            if (!mounted || widget.client.auth.currentUser?.id != userId)
              return;
            _loadedMonth = _monthStart(_selectedDate);
            _loadAll();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_area_announcements',
          callback: (payload) {
            if (!mounted || widget.client.auth.currentUser?.id != userId)
              return;
            _loadAll();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _locationDataSubscription?.unsubscribe();
    super.dispose();
  }

  Future<void> _resolveCalendarRegion() async {
    final result = await widget.client.rpc('my_sadhna_get_my_calendar_region');
    final rows = _rows(result);
    final row = rows.isEmpty ? <String, dynamic>{} : rows.first;
    _regionCode = row['region_code']?.toString();
    _regionName = row['region_name']?.toString();
    _calendarDataAvailable = row['calendar_data_available'] == true;
  }

  Future<void> _loadAll() async {
    final requestGeneration = ++_loadGeneration;
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final access = await widget.client.rpc(
        'my_sadhna_get_communications_capabilities',
      );
      if (!mounted ||
          requestGeneration != _loadGeneration ||
          widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      _capabilities = access is Map
          ? Map<String, dynamic>.from(access)
          : <String, dynamic>{};

      await _resolveCalendarRegion();
      if (!mounted ||
          requestGeneration != _loadGeneration ||
          widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }

      if (_canManageCalendar) {
        try {
          final regionRows = await widget.client
              .from('my_sadhna_vaishnava_calendar_days')
              .select('region_code')
              .limit(2500);
          final codes = _rows(regionRows)
              .map((row) => row['region_code']?.toString().trim() ?? '')
              .where((code) => code.isNotEmpty)
              .toSet();
          if (_regionCode != null && _regionCode!.trim().isNotEmpty) {
            codes.add(_regionCode!.trim());
          }
          if (_adminRegionOverride != null &&
              _adminRegionOverride!.trim().isNotEmpty) {
            codes.add(_adminRegionOverride!.trim());
          }
          final sorted = codes.toList()..sort();
          _knownRegionCodes = sorted;
        } catch (_) {
          _knownRegionCodes = _regionCode == null
              ? const <String>[]
              : <String>[_regionCode!];
        }
      }

      final noticeResult = await widget.client.rpc(
        'my_sadhna_list_area_announcements',
        params: {'p_limit': 100},
      );
      final eventResult = await widget.client.rpc(
        'my_sadhna_list_area_events',
        params: {
          'p_from': _monthStart(_loadedMonth).toUtc().toIso8601String(),
          'p_to': _nextMonth(_loadedMonth).toUtc().toIso8601String(),
          'p_limit': 250,
        },
      );
      final activeRegionCode = _effectiveCalendarRegionCode;
      dynamic calendarResult = <dynamic>[];
      if (activeRegionCode != null) {
        calendarResult = await widget.client.rpc(
          'my_sadhna_list_vaishnava_calendar_days',
          params: {
            'p_from': DateFormat('yyyy-MM-dd')
                .format(_monthStart(_loadedMonth)),
            'p_to': DateFormat('yyyy-MM-dd').format(
              _nextMonth(_loadedMonth).subtract(const Duration(days: 1)),
            ),
            'p_region_code': activeRegionCode,
          },
        );
      }
      if (!mounted ||
          requestGeneration != _loadGeneration ||
          widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      _announcements = _rows(noticeResult);
      _events = _rows(eventResult);
      _calendarDays = _rows(calendarResult);

      if (_canCreateAnnouncements) {
        try {
          _geographiesForAnnouncements = _rows(
            await widget.client.rpc(
              'my_sadhna_list_communication_geography',
              params: {'p_permission_code': 'announcements.create'},
            ),
          );
        } catch (_) {
          _geographiesForAnnouncements = [];
        }
        try {
          _announcementSubordinates = _rows(
            await widget.client.rpc('my_sadhna_list_announcement_subordinates'),
          );
        } catch (_) {
          _announcementSubordinates = [];
        }
      }
      if (_canCreateEvents) {
        try {
          _geographiesForEvents = _rows(
            await widget.client.rpc(
              'my_sadhna_list_communication_geography',
              params: {'p_permission_code': 'calendar.events.create'},
            ),
          );
        } catch (_) {
          _geographiesForEvents = [];
        }
      }
      if (_canCreateComments) {
        try {
          _commentableDevotees = _rows(
            await widget.client.rpc('my_sadhna_list_commentable_devotees'),
          );
          if (_selectedCommentDevoteeId == null &&
              _commentableDevotees.isNotEmpty) {
            _selectedCommentDevoteeId = _commentableDevotees.first['devotee_id']
                ?.toString();
          }
          await _loadComments();
        } catch (_) {
          _commentableDevotees = [];
        }
      }
      if (mounted &&
          requestGeneration == _loadGeneration &&
          widget.client.auth.currentUser?.id == expectedUserId) {
        setState(() => _loading = false);
      }
    } catch (error) {
      if (mounted &&
          requestGeneration == _loadGeneration &&
          widget.client.auth.currentUser?.id == expectedUserId) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  DateTime _monthStart(DateTime date) => DateTime(date.year, date.month);
  DateTime _nextMonth(DateTime date) => date.month == 12
      ? DateTime(date.year + 1)
      : DateTime(date.year, date.month + 1);

  Future<void> _loadMonth(DateTime date, {bool force = false}) async {
    final month = _monthStart(date);
    if (!force &&
        month.year == _loadedMonth.year &&
        month.month == _loadedMonth.month) {
      return;
    }
    final expectedUserId = widget.client.auth.currentUser?.id;
    final requestGeneration = _loadGeneration;
    final monthGeneration = ++_monthLoadGeneration;
    _loadedMonth = month;
    try {
      final eventResult = await widget.client.rpc(
        'my_sadhna_list_area_events',
        params: {
          'p_from': month.toUtc().toIso8601String(),
          'p_to': _nextMonth(month).toUtc().toIso8601String(),
          'p_limit': 250,
        },
      );
      final activeRegionCode = _effectiveCalendarRegionCode;
      dynamic calendarResult = <dynamic>[];
      if (activeRegionCode != null) {
        calendarResult = await widget.client.rpc(
          'my_sadhna_list_vaishnava_calendar_days',
          params: {
            'p_from': DateFormat('yyyy-MM-dd').format(month),
            'p_to': DateFormat('yyyy-MM-dd')
                .format(_nextMonth(month).subtract(const Duration(days: 1))),
            'p_region_code': activeRegionCode,
          },
        );
      }
      if (mounted &&
          requestGeneration == _loadGeneration &&
          monthGeneration == _monthLoadGeneration &&
          widget.client.auth.currentUser?.id == expectedUserId) {
        setState(() {
          _events = _rows(eventResult);
          _calendarDays = _rows(calendarResult);
        });
      }
    } catch (error) {
      if (requestGeneration == _loadGeneration &&
          monthGeneration == _monthLoadGeneration &&
          widget.client.auth.currentUser?.id == expectedUserId) {
        _showError('Could not load calendar month: $error');
      }
    }
  }

  Future<void> _loadComments() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    final requestGeneration = _loadGeneration;
    final targetId = _selectedCommentDevoteeId;
    if (targetId == null) {
      _comments = [];
      return;
    }
    final result = await widget.client.rpc(
      'my_sadhna_list_private_comments',
      params: {'p_target_devotee_id': targetId},
    );
    if (!mounted ||
        requestGeneration != _loadGeneration ||
        widget.client.auth.currentUser?.id != expectedUserId ||
        _selectedCommentDevoteeId != targetId) {
      return;
    }
    _comments = _rows(result);
    setState(() {});
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _showSuccess(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _dateText(dynamic value) {
    if (value == null) return '';
    try {
      return DateFormat('EEE, d MMM yyyy')
          .format(DateTime.parse(value.toString()).toLocal());
    } catch (_) {
      return value.toString();
    }
  }

  String _dateTimeText(dynamic value) {
    if (value == null) return '';
    try {
      return DateFormat('EEE, d MMM • h:mm a')
          .format(DateTime.parse(value.toString()).toLocal());
    } catch (_) {
      return value.toString();
    }
  }

  Map<String, dynamic>? get _selectedCalendarDay {
    final key = DateFormat('yyyy-MM-dd').format(_selectedDate);
    for (final row in _calendarDays) {
      if (row['calendar_date']?.toString() == key) return row;
    }
    return null;
  }

  List<Map<String, dynamic>> get _selectedDayEvents {
    return _events.where((event) {
      final raw = event['starts_at']?.toString();
      if (raw == null) return false;
      try {
        final date = DateTime.parse(raw).toLocal();
        return date.year == _selectedDate.year &&
            date.month == _selectedDate.month &&
            date.day == _selectedDate.day;
      } catch (_) {
        return false;
      }
    }).toList();
  }

  Future<void> _createAnnouncement() async {
    if (_geographiesForAnnouncements.isEmpty &&
        _announcementSubordinates.isEmpty) {
      _showError(
        'No authorized area or subordinate branch is assigned to your role.',
      );
      return;
    }
    final title = TextEditingController();
    final message = TextEditingController();
    DateTime? expiry;
    String targetMode = _geographiesForAnnouncements.isNotEmpty
        ? 'area'
        : 'subordinate';
    String? geographyId = _geographiesForAnnouncements.isNotEmpty
        ? _geographiesForAnnouncements.first['id']?.toString()
        : null;
    String? assignmentId = _announcementSubordinates.isNotEmpty
        ? _announcementSubordinates.first['assignment_id']?.toString()
        : null;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Publish announcement'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                TextField(
                  controller: message,
                  maxLines: 5,
                  maxLength: 5000,
                  decoration: const InputDecoration(labelText: 'Message'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: targetMode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Target type'),
                  items: [
                    if (_geographiesForAnnouncements.isNotEmpty)
                      const DropdownMenuItem(
                        value: 'area',
                        child: Text('Geographic area'),
                      ),
                    if (_announcementSubordinates.isNotEmpty)
                      const DropdownMenuItem(
                        value: 'subordinate',
                        child: Text('A subordinate and their reporting branch'),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => targetMode = value);
                  },
                ),
                const SizedBox(height: 8),
                if (targetMode == 'area')
                  DropdownButtonFormField<String>(
                    value: geographyId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Target area'),
                    items: _geographiesForAnnouncements
                        .map(
                          (g) => DropdownMenuItem<String>(
                            value: g['id']?.toString(),
                            child: Text(
                              '${g['name']} (${g['unit_type']})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => geographyId = value),
                  )
                else
                  DropdownButtonFormField<String>(
                    value: assignmentId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Select subordinate',
                    ),
                    items: _announcementSubordinates
                        .map(
                          (person) => DropdownMenuItem<String>(
                            value: person['assignment_id']?.toString(),
                            child: Text(
                              '${person['full_name'] ?? 'Devotee'} • ${person['role_name'] ?? 'Staff'} • ${person['area_name'] ?? ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => assignmentId = value),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: dialogContext,
                      initialDate:
                          expiry ??
                          DateTime.now().add(const Duration(days: 30)),
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) setDialogState(() => expiry = picked);
                  },
                  icon: const Icon(Icons.event_available_outlined),
                  label: Text(
                    expiry == null
                        ? 'No expiry date'
                        : 'Expires ${DateFormat('d MMM yyyy').format(expiry!)}',
                  ),
                ),
                if (expiry != null)
                  TextButton(
                    onPressed: () => setDialogState(() => expiry = null),
                    child: const Text('Clear expiry'),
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
              child: const Text('Publish'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) {
      title.dispose();
      message.dispose();
      return;
    }
    try {
      if (title.text.trim().isEmpty || message.text.trim().isEmpty) {
        throw Exception('Enter both a title and message.');
      }
      if (targetMode == 'area' && geographyId == null) {
        throw Exception('Select a geographic area.');
      }
      if (targetMode == 'subordinate' && assignmentId == null) {
        throw Exception('Select a subordinate.');
      }
      await widget.client.rpc(
        'my_sadhna_create_area_announcement',
        params: {
          'p_title': title.text.trim(),
          'p_message': message.text.trim(),
          'p_target_geography_unit_id': targetMode == 'area'
              ? geographyId
              : null,
          'p_valid_until': expiry == null
              ? null
              : DateFormat('yyyy-MM-dd').format(expiry!),
          'p_target_role_assignment_id': targetMode == 'subordinate'
              ? assignmentId
              : null,
        },
      );
      await _loadAll();
      _showSuccess(
        targetMode == 'area' ? 'Announcement published for the selected area.' : 'Announcement published for the selected subordinate and reporting branch.',
      );
    } catch (error) {
      _showError('Could not publish announcement: $error');
    } finally {
      title.dispose();
      message.dispose();
    }
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 1095)),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _createEvent() async {
    if (_geographiesForEvents.isEmpty) {
      _showError('No authorized event area is assigned to your role.');
      return;
    }
    final title = TextEditingController();
    final description = TextEditingController();
    final venue = TextEditingController();
    final location = TextEditingController();
    const categories = <String>[
      'Ekadashi',
      'Festival',
      'Temple Program',
      'Sankirtan / Outreach',
      'Other Local Event',
    ];
    String category = categories.first;
    String? geographyId = _geographiesForEvents.first['id']?.toString();
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    DateTime startsAt = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      18,
      0,
    );
    DateTime endsAt = startsAt.add(const Duration(hours: 2));
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Create local event'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  maxLength: 160,
                  decoration: const InputDecoration(labelText: 'Event title'),
                ),
                TextField(
                  controller: description,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: categories
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => category = v ?? categories.first),
                ),
                DropdownButtonFormField<String>(
                  value: geographyId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Target area'),
                  items: _geographiesForEvents
                      .map(
                        (g) => DropdownMenuItem<String>(
                          value: g['id']?.toString(),
                          child: Text(
                            '${g['name']} (${g['unit_type']})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => geographyId = v),
                ),
                TextField(
                  controller: venue,
                  decoration: const InputDecoration(labelText: 'Venue'),
                ),
                TextField(
                  controller: location,
                  decoration: const InputDecoration(
                    labelText: 'Address / directions',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final value = await _pickDateTime(startsAt);
                    if (value != null)
                      setDialogState(() {
                        startsAt = value;
                        if (endsAt.isBefore(startsAt))
                          endsAt = startsAt.add(const Duration(hours: 2));
                      });
                  },
                  icon: const Icon(Icons.schedule),
                  label: Text(
                    'Starts: ${DateFormat('d MMM yyyy, h:mm a').format(startsAt)}',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final value = await _pickDateTime(endsAt);
                    if (value != null) setDialogState(() => endsAt = value);
                  },
                  icon: const Icon(Icons.event_available),
                  label: Text(
                    'Ends: ${DateFormat('d MMM yyyy, h:mm a').format(endsAt)}',
                  ),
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
              child: const Text('Create event'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) {
      title.dispose();
      description.dispose();
      venue.dispose();
      location.dispose();
      return;
    }
    try {
      await widget.client.rpc(
        'my_sadhna_create_area_event',
        params: {
          'p_title': title.text.trim(),
          'p_description': description.text.trim(),
          'p_category': category,
          'p_starts_at': startsAt.toUtc().toIso8601String(),
          'p_ends_at': endsAt.toUtc().toIso8601String(),
          'p_venue': venue.text.trim(),
          'p_location_details': location.text.trim(),
          'p_target_geography_unit_id': geographyId,
        },
      );
      await _loadAll();
      _showSuccess('Local event created.');
    } catch (error) {
      _showError('Could not create event: $error');
    } finally {
      title.dispose();
      description.dispose();
      venue.dispose();
      location.dispose();
    }
  }

  Future<void> _cancelEvent(String eventId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this event?'),
        content: const Text(
          'The event will be hidden from the area calendar. Its record will be retained.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep event'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel event'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.client.rpc(
        'my_sadhna_cancel_area_event',
        params: {'p_event_id': eventId},
      );
      await _loadAll();
      _showSuccess('Event cancelled.');
    } catch (error) {
      _showError('Could not cancel event: $error');
    }
  }

  Future<void> _addPrivateComment() async {
    final targetId = _selectedCommentDevoteeId;
    if (targetId == null) return;
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add private counselling comment'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 6,
          maxLength: 10000,
          decoration: const InputDecoration(
            hintText: 'Only you, your reporting superiors and Super Admin can read this comment.',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save privately'),
          ),
        ],
      ),
    );
    if (saved == true) {
      try {
        await widget.client.rpc(
          'my_sadhna_create_private_comment',
          params: {
            'p_target_devotee_id': targetId,
            'p_comment_text': controller.text.trim(),
          },
        );
        await _loadComments();
        _showSuccess('Private comment saved.');
      } catch (error) {
        _showError('Could not save private comment: $error');
      }
    }
    controller.dispose();
  }

  Future<void> _editPrivateComment(Map<String, dynamic> comment) async {
    final controller = TextEditingController(
      text: comment['comment_text']?.toString() ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit private comment'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 6,
          maxLength: 10000,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save changes'),
          ),
        ],
      ),
    );
    if (saved == true) {
      try {
        await widget.client.rpc(
          'my_sadhna_update_private_comment',
          params: {
            'p_comment_id': comment['id']?.toString(),
            'p_comment_text': controller.text.trim(),
          },
        );
        await _loadComments();
        _showSuccess('Comment updated.');
      } catch (error) {
        _showError('Could not update comment: $error');
      }
    }
    controller.dispose();
  }

  Future<void> _mapStateCalendarRegion() async {
    if (!_canManageCalendar) return;
    try {
      final stateRows = _rows(
        await widget.client
            .from('geographic_units')
            .select('id, name, lgd_code')
            .eq('unit_type', 'state')
            .eq('is_active', true)
            .order('name')
            .limit(100),
      );
      if (!mounted) return;
      if (stateRows.isEmpty) {
        _showError('No active states found in the geography directory.');
        return;
      }
      String selectedStateId = stateRows.first['id'].toString();
      var codeInput = _effectiveCalendarRegionCode ?? 'IN-RJ';
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Map state to calendar region'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedStateId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'State',
                      border: OutlineInputBorder(),
                    ),
                    items: stateRows
                        .map(
                          (row) => DropdownMenuItem<String>(
                            value: row['id'].toString(),
                            child: Text(row['name']?.toString() ?? 'State'),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedStateId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: codeInput,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Region code (e.g. IN-RJ, IN-UP)',
                      helperText: '2–24 uppercase letters, numbers or hyphens.',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => codeInput = value,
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
      final code = codeInput.trim().toUpperCase();
      if (saved != true) return;
      if (!RegExp(r'^[A-Z0-9-]{2,24}$').hasMatch(code)) {
        _showError('Enter a valid region code (e.g. IN-RJ or IN-UP).');
        return;
      }
      await widget.client.rpc(
        'my_sadhna_admin_set_calendar_region',
        params: {
          'p_state_geography_unit_id': selectedStateId,
          'p_region_code': code,
        },
      );
      _adminRegionOverride = code;
      await _loadAll();
      _showSuccess('State calendar region mapped to $code.');
    } catch (error) {
      _showError('Could not save calendar region mapping: $error');
    }
  }

  Future<void> _editCalendarDay() async {
    final current = _selectedCalendarDay ?? <String, dynamic>{};
    final regionCode = TextEditingController(
      text:
          current['region_code']?.toString() ??
          _effectiveCalendarRegionCode ??
          'IN-RJ',
    );
    final masa = TextEditingController(text: current['masa']?.toString() ?? '');
    final paksha = TextEditingController(
      text: current['paksha']?.toString() ?? '',
    );
    final tithi = TextEditingController(
      text: current['tithi']?.toString() ?? '',
    );
    final nakshatra = TextEditingController(
      text: current['nakshatra']?.toString() ?? '',
    );
    final festival = TextEditingController(
      text: current['festival_name']?.toString() ?? '',
    );
    final fasting = TextEditingController(
      text: current['fasting_instruction']?.toString() ?? '',
    );
    final paranaStart = TextEditingController(
      text: current['parana_start']?.toString() ?? '',
    );
    final paranaEnd = TextEditingController(
      text: current['parana_end']?.toString() ?? '',
    );
    final source = TextEditingController(
      text: current['source_name']?.toString() ?? '',
    );
    final reference = TextEditingController(
      text: current['source_reference']?.toString() ?? '',
    );
    bool published = current['is_published'] == true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(
            'Vaishnava calendar • ${DateFormat('d MMM yyyy').format(_selectedDate)}',
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: regionCode,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Region code * (e.g. IN-RJ, IN-UP)',
                    ),
                  ),
                  TextField(
                    controller: masa,
                    decoration: const InputDecoration(labelText: 'Masa'),
                  ),
                  TextField(
                    controller: paksha,
                    decoration: const InputDecoration(labelText: 'Paksha'),
                  ),
                  TextField(
                    controller: tithi,
                    decoration: const InputDecoration(labelText: 'Tithi'),
                  ),
                  TextField(
                    controller: nakshatra,
                    decoration: const InputDecoration(
                      labelText: 'Nakshatra (optional)',
                    ),
                  ),
                  TextField(
                    controller: festival,
                    decoration: const InputDecoration(
                      labelText: 'Festival / observance',
                    ),
                  ),
                  TextField(
                    controller: fasting,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Fasting / vrata instructions',
                    ),
                  ),
                  TextField(
                    controller: paranaStart,
                    decoration: const InputDecoration(
                      labelText: 'Parana starts (HH:mm, optional)',
                    ),
                  ),
                  TextField(
                    controller: paranaEnd,
                    decoration: const InputDecoration(
                      labelText: 'Parana ends (HH:mm, optional)',
                    ),
                  ),
                  TextField(
                    controller: source,
                    decoration: const InputDecoration(
                      labelText: 'Verified source name *',
                    ),
                  ),
                  TextField(
                    controller: reference,
                    decoration: const InputDecoration(
                      labelText: 'Source reference / URL',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Publish to devotees'),
                    value: published,
                    onChanged: (value) =>
                        setDialogState(() => published = value),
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
              child: const Text('Save calendar day'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      try {
        String? timeValue(TextEditingController c) {
          final value = c.text.trim();
          if (value.isEmpty) return null;
          if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$')
              .hasMatch(value)) {
            throw FormatException('Use HH:mm or HH:mm:ss for parana time.');
          }
          return value.length == 5 ? '$value:00' : value;
        }

        final savedRegionCode = regionCode.text.trim().toUpperCase();
        await widget.client.rpc(
          'my_sadhna_admin_upsert_vaishnava_calendar_day',
          params: {
            'p_calendar_date': DateFormat('yyyy-MM-dd').format(_selectedDate),
            'p_region_code': savedRegionCode,
            'p_masa': masa.text.trim(),
            'p_paksha': paksha.text.trim(),
            'p_tithi': tithi.text.trim(),
            'p_nakshatra': nakshatra.text.trim(),
            'p_festival_name': festival.text.trim(),
            'p_fasting_instruction': fasting.text.trim(),
            'p_parana_start': timeValue(paranaStart),
            'p_parana_end': timeValue(paranaEnd),
            'p_source_name': source.text.trim(),
            'p_source_reference': reference.text.trim(),
            'p_is_published': published,
          },
        );
        _adminRegionOverride = savedRegionCode;
        await _loadAll();
        _showSuccess('Calendar day saved.');
      } catch (error) {
        _showError('Could not save calendar day: $error');
      }
    }
    for (final controller in [
      regionCode,
      masa,
      paksha,
      tithi,
      nakshatra,
      festival,
      fasting,
      paranaStart,
      paranaEnd,
      source,
      reference,
    ]) {
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Communications & Calendar')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 42),
                const SizedBox(height: 12),
                const Text('Could not load communications data.'),
                const SizedBox(height: 8),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _loadAll,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Communications & Calendar'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(icon: Icon(Icons.calendar_month), text: 'Calendar'),
              Tab(icon: Icon(Icons.event), text: 'Local events'),
              Tab(icon: Icon(Icons.campaign_outlined), text: 'Area notices'),
              Tab(icon: Icon(Icons.lock_outline), text: 'Private comments'),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loadAll,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: TabBarView(
          children: [
            _buildCalendarTab(),
            _buildEventsTab(),
            _buildAnnouncementsTab(),
            _buildCommentsTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarTab() {
    final day = _selectedCalendarDay;
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Vaishnava Calendar',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              if (_canManageCalendar) ...[
                IconButton.filledTonal(
                  onPressed: _mapStateCalendarRegion,
                  icon: const Icon(Icons.map_outlined),
                  tooltip: 'Map state to calendar region',
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  onPressed: _editCalendarDay,
                  icon: const Icon(Icons.edit_calendar_outlined),
                  tooltip: 'Manage selected date',
                ),
              ],
            ],
          ),
          if (_canManageCalendar && _knownRegionCodes.length > 1) ...[
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final currentRegion = _effectiveCalendarRegionCode;
                final regionOptions = <String>{
                  ..._knownRegionCodes,
                  if (currentRegion != null && currentRegion.trim().isNotEmpty)
                    currentRegion.trim(),
                }.toList()..sort();
                return DropdownButtonFormField<String>(
                  key: ValueKey<String>(currentRegion ?? ''),
                  initialValue: currentRegion,
                  decoration: const InputDecoration(
                    labelText: 'Admin calendar region view',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: regionOptions
                      .map(
                        (code) => DropdownMenuItem<String>(
                          value: code,
                          child: Text(code),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value == null || value == currentRegion) {
                      return;
                    }
                    setState(() => _adminRegionOverride = value);
                    _loadMonth(_selectedDate, force: true);
                  },
                );
              },
            ),
          ],
          Text(
            _effectiveCalendarRegionCode == null
                ? 'Set your residential location in your profile to load its regional calendar.'
                : 'Regional calendar: ${_regionName ?? _effectiveCalendarRegionCode} ($_effectiveCalendarRegionCode). ${_calendarDataAvailable || _calendarDays.isNotEmpty ? 'Verified calendar data is available.' : 'Verified calendar data has not yet been published.'}',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 8),
          Card(
            child: CalendarDatePicker(
              initialDate: _selectedDate,
              firstDate: DateTime(2020),
              lastDate: DateTime(2035, 12, 31),
              onDateChanged: (value) async {
                setState(() => _selectedDate = value);
                await _loadMonth(value);
              },
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: day == null
                  ? const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'No verified calendar entry for this date.',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Super Admin can add a day using a verified Vaishnava calendar source.',
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat('EEEE, d MMMM yyyy').format(_selectedDate),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const Divider(height: 20),
                        _calendarValue('Masa', day['masa']),
                        _calendarValue('Paksha', day['paksha']),
                        _calendarValue('Tithi', day['tithi']),
                        _calendarValue('Nakshatra', day['nakshatra']),
                        _calendarValue(
                          'Festival / observance',
                          day['festival_name'],
                        ),
                        _calendarValue(
                          'Fasting instructions',
                          day['fasting_instruction'],
                        ),
                        _calendarValue('Parana', _paranaText(day)),
                        const Divider(height: 18),
                        Text(
                          'Source: ${day['source_name'] ?? ''}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.black54,
                          ),
                        ),
                        if ((day['source_reference']?.toString() ?? '')
                            .isNotEmpty)
                          SelectableText(
                            day['source_reference'].toString(),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.blueGrey,
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Events on ${DateFormat('d MMM yyyy').format(_selectedDate)}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          if (_selectedDayEvents.isEmpty)
            const Text(
              'No local events on this date.',
              style: TextStyle(color: Colors.black54),
            )
          else
            ..._selectedDayEvents.map(_eventCard),
        ],
      ),
    );
  }

  Widget _calendarValue(String label, dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  String _paranaText(Map<String, dynamic> day) {
    final start = day['parana_start']?.toString() ?? '';
    final end = day['parana_end']?.toString() ?? '';
    if (start.isEmpty && end.isEmpty) return '';
    if (start.isEmpty) return 'Until $end';
    if (end.isEmpty) return 'From $start';
    return '$start – $end';
  }

  Widget _buildEventsTab() {
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Events in your assigned area',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (_canCreateEvents)
                FilledButton.icon(
                  onPressed: _createEvent,
                  icon: const Icon(Icons.add),
                  label: const Text('Create'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_events.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 30),
              child: Center(
                child: Text(
                  'No local events are scheduled for this month.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            ..._events.map(_eventCard),
        ],
      ),
    );
  }

  Widget _eventCard(Map<String, dynamic> event) {
    final start = event['starts_at'];
    final area = event['area_name']?.toString() ?? 'Assigned area';
    final venue = event['venue']?.toString() ?? '';
    final description = event['description']?.toString() ?? '';
    final eventId = event['id']?.toString();
    final canCancel = event['can_cancel'] == true || _isSuperAdmin;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    event['title']?.toString() ?? 'Local event',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  event['category']?.toString() ?? '',
                  style: const TextStyle(fontSize: 10, color: Colors.black54),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _dateTimeText(start),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            if (event['ends_at'] != null)
              Text(
                'Until ${_dateTimeText(event['ends_at'])}',
                style: const TextStyle(fontSize: 11, color: Colors.black54),
              ),
            if (venue.isNotEmpty)
              Text('Venue: $venue', style: const TextStyle(fontSize: 12)),
            Text(
              'Area: $area',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            if (description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(description),
              ),
            if ((event['location_details']?.toString() ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  event['location_details'].toString(),
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ),
            if (canCancel && eventId != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _cancelEvent(eventId),
                  icon: const Icon(Icons.event_busy_outlined, size: 16),
                  label: const Text('Cancel event'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAnnouncementsTab() {
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Announcements for your area',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (_canCreateAnnouncements)
                FilledButton.icon(
                  onPressed: _createAnnouncement,
                  icon: const Icon(Icons.add),
                  label: const Text('Publish'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_announcements.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 30),
              child: Center(
                child: Text(
                  'No active announcements for your area.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            ..._announcements.map(
              (notice) => Card(
                margin: const EdgeInsets.symmetric(vertical: 5),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        notice['title']?.toString() ?? 'Announcement',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(notice['message']?.toString() ?? ''),
                      const SizedBox(height: 8),
                      Text(
                        '${notice['area_name'] ?? 'Area'} • ${notice['author_name'] ?? 'Coordinator'} • ${_dateText(notice['created_at'])}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.black54,
                        ),
                      ),
                      if (notice['valid_until'] != null)
                        Text(
                          'Valid until ${_dateText(notice['valid_until'])}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black54,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCommentsTab() {
    if (!_canCreateComments) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Private counselling comments are available only to authorized counsellors and their reporting superiors.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadComments,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Private counselling comments',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          const Text(
            'Visible only to the author, the author’s superior chain and Super Admin. The devotee who is the subject cannot read these comments.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _selectedCommentDevoteeId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Select devotee',
              border: OutlineInputBorder(),
            ),
            items: _commentableDevotees
                .map(
                  (d) => DropdownMenuItem<String>(
                    value: d['devotee_id']?.toString(),
                    child: Text(
                      '${d['full_name'] ?? 'Devotee'} • ${d['devotee_code'] ?? ''}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (value) async {
              setState(() => _selectedCommentDevoteeId = value);
              await _loadComments();
            },
          ),
          const SizedBox(height: 8),
          if (_selectedCommentDevoteeId != null)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _addPrivateComment,
                icon: const Icon(Icons.lock_outline),
                label: const Text('Add private comment'),
              ),
            ),
          const SizedBox(height: 6),
          if (_commentableDevotees.isEmpty)
            const Text(
              'No devotees are currently available within your comment-management scope.',
              style: TextStyle(color: Colors.black54),
            )
          else if (_comments.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Center(
                child: Text('No private comments for this devotee yet.'),
              ),
            )
          else
            ..._comments.map((comment) {
              final canEdit = comment['can_edit'] == true;
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 5),
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.lock,
                            size: 14,
                            color: Colors.black54,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              comment['author_name']?.toString() ??
                                  'Staff member',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Text(
                            _dateText(comment['created_at']),
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(comment['comment_text']?.toString() ?? ''),
                      if (canEdit)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => _editPrivateComment(comment),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('Edit'),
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
