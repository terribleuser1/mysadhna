import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import 'additional_guidance_screen.dart';

/// Entry point button shown only to accounts with sadhana.record_assisted.
class AssistedSadhanaWorkspaceButton extends StatefulWidget {
  final SupabaseClient client;
  const AssistedSadhanaWorkspaceButton({super.key, required this.client});

  @override
  State<AssistedSadhanaWorkspaceButton> createState() =>
      _AssistedSadhanaWorkspaceButtonState();
}

class _AssistedSadhanaWorkspaceButtonState
    extends State<AssistedSadhanaWorkspaceButton> {
  late Future<bool> _permission;

  @override
  void initState() {
    super.initState();
    _permission = _checkPermission();
  }

  @override
  void didUpdateWidget(covariant AssistedSadhanaWorkspaceButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _permission = _checkPermission();
    }
  }

  Future<bool> _checkPermission() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    try {
      final results = await Future.wait([
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'sadhana.record_assisted'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'devotees.manage'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'devotees.view'},
        ),
        widget.client.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'sadhana.view'},
        ),
      ]);
      if (widget.client.auth.currentUser?.id != expectedUserId) return false;
      return results.every((value) => value == true);
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _permission,
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return IconButton(
          tooltip: 'Manual Devotees & Bulk Sadhana',
          icon: const Icon(Icons.groups_2_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => AssistedSadhanaWorkspace(client: widget.client),
            ),
          ),
        );
      },
    );
  }
}

class AssistedSadhanaWorkspace extends StatefulWidget {
  final SupabaseClient client;
  const AssistedSadhanaWorkspace({super.key, required this.client});

  @override
  State<AssistedSadhanaWorkspace> createState() =>
      _AssistedSadhanaWorkspaceState();
}

class _AssistedSadhanaWorkspaceState extends State<AssistedSadhanaWorkspace>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _query = '';
  List<Map<String, dynamic>> _devotees = [];
  List<Map<String, dynamic>> _areas = [];
  List<Map<String, dynamic>> _professionOptions = [];
  List<Map<String, dynamic>> _educationOptions = [];
  final Set<String> _selectedDevotees = {};

  int _bulkMode = 0; // 0 = one date / many devotees; 1 = date range.
  DateTime _startDate = _istTodayDate();
  DateTime _endDate = _istTodayDate();

  static DateTime _istTodayDate() {
    final ist = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return DateTime(ist.year, ist.month, ist.day);
  }

  List<_BulkSadhanaRow> _bulkRows = [];
  final Set<String> _lockedFields = {};
  final Map<String, TextEditingController> _controllers = {};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _loadWorkspace();
  }

  @override
  void dispose() {
    _tabs.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _asRows(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _loadWorkspace() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      // Await the mixed Supabase query builders individually. Their concrete
      // builder types differ, so putting them directly into Future.wait causes
      // Dart to infer an unusable common element type.
      final geographyResult = await widget.client.rpc(
        'my_sadhna_list_manageable_geography',
      );
      final devoteesResult = await widget.client.rpc(
        'my_sadhna_list_manageable_devotees',
      );
      final professionResult = await widget.client
          .from('option_values')
          .select('id,label')
          .eq('option_set_key', 'profession')
          .eq('is_active', true)
          .order('label');
      final educationResult = await widget.client
          .from('option_values')
          .select('id,label')
          .eq('option_set_key', 'education')
          .eq('is_active', true)
          .order('label');
      if (!mounted) return;
      setState(() {
        _areas = _asRows(geographyResult);
        _devotees = _asRows(devoteesResult);
        _professionOptions = _asRows(professionResult);
        _educationOptions = _asRows(educationResult);
        final visibleIds = _devotees.map((d) => d['id'].toString()).toSet();
        _selectedDevotees.removeWhere((id) => !visibleIds.contains(id));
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

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<DateTime?> _pickDate(DateTime initial) async {
    final istToday = _istTodayDate();
    return showDatePicker(
      context: context,
      initialDate: initial.isAfter(istToday) ? istToday : initial,
      firstDate: DateTime(2000),
      lastDate: istToday,
    );
  }

  Future<void> _issueAccountClaimCode(Map<String, dynamic> devotee) async {
    final emailController = TextEditingController();
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Generate Account Claim Code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Devotee: ${devotee['full_name'] ?? 'Devotee'}'),
            const SizedBox(height: 10),
            TextField(
              controller: emailController,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Devotee email address *',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Enter the email address the devotee will use to sign in. The code can be redeemed only by that verified email account and expires after 7 days.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = emailController.text.trim().toLowerCase();
              if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value))
                return;
              Navigator.pop(dialogContext, value);
            },
            child: const Text('Generate code'),
          ),
        ],
      ),
    );
    emailController.dispose();
    if (email == null || email.isEmpty) return;

    try {
      final response = await widget.client.functions.invoke(
        'devotee-account-claim',
        body: {
          'action': 'create',
          'devotee_id': devotee['id'].toString(),
          'email': email,
        },
      );
      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
      if (response.status < 200 ||
          response.status >= 300 ||
          data['success'] != true) {
        throw StateError(
          data['error']?.toString() ?? 'Could not generate the claim code.',
        );
      }
      if (!mounted) return;
      final code = data['claim_code']?.toString() ?? '';
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('One-time Claim Code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${data['devotee_name'] ?? 'Devotee'} • ${data['devotee_code'] ?? ''}',
              ),
              const SizedBox(height: 12),
              SelectableText(
                code,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              Text('Issued for: $email', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              const Text(
                'Share this code directly with the devotee through a trusted channel. It is shown only now, expires in 7 days and becomes invalid after one successful claim.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                _toast(
                  'Claim code copied. Share it only with the intended devotee.',
                );
              },
              child: const Text('Copy code'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (error) {
      _toast('Could not generate account claim code: $error', error: true);
    }
  }

  Future<void> _addManualDevotee() async {
    if (_areas.isEmpty) {
      _toast(
        'No areas are assigned to your role yet. Ask Super Admin to finish the geography import and area assignment.',
        error: true,
      );
      return;
    }
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final customProfessionCtrl = TextEditingController();
    final customEducationCtrl = TextEditingController();
    DateTime? dob;
    String? selectedArea = _areas.first['id']?.toString();
    String? gender = 'male';
    String? profession;
    String? education;
    bool isSaving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: !isSaving,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create Manual Devotee'),
          content: SizedBox(
            width: 540,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Full name *',
                      ),
                      validator: (v) => (v == null || v.trim().length < 2)
                          ? 'Enter full name'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: selectedArea,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'My Area *'),
                      items: _areas.map((area) {
                        final label =
                            '${area['name']}  •  ${area['unit_type']}';
                        return DropdownMenuItem(
                          value: area['id'].toString(),
                          child: Text(label, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (value) =>
                          setDialogState(() => selectedArea = value),
                      validator: (v) => v == null ? 'Select area' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(15),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Mobile number (optional)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: gender,
                      decoration: const InputDecoration(labelText: 'Gender'),
                      items: const [
                        DropdownMenuItem(value: 'male', child: Text('Male')),
                        DropdownMenuItem(
                          value: 'female',
                          child: Text('Female'),
                        ),
                        DropdownMenuItem(
                          value: 'other',
                          child: Text('Other / Not specified'),
                        ),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => gender = value),
                    ),
                    const SizedBox(height: 10),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        dob == null
                            ? 'Date of birth (optional)'
                            : 'Date of birth: ${DateFormat('dd MMM yyyy').format(dob!)}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.calendar_month),
                        onPressed: () async {
                          final picked = await _pickDate(
                            dob ?? DateTime(2000, 1, 1),
                          );
                          if (picked != null)
                            setDialogState(() => dob = picked);
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: profession,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Profession',
                      ),
                      items: [
                        ..._professionOptions.map(
                          (o) => DropdownMenuItem(
                            value: o['label'].toString(),
                            child: Text(o['label'].toString()),
                          ),
                        ),
                        const DropdownMenuItem(
                          value: '__other__',
                          child: Text('Other — type a new option'),
                        ),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => profession = value),
                    ),
                    if (profession == '__other__') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: customProfessionCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'New profession name',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: education,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Education'),
                      items: [
                        ..._educationOptions.map(
                          (o) => DropdownMenuItem(
                            value: o['label'].toString(),
                            child: Text(o['label'].toString()),
                          ),
                        ),
                        const DropdownMenuItem(
                          value: '__other__',
                          child: Text('Other — type a new option'),
                        ),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => education = value),
                    ),
                    if (education == '__other__') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: customEducationCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'New education name',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: addressCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Address / locality details (optional)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'No email, Google account or password is created. The devotee receives a permanent My Sadhna ID and can claim this same record later.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: isSaving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate() ||
                          selectedArea == null)
                        return;
                      setDialogState(() => isSaving = true);
                      try {
                        var professionValue = profession == '__other__'
                            ? customProfessionCtrl.text.trim()
                            : (profession ?? '');
                        var educationValue = education == '__other__'
                            ? customEducationCtrl.text.trim()
                            : (education ?? '');
                        if (profession == '__other__' &&
                            professionValue.length < 2) {
                          setDialogState(() => isSaving = false);
                          _toast('Type the new profession name.', error: true);
                          return;
                        }
                        if (education == '__other__' &&
                            educationValue.length < 2) {
                          setDialogState(() => isSaving = false);
                          _toast('Type the new education name.', error: true);
                          return;
                        }
                        final result = await widget.client.rpc(
                          'my_sadhna_create_manual_devotee',
                          params: {
                            'p_full_name': nameCtrl.text.trim(),
                            'p_geography_unit_id': selectedArea,
                            'p_phone_number': phoneCtrl.text.trim().isEmpty
                                ? null
                                : phoneCtrl.text.trim(),
                            'p_gender': gender,
                            'p_date_of_birth': dob == null
                                ? null
                                : DateFormat('yyyy-MM-dd').format(dob!),
                            'p_profession':
                                professionValue.isEmpty ||
                                    profession == '__other__' &&
                                        professionValue.isEmpty
                                ? null
                                : professionValue,
                            'p_education': educationValue.isEmpty
                                ? null
                                : educationValue,
                            'p_address': addressCtrl.text.trim().isEmpty
                                ? null
                                : addressCtrl.text.trim(),
                            'p_city': _areas
                                .firstWhere(
                                  (a) => a['id'].toString() == selectedArea,
                                )['name']
                                .toString(),
                            'p_state': null,
                          },
                        );
                        // Promote typed Other values to shared catalogue options only after
                        // the devotee record was successfully created.
                        var sharedOptionWarning = false;
                        final optionsToPublish = <MapEntry<String, String>>[];
                        if (profession == '__other__') {
                          optionsToPublish.add(
                            MapEntry('profession', professionValue),
                          );
                        }
                        if (education == '__other__') {
                          optionsToPublish.add(
                            MapEntry('education', educationValue),
                          );
                        }
                        for (final option in optionsToPublish) {
                          try {
                            await widget.client.rpc(
                              'my_sadhna_add_catalog_option',
                              params: {
                                'p_option_set_key': option.key,
                                'p_label': option.value,
                                'p_scope_key': '',
                              },
                            );
                          } catch (_) {
                            sharedOptionWarning = true;
                          }
                        }
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        final map = result is Map
                            ? Map<String, dynamic>.from(result)
                            : <String, dynamic>{};
                        _toast(
                          sharedOptionWarning
                              ? 'Created ${map['devotee_code'] ?? 'devotee record'}, but a custom option could not be shared. Add it later in the global catalogue.'
                              : 'Created ${map['devotee_code'] ?? 'devotee record'} successfully. No login account was created.',
                        );
                        await _loadWorkspace();
                      } catch (error) {
                        setDialogState(() => isSaving = false);
                        _toast('Could not create devotee: $error', error: true);
                      }
                    },
              icon: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.person_add_alt_1),
              label: const Text('Create Devotee'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
    customProfessionCtrl.dispose();
    customEducationCtrl.dispose();
  }

  Future<void> _editDevotee(Map<String, dynamic> devotee) async {
    if (_areas.isEmpty) return;
    final id = devotee['id'].toString();
    final nameCtrl = TextEditingController(
      text: devotee['full_name']?.toString() ?? '',
    );
    final phoneCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final genderValues = const ['male', 'female', 'other'];
    String? gender = genderValues.contains(devotee['gender']?.toString())
        ? devotee['gender']?.toString()
        : null;
    String? profession = devotee['profession']?.toString();
    String? education = devotee['education']?.toString();
    String? areaId = devotee['geography_unit_id']?.toString();
    DateTime? dob = DateTime.tryParse(
      devotee['date_of_birth']?.toString() ?? '',
    );
    bool saving = false;
    bool canEditPhone = false;
    bool canEditAddress = false;
    try {
      final access = await Future.wait([
        widget.client.rpc(
          'my_sadhna_can_access_devotee',
          params: {
            'p_target_devotee_id': id,
            'p_permission_code': 'devotees.view_phone',
          },
        ),
        widget.client.rpc(
          'my_sadhna_can_access_devotee',
          params: {
            'p_target_devotee_id': id,
            'p_permission_code': 'devotees.view_address',
          },
        ),
      ]);
      canEditPhone = access[0] == true;
      canEditAddress = access[1] == true;
      if (canEditPhone || canEditAddress) {
        final contact = await widget.client.rpc(
          'my_sadhna_get_devotee_contact',
          params: {'p_target_devotee_id': id},
        );
        if (contact is List && contact.isNotEmpty) {
          final row = Map<String, dynamic>.from(contact.first as Map);
          if (canEditPhone)
            phoneCtrl.text = row['phone_number']?.toString() ?? '';
          if (canEditAddress)
            addressCtrl.text = row['address']?.toString() ?? '';
        }
      }
    } catch (_) {
      canEditPhone = false;
      canEditAddress = false;
    }
    if (!mounted) {
      nameCtrl.dispose();
      phoneCtrl.dispose();
      addressCtrl.dispose();
      return;
    }
    final customProfessionCtrl = TextEditingController();
    final customEducationCtrl = TextEditingController();

    final professionValues = <String>{
      ..._professionOptions.map((o) => o['label'].toString()),
      if (profession != null && profession.trim().isNotEmpty) profession,
    }.toList()..sort();
    final educationValues = <String>{
      ..._educationOptions.map((o) => o['label'].toString()),
      if (education != null && education.trim().isNotEmpty) education,
    }.toList()..sort();

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Edit ${devotee['devotee_code'] ?? 'Devotee'}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Full name *'),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue:
                        _areas.any((a) => a['id'].toString() == areaId)
                        ? areaId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'My Area *'),
                    items: _areas
                        .map(
                          (area) => DropdownMenuItem(
                            value: area['id'].toString(),
                            child: Text(
                              '${area['name']} • ${area['unit_type']}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => setDialogState(() => areaId = value),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phoneCtrl,
                    enabled: canEditPhone,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(15),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Mobile number',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: gender,
                    decoration: const InputDecoration(labelText: 'Gender'),
                    items: const [
                      DropdownMenuItem(value: 'male', child: Text('Male')),
                      DropdownMenuItem(value: 'female', child: Text('Female')),
                      DropdownMenuItem(
                        value: 'other',
                        child: Text('Other / Not specified'),
                      ),
                    ],
                    onChanged: (value) => setDialogState(() => gender = value),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      dob == null
                          ? 'Date of birth (optional)'
                          : 'Date of birth: ${DateFormat('dd MMM yyyy').format(dob!)}',
                    ),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Choose date',
                          icon: const Icon(Icons.calendar_month),
                          onPressed: () async {
                            final picked = await _pickDate(
                              dob ?? DateTime(2000, 1, 1),
                            );
                            if (picked != null)
                              setDialogState(() => dob = picked);
                          },
                        ),
                        if (dob != null)
                          IconButton(
                            tooltip: 'Clear date',
                            icon: const Icon(Icons.clear),
                            onPressed: () => setDialogState(() => dob = null),
                          ),
                      ],
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: professionValues.contains(profession)
                        ? profession
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Profession'),
                    items: [
                      ...professionValues.map(
                        (v) => DropdownMenuItem(value: v, child: Text(v)),
                      ),
                      const DropdownMenuItem(
                        value: '__other__',
                        child: Text('Other — type a new option'),
                      ),
                      const DropdownMenuItem(
                        value: '__clear__',
                        child: Text('Clear selection'),
                      ),
                    ],
                    onChanged: (value) => setDialogState(
                      () => profession = value == '__clear__' ? null : value,
                    ),
                  ),
                  if (profession == '__other__')
                    TextField(
                      controller: customProfessionCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'New profession name',
                      ),
                    ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: educationValues.contains(education)
                        ? education
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Education'),
                    items: [
                      ...educationValues.map(
                        (v) => DropdownMenuItem(value: v, child: Text(v)),
                      ),
                      const DropdownMenuItem(
                        value: '__other__',
                        child: Text('Other — type a new option'),
                      ),
                      const DropdownMenuItem(
                        value: '__clear__',
                        child: Text('Clear selection'),
                      ),
                    ],
                    onChanged: (value) => setDialogState(
                      () => education = value == '__clear__' ? null : value,
                    ),
                  ),
                  if (education == '__other__')
                    TextField(
                      controller: customEducationCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'New education name',
                      ),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: addressCtrl,
                    enabled: canEditAddress,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText:
                          'Address / locality details${canEditAddress ? '' : ' (restricted)'}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Login: ${devotee['has_login'] == true ? 'Already linked' : 'Not linked — this same record can be claimed later'}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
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
              onPressed:
                  saving || areaId == null || nameCtrl.text.trim().length < 2
                  ? null
                  : () async {
                      if (profession == '__other__' &&
                          customProfessionCtrl.text.trim().length < 2) {
                        _toast('Type the new profession name.', error: true);
                        return;
                      }
                      if (education == '__other__' &&
                          customEducationCtrl.text.trim().length < 2) {
                        _toast('Type the new education name.', error: true);
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        final area = _areas.firstWhere(
                          (a) => a['id'].toString() == areaId,
                        );
                        await widget.client.rpc(
                          'my_sadhna_update_manual_devotee',
                          params: {
                            'p_devotee_id': id,
                            'p_full_name': nameCtrl.text.trim(),
                            'p_geography_unit_id': areaId,
                            'p_phone_number': canEditPhone
                                ? phoneCtrl.text.trim()
                                : null,
                            'p_gender': gender,
                            'p_date_of_birth': dob == null
                                ? null
                                : DateFormat('yyyy-MM-dd').format(dob!),
                            'p_profession': profession == '__other__'
                                ? customProfessionCtrl.text.trim()
                                : profession,
                            'p_education': education == '__other__'
                                ? customEducationCtrl.text.trim()
                                : education,
                            'p_address': canEditAddress
                                ? addressCtrl.text.trim()
                                : null,
                            'p_city': area['name'].toString(),
                            'p_state': devotee['state'],
                          },
                        );
                        var sharedOptionWarning = false;
                        final optionsToPublish = <MapEntry<String, String>>[];
                        if (profession == '__other__') {
                          optionsToPublish.add(
                            MapEntry(
                              'profession',
                              customProfessionCtrl.text.trim(),
                            ),
                          );
                        }
                        if (education == '__other__') {
                          optionsToPublish.add(
                            MapEntry(
                              'education',
                              customEducationCtrl.text.trim(),
                            ),
                          );
                        }
                        for (final option in optionsToPublish) {
                          if (option.value.length >= 2) {
                            try {
                              await widget.client.rpc(
                                'my_sadhna_add_catalog_option',
                                params: {
                                  'p_option_set_key': option.key,
                                  'p_label': option.value,
                                  'p_scope_key': '',
                                },
                              );
                            } catch (_) {
                              sharedOptionWarning = true;
                            }
                          }
                        }
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        _toast(
                          sharedOptionWarning
                              ? 'Devotee details updated, but a custom option could not be shared. Add it later in the global catalogue.'
                              : 'Devotee details and area updated.',
                        );
                        await _loadWorkspace();
                      } catch (error) {
                        setDialogState(() => saving = false);
                        _toast('Could not update devotee: $error', error: true);
                      }
                    },
              child: saving
                  ? const CircularProgressIndicator()
                  : const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
    customProfessionCtrl.dispose();
    customEducationCtrl.dispose();
  }

  Future<void> _manageSavedSadhanaItems(Map<String, dynamic> devotee) async {
    final devoteeId = devotee['id'].toString();
    try {
      final results = await Future.wait([
        widget.client
            .from('option_values')
            .select('id,label,option_set_key')
            .inFilter('option_set_key', ['book', 'seva'])
            .eq('is_active', true)
            .order('label')
            .limit(2000),
        widget.client
            .from('devotee_saved_sadhana_items')
            .select('id,item_type,option_value_id,label_snapshot')
            .eq('devotee_id', devoteeId)
            .eq('is_active', true)
            .limit(500),
      ]);
      final options = _asRows(results[0]);
      final saved = _asRows(results[1]);
      final books = options
          .where((o) => o['option_set_key'] == 'book')
          .toList();
      final sevas = options
          .where((o) => o['option_set_key'] == 'seva')
          .toList();
      final savedIds = <String>{
        ...saved
            .map((r) => r['option_value_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
      };
      final selectedBooks = <String>{
        ...saved
            .where((r) => r['item_type'] == 'book')
            .map((r) => r['option_value_id']?.toString() ?? ''),
      }..remove('');
      final selectedSevas = <String>{
        ...saved
            .where((r) => r['item_type'] == 'seva')
            .map((r) => r['option_value_id']?.toString() ?? ''),
      }..remove('');
      final originalRows = {
        for (final r in saved) r['option_value_id'].toString(): r,
      };
      if (!mounted) return;
      final newBookCtrl = TextEditingController();
      final newSevaCtrl = TextEditingController();
      final bookSearchCtrl = TextEditingController();
      final sevaSearchCtrl = TextEditingController();
      bool saving = false;
      String bookSearch = '';
      String sevaSearch = '';

      try {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, setDialogState) {
              Widget buildItemsTab(
                String type,
                List<Map<String, dynamic>> typeOptions,
                Set<String> selected,
                TextEditingController newCtrl,
                TextEditingController searchCtrl,
                String search,
              ) {
                final retired = saved
                    .where(
                      (r) =>
                          r['item_type'] == type &&
                          !typeOptions.any(
                            (o) =>
                                o['id'].toString() ==
                                r['option_value_id']?.toString(),
                          ),
                    )
                    .toList();
                final visible = typeOptions
                    .where(
                      (o) => o['label'].toString().toLowerCase().contains(
                        search.toLowerCase(),
                      ),
                    )
                    .toList();
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: searchCtrl,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search),
                              hintText:
                                  'Search ${type == 'book' ? 'books' : 'sevas'}',
                              isDense: true,
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (v) => setDialogState(() {
                              if (type == 'book') {
                                bookSearch = v;
                              } else {
                                sevaSearch = v;
                              }
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: newCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              labelText:
                                  'Other — add a new ${type == 'book' ? 'book' : 'seva'}',
                            ),
                            onChanged: (_) => setDialogState(() {}),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Add shared option',
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: saving || newCtrl.text.trim().length < 2
                              ? null
                              : () async {
                                  try {
                                    final optionId = await widget.client.rpc(
                                      'my_sadhna_add_catalog_option',
                                      params: {
                                        'p_option_set_key': type,
                                        'p_label': newCtrl.text.trim(),
                                        'p_scope_key': '',
                                      },
                                    );
                                    final id = optionId.toString();
                                    final label = newCtrl.text.trim();
                                    final added = <String, dynamic>{
                                      'id': id,
                                      'label': label,
                                      'option_set_key': type,
                                    };
                                    setDialogState(() {
                                      typeOptions.removeWhere(
                                        (o) => o['id'].toString() == id,
                                      );
                                      typeOptions.add(added);
                                      typeOptions.sort(
                                        (a, b) => a['label']
                                            .toString()
                                            .compareTo(b['label'].toString()),
                                      );
                                      selected.add(id);
                                      newCtrl.clear();
                                    });
                                    _toast(
                                      'Added "$label" to the shared ${type == 'book' ? 'book' : 'seva'} options.',
                                    );
                                  } catch (error) {
                                    _toast(
                                      'Could not add option: $error',
                                      error: true,
                                    );
                                  }
                                },
                        ),
                      ],
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView(
                        children: [
                          ...visible.map((option) {
                            final id = option['id'].toString();
                            return CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: selected.contains(id),
                              title: Text(option['label'].toString()),
                              onChanged: (value) => setDialogState(() {
                                if (value == true) {
                                  selected.add(id);
                                } else {
                                  selected.remove(id);
                                }
                              }),
                            );
                          }),
                          if (retired.isNotEmpty) ...[
                            const Divider(),
                            const ListTile(
                              title: Text(
                                'Previously saved / retired options',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            ...retired.map((row) {
                              final id = row['option_value_id'].toString();
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: selected.contains(id),
                                title: Text(
                                  row['label_snapshot']?.toString() ??
                                      'Historical item',
                                ),
                                subtitle: const Text(
                                  'Retired from new selections; existing history is preserved.',
                                ),
                                onChanged: (value) => setDialogState(() {
                                  if (value == true) {
                                    selected.add(id);
                                  } else {
                                    selected.remove(id);
                                  }
                                }),
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              }

              return DefaultTabController(
                length: 2,
                child: AlertDialog(
                  title: Text('Books & Sevas — ${devotee['full_name']}'),
                  content: SizedBox(
                    width: 580,
                    height: 520,
                    child: Column(
                      children: [
                        const TabBar(
                          tabs: [
                            Tab(
                              icon: Icon(Icons.menu_book_outlined),
                              text: 'Books',
                            ),
                            Tab(
                              icon: Icon(Icons.volunteer_activism_outlined),
                              text: 'Sevas',
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: TabBarView(
                            children: [
                              buildItemsTab(
                                'book',
                                books,
                                selectedBooks,
                                newBookCtrl,
                                bookSearchCtrl,
                                bookSearch,
                              ),
                              buildItemsTab(
                                'seva',
                                sevas,
                                selectedSevas,
                                newSevaCtrl,
                                sevaSearchCtrl,
                                sevaSearch,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: saving
                          ? null
                          : () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              setDialogState(() => saving = true);
                              try {
                                Future<void> saveNewSelections(
                                  String itemType,
                                  List<Map<String, dynamic>> typeOptions,
                                  Set<String> selectedIds,
                                ) async {
                                  for (final option in typeOptions) {
                                    final optionId = option['id'].toString();
                                    if (selectedIds.contains(optionId) &&
                                        !savedIds.contains(optionId)) {
                                      await widget.client.rpc(
                                        'my_sadhna_save_personal_sadhana_item',
                                        params: {
                                          'p_item_type': itemType,
                                          'p_option_value_id': optionId,
                                          'p_devotee_id': devoteeId,
                                        },
                                      );
                                    }
                                  }
                                }

                                await saveNewSelections(
                                  'book',
                                  books,
                                  selectedBooks,
                                );
                                await saveNewSelections(
                                  'seva',
                                  sevas,
                                  selectedSevas,
                                );
                                for (final entry in originalRows.entries) {
                                  if (!selectedBooks.contains(entry.key) &&
                                          entry.value['item_type'] == 'book' ||
                                      !selectedSevas.contains(entry.key) &&
                                          entry.value['item_type'] == 'seva') {
                                    await widget.client.rpc(
                                      'my_sadhna_remove_personal_sadhana_item',
                                      params: {
                                        'p_saved_item_id': entry.value['id'],
                                        'p_devotee_id': devoteeId,
                                      },
                                    );
                                  }
                                }
                                if (dialogContext.mounted)
                                  Navigator.pop(dialogContext);
                                _toast(
                                  'Saved book and seva selections for ${devotee['full_name']}.',
                                );
                              } catch (error) {
                                if (!dialogContext.mounted) return;
                                setDialogState(() => saving = false);
                                _toast(
                                  'Could not save book/seva selections: $error',
                                  error: true,
                                );
                              }
                            },
                      child: saving
                          ? const CircularProgressIndicator()
                          : const Text('Save Selections'),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      } finally {
        newBookCtrl.dispose();
        newSevaCtrl.dispose();
        bookSearchCtrl.dispose();
        sevaSearchCtrl.dispose();
      }
    } catch (error) {
      _toast('Could not load book/seva options: $error', error: true);
    }
  }

  List<Map<String, dynamic>> get _filteredDevotees {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _devotees;
    return _devotees
        .where(
          (d) =>
              (d['full_name']?.toString().toLowerCase().contains(q) ?? false) ||
              (d['devotee_code']?.toString().toLowerCase().contains(q) ??
                  false) ||
              (d['city']?.toString().toLowerCase().contains(q) ?? false),
        )
        .toList();
  }

  Future<void> _chooseDateRange() async {
    final istToday = _istTodayDate();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: istToday,
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
    );
    if (picked != null) {
      setState(() {
        _startDate = DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        );
        _endDate = DateTime(picked.end.year, picked.end.month, picked.end.day);
        if (_bulkMode == 0) _endDate = _startDate;
      });
    }
  }

  void _clearBulkRows() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
    _bulkRows = [];
    _lockedFields.clear();
  }

  String _dateKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

  Future<void> _prepareBulkGrid() async {
    if (_selectedDevotees.isEmpty) {
      _toast('Select at least one devotee.', error: true);
      return;
    }
    final ids = _selectedDevotees.toList();
    final dates = <DateTime>[];
    var date = _startDate;
    final last = _bulkMode == 0 ? _startDate : _endDate;
    while (!date.isAfter(last)) {
      dates.add(date);
      date = date.add(const Duration(days: 1));
    }
    if (dates.length * ids.length > 200) {
      _toast(
        'This selection creates ${dates.length * ids.length} rows. Split it into batches of 200 or fewer.',
        error: true,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final savedRows = _asRows(
        await widget.client
            .from('devotee_saved_sadhana_items')
            .select(
              'devotee_id,item_type,option_value_id,label_snapshot,sort_order',
            )
            .inFilter('devotee_id', ids)
            .eq('is_active', true)
            .order('sort_order'),
      );
      final entryRows = _asRows(
        await widget.client
            .from('sadhana_entries')
            .select(
              'id,devotee_id,entry_date,wake_up_time,bed_time,wake_up_time_recorded,bed_time_recorded,chanting_rounds,sp_lecture_hearing_minutes,other_hearing_minutes,shlokas_memorized,is_streak_freeze',
            )
            .inFilter('devotee_id', ids)
            .gte('entry_date', _dateKey(_startDate))
            .lte('entry_date', _dateKey(last)),
      );
      final entryIds = entryRows.map((e) => e['id'].toString()).toList();
      final detailRows = entryIds.isEmpty
          ? <Map<String, dynamic>>[]
          : _asRows(
              await widget.client
                  .from('devotee_sadhana_entry_items')
                  .select(
                    'sadhana_entry_id,devotee_id,item_type,option_value_id,label_snapshot,duration_minutes',
                  )
                  .inFilter('sadhana_entry_id', entryIds),
            );

      final savedByDev = <String, List<Map<String, dynamic>>>{};
      for (final item in savedRows) {
        (savedByDev[item['devotee_id'].toString()] ??= []).add(item);
      }
      final entriesByKey = <String, Map<String, dynamic>>{};
      final detailByEntry = <String, List<Map<String, dynamic>>>{};
      for (final entry in entryRows) {
        entriesByKey['${entry['devotee_id']}|${entry['entry_date']}'] = entry;
      }
      for (final item in detailRows) {
        (detailByEntry[item['sadhana_entry_id'].toString()] ??= []).add(item);
      }

      final nextRows = <_BulkSadhanaRow>[];
      for (final devoteeId in ids) {
        final devotee = _devotees.firstWhere(
          (d) => d['id'].toString() == devoteeId,
        );
        for (final day in dates) {
          final entry = entriesByKey['$devoteeId|${_dateKey(day)}'];
          final detail = entry == null
              ? <Map<String, dynamic>>[]
              : (detailByEntry[entry['id'].toString()] ??
                    <Map<String, dynamic>>[]);
          final row = _BulkSadhanaRow(
            devoteeId: devoteeId,
            devoteeName: devotee['full_name']?.toString() ?? 'Devotee',
            devoteeCode: devotee['devotee_code']?.toString() ?? '',
            date: day,
            existing: entry != null,
            wakeRecorded: entry?['wake_up_time_recorded'] == true,
            bedRecorded: entry?['bed_time_recorded'] == true,
            wakeTime: _timeString(entry?['wake_up_time']?.toString(), '04:30'),
            bedTime: _timeString(entry?['bed_time']?.toString(), '21:30'),
            rounds: (entry?['chanting_rounds'] as num?)?.toInt() ?? 0,
            lecture:
                (entry?['sp_lecture_hearing_minutes'] as num?)?.toInt() ?? 0,
            otherHearing:
                (entry?['other_hearing_minutes'] as num?)?.toInt() ?? 0,
            shlokas: (entry?['shlokas_memorized'] as num?)?.toInt() ?? 0,
            streakFreeze: entry?['is_streak_freeze'] == true,
          );
          final rowItems = <String, _BulkItemDraft>{};
          for (final saved
              in savedByDev[devoteeId] ?? const <Map<String, dynamic>>[]) {
            final type = saved['item_type'].toString();
            final optionId = saved['option_value_id']?.toString();
            final key = '$type|${optionId ?? ''}';
            final old = detail
                .where(
                  (i) =>
                      i['item_type'] == type &&
                      i['option_value_id']?.toString() == optionId,
                )
                .toList();
            rowItems[key] = _BulkItemDraft(
              itemType: type,
              optionValueId: optionId,
              label: saved['label_snapshot']?.toString() ?? 'Unnamed item',
              minutes: old.isEmpty
                  ? 0
                  : (old.first['duration_minutes'] as num?)?.toInt() ?? 0,
            );
          }
          // Retain historical item names which may have been retired from the global catalogue.
          for (final old in detail) {
            final type = old['item_type']?.toString() ?? '';
            final optionId = old['option_value_id']?.toString();
            final key = '$type|${optionId ?? ''}';
            rowItems.putIfAbsent(
              key,
              () => _BulkItemDraft(
                itemType: type,
                optionValueId: optionId,
                label: old['label_snapshot']?.toString() ?? 'Historical item',
                minutes: (old['duration_minutes'] as num?)?.toInt() ?? 0,
              ),
            );
          }
          row.items.addAll(rowItems.values);
          nextRows.add(row);
        }
      }
      _clearBulkRows();
      if (!mounted) return;
      setState(() {
        _bulkRows = nextRows;
        _saving = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Could not prepare the bulk grid: $error', error: true);
    }
  }

  String _timeString(String? value, String fallback) {
    if (value == null || value.isEmpty || value == '00:00:00') return fallback;
    final parts = value.split(':');
    if (parts.length < 2) return fallback;
    return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
  }

  TextEditingController _controllerFor(
    _BulkSadhanaRow row,
    String field,
    int value,
  ) {
    final key = '${row.key}|$field';
    return _controllers.putIfAbsent(
      key,
      () => TextEditingController(text: value.toString()),
    );
  }

  TextEditingController _itemController(
    _BulkSadhanaRow row,
    _BulkItemDraft item,
  ) {
    final key =
        '${row.key}|item:${item.itemType}:${item.optionValueId ?? item.label}';
    return _controllers.putIfAbsent(
      key,
      () => TextEditingController(text: item.minutes.toString()),
    );
  }

  void _setIntField(_BulkSadhanaRow row, String field, int value) {
    setState(() {
      void apply(_BulkSadhanaRow target) {
        switch (field) {
          case 'rounds':
            target.rounds = value;
            break;
          case 'lecture':
            target.lecture = value;
            break;
          case 'otherHearing':
            target.otherHearing = value;
            break;
          case 'shlokas':
            target.shlokas = value;
            break;
        }
        final c = _controllers['${target.key}|$field'];
        if (c != null && target.key != row.key) c.text = value.toString();
      }

      apply(row);
      if (_lockedFields.contains(field)) {
        final sourceIndex = _bulkRows.indexOf(row);
        for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
          apply(_bulkRows[index]);
        }
      }
    });
  }

  void _setItemMinutes(_BulkSadhanaRow row, _BulkItemDraft item, int value) {
    final field = 'item:${item.itemType}:${item.optionValueId ?? item.label}';
    setState(() {
      item.minutes = value;
      if (_lockedFields.contains(field)) {
        final sourceIndex = _bulkRows.indexOf(row);
        for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
          final target = _bulkRows[index];
          for (final other in target.items) {
            if (other.itemType == item.itemType &&
                other.optionValueId == item.optionValueId &&
                other.label == item.label) {
              other.minutes = value;
              final c = _controllers['${target.key}|$field'];
              if (c != null) c.text = value.toString();
            }
          }
        }
      }
    });
  }

  void _setTime(_BulkSadhanaRow row, bool wake, String time) {
    final field = wake ? 'wakeTime' : 'bedTime';
    setState(() {
      if (wake) {
        row.wakeTime = time;
      } else {
        row.bedTime = time;
      }
      if (_lockedFields.contains(field)) {
        final sourceIndex = _bulkRows.indexOf(row);
        for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
          final target = _bulkRows[index];
          if (wake) {
            target.wakeTime = time;
          } else {
            target.bedTime = time;
          }
        }
      }
    });
  }

  void _setRecorded(_BulkSadhanaRow row, bool wake, bool value) {
    final field = wake ? 'wakeRecorded' : 'bedRecorded';
    setState(() {
      if (wake) {
        row.wakeRecorded = value;
      } else {
        row.bedRecorded = value;
      }
      if (_lockedFields.contains(field)) {
        final sourceIndex = _bulkRows.indexOf(row);
        for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
          final target = _bulkRows[index];
          if (wake) {
            target.wakeRecorded = value;
          } else {
            target.bedRecorded = value;
          }
        }
      }
    });
  }

  void _setFreeze(_BulkSadhanaRow row, bool value) {
    setState(() {
      row.streakFreeze = value;
      if (_lockedFields.contains('streakFreeze')) {
        final sourceIndex = _bulkRows.indexOf(row);
        for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
          _bulkRows[index].streakFreeze = value;
        }
      }
    });
  }

  void _copyLockedValueToFollowingRows(_BulkSadhanaRow source, String field) {
    final sourceIndex = _bulkRows.indexOf(source);
    if (sourceIndex < 0) return;
    for (var index = sourceIndex + 1; index < _bulkRows.length; index++) {
      final target = _bulkRows[index];
      switch (field) {
        case 'rounds':
          target.rounds = source.rounds;
          break;
        case 'lecture':
          target.lecture = source.lecture;
          break;
        case 'otherHearing':
          target.otherHearing = source.otherHearing;
          break;
        case 'shlokas':
          target.shlokas = source.shlokas;
          break;
        case 'wakeTime':
          target.wakeTime = source.wakeTime;
          break;
        case 'bedTime':
          target.bedTime = source.bedTime;
          break;
        case 'wakeRecorded':
          target.wakeRecorded = source.wakeRecorded;
          break;
        case 'bedRecorded':
          target.bedRecorded = source.bedRecorded;
          break;
        case 'streakFreeze':
          target.streakFreeze = source.streakFreeze;
          break;
        default:
          if (field.startsWith('item:')) {
            for (final sourceItem in source.items) {
              final sourceField =
                  'item:${sourceItem.itemType}:${sourceItem.optionValueId ?? sourceItem.label}';
              if (sourceField != field) continue;
              for (final targetItem in target.items) {
                if (targetItem.itemType == sourceItem.itemType &&
                    targetItem.optionValueId == sourceItem.optionValueId &&
                    targetItem.label == sourceItem.label) {
                  targetItem.minutes = sourceItem.minutes;
                  final controllerKey = '${target.key}|$field';
                  final controller = _controllers[controllerKey];
                  if (controller != null)
                    controller.text = sourceItem.minutes.toString();
                }
              }
            }
          }
      }
      final controller = _controllers['${target.key}|$field'];
      if (controller != null) {
        final value = switch (field) {
          'rounds' => target.rounds,
          'lecture' => target.lecture,
          'otherHearing' => target.otherHearing,
          'shlokas' => target.shlokas,
          _ => null,
        };
        if (value != null) controller.text = value.toString();
      }
    }
  }

  Widget _lockButton(String field, _BulkSadhanaRow row) => IconButton(
    tooltip: _lockedFields.contains(field)
        ? 'Unlock this value for following entries'
        : 'Reuse this value for following entries',
    visualDensity: VisualDensity.compact,
    iconSize: 18,
    onPressed: () => setState(() {
      if (_lockedFields.contains(field)) {
        _lockedFields.remove(field);
      } else {
        _lockedFields.add(field);
        _copyLockedValueToFollowingRows(row, field);
      }
    }),
    icon: Icon(
      _lockedFields.contains(field) ? Icons.lock : Icons.lock_open,
      color: _lockedFields.contains(field)
          ? Colors.green.shade700
          : Colors.grey,
    ),
  );

  Future<void> _pickBulkTime(_BulkSadhanaRow row, bool wake) async {
    final current = wake ? row.wakeTime : row.bedTime;
    final parts = current.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(parts.first) ?? (wake ? 4 : 21),
        minute: parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0,
      ),
    );
    if (picked == null) return;
    _setTime(
      row,
      wake,
      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}',
    );
  }

  Widget _numberField(
    _BulkSadhanaRow row,
    String field,
    String label,
    int value,
  ) {
    return SizedBox(
      width: 148,
      child: TextField(
        key: ValueKey('${row.key}-$field'),
        controller: _controllerFor(row, field, value),
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(5),
        ],
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
          suffixIcon: _lockButton(field, row),
        ),
        onChanged: (text) => _setIntField(row, field, int.tryParse(text) ?? 0),
      ),
    );
  }

  Widget _timeField(_BulkSadhanaRow row, bool wake) {
    final recorded = wake ? row.wakeRecorded : row.bedRecorded;
    final time = wake ? row.wakeTime : row.bedTime;
    final field = wake ? 'wakeTime' : 'bedTime';
    final recordField = wake ? 'wakeRecorded' : 'bedRecorded';
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              wake ? 'Wake time recorded' : 'Bedtime recorded',
              style: const TextStyle(fontSize: 12),
            ),
            value: recorded,
            onChanged: (value) => _setRecorded(row, wake, value ?? false),
            secondary: _lockButton(recordField, row),
          ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: recorded ? () => _pickBulkTime(row, wake) : null,
                  icon: const Icon(Icons.schedule, size: 16),
                  label: Text(recorded ? time : 'Not recorded'),
                ),
              ),
              _lockButton(field, row),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bulkRowCard(_BulkSadhanaRow row) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    row.devoteeName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  DateFormat('dd MMM yyyy').format(row.date),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                if (row.existing)
                  const Chip(
                    label: Text('Update'),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  const Chip(
                    label: Text('New'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (row.devoteeCode.isNotEmpty)
              Text(
                row.devoteeCode,
                style: const TextStyle(fontSize: 11, color: Colors.black54),
              ),
            const Divider(height: 18),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [_timeField(row, true), _timeField(row, false)],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _numberField(row, 'rounds', 'Japa rounds', row.rounds),
                _numberField(row, 'lecture', 'SP lecture (min)', row.lecture),
                _numberField(
                  row,
                  'otherHearing',
                  'Other hearing (min)',
                  row.otherHearing,
                ),
                _numberField(row, 'shlokas', 'Shlokas memorized', row.shlokas),
              ],
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Streak freeze used',
                style: TextStyle(fontSize: 13),
              ),
              value: row.streakFreeze,
              onChanged: (value) => _setFreeze(row, value ?? false),
              secondary: _lockButton('streakFreeze', row),
            ),
            if (row.items.isNotEmpty) ...[
              const Divider(height: 18),
              const Text(
                'Saved books and sevas',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              ...row.items.map((item) {
                final field =
                    'item:${item.itemType}:${item.optionValueId ?? item.label}';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.itemType == 'book' ? '📖' : '🙏'} ${item.label}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      SizedBox(
                        width: 114,
                        child: TextField(
                          key: ValueKey('${row.key}-$field'),
                          controller: _itemController(row, item),
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(5),
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Minutes',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (text) => _setItemMinutes(
                            row,
                            item,
                            int.tryParse(text) ?? 0,
                          ),
                        ),
                      ),
                      _lockButton(field, row),
                    ],
                  ),
                );
              }),
            ] else ...[
              const SizedBox(height: 6),
              const Text(
                'No saved books/sevas for this devotee. Daily book/seva totals will be zero until personal selections are added.',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _submitBulk() async {
    if (_bulkRows.isEmpty) {
      _toast('Prepare the grid first.', error: true);
      return;
    }
    for (final row in _bulkRows) {
      if (row.wakeRecorded && row.wakeTime.isEmpty) {
        _toast('A recorded wake time is missing.', error: true);
        return;
      }
      if (row.bedRecorded && row.bedTime.isEmpty) {
        _toast('A recorded bedtime is missing.', error: true);
        return;
      }
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm bulk Sadhana submission'),
        content: Text(
          'Submit ${_bulkRows.length} complete devotee-date records? Empty numeric values are treated as zero. Recorded-by details and edit history will be stored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Review'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Submit all'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _saving = true);
    try {
      final payload = _bulkRows
          .map(
            (row) => <String, dynamic>{
              'devotee_id': row.devoteeId,
              'entry_date': _dateKey(row.date),
              'wake_up_time_recorded': row.wakeRecorded,
              'bed_time_recorded': row.bedRecorded,
              'wake_up_time': row.wakeRecorded ? '${row.wakeTime}:00' : null,
              'bed_time': row.bedRecorded ? '${row.bedTime}:00' : null,
              'chanting_rounds': row.rounds,
              'sp_lecture_hearing_minutes': row.lecture,
              'other_hearing_minutes': row.otherHearing,
              'shlokas_memorized': row.shlokas,
              'is_streak_freeze': row.streakFreeze,
              'items': row.items
                  .map(
                    (item) => <String, dynamic>{
                      'item_type': item.itemType,
                      'option_value_id': item.optionValueId,
                      'label_snapshot': item.label,
                      'duration_minutes': item.minutes,
                    },
                  )
                  .toList(),
            },
          )
          .toList();
      final result = await widget.client.rpc(
        'my_sadhna_bulk_upsert_sadhana',
        params: {'p_entries': payload},
      );
      if (!mounted) return;
      setState(() => _saving = false);
      final summary = result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{};
      _toast(
        'Saved ${summary['total_rows'] ?? _bulkRows.length} rows (${summary['created_rows'] ?? 0} new, ${summary['updated_rows'] ?? 0} updated).',
      );
      await _prepareBulkGrid();
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Bulk Sadhana could not be saved: $error', error: true);
    }
  }

  Widget _devoteesTab() {
    final filtered = _filteredDevotees;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Devotee records (${_devotees.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _addManualDevotee,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add without login'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search name or devotee ID',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 10),
        if (_areas.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Your permitted area list is empty. The official geography import and role-area assignment must be completed before creating login-free devotees.',
              ),
            ),
          ),
        ...filtered.map(
          (devotee) => Card(
            child: ListTile(
              leading: CircleAvatar(
                child: Text(
                  (devotee['full_name']?.toString().isNotEmpty ?? false)
                      ? devotee['full_name'].toString()[0].toUpperCase()
                      : 'D',
                ),
              ),
              title: Text(devotee['full_name']?.toString() ?? 'Devotee'),
              subtitle: Text(
                '${devotee['devotee_code'] ?? ''} • ${devotee['city'] ?? 'Area not set'}\n${devotee['has_login'] == true ? 'Login linked' : 'No login account'}',
              ),
              isThreeLine: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.menu_book_outlined),
                    tooltip: 'Manage saved books and sevas',
                    onPressed: () => _manageSavedSadhanaItems(devotee),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: 'Edit devotee details',
                    onPressed: () => _editDevotee(devotee),
                  ),
                  if (devotee['has_login'] != true)
                    IconButton(
                      icon: const Icon(Icons.link_rounded),
                      tooltip: 'Generate account claim code',
                      onPressed: () => _issueAccountClaimCode(devotee),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text('No devotee records in your assigned scope.'),
            ),
          ),
      ],
    );
  }

  Widget _bulkTab() {
    final selectedNames = _selectedDevotees.length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Bulk Sadhana entry',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Use one date for many devotees, or a date range for one or many devotees. Lock a field on a row to reuse its value in following rows; you can still edit any row individually after unlocking.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('One date • Many devotees'),
              selected: _bulkMode == 0,
              onSelected: (_) => setState(() {
                _bulkMode = 0;
                _endDate = _startDate;
                _clearBulkRows();
              }),
            ),
            ChoiceChip(
              label: const Text('Date range • Devotees'),
              selected: _bulkMode == 1,
              onSelected: (_) => setState(() {
                _bulkMode = 1;
                _clearBulkRows();
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _chooseDateRange,
          icon: const Icon(Icons.date_range),
          label: Text(
            _bulkMode == 0
                ? 'Date: ${_dateKey(_startDate)}'
                : '${_dateKey(_startDate)}  to  ${_dateKey(_endDate)}',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                'Select devotees ($selectedNames selected)',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                if (_selectedDevotees.length == _devotees.length) {
                  _selectedDevotees.clear();
                } else {
                  _selectedDevotees.addAll(
                    _devotees.map((d) => d['id'].toString()),
                  );
                }
              }),
              child: Text(
                _selectedDevotees.length == _devotees.length
                    ? 'Clear all'
                    : 'Select all',
              ),
            ),
          ],
        ),
        Container(
          constraints: const BoxConstraints(maxHeight: 240),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.black12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: _filteredDevotees.length,
            itemBuilder: (context, index) {
              final d = _filteredDevotees[index];
              final id = d['id'].toString();
              return CheckboxListTile(
                dense: true,
                value: _selectedDevotees.contains(id),
                title: Text(d['full_name']?.toString() ?? 'Devotee'),
                subtitle: Text(d['devotee_code']?.toString() ?? ''),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    _selectedDevotees.add(id);
                  } else {
                    _selectedDevotees.remove(id);
                  }
                }),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _saving ? null : _prepareBulkGrid,
          icon: const Icon(Icons.grid_view),
          label: Text(_saving ? 'Preparing…' : 'Prepare entry grid'),
        ),
        if (_bulkRows.isNotEmpty) ...[
          const Divider(height: 28),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Entry grid (${_bulkRows.length} rows)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _clearBulkRows,
                icon: const Icon(Icons.clear),
                label: const Text('Clear'),
              ),
            ],
          ),
          const Text(
            "Green lock = this row's value is reused in following entries that contain the same field. Unlock it to enter different values.",
            style: TextStyle(fontSize: 11, color: Colors.black54),
          ),
          const SizedBox(height: 10),
          ..._bulkRows.map(_bulkRowCard),
          const SizedBox(height: 12),
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: _saving ? null : _submitBulk,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(
                _saving
                    ? 'Submitting…'
                    : 'Confirm & submit ${_bulkRows.length} rows',
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null)
      return Scaffold(
        appBar: AppBar(title: const Text('Devotee & Bulk Sadhana')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _loadWorkspace,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Devotee & Bulk Sadhana'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.people_outline), text: 'Devotees'),
            Tab(icon: Icon(Icons.grid_on), text: 'Bulk Sadhana'),
          ],
        ),
        actions: [
          FutureBuilder<dynamic>(
            future: widget.client.rpc(
              'my_sadhna_can_manage_additional_guidance',
            ),
            builder: (context, snapshot) => snapshot.data == true
                ? IconButton(
                    tooltip: 'Additional Counsellor / Mentor Assignment',
                    icon: const Icon(Icons.supervisor_account_outlined),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            AdditionalGuidanceScreen(client: widget.client),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadWorkspace,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [_devoteesTab(), _bulkTab()],
      ),
    );
  }
}

class _BulkSadhanaRow {
  final String devoteeId;
  final String devoteeName;
  final String devoteeCode;
  final DateTime date;
  final bool existing;
  bool wakeRecorded;
  bool bedRecorded;
  String wakeTime;
  String bedTime;
  int rounds;
  int lecture;
  int otherHearing;
  int shlokas;
  bool streakFreeze;
  final List<_BulkItemDraft> items = [];

  _BulkSadhanaRow({
    required this.devoteeId,
    required this.devoteeName,
    required this.devoteeCode,
    required this.date,
    required this.existing,
    required this.wakeRecorded,
    required this.bedRecorded,
    required this.wakeTime,
    required this.bedTime,
    required this.rounds,
    required this.lecture,
    required this.otherHearing,
    required this.shlokas,
    required this.streakFreeze,
  });

  String get key => '$devoteeId|${DateFormat('yyyy-MM-dd').format(date)}';
}

class _BulkItemDraft {
  final String itemType;
  final String? optionValueId;
  final String label;
  int minutes;
  _BulkItemDraft({
    required this.itemType,
    required this.optionValueId,
    required this.label,
    required this.minutes,
  });
}
