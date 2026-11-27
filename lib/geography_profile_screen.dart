import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'geography_cascade_picker.dart';

/// Lets a devotee select a verified service-area unit independently of the
/// residential address stored in profiles.geography_unit_id.
class GeographyProfileScreen extends StatefulWidget {
  const GeographyProfileScreen({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<GeographyProfileScreen> createState() => _GeographyProfileScreenState();
}

class _GeographyProfileScreenState extends State<GeographyProfileScreen> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _userId;
  String? _selectedUnitId;
  String? _savedUnitId;
  String? _city;
  String? _state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) {
      setState(() {
        _loading = false;
        _error = 'Please sign in again.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final profile = await widget.client
          .from('profiles')
          .select('service_area_geography_unit_id,city,state')
          .eq('id', userId)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _userId = userId;
        _savedUnitId = profile?['service_area_geography_unit_id']?.toString();
        _selectedUnitId = _savedUnitId;
        _city = profile?['city']?.toString();
        _state = profile?['state']?.toString();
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

  Future<void> _save() async {
    final userId = _userId;
    if (userId == null || _saving || _selectedUnitId == _savedUnitId) return;
    setState(() => _saving = true);
    try {
      await widget.client
          .from('profiles')
          .update({'service_area_geography_unit_id': _selectedUnitId})
          .eq('id', userId);
      if (!mounted) return;
      setState(() {
        _savedUnitId = _selectedUnitId;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your service area has been saved.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save your area: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final legacyLocation = [
      _city,
      _state,
    ].where((value) => value != null && value.trim().isNotEmpty).join(', ');
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Service Area'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Existing profile location',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          legacyLocation.isEmpty
                              ? 'City and state are not set.'
                              : legacyLocation,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Saving this service-area selection does not rewrite the city/state fields used by older reports.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                GeographyCascadePicker(
                  key: ValueKey(_savedUnitId ?? 'no-saved-area'),
                  client: widget.client,
                  initialUnitId: _savedUnitId,
                  title: 'Choose your service area',
                  helperText: 'Choose your state, district, sub-district, and the officially recorded town or village. Only verified parent-child records and verified town-to-Tehsil links are shown. Ward numbers are not used.',
                  onChanged: (value) => setState(() => _selectedUnitId = value),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 50,
                  child: FilledButton.icon(
                    onPressed: _saving || _selectedUnitId == _savedUnitId
                        ? null
                        : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving...' : 'Save service area'),
                  ),
                ),
              ],
            ),
    );
  }
}
