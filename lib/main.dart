import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_saver/file_saver.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cross_file/cross_file.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'profile_photo_service.dart';
import 'services/image_optimization_service.dart';

import 'firebase_options.dart';
import 'preacher_reports_screen.dart';
import 'life_journey_screen.dart';
import 'staff_workspace_screen.dart';
import 'admin_control_center_screen.dart';
import 'geography_profile_screen.dart';
import 'offline_life_journey_sync.dart';
import 'offline_sadhana_queue.dart';
import 'sadhana_items_editor.dart';
import 'assisted_sadhana_workspace.dart';
import 'donation_manager_workspace.dart';
import 'devotee_account_claim_screen.dart';
import 'role_permission_management_screen.dart';
import 'communications_calendar_screen.dart';
import 'diksha_guru_admin_screen.dart';
import 'achievement_studio_screen.dart';
import 'geography_cascade_picker.dart';

import 'package:my_sadhna/services/selection_option_index.dart';

Future<void> launchSafeWhatsAppDigest({
  required BuildContext context,
  required String title,
  required String message,
}) async {
  final text = '*$title*\n\n$message';
  final uri = Uri.https('wa.me', '/', {'text': text});
  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);

  if (!launched && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not open WhatsApp. Please try again.'),
      ),
    );
  }
}

final ValueNotifier<int> globalUnreadNoticeCount = ValueNotifier<int>(0);
final ValueNotifier<int> globalSadhanaRefreshNotifier = ValueNotifier<int>(0);

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

const int kCurrentInstalledVersionCode = 2026;
const String kCurrentAppVersionName = '1.0.57';
const String kVercelApkDownloadUrl =
    'https://mysadhna.vercel.app/downloads/my_sadhna.apk';

String _extractLocalAreaFromAddress(
  String? rawAddress,
  String? city,
  String? state,
) {
  var value = rawAddress?.trim() ?? '';
  if (value.isEmpty) return '';
  final suffix = [city, state]
      .where((part) => part != null && part.trim().isNotEmpty)
      .map((part) => part!.trim())
      .join(', ');
  if (suffix.isNotEmpty && value.toLowerCase().endsWith(suffix.toLowerCase())) {
    value = value.substring(0, value.length - suffix.length);
    value = value.replaceFirst(RegExp(r'[,\s]+$'), '').trim();
  }
  return value;
}

String _composeProfileAddress({
  required String localArea,
  required String city,
  required String state,
}) => [
  localArea.trim(),
  city.trim(),
  state.trim(),
].where((part) => part.isNotEmpty).join(', ');

// Shared profile choices used by onboarding, profile editing, preacher and admin forms.
// Keep these values aligned across every role so stored values remain consistent.
final List<String> kProfessionOptions = [
  'Job / Service',
  'Business',
  'Housewife / Homemaker',
  'Retired',
  'Teacher',
  'Student',
  'Farmer',
  'Self-employed / Freelancer',
  'Religious / Temple Service',
  'Not currently working',
  'Other',
];

final List<String> kEducationOptions = [
  'Below 10th',
  '10th Pass',
  '12th Pass',
  'Diploma',
  'Currently pursuing Graduation',
  'Graduate',
  'Postgraduate',
  'PhD / Doctorate',
  'Other',
];

final Map<String, List<String>> kIndiaStatesAndCities = {
  'Andhra Pradesh': [
    'Amaravati',
    'Visakhapatnam',
    'Vijayawada',
    'Guntur',
    'Tirupati',
    'Nellore',
    'Kurnool',
    'Other',
  ],
  'Arunachal Pradesh': [
    'Itanagar',
    'Naharlagun',
    'Tawang',
    'Pasighat',
    'Other',
  ],
  'Assam': ['Guwahati', 'Silchar', 'Dibrugarh', 'Jorhat', 'Tezpur', 'Other'],
  'Bihar': ['Patna', 'Gaya', 'Bhagalpur', 'Muzaffarpur', 'Darbhanga', 'Other'],
  'Chhattisgarh': ['Raipur', 'Bhilai', 'Bilaspur', 'Korba', 'Durg', 'Other'],
  'Goa': ['Panaji', 'Margao', 'Vasco da Gama', 'Mapusa', 'Other'],
  'Gujarat': [
    'Ahmedabad',
    'Surat',
    'Vadodara',
    'Rajkot',
    'Bhavnagar',
    'Jamnagar',
    'Gandhinagar',
    'Dwarka',
    'Other',
  ],
  'Haryana': [
    'Chandigarh',
    'Gurugram',
    'Faridabad',
    'Panipat',
    'Ambala',
    'Karnal',
    'Hisar',
    'Kurukshetra',
    'Other',
  ],
  'Himachal Pradesh': [
    'Shimla',
    'Dharamshala',
    'Mandi',
    'Solan',
    'Kullu',
    'Other',
  ],
  'Jharkhand': [
    'Ranchi',
    'Jamshedpur',
    'Dhanbad',
    'Bokaro',
    'Deoghar',
    'Other',
  ],
  'Karnataka': [
    'Bengaluru',
    'Mysuru',
    'Mangaluru',
    'Hubballi',
    'Belagavi',
    'Udupi',
    'Other',
  ],
  'Kerala': [
    'Thiruvananthapuram',
    'Kochi',
    'Kozhikode',
    'Thrissur',
    'Kollam',
    'Other',
  ],
  'Madhya Pradesh': [
    'Bhopal',
    'Indore',
    'Gwalior',
    'Jabalpur',
    'Ujjain',
    'Sagar',
    'Other',
  ],
  'Maharashtra': [
    'Mumbai',
    'Pune',
    'Nagpur',
    'Nashik',
    'Thane',
    'Aurangabad',
    'Solapur',
    'Kolhapur',
    'Navi Mumbai',
    'Other',
  ],
  'Manipur': ['Imphal', 'Thoubal', 'Churachandpur', 'Other'],
  'Meghalaya': ['Shillong', 'Tura', 'Jowai', 'Other'],
  'Mizoram': ['Aizawl', 'Lunglei', 'Champhai', 'Other'],
  'Nagaland': ['Kohima', 'Dimapur', 'Mokokchung', 'Other'],
  'Odisha': [
    'Bhubaneswar',
    'Puri',
    'Cuttack',
    'Rourkela',
    'Sambalpur',
    'Other',
  ],
  'Punjab': [
    'Amritsar',
    'Ludhiana',
    'Jalandhar',
    'Patiala',
    'Bathinda',
    'Mohali',
    'Other',
  ],
  'Rajasthan': [
    'Jaipur',
    'Sawai Madhopur',
    'Kota',
    'Jodhpur',
    'Udaipur',
    'Ajmer',
    'Bikaner',
    'Alwar',
    'Bhilwara',
    'Sikar',
    'Bharatpur',
    'Other',
  ],
  'Sikkim': ['Gangtok', 'Namchi', 'Gyalshing', 'Other'],
  'Tamil Nadu': [
    'Chennai',
    'Coimbatore',
    'Madurai',
    'Tiruchirappalli',
    'Salem',
    'Tirunelveli',
    'Other',
  ],
  'Telangana': [
    'Hyderabad',
    'Warangal',
    'Nizamabad',
    'Karimnagar',
    'Khammam',
    'Other',
  ],
  'Tripura': ['Agartala', 'Udaipur', 'Dharmanagar', 'Other'],
  'Uttar Pradesh': [
    'Lucknow',
    'Vrindavan',
    'Mathura',
    'Varanasi',
    'Kanpur',
    'Agra',
    'Prayagraj',
    'Ayodhya',
    'Noida',
    'Ghaziabad',
    'Meerut',
    'Bareilly',
    'Other',
  ],
  'Uttarakhand': [
    'Dehradun',
    'Haridwar',
    'Rishikesh',
    'Haldwani',
    'Roorkee',
    'Other',
  ],
  'West Bengal': [
    'Kolkata',
    'Mayapur',
    'Howrah',
    'Siliguri',
    'Durgapur',
    'Asansol',
    'Kharagpur',
    'Other',
  ],
  'Andaman & Nicobar Islands': ['Port Blair', 'Other'],
  'Chandigarh': ['Chandigarh'],
  'Dadra & Nagar Haveli and Daman & Diu': ['Daman', 'Silvassa', 'Diu', 'Other'],
  'Delhi (NCT)': [
    'New Delhi',
    'North Delhi',
    'South Delhi',
    'East Delhi',
    'West Delhi',
    'Other',
  ],
  'Jammu & Kashmir': ['Jammu', 'Srinagar', 'Udhampur', 'Anantnag', 'Other'],
  'Ladakh': ['Leh', 'Kargil', 'Other'],
  'Lakshadweep': ['Kavaratti', 'Other'],
  'Puducherry': ['Puducherry', 'Karaikal', 'Mahe', 'Yanam', 'Other'],
  // Legacy value retained so existing profiles can still be edited safely.
  'Delhi NCR': [
    'New Delhi',
    'North Delhi',
    'South Delhi',
    'East Delhi',
    'West Delhi',
    'Noida',
    'Gurugram',
    'Faridabad',
    'Ghaziabad',
    'Other',
  ],
};

final supabase = Supabase.instance.client;

bool kProfileOptionCatalogReady = false;

Future<void> refreshGlobalOptionLists() async {
  kProfileOptionCatalogReady = false;
  try {
    final activeSetRows = await supabase
        .from('option_sets')
        .select('option_set_key')
        .inFilter('option_set_key', ['profession', 'education', 'city'])
        .eq('is_active', true);
    final activeSetKeys = (activeSetRows as List<dynamic>)
        .whereType<Map>()
        .map((row) => row['option_set_key']?.toString() ?? '')
        .where((key) => key.isNotEmpty)
        .toSet();

    if (!activeSetKeys.contains('profession') ||
        !activeSetKeys.contains('education')) {
      throw StateError('Profession or education catalogue is inactive.');
    }

    final rows = await supabase
        .from('option_values')
        .select('option_set_key,scope_key,label')
        .inFilter('option_set_key', activeSetKeys.toList())
        .eq('is_active', true)
        .order('label')
        .limit(2000);
    final values = (rows as List<dynamic>)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();

    final professions =
        values
            .where((row) => row['option_set_key'] == 'profession')
            .map((row) => row['label']?.toString().trim() ?? '')
            .where(
              (value) => value.isNotEmpty && value.toLowerCase() != 'other',
            )
            .toSet()
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final education =
        values
            .where((row) => row['option_set_key'] == 'education')
            .map((row) => row['label']?.toString().trim() ?? '')
            .where(
              (value) => value.isNotEmpty && value.toLowerCase() != 'other',
            )
            .toSet()
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    if (professions.isEmpty || education.isEmpty) {
      throw StateError('Active profession or education options are empty.');
    }

    // Active database catalogue is authoritative. Retired values never appear.
    kProfessionOptions
      ..clear()
      ..addAll(professions)
      ..add('Other');
    kEducationOptions
      ..clear()
      ..addAll(education)
      ..add('Other');

    for (final state in kIndiaStatesAndCities.keys.toList()) {
      kIndiaStatesAndCities[state] = <String>['Other'];
    }
    for (final row in values.where((row) => row['option_set_key'] == 'city')) {
      final state = row['scope_key']?.toString().trim() ?? '';
      final city = row['label']?.toString().trim() ?? '';
      if (state.isEmpty || city.isEmpty || city.toLowerCase() == 'other') {
        continue;
      }
      final cities = kIndiaStatesAndCities.putIfAbsent(
        state,
        () => <String>['Other'],
      );
      cities.removeWhere((value) => value.toLowerCase() == 'other');
      if (!cities.any((value) => value.toLowerCase() == city.toLowerCase())) {
        cities.add(city);
      }
      cities.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      cities.add('Other');
    }
    kProfileOptionCatalogReady = true;
  } catch (error) {
    kProfileOptionCatalogReady = false;
    debugPrint(
      'Current profile option catalogue could not be verified: $error',
    );
  }
}

Future<void> publishOtherCatalogueValue(
  String optionSetKey,
  String value, {
  String? scopeKey,
}) async {
  final label = value.trim();
  if (label.length < 2)
    throw StateError('Enter at least 2 characters for the new option.');
  try {
    await supabase.rpc(
      'my_sadhna_add_catalog_option',
      params: {
        'p_option_set_key': optionSetKey,
        'p_label': label,
        if (scopeKey != null) 'p_scope_key': scopeKey.trim(),
      },
    );
    await refreshGlobalOptionLists();
  } catch (error) {
    debugPrint('Could not publish $optionSetKey option "$label": $error');
    rethrow;
  }
}

/// Searchable picker used instead of Flutter's dropdown overlay. Options are
/// alphabetically sorted, searchable, and separated with visible dividers.
Future<T?> _showSelectionOptionsSheet<T>({
  required BuildContext context,
  required List<T> items,
  required String Function(T) labelBuilder,
  required String title,
  required T? selectedValue,
  bool showSearch = true,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  try {
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  } catch (_) {
    // The selection sheet should still open on platforms without a text input channel.
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFFFFFCF9),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _SearchableOptionsSheet<T>(
      items: items,
      labelBuilder: labelBuilder,
      title: title,
      selectedValue: selectedValue,
      showSearch: showSearch,
    ),
  );
}

class SearchableSelectFormField<T> extends FormField<T> {
  SearchableSelectFormField({
    super.key,
    required List<T> items,
    required String Function(T) labelBuilder,
    required String label,
    required ValueChanged<T?> onChanged,
    T? initialValue,
    String? hint,
    IconData? icon,
    String? Function(T?)? validator,
    bool showSearch = true,
  }) : super(
         initialValue: initialValue,
         validator: validator,
         builder: (field) => Builder(
           builder: (context) => Column(
             crossAxisAlignment: CrossAxisAlignment.start,
             children: [
               Padding(
                 padding: const EdgeInsets.only(left: 3, bottom: 6),
                 child: Text(
                   '$label *',
                   style: const TextStyle(
                     fontSize: 13,
                     fontWeight: FontWeight.w600,
                     color: AppColors.textMuted,
                   ),
                 ),
               ),
               InkWell(
                 borderRadius: BorderRadius.circular(14),
                 onTap: items.isEmpty
                     ? null
                     : () async {
                         final selected = await _showSelectionOptionsSheet<T>(
                           context: context,
                           items: items,
                           labelBuilder: labelBuilder,
                           title: label,
                           selectedValue: field.value,
                           showSearch: showSearch,
                         );
                         if (selected != null) {
                           await WidgetsBinding.instance.endOfFrame;
                           if (!field.mounted) return;
                           field.didChange(selected);
                           onChanged(selected);
                         }
                       },
                 child: Container(
                   constraints: const BoxConstraints(minHeight: 58),
                   padding: const EdgeInsets.symmetric(
                     horizontal: 14,
                     vertical: 13,
                   ),
                   decoration: BoxDecoration(
                     color: const Color(0xFFFFFCFA),
                     borderRadius: BorderRadius.circular(14),
                     border: Border.all(
                       color: field.hasError
                           ? AppColors.sacredRed
                           : AppColors.borderSubtle,
                       width: field.hasError ? 1.4 : 1,
                     ),
                   ),
                   child: Row(
                     children: [
                       if (icon != null) ...[
                         Icon(icon, color: AppColors.saffronDark, size: 22),
                         const SizedBox(width: 12),
                       ],
                       Expanded(
                         child: Text(
                           field.value == null
                               ? (hint ?? 'Tap to choose')
                               : labelBuilder(field.value as T),
                           maxLines: 1,
                           overflow: TextOverflow.ellipsis,
                           style: TextStyle(
                             fontSize: 15,
                             color: field.value == null
                                 ? AppColors.textMuted
                                 : AppColors.textDark,
                             fontWeight: field.value == null
                                 ? FontWeight.normal
                                 : FontWeight.w600,
                           ),
                         ),
                       ),
                       Icon(
                         showSearch && items.length > 12
                             ? Icons.search_rounded
                             : Icons.expand_more_rounded,
                         color: AppColors.textMuted,
                       ),
                     ],
                   ),
                 ),
               ),
               if (field.errorText != null)
                 Padding(
                   padding: const EdgeInsets.only(left: 12, top: 5),
                   child: Text(
                     field.errorText!,
                     style: TextStyle(
                       color: Theme.of(context).colorScheme.error,
                       fontSize: 12,
                     ),
                   ),
                 ),
             ],
           ),
         ),
       );
}

class SearchableChoice<T> extends StatelessWidget {
  final String title;
  final List<T> items;
  final T selectedValue;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onChanged;
  final IconData? icon;
  final bool showSearch;
  final bool showTitleLabel;

  const SearchableChoice({
    super.key,
    required this.title,
    required this.items,
    required this.selectedValue,
    required this.labelBuilder,
    required this.onChanged,
    this.icon,
    this.showSearch = true,
    this.showTitleLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitleLabel)
          Padding(
            padding: const EdgeInsets.only(left: 3, bottom: 6),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textMuted,
              ),
            ),
          ),
        InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: items.isEmpty
              ? null
              : () async {
                  final selected = await _showSelectionOptionsSheet<T>(
                    context: context,
                    items: items,
                    labelBuilder: labelBuilder,
                    title: title,
                    selectedValue: selectedValue,
                    showSearch: showSearch,
                  );
                  if (selected != null && context.mounted) onChanged(selected);
                },
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFCFA),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, color: AppColors.saffronDark, size: 21),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    labelBuilder(selectedValue),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: AppColors.textDark,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  showSearch && items.length > 12
                      ? Icons.search_rounded
                      : Icons.expand_more_rounded,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SearchableOptionsSheet<T> extends StatefulWidget {
  final List<T> items;
  final String Function(T) labelBuilder;
  final String title;
  final T? selectedValue;
  final bool showSearch;

  const _SearchableOptionsSheet({
    required this.items,
    required this.labelBuilder,
    required this.title,
    required this.selectedValue,
    this.showSearch = true,
  });

  @override
  State<_SearchableOptionsSheet<T>> createState() =>
      _SearchableOptionsSheetState<T>();
}

class _SearchableOptionsSheetState<T>
    extends State<_SearchableOptionsSheet<T>> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  late SelectionOptionIndex<T> _optionIndex;

  @override
  void initState() {
    super.initState();
    _prepareOptions();
  }

  @override
  void didUpdateWidget(covariant _SearchableOptionsSheet<T> oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!identical(oldWidget.items, widget.items) ||
        oldWidget.labelBuilder != widget.labelBuilder) {
      _prepareOptions();
    }
  }

  void _prepareOptions() {
    _optionIndex = SelectionOptionIndex<T>(
      items: widget.items,
      labelBuilder: widget.labelBuilder,
    );
  }

  List<SelectionOption<T>> get _filteredItems => _optionIndex.filter(_query);

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredItems;
    final media = MediaQuery.of(context);
    final keyboardInset = media.viewInsets.bottom;
    final upperLimit = media.size.height * 0.82;
    final lowerLimit = upperLimit >= 240 ? 240.0 : upperLimit;
    final availableHeight = media.size.height - keyboardInset - 24;
    final sheetHeight = availableHeight
        .clamp(lowerLimit, upperLimit)
        .toDouble();

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderSubtle,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Choose ${widget.title}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            if (widget.showSearch && widget.items.length > 12) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: TextField(
                  controller: _searchController,
                  autofocus: false,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'Search ${widget.title.toLowerCase()} (optional)',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 12,
                    ),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.borderSubtle,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.borderSubtle,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            const Divider(height: 1),
            Expanded(
              child: items.isEmpty
                  ? const Center(child: Text('No matching options found.'))
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(
                        height: 1,
                        thickness: 0.7,
                        indent: 18,
                        endIndent: 18,
                        color: AppColors.borderSubtle,
                      ),
                      itemBuilder: (context, index) {
                        final SelectionOption<T> option = items[index];
                        final selected = option.value == widget.selectedValue;

                        return ListTile(
                          dense: true,
                          visualDensity: const VisualDensity(vertical: -1),
                          minVerticalPadding: 5,
                          title: Text(
                            option.label,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.2,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: selected
                                  ? AppColors.saffronDark
                                  : AppColors.textDark,
                            ),
                          ),
                          trailing: selected
                              ? const Icon(
                                  Icons.check_circle,
                                  color: AppColors.saffronDark,
                                )
                              : null,
                          onTap: () =>
                              Navigator.of(context).pop<T>(option.value),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

String? avatarUrlForUser(User? user) {
  final metadata = user?.userMetadata;
  if (metadata == null) return null;
  for (final key in const ['avatar_url', 'picture', 'photo']) {
    final value = metadata[key]?.toString().trim();
    if (ProfilePhotoService.isSafeExternalUrl(value)) {
      return value;
    }
  }
  return null;
}

Future<void> syncCurrentUserAvatar() async {
  final user = supabase.auth.currentUser;
  final initiatingUserId = user?.id;
  final avatarUrl = avatarUrlForUser(user);
  if (user == null || initiatingUserId == null || avatarUrl == null) return;
  try {
    final saved = await supabase
        .from('profiles')
        .select('avatar_url, avatar_storage_path')
        .eq('id', user.id)
        .maybeSingle();
    if (supabase.auth.currentUser?.id != initiatingUserId) return;

    // An explicitly uploaded private photo always takes precedence over
    // Google Auth metadata. Keep the original Google URL as a fallback.
    final privatePath = saved?['avatar_storage_path']?.toString().trim();
    if (privatePath != null && privatePath.isNotEmpty) return;

    if (saved?['avatar_url']?.toString() != avatarUrl) {
      if (supabase.auth.currentUser?.id != initiatingUserId) return;
      await supabase
          .from('profiles')
          .update({'avatar_url': avatarUrl})
          .eq('id', user.id);
    }
  } catch (error) {
    debugPrint('Profile avatar sync skipped: $error');
  }
}

String formatIndianNumber(num count) {
  if (count >= 10000000) {
    return (count / 10000000).toStringAsFixed(1) + ' Cr';
  } else if (count >= 100000) {
    return (count / 100000).toStringAsFixed(1) + ' L';
  } else if (count >= 1000) {
    return (count / 1000).toStringAsFixed(1) + ' K';
  }
  return count.toString();
}

class AppColors {
  static const Color saffronPrimary = Color(0xFFFF9933);
  static const Color saffronDark = Color(0xFFC04B00);
  static const Color goldAccent = Color(0xFFD97706);
  static const Color tulsiGreen = Color(0xFF1B4332);
  static const Color tulsiSoft = Color(0xFF2D6A4F);
  static const Color creamBg = Color(0xFFFAF9F6);
  static const Color cardBg = Colors.white;
  static const Color textDark = Color(0xFF1F1A17);
  static const Color textMuted = Color(0xFF6B5E55);
  static const Color sacredRed = Color(0xFF991B1B);
  static const Color borderSubtle = Color(0xFFE2D9D0);
}

class UserAvatar extends StatefulWidget {
  final String? userId;
  final String? imageUrl;
  final String name;
  final double size;
  final String photoContext;

  const UserAvatar({
    super.key,
    this.userId,
    this.imageUrl,
    required this.name,
    this.size = 44,
    this.photoContext = 'profile',
  });

  @override
  State<UserAvatar> createState() => _UserAvatarState();
}

class _UserAvatarState extends State<UserAvatar> {
  late Future<String?> _photoFuture;

  @override
  void initState() {
    super.initState();
    ProfilePhotoService.photoUpdates.addListener(_onPhotoUpdated);
    _loadPhoto();
  }

  @override
  void didUpdateWidget(covariant UserAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.photoContext != widget.photoContext) {
      _loadPhoto();
    }
  }

  void _onPhotoUpdated() {
    final userId = widget.userId?.trim();
    if (!mounted || userId == null || userId.isEmpty) return;
    setState(_loadPhoto);
  }

  @override
  void dispose() {
    ProfilePhotoService.photoUpdates.removeListener(_onPhotoUpdated);
    super.dispose();
  }

  void _loadPhoto() {
    final userId = widget.userId?.trim();
    _photoFuture = userId == null || userId.isEmpty
        ? Future<String?>.value(
            ProfilePhotoService.isSafeExternalUrl(widget.imageUrl)
                ? widget.imageUrl
                : null,
          )
        : ProfilePhotoService.resolve(
            supabase,
            userId,
            context: widget.photoContext,
          );
  }

  Widget _fallback(String initial) => CircleAvatar(
    radius: widget.size / 2,
    backgroundColor: AppColors.saffronPrimary.withValues(alpha: 0.16),
    foregroundColor: AppColors.saffronDark,
    child: Text(
      initial,
      style: TextStyle(
        fontSize: widget.size * 0.42,
        fontWeight: FontWeight.w800,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final initial = widget.name.trim().isEmpty
        ? 'D'
        : widget.name.trim()[0].toUpperCase();

    return FutureBuilder<String?>(
      future: _photoFuture,
      builder: (context, snapshot) {
        final url = snapshot.data?.trim();
        if (url == null || !ProfilePhotoService.isSafeExternalUrl(url)) {
          return _fallback(initial);
        }
        return CircleAvatar(
          radius: widget.size / 2,
          backgroundColor: AppColors.creamBg,
          child: ClipOval(
            child: Image.network(
              url,
              width: widget.size,
              height: widget.size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _fallback(initial),
            ),
          ),
        );
      },
    );
  }
}

class ProfilePrivacyControls extends StatefulWidget {
  final String targetUserId;
  final bool hideName;
  final bool hidePhoto;
  final bool? hideDikshaGuruSuffix;
  final String? heading;
  final VoidCallback? onSaved;

  const ProfilePrivacyControls({
    super.key,
    required this.targetUserId,
    required this.hideName,
    required this.hidePhoto,
    this.hideDikshaGuruSuffix,
    this.heading,
    this.onSaved,
  });

  @override
  State<ProfilePrivacyControls> createState() => _ProfilePrivacyControlsState();
}

class _ProfilePrivacyControlsState extends State<ProfilePrivacyControls> {
  late bool _hideName;
  late bool _hidePhoto;
  late bool _hideDikshaGuruSuffix;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _hideName = widget.hideName;
    _hidePhoto = widget.hidePhoto;
    _hideDikshaGuruSuffix = widget.hideDikshaGuruSuffix ?? false;
  }

  @override
  void didUpdateWidget(covariant ProfilePrivacyControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetUserId != widget.targetUserId ||
        oldWidget.hideName != widget.hideName ||
        oldWidget.hidePhoto != widget.hidePhoto ||
        oldWidget.hideDikshaGuruSuffix != widget.hideDikshaGuruSuffix) {
      _hideName = widget.hideName;
      _hidePhoto = widget.hidePhoto;
      _hideDikshaGuruSuffix = widget.hideDikshaGuruSuffix ?? false;
    }
  }

  Future<void> _save({
    bool? hideName,
    bool? hidePhoto,
    bool? hideDikshaGuruSuffix,
  }) async {
    if (_saving || widget.targetUserId.isEmpty) return;
    final previousName = _hideName;
    final previousPhoto = _hidePhoto;
    final previousSuffix = _hideDikshaGuruSuffix;
    setState(() {
      _hideName = hideName ?? _hideName;
      _hidePhoto = hidePhoto ?? _hidePhoto;
      _hideDikshaGuruSuffix = hideDikshaGuruSuffix ?? _hideDikshaGuruSuffix;
      _saving = true;
    });

    try {
      await supabase.rpc(
        'my_sadhna_update_profile_privacy',
        params: {
          'p_target_user_id': widget.targetUserId,
          'p_hide_name': _hideName,
          'p_hide_photo': _hidePhoto,
          if (widget.hideDikshaGuruSuffix != null)
            'p_hide_diksha_guru_suffix': _hideDikshaGuruSuffix,
        },
      );
      ProfilePhotoService.invalidate(widget.targetUserId);
      widget.onSaved?.call();
    } catch (error) {
      if (mounted) {
        setState(() {
          _hideName = previousName;
          _hidePhoto = previousPhoto;
          _hideDikshaGuruSuffix = previousSuffix;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not update privacy settings: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSelf = widget.targetUserId == supabase.auth.currentUser?.id;
    final nameLabel = isSelf
        ? 'Hide My Full Name on Leaderboard'
        : 'Hide This Devotee\'s Full Name on Leaderboard';
    final photoLabel = isSelf
        ? 'Hide My Photo on Leaderboard'
        : 'Hide This Devotee\'s Photo on Leaderboard';
    final suffixLabel = isSelf
        ? 'Hide My Diksha Guru Suffix on Leaderboard'
        : 'Hide This Devotee\'s Diksha Guru Suffix on Leaderboard';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.heading != null) ...[
          Text(
            widget.heading!,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: AppColors.textDark,
            ),
          ),
          const SizedBox(height: 4),
        ],
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: Text(nameLabel),
          value: _hideName,
          onChanged: _saving ? null : (value) => _save(hideName: value),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: Text(photoLabel),
          value: _hidePhoto,
          onChanged: _saving ? null : (value) => _save(hidePhoto: value),
        ),
        if (widget.hideDikshaGuruSuffix != null)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            visualDensity: VisualDensity.compact,
            title: Text(suffixLabel),
            value: _hideDikshaGuruSuffix,
            onChanged: _saving
                ? null
                : (value) => _save(hideDikshaGuruSuffix: value),
          ),
        if (_saving)
          const Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    );
  }
}

class VaishnavaTilakLogo extends StatelessWidget {
  final double size;
  final bool showText;

  const VaishnavaTilakLogo({
    super.key,
    this.size = 48.0,
    this.showText = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(size: Size(size, size * 1.25), painter: _TilakPainter()),
        if (showText) ...[
          const SizedBox(height: 8),
          const Text(
            'My Sadhna',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: AppColors.saffronDark,
              letterSpacing: 0.5,
            ),
          ),
          const Text(
            'हरे कृष्ण हरे राम 🙏',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.tulsiSoft,
            ),
          ),
        ],
      ],
    );
  }
}

class _TilakPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final ringPaint = Paint()
      ..color = AppColors.goldAccent.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.045;
    canvas.drawCircle(Offset(w / 2, h * 0.5), w * 0.44, ringPaint);

    final tilakPaint = Paint()
      ..color = AppColors.saffronPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.08
      ..strokeCap = StrokeCap.round;

    final leftPath = Path()
      ..moveTo(w * 0.38, h * 0.15)
      ..quadraticBezierTo(w * 0.36, h * 0.45, w * 0.42, h * 0.62);

    final rightPath = Path()
      ..moveTo(w * 0.62, h * 0.15)
      ..quadraticBezierTo(w * 0.64, h * 0.45, w * 0.58, h * 0.62);

    canvas.drawPath(leftPath, tilakPaint);
    canvas.drawPath(rightPath, tilakPaint);

    final dropPaint = Paint()
      ..color = AppColors.goldAccent
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(w / 2, h * 0.32), w * 0.05, dropPaint);

    final tulsiPaint = Paint()
      ..color = AppColors.tulsiGreen
      ..style = PaintingStyle.fill;

    final leafPath = Path()
      ..moveTo(w / 2, h * 0.60)
      ..cubicTo(w * 0.34, h * 0.66, w * 0.42, h * 0.82, w / 2, h * 0.88)
      ..cubicTo(w * 0.58, h * 0.82, w * 0.66, h * 0.66, w / 2, h * 0.60);

    canvas.drawPath(leafPath, tulsiPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

final _prabhupadaDailyQuotes = [
  {
    'en': 'Chant Hare Krishna and your life will be sublime.',
    'ref': 'Srila Prabhupada',
  },
  {
    'en': 'Sadhana means regular practice of devotional service under the direction of the spiritual master.',
    'ref': 'Nectar of Devotion',
  },
  {
    'en': 'The holy name of Krishna is transcendentally blissful. It bestows all spiritual benedictions.',
    'ref': 'Caitanya Caritamrta',
  },
  {
    'en': 'One who is steadfast in chanting 16 rounds daily is immediately freed from material contamination.',
    'ref': 'Teachings of Lord Caitanya',
  },
  {
    'en': 'Books are the basis, utility is the principle, purity is the force, preaching is the essence.',
    'ref': 'Srila Prabhupada Motto',
  },
];

class PrabhupadaNectar {
  static Map<String, String> getQuoteForToday() {
    final now = DateTime.now();
    final dayOfYear = now.difference(DateTime(now.year, 1, 1)).inDays;
    return _prabhupadaDailyQuotes[dayOfYear % _prabhupadaDailyQuotes.length];
  }
}

class PreacherItem {
  final String id;
  final String codeSuffix;
  final String displayTitle;
  final bool isActive;

  const PreacherItem({
    required this.id,
    required this.codeSuffix,
    required this.displayTitle,
    this.isActive = true,
  });

  factory PreacherItem.fromMap(Map<String, dynamic> map) {
    return PreacherItem(
      id: map['id']?.toString() ?? '',
      codeSuffix: map['code_suffix']?.toString() ?? '',
      displayTitle: map['display_title']?.toString() ?? 'Preacher',
      isActive: map['is_active'] == true,
    );
  }
}

class AdminStats {
  final int devotees;
  final int preachers;
  final List<DevoteeProfileItem> devoteesList;
  final List<PreacherItem> preachersList;

  const AdminStats({
    required this.devotees,
    required this.preachers,
    required this.devoteesList,
    required this.preachersList,
  });
}

class DevoteeProfileItem {
  final String id;
  final String fullName;
  final String email;
  final String phoneNumber;
  final String profession;
  final String education;
  final String address;
  final bool hideName;
  final bool hidePhoto;
  final bool hideDikshaGuruSuffix;
  final String? canonicalDevoteeId;
  final String role;
  final String? preacherId;
  final String preacherTitle;
  final String preacherSuffix;
  final String? latestEntryDate;
  final String? dateOfBirth;
  final String city;
  final String state;
  final double last7Sp;
  final int last7Rounds;
  final int last7Days;

  bool get needsProfileCompletion {
    if (role != 'counselee') return false;
    final validPhone = RegExp(r'^[6-9]\d{9}$').hasMatch(phoneNumber.trim());
    final dob = DateTime.tryParse(dateOfBirth?.trim() ?? '');
    final validDob = dob != null && !dob.isAfter(DateTime.now());
    final validProfession = kProfessionOptions.any(
      (value) =>
          value != 'Other' &&
          value.toLowerCase() == profession.trim().toLowerCase(),
    );
    final validEducation = kEducationOptions.any(
      (value) =>
          value != 'Other' &&
          value.toLowerCase() == education.trim().toLowerCase(),
    );
    return fullName.trim().length < 2 ||
        !validPhone ||
        !validDob ||
        !validProfession ||
        !validEducation ||
        city.trim().isEmpty ||
        state.trim().isEmpty ||
        (preacherId?.trim().isNotEmpty != true);
  }

  const DevoteeProfileItem({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phoneNumber,
    required this.profession,
    required this.education,
    required this.address,
    required this.hideName,
    this.hidePhoto = false,
    this.hideDikshaGuruSuffix = false,
    this.canonicalDevoteeId,
    required this.role,
    required this.preacherId,
    required this.preacherTitle,
    this.preacherSuffix = '',
    this.latestEntryDate,
    this.dateOfBirth,
    this.city = '',
    this.state = '',
    this.last7Sp = 0,
    this.last7Rounds = 0,
    this.last7Days = 0,
  });
}

class DailyLogData {
  final String id;
  final String entryDate;
  final String wakeUpTime;
  final String bedTime;
  final int chantingRounds;
  final int spBookReadingMinutes;
  final int spLectureMinutes;
  final int otherHearingMinutes;
  final int shlokasMemorized;
  final double calculatedScore;
  final double wakeUpSP;
  final double bedTimeSP;
  final bool isStreakFreeze;
  final bool wakeUpTimeRecorded;
  final bool bedTimeRecorded;

  const DailyLogData({
    required this.id,
    required this.entryDate,
    required this.wakeUpTime,
    required this.bedTime,
    required this.chantingRounds,
    required this.spBookReadingMinutes,
    required this.spLectureMinutes,
    required this.otherHearingMinutes,
    required this.shlokasMemorized,
    required this.calculatedScore,
    this.wakeUpSP = 0,
    this.bedTimeSP = 0,
    this.isStreakFreeze = false,
    this.wakeUpTimeRecorded = true,
    this.bedTimeRecorded = true,
  });

  factory DailyLogData.fromMap(Map<String, dynamic> map) {
    return DailyLogData(
      id: map['id']?.toString() ?? '',
      entryDate: map['entry_date']?.toString() ?? '',
      wakeUpTime: map['wake_up_time']?.toString() ?? '04:00:00',
      bedTime: map['bed_time']?.toString() ?? '21:45:00',
      chantingRounds: (map['chanting_rounds'] as num?)?.toInt() ?? 0,
      spBookReadingMinutes:
          (map['sp_book_reading_minutes'] as num?)?.toInt() ?? 0,
      spLectureMinutes:
          (map['sp_lecture_hearing_minutes'] as num?)?.toInt() ?? 0,
      otherHearingMinutes: (map['other_hearing_minutes'] as num?)?.toInt() ?? 0,
      shlokasMemorized: (map['shlokas_memorized'] as num?)?.toInt() ?? 0,
      calculatedScore: (map['calculated_score'] as num?)?.toDouble() ?? 0.0,
      wakeUpSP: (map['wake_up_sp'] as num?)?.toDouble() ?? 0.0,
      bedTimeSP: (map['bed_time_sp'] as num?)?.toDouble() ?? 0.0,
      isStreakFreeze: map['is_streak_freeze'] == true,
      wakeUpTimeRecorded: map['wake_up_time_recorded'] != false,
      bedTimeRecorded: map['bed_time_recorded'] != false,
    );
  }
}

class PersonalStats {
  final double totalSP;
  final double avgSP;
  final int totalRounds;
  final int count;
  final int currentStreak;
  final int longestStreak;
  final bool hasLoggedToday;
  final DailyLogData? todayEntry;
  final List<DailyLogData> recent;
  final String? counselorNote;
  final String? counselorTitle;
  final String? counselorId;
  final String? dateOfBirth;

  const PersonalStats({
    required this.totalSP,
    required this.avgSP,
    required this.totalRounds,
    required this.count,
    required this.currentStreak,
    required this.longestStreak,
    required this.hasLoggedToday,
    required this.todayEntry,
    required this.recent,
    this.counselorNote,
    this.counselorTitle,
    this.counselorId,
    this.dateOfBirth,
  });
}

class RankingItem {
  final int rank;
  final String devoteeId;
  final String userId;
  final String devoteeName;
  final String? preacherId;
  final String preacherTitle;
  final String dikshaGuruSuffix;
  final double totalSp;
  double get totalSP => totalSp;
  final int totalRounds;
  final bool isCurrentUser;
  final String? avatarUrl;

  RankingItem({
    required this.rank,
    required this.devoteeId,
    required this.userId,
    required this.devoteeName,
    this.preacherId,
    required this.preacherTitle,
    required this.dikshaGuruSuffix,
    required this.totalSp,
    required this.totalRounds,
    required this.isCurrentUser,
    this.avatarUrl,
  });

  factory RankingItem.fromMap(Map<String, dynamic> map) {
    return RankingItem(
      rank: int.tryParse(map['rank']?.toString() ?? '1') ?? 1,
      devoteeId: map['devotee_id']?.toString() ?? '',
      userId: map['user_id']?.toString() ?? '',
      devoteeName: map['devotee_name']?.toString() ?? 'Devotee',
      preacherId: map['preacher_id']?.toString(),
      preacherTitle: map['preacher_title']?.toString() ?? 'General Circle',
      dikshaGuruSuffix: map['diksha_guru_suffix']?.toString() ?? '',
      totalSp: double.tryParse(map['total_sp']?.toString() ?? '0') ?? 0.0,
      totalRounds: int.tryParse(map['total_rounds']?.toString() ?? '0') ?? 0,
      isCurrentUser: map['is_current_user'] == true,
      avatarUrl: map['avatar_url']?.toString(),
    );
  }
}

DateTime mySadhnaIstNow() =>
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

DateTime mySadhnaIstToday() {
  final ist = mySadhnaIstNow();
  return DateTime(ist.year, ist.month, ist.day);
}

String mySadhnaIstDateString([DateTime? date]) {
  final d = date ?? mySadhnaIstNow();
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

DateTime? mySadhnaParseCalendarDateUtc(String? value) {
  if (value == null) return null;
  final parsed = DateTime.tryParse(value.trim());
  if (parsed == null) return null;
  return DateTime.utc(parsed.year, parsed.month, parsed.day);
}

class OfflineSadhanaSyncManager {
  static const String _kOfflineKey = 'cached_offline_sadhana_entries';
  static String? lastNonNetworkError;

  // Serializes queue reads/writes so a save cannot be overwritten by a sync.
  static Future<void> _queueTail = Future<void>.value();

  static Future<T> _withQueueLock<T>(Future<T> Function() action) async {
    final previous = _queueTail;
    final release = Completer<void>();
    _queueTail = release.future;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
    }
  }

  static bool isLikelyNetworkFailure(Object error) {
    // Runtime-type matching keeps this cross-platform (including Flutter web)
    // without importing dart:io. Server/auth/validation exceptions are excluded.
    const transportTypes = <String>{
      'SocketException',
      'ClientException',
      'TimeoutException',
      'HandshakeException',
      'HttpException',
      'AuthRetryableFetchException',
      'FetchException',
    };
    return transportTypes.contains(error.runtimeType.toString());
  }

  static Future<void> saveLocalOffering(Map<String, dynamic> data) {
    final key = OfflineSadhanaQueue.entryKey(data);
    if (key == null) {
      throw ArgumentError(
        'Offline sadhana entry must include user_id and entry_date.',
      );
    }

    return _withQueueLock(() async {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getStringList(_kOfflineKey) ?? <String>[];
      final merged = OfflineSadhanaQueue.merge(cached, data);
      final stored = await prefs.setStringList(_kOfflineKey, merged);
      if (!stored) {
        throw StateError(
          'The device could not persist the offline Sadhana entry. Please retry.',
        );
      }
      debugPrint(
        'Offline Sadhana queued: ${data['user_id']} / ${data['entry_date']} '
        '(queue records: ${merged.length}).',
      );
    });
  }

  static Future<int> syncCachedOfferings() async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return 0;

    return _withQueueLock(() async {
      final prefs = await SharedPreferences.getInstance();

      // The session may change while waiting for the queue lock or storage.
      if (supabase.auth.currentUser?.id != userId) return 0;

      final cached = prefs.getStringList(_kOfflineKey) ?? <String>[];
      if (cached.isEmpty) return 0;

      // Resolve the canonical devotee for the captured account only.
      final canonicalResult = await supabase.rpc(
        'my_sadhna_current_devotee_id',
      );

      // Do not use an identity result if authentication changed during lookup.
      if (supabase.auth.currentUser?.id != userId) return 0;

      final canonicalDevoteeId = canonicalResult?.toString() ?? '';
      if (canonicalDevoteeId.isEmpty) {
        debugPrint(
          'Offline Sadhana sync paused: current account has no linked devotee.',
        );
        return 0;
      }

      lastNonNetworkError = null;
      var syncedCount = 0;
      final remaining = <String>[];

      for (var index = 0; index < cached.length; index++) {
        final item = cached[index];
        final decoded = OfflineSadhanaQueue.decodeEntry(item);

        // Preserve malformed JSON, non-map JSON and records without identity.
        if (decoded == null) {
          remaining.add(item);
          continue;
        }

        if (!OfflineSadhanaQueue.belongsToUser(decoded, userId)) {
          remaining.add(item);
          continue;
        }

        final entryDate = decoded['entry_date']?.toString() ?? '';
        final dailyItems = decoded['_sadhana_items'];

        if (entryDate.isEmpty || dailyItems is! List) {
          remaining.add(item);
          debugPrint(
            'Offline Sadhana record retained: missing devotee/date/items.',
          );
          continue;
        }

        // If the account changes while syncing, preserve the rest untouched.
        if (supabase.auth.currentUser?.id != userId) {
          remaining.addAll(cached.skip(index));
          break;
        }

        // One server transaction writes both parent and item grid. Scoring,
        // identity, permissions and streak-freeze rules remain server-owned.
        final syncPayload = <String, dynamic>{
          'devotee_id': canonicalDevoteeId,
          'entry_date': entryDate,
          'wake_up_time': decoded['wake_up_time'],
          'bed_time': decoded['bed_time'],
          'wake_up_time_recorded': decoded['wake_up_time_recorded'] ?? false,
          'bed_time_recorded': decoded['bed_time_recorded'] ?? false,
          'chanting_rounds': decoded['chanting_rounds'] ?? 0,
          'sp_lecture_hearing_minutes':
              decoded['sp_lecture_hearing_minutes'] ?? 0,
          'other_hearing_minutes': decoded['other_hearing_minutes'] ?? 0,
          'shlokas_memorized': decoded['shlokas_memorized'] ?? 0,
          'is_streak_freeze': decoded['is_streak_freeze'] ?? false,
          'items': dailyItems,
        };

        try {
          await supabase.rpc(
            'my_sadhna_bulk_upsert_sadhana',
            params: {
              'p_entries': <Map<String, dynamic>>[syncPayload],
            },
          );

          // The RPC completed successfully under the request's auth context.
          syncedCount++;

          // Stop immediately if the app session changed during the request.
          // The confirmed entry is not requeued; all later entries are.
          if (supabase.auth.currentUser?.id != userId) {
            remaining.addAll(cached.skip(index + 1));
            break;
          }
        } catch (error) {
          // If the session changed during a failed request, retain this entry
          // and every later entry without attempting another account's sync.
          if (supabase.auth.currentUser?.id != userId) {
            remaining.addAll(cached.skip(index));
            break;
          }

          remaining.add(item);
          debugPrint('Offline Sadhana sync retained an entry: $error');
          if (isLikelyNetworkFailure(error)) {
            // Preserve every unattempted record and pause until connectivity returns.
            remaining.addAll(cached.skip(index + 1));
            break;
          }
          lastNonNetworkError ??= error.toString();
        }
      }

      final stored = await prefs.setStringList(_kOfflineKey, remaining);
      if (!stored) {
        throw StateError(
          'Could not update the offline Sadhana queue. Pending records were retained.',
        );
      }
      if (syncedCount > 0) {
        globalSadhanaRefreshNotifier.value++;
      }
      debugPrint(
        'Offline Sadhana sync: $syncedCount synced, '
        '${remaining.length} retained.',
      );
      return syncedCount;
    });
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFFFAF9F6),
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Color(0xFFE2D9D0),
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  } catch (e, stackTrace) {
    // Keep Supabase authentication and the rest of the app available if FCM
    // initialization is temporarily unavailable, but keep the failure visible.
    debugPrint('Firebase initialization failed: $e');
    debugPrintStack(stackTrace: stackTrace);
  }

  await Supabase.initialize(
    url: 'https://mtduhncyvcmzgekekieq.supabase.co',
    publishableKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im10ZHVobmN5dmNtemdla2VraWVxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTMyODA5OTcsImV4cCI6MjEwODg1Njk5N30.QFJvYZDEyPqeQkWJyBV1r8djjkkXXoY3LGuuz4EpdxU',
  );

  runApp(const MySadhnaApp());
}

class MySadhnaApp extends StatelessWidget {
  const MySadhnaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'My Sadhna',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: AppColors.creamBg,
        colorSchemeSeed: AppColors.saffronPrimary,
        cardColor: AppColors.cardBg,
        appBarTheme: AppBarTheme(
          backgroundColor: AppColors.cardBg,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: const TextStyle(
            color: AppColors.textDark,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
          iconTheme: const IconThemeData(color: AppColors.textDark),
        ),
        // Shared application-wide surface and component styling.
        cardTheme: CardThemeData(
          color: AppColors.cardBg,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          margin: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: AppColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: AppColors.cardBg,
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          titleTextStyle: const TextStyle(
            color: AppColors.textDark,
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
          contentTextStyle: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 14,
            height: 1.5,
          ),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.borderSubtle),
          ),
        ),
        bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: AppColors.cardBg,
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          modalElevation: 12,
          showDragHandle: true,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: AppColors.borderSubtle,
          thickness: 0.8,
          space: 1,
        ),
        listTileTheme: ListTileThemeData(
          iconColor: AppColors.tulsiSoft,
          textColor: AppColors.textDark,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          minVerticalPadding: 10,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        chipTheme: ChipThemeData(
          backgroundColor: AppColors.creamBg,
          selectedColor: AppColors.saffronPrimary.withValues(alpha: 0.18),
          disabledColor: AppColors.borderSubtle,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          labelStyle: const TextStyle(
            color: AppColors.textDark,
            fontWeight: FontWeight.w500,
          ),
          side: const BorderSide(color: AppColors.borderSubtle),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: AppColors.saffronDark,
          linearTrackColor: AppColors.borderSubtle,
          circularTrackColor: AppColors.borderSubtle,
        ),
        datePickerTheme: DatePickerThemeData(
          backgroundColor: AppColors.cardBg,
          headerBackgroundColor: AppColors.saffronDark,
          headerForegroundColor: Colors.white,
          dividerColor: AppColors.borderSubtle,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.saffronDark,
            minimumSize: const Size(48, 46),
            side: const BorderSide(color: AppColors.borderSubtle),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: AppColors.saffronDark,
            minimumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: AppColors.tulsiGreen,
            minimumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: AppColors.saffronDark,
          foregroundColor: Colors.white,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 14),
          labelStyle: const TextStyle(
            color: AppColors.textMuted,
            fontWeight: FontWeight.w500,
          ),
          floatingLabelStyle: const TextStyle(
            color: AppColors.saffronDark,
            fontWeight: FontWeight.w600,
          ),
          helperStyle: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
          ),
          errorStyle: const TextStyle(color: AppColors.sacredRed, fontSize: 12),
          isDense: false,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 15,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: AppColors.borderSubtle),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: AppColors.borderSubtle),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(
              color: AppColors.saffronDark,
              width: 1.5,
            ),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: AppColors.sacredRed),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(
              color: AppColors.sacredRed,
              width: 1.5,
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.saffronDark,
            foregroundColor: Colors.white,
            elevation: 0,
            minimumSize: const Size(48, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.saffronDark,
            foregroundColor: Colors.white,
            elevation: 0,
            minimumSize: const Size(48, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.textDark,
          contentTextStyle: const TextStyle(color: Colors.white),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      onGenerateRoute: (settings) {
        // Android verified App Links open /open. Keep the app on its
        // normal authenticated home instead of treating /open as a screen.
        if (kIsWeb) return null;
        final incomingPath = Uri.tryParse(settings.name ?? '')?.path;
        if (incomingPath != '/open') return null;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const SafeArea(
            top: true,
            bottom: false,
            child: Column(
              children: [
                CompactUpdateStrip(),
                Expanded(child: AuthGate()),
              ],
            ),
          ),
        );
      },
      home:
          kIsWeb &&
              [
                '/download',
                '/open',
              ].contains(Uri.base.path.replaceAll(RegExp(r'/+$'), ''))
          ? const DownloadLandingPage()
          : const SafeArea(
              top: true,
              bottom: false,
              child: Column(
                children: [
                  CompactUpdateStrip(),
                  Expanded(child: AuthGate()),
                ],
              ),
            ),
    );
  }
}

class NotificationBellIcon extends StatefulWidget {
  const NotificationBellIcon({super.key});

  @override
  State<NotificationBellIcon> createState() => _NotificationBellIconState();
}

class _NotificationBellIconState extends State<NotificationBellIcon> {
  String? _subscribedUserId;
  RealtimeChannel? _subscription;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _realtimeDebounce;

  static String _lastSeenIdsKey(String userId) =>
      'last_seen_notice_ids_v1_$userId';

  static String _feedItemKey(Map<String, dynamic> item) {
    final source = item['source']?.toString() ?? 'notice';
    final id = item['id']?.toString() ?? '';
    final createdAt = item['created_at']?.toString() ?? '';
    final title = item['title']?.toString() ?? '';
    return '$source|$id|$createdAt|$title';
  }

  @override
  void initState() {
    super.initState();
    _checkNotifications();
    _subscribeToLiveBroadcasts();
    _authSubscription = supabase.auth.onAuthStateChange.listen((authState) {
      final currentUserId = authState.session?.user.id;
      if (currentUserId != _subscribedUserId) {
        globalUnreadNoticeCount.value = 0;
        _realtimeDebounce?.cancel();
        _subscription?.unsubscribe();
        _subscription = null;
        _subscribedUserId = null;
        if (currentUserId != null) {
          _subscribeToLiveBroadcasts();
          _checkNotifications();
        }
      }
    });
  }

  @override
  void dispose() {
    _realtimeDebounce?.cancel();
    _authSubscription?.cancel();
    _subscription?.unsubscribe();
    super.dispose();
  }

  void _scheduleNotificationRefresh() {
    _realtimeDebounce?.cancel();
    _realtimeDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _checkNotifications();
    });
  }

  void _subscribeToLiveBroadcasts() {
    final userId = supabase.auth.currentUser?.id;
    _subscribedUserId = userId;
    if (userId == null) return;
    final channel = supabase
        .channel('my-sadhna-live-notification-feed-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notification_broadcasts',
          callback: (payload) => _scheduleNotificationRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_area_announcements',
          callback: (payload) => _scheduleNotificationRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_area_events',
          callback: (payload) => _scheduleNotificationRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'my_sadhna_vaishnava_calendar_days',
          callback: (payload) => _scheduleNotificationRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: userId,
          ),
          callback: (payload) => _scheduleNotificationRefresh(),
        );
    _subscription = channel.subscribe();
  }

  Future<void> _markFeedKeysSeen(String userId, List<String> feedKeys) async {
    if (supabase.auth.currentUser?.id != userId) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || supabase.auth.currentUser?.id != userId) return;
    final existing = prefs.getStringList(_lastSeenIdsKey(userId)) ?? <String>[];
    final updated = <String>{...feedKeys, ...existing}.take(200).toList();
    await prefs.setStringList(_lastSeenIdsKey(userId), updated);
    if (mounted && supabase.auth.currentUser?.id == userId) {
      globalUnreadNoticeCount.value = 0;
    }
  }

  Future<void> _checkNotifications() async {
    final expectedUserId = supabase.auth.currentUser?.id;
    if (expectedUserId == null) return;
    try {
      final res = await supabase.rpc('get_user_notification_feed');
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      if (res is List) {
        final feedKeys = res
            .whereType<Map>()
            .map((raw) => _feedItemKey(Map<String, dynamic>.from(raw)))
            .toList();
        final prefs = await SharedPreferences.getInstance();
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        final seenKeys =
            (prefs.getStringList(_lastSeenIdsKey(expectedUserId)) ??
                    const <String>[])
                .toSet();
        final unread = feedKeys.where((key) => !seenKeys.contains(key)).length;
        globalUnreadNoticeCount.value = unread;
      }
    } catch (_) {}
  }

  void _openInbox() {
    if (!mounted) return;
    final expectedUserId = supabase.auth.currentUser?.id;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => NotificationInboxSheet(
        onFeedLoaded: (keys) {
          if (expectedUserId != null) {
            unawaited(_markFeedKeysSeen(expectedUserId, keys));
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: globalUnreadNoticeCount,
      builder: (context, count, _) {
        return Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.notifications_none_rounded, size: 24),
              tooltip: 'Announcements & Notices',
              onPressed: _openInbox,
            ),
            if (count > 0)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: AppColors.sacredRed,
                    shape: BoxShape.circle,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    count > 9 ? '9+' : count.toString(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class NotificationInboxSheet extends StatefulWidget {
  final ValueChanged<List<String>>? onFeedLoaded;
  const NotificationInboxSheet({super.key, this.onFeedLoaded});

  @override
  State<NotificationInboxSheet> createState() => _NotificationInboxSheetState();
}

class _NotificationInboxSheetState extends State<NotificationInboxSheet> {
  late Future<List<dynamic>> _feedFuture;

  @override
  void initState() {
    super.initState();
    _feedFuture = _loadFeed();
  }

  Future<List<dynamic>> _loadFeed() async {
    final expectedUserId = supabase.auth.currentUser?.id;
    if (expectedUserId == null) return const <dynamic>[];
    final res = await supabase.rpc('get_user_notification_feed');
    if (!mounted || supabase.auth.currentUser?.id != expectedUserId) {
      return const <dynamic>[];
    }
    final list = (res as List<dynamic>?) ?? const <dynamic>[];
    final keys = list
        .whereType<Map>()
        .map(
          (raw) => _NotificationBellIconState._feedItemKey(
            Map<String, dynamic>.from(raw),
          ),
        )
        .toList();
    widget.onFeedLoaded?.call(keys);
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.campaign, color: AppColors.saffronDark),
                    SizedBox(width: 8),
                    Text(
                      'Announcements & Notices',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: _feedFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.cloud_off_outlined,
                            size: 42,
                            color: Colors.grey,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Could not load announcements.',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () {
                              setState(() {
                                _feedFuture = _loadFeed();
                              });
                            },
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final list = snapshot.data ?? [];
                if (list.isEmpty) {
                  return const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 48,
                          color: Colors.grey,
                        ),
                        SizedBox(height: 12),
                        Text(
                          'No announcements right now.',
                          style: TextStyle(color: Colors.grey, fontSize: 14),
                        ),
                      ],
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final item = list[index];
                    final title = item['title']?.toString() ?? 'Notice';
                    final body = item['body']?.toString() ?? '';
                    final sender = item['sender_name']?.toString() ?? 'Admin';
                    final dateStr = item['created_at']?.toString() ?? '';
                    String displayDate = '';
                    if (dateStr.isNotEmpty) {
                      try {
                        final dt = DateTime.parse(dateStr).toLocal();
                        displayDate =
                            dt.day.toString() +
                            '/' +
                            dt.month.toString() +
                            '/' +
                            dt.year.toString() +
                            ' ' +
                            dt.hour.toString().padLeft(2, '0') +
                            ':' +
                            dt.minute.toString().padLeft(2, '0');
                      } catch (_) {
                        displayDate = dateStr;
                      }
                    }

                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                              Text(
                                displayDate,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            body,
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppColors.textDark,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Icon(
                                Icons.person_pin,
                                size: 14,
                                color: Color(0xFFD97706),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                sender,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontStyle: FontStyle.italic,
                                  color: Color(0xFF78350F),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationBroadcastDialog extends StatefulWidget {
  final bool isAdmin;
  final String? preacherId;
  const NotificationBroadcastDialog({
    super.key,
    required this.isAdmin,
    this.preacherId,
  });

  @override
  State<NotificationBroadcastDialog> createState() =>
      _NotificationBroadcastDialogState();
}

class _NotificationBroadcastDialogState
    extends State<NotificationBroadcastDialog> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  String _selectedTarget = 'all';
  String? _selectedPreacherId;
  List<dynamic> _preachersList = [];
  bool _isLoadingPreachers = false;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    if (widget.isAdmin) {
      _selectedTarget = 'all';
      _loadPreachersList();
    } else {
      _selectedTarget = 'my_counsellees';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _loadPreachersList() async {
    setState(() => _isLoadingPreachers = true);
    try {
      final res = await supabase
          .from('preachers')
          .select('id, display_title, code_suffix')
          .eq('is_active', true)
          .order('display_title');
      if (mounted) {
        setState(() {
          _preachersList = (res as List<dynamic>?) ?? [];
          if (_preachersList.isNotEmpty) {
            _selectedPreacherId = _preachersList.first['id']?.toString();
          }
        });
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoadingPreachers = false);
  }

  Future<void> _sendNotification() async {
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();

    if (title.isEmpty || body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter both title and message')),
      );
      return;
    }
    if (_selectedTarget == 'specific_preacher_counsellees' &&
        _selectedPreacherId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a preacher circle first.')),
      );
      return;
    }

    setState(() => _isSending = true);
    try {
      // Admins select a preachers.id circle UUID. Preacher callers do not
      // supply their own ID; the Edge Function resolves profiles.preacher_id.
      final targetPreacherId =
          widget.isAdmin && _selectedTarget == 'specific_preacher_counsellees'
          ? _selectedPreacherId
          : null;

      // Device tokens stay on the server. The Edge Function verifies the
      // caller's role/circle, inserts the broadcast and sends FCM HTTP v1.
      final response = await supabase.functions.invoke(
        'send-push-notification-v3',
        body: {
          'target_group': _selectedTarget,
          'target_preacher_id': targetPreacherId,
          'title': title,
          'body': body,
        },
      );
      final result = response.data;
      final sentCount = result is Map
          ? (int.tryParse(result['sentCount']?.toString() ?? '') ?? 0)
          : 0;
      final failureCount = result is Map
          ? (int.tryParse(result['failureCount']?.toString() ?? '') ?? 0)
          : 0;
      final recipientCount = result is Map
          ? (int.tryParse(result['recipientCount']?.toString() ?? '') ?? 0)
          : 0;

      if (!mounted) return;
      Navigator.pop(context);
      final message = recipientCount == 0
          ? 'Notice saved. No registered devices matched this audience.'
          : 'Push sent to $sentCount of $recipientCount devices'
                '${failureCount > 0 ? ' ($failureCount failed)' : ''}.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: failureCount > 0 || recipientCount == 0
              ? Colors.orange
              : Colors.green,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Notification delivery failed: $error'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.campaign, color: Color(0xFFD97706)),
          SizedBox(width: 8),
          Text(
            'Broadcast Notice',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.isAdmin) ...[
              const Text(
                'Target Audience:',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              SearchableChoice<String>(
                title: 'Target audience',
                icon: Icons.groups_outlined,
                selectedValue: _selectedTarget,
                items: widget.isAdmin
                    ? const [
                        'all',
                        'all_preachers',
                        'all_counsellees',
                        'specific_preacher_counsellees',
                      ]
                    : const ['my_counsellees'],
                labelBuilder: (value) => switch (value) {
                  'all' => 'All users (entire app)',
                  'all_preachers' => 'All preachers',
                  'all_counsellees' => 'All devotees',
                  'specific_preacher_counsellees' => 'One preacher circle',
                  _ => 'My own circle',
                },
                onChanged: (value) => setState(() => _selectedTarget = value),
              ),
              if (_selectedTarget == 'specific_preacher_counsellees') ...[
                const SizedBox(height: 12),
                const Text(
                  'Choose Preacher:',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                _isLoadingPreachers
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(8.0),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    : _preachersList.isEmpty
                    ? const Text('No active preacher circles are available.')
                    : SearchableChoice<String>(
                        title: 'Choose preacher',
                        icon: Icons.temple_hindu_outlined,
                        items: _preachersList
                            .map((p) => p['id'].toString())
                            .toList(),
                        selectedValue:
                            _selectedPreacherId ??
                            _preachersList.first['id'].toString(),
                        labelBuilder: (id) {
                          final preacher = _preachersList.firstWhere(
                            (p) => p['id'].toString() == id,
                          );
                          final title = preacher['display_title']
                              ?.toString()
                              .trim();
                          final suffix = preacher['code_suffix']
                              ?.toString()
                              .trim();
                          if (title == null || title.isEmpty) return 'Preacher';
                          return suffix == null || suffix.isEmpty
                              ? title
                              : '$title ($suffix)';
                        },
                        onChanged: (value) =>
                            setState(() => _selectedPreacherId = value),
                      ),
              ],
              const SizedBox(height: 14),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: const Text(
                  'Audience: All Devotees in Your Circle',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Notice Title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bodyController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notice Message',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSending ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: _isSending ? null : _sendNotification,
          icon: _isSending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.send, size: 16),
          label: Text(_isSending ? 'Sending...' : 'Send'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFD97706),
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }
}

class BroadcastAppBarButton extends StatefulWidget {
  const BroadcastAppBarButton({super.key});

  @override
  State<BroadcastAppBarButton> createState() => _BroadcastAppBarButtonState();
}

class _BroadcastAppBarButtonState extends State<BroadcastAppBarButton> {
  late Future<Map<String, dynamic>> _capabilitiesFuture;
  StreamSubscription<AuthState>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _capabilitiesFuture = _loadCapabilities();
    _authSubscription = supabase.auth.onAuthStateChange.listen((_) {
      if (mounted) {
        setState(() => _capabilitiesFuture = _loadCapabilities());
      }
    });
  }

  Future<Map<String, dynamic>> _loadCapabilities() async {
    try {
      final response = await supabase.rpc(
        'my_sadhna_get_broadcast_capabilities',
      );
      if (response is Map) {
        return Map<String, dynamic>.from(response);
      }
    } catch (error) {
      debugPrint('Broadcast capability lookup failed: $error');
    }
    return const <String, dynamic>{};
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _capabilitiesFuture,
      builder: (context, snapshot) {
        final capabilities = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done ||
            capabilities?['can_broadcast'] != true) {
          return const SizedBox.shrink();
        }

        final isSuperAdmin = capabilities?['is_super_admin'] == true;
        final preacherId = capabilities?['preacher_circle_id']?.toString();

        return IconButton(
          icon: const Icon(Icons.campaign_outlined),
          tooltip: 'Broadcast announcement',
          onPressed: () {
            showDialog(
              context: context,
              builder: (_) => NotificationBroadcastDialog(
                isAdmin: isSuperAdmin,
                preacherId: preacherId,
              ),
            );
          },
        );
      },
    );
  }
}

class _RpcGatedAppBarButton extends StatefulWidget {
  final SupabaseClient client;
  final String rpcName;
  final IconData icon;
  final String tooltip;
  final WidgetBuilder screenBuilder;

  const _RpcGatedAppBarButton({
    required this.client,
    required this.rpcName,
    required this.icon,
    required this.tooltip,
    required this.screenBuilder,
  });

  @override
  State<_RpcGatedAppBarButton> createState() => _RpcGatedAppBarButtonState();
}

class _RpcGatedAppBarButtonState extends State<_RpcGatedAppBarButton> {
  late Future<bool> _accessFuture;

  @override
  void initState() {
    super.initState();
    _accessFuture = _checkAccess();
  }

  @override
  void didUpdateWidget(covariant _RpcGatedAppBarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.rpcName != widget.rpcName) {
      _accessFuture = _checkAccess();
    }
  }

  Future<bool> _checkAccess() async {
    final initiatingUserId = widget.client.auth.currentUser?.id;
    try {
      final result = await widget.client.rpc(widget.rpcName);
      if (widget.client.auth.currentUser?.id != initiatingUserId) {
        return false;
      }
      return result == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _accessFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done ||
            snapshot.data != true) {
          return const SizedBox.shrink();
        }
        return IconButton(
          icon: Icon(widget.icon),
          tooltip: widget.tooltip,
          onPressed: () {
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: widget.screenBuilder));
          },
        );
      },
    );
  }
}

class RolePermissionAppBarButton extends StatelessWidget {
  final SupabaseClient client;

  const RolePermissionAppBarButton({super.key, required this.client});

  @override
  Widget build(BuildContext context) {
    return _RpcGatedAppBarButton(
      client: client,
      rpcName: 'my_sadhna_is_super_admin',
      icon: Icons.manage_accounts_outlined,
      tooltip: 'Roles & Permissions',
      screenBuilder: (_) => RolePermissionManagementScreen(client: client),
    );
  }
}

class AdminControlCenterAppBarButton extends StatelessWidget {
  final SupabaseClient client;
  final String userRole;

  const AdminControlCenterAppBarButton({
    super.key,
    required this.client,
    required this.userRole,
  });

  @override
  Widget build(BuildContext context) {
    return _RpcGatedAppBarButton(
      client: client,
      rpcName: 'my_sadhna_is_admin',
      icon: Icons.admin_panel_settings_outlined,
      tooltip: 'Central Admin Control Center',
      screenBuilder: (_) =>
          AdminControlCenterScreen(client: client, userRole: userRole),
    );
  }
}

List<Widget> _buildCommonAppBarActions(
  BuildContext context,
  String currentRole,
) {
  return [
    const NotificationBellIcon(),
    IconButton(
      icon: const Icon(Icons.auto_stories_outlined),
      tooltip: 'My Life Journey',
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                LifeJourneyScreen(client: supabase, userRole: currentRole),
          ),
        );
      },
    ),
    IconButton(
      icon: const Icon(Icons.place_outlined),
      tooltip: 'My Service Area',
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => GeographyProfileScreen(client: supabase),
          ),
        );
      },
    ),
    AssistedSadhanaWorkspaceButton(client: supabase),
    StaffWorkspaceAppBarButton(client: supabase, userRole: currentRole),
    DonationManagerAppBarButton(client: supabase, userRole: currentRole),
    RolePermissionAppBarButton(client: supabase),
    AdminControlCenterAppBarButton(client: supabase, userRole: currentRole),
    const BroadcastAppBarButton(),
  ];
}

class PushTokenService {
  static StreamSubscription<String>? _tokenRefreshSubscription;
  static String? _registeredUserId;
  static Future<void>? _inFlightRegistration;

  static Future<void> _saveTokenForUser(String userId, String token) async {
    if (supabase.auth.currentUser?.id != userId) return;
    try {
      await supabase
          .from('profiles')
          .update({'fcm_token': token})
          .eq('id', userId);
    } catch (e) {
      debugPrint('FCM token save failed: $e');
    }
  }

  /// Clears this device's push token registration on the active user's profile
  /// before terminating the Supabase auth session so another user signing in
  /// on the same device never receives the previous user's pushes.
  static Future<void> signOutSafely() async {
    final userId = supabase.auth.currentUser?.id;
    _registeredUserId = null;
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
    if (userId != null) {
      try {
        await supabase
            .from('profiles')
            .update({'fcm_token': null})
            .eq('id', userId);
      } catch (e) {
        debugPrint('FCM token clear on sign-out skipped: $e');
      }
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (e) {
        debugPrint('FCM local token delete skipped: $e');
      }
    }
    ProfilePhotoService.clearCache();
    globalUnreadNoticeCount.value = 0;
    await supabase.auth.signOut();
  }

  static Future<void> requestAtStartup(
    BuildContext context,
    String userId,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (supabase.auth.currentUser?.id != userId) return;
      final promptKey = 'notification_prompted_v1_$userId';
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      final alreadyGranted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (alreadyGranted) {
        await registerForUser(userId);
        return;
      }
      if (settings.authorizationStatus == AuthorizationStatus.denied ||
          prefs.getBool(promptKey) == true) {
        return;
      }

      if (kIsWeb) {
        // Browsers require a user gesture before showing the native permission
        // prompt. Ask at first launch, then request permission from this button.
        if (!context.mounted) return;
        final allow = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Enable notifications'),
            content: const Text(
              'Receive important My Sadhna announcements and reminders on this device.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Enable'),
              ),
            ],
          ),
        );
        await prefs.setBool(promptKey, true);
        if (allow == true && context.mounted) {
          await registerForUser(userId, requestPermission: true);
        }
      } else {
        await registerForUser(userId, requestPermission: true);
        await prefs.setBool(promptKey, true);
      }
    } catch (error) {
      debugPrint('Startup notification permission flow failed: $error');
    }
  }

  static Future<void> registerForUser(
    String userId, {
    bool requestPermission = false,
  }) async {
    if (_registeredUserId == userId && !requestPermission) return;
    if (_inFlightRegistration != null && _registeredUserId == userId) {
      return _inFlightRegistration!;
    }
    _registeredUserId = userId;
    final task = _performRegistration(
      userId,
      requestPermission: requestPermission,
    );
    _inFlightRegistration = task;
    try {
      await task;
    } finally {
      if (identical(_inFlightRegistration, task)) {
        _inFlightRegistration = null;
      }
    }
  }

  static Future<void> _performRegistration(
    String userId, {
    bool requestPermission = false,
  }) async {
    try {
      final messaging = FirebaseMessaging.instance;
      var settings = await messaging.getNotificationSettings();

      // Do not surprise users with a browser permission prompt immediately
      // after sign-in. Request permission only after an explicit user action.
      if (settings.authorizationStatus == AuthorizationStatus.notDetermined) {
        if (!requestPermission) {
          _registeredUserId = null;
          return;
        }
        settings = await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      }

      final permissionGranted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (!permissionGranted) {
        _registeredUserId = null;
        return;
      }

      // Web push requires the public VAPID key. Supply it at build time with
      // --dart-define=FIREBASE_VAPID_KEY=YOUR_PUBLIC_VAPID_KEY.
      final vapidKey = const String.fromEnvironment('FIREBASE_VAPID_KEY');
      if (kIsWeb && vapidKey.isEmpty) {
        debugPrint(
          'FCM: FIREBASE_VAPID_KEY is not configured; web push is disabled.',
        );
        return;
      }

      final token = await messaging.getToken(
        vapidKey: kIsWeb ? vapidKey : null,
        serviceWorkerScriptPath: kIsWeb ? 'firebase-messaging-sw.js' : null,
      );
      if (token != null && supabase.auth.currentUser?.id == userId) {
        await supabase
            .from('profiles')
            .update({'fcm_token': token})
            .eq('id', userId);
      }

      _tokenRefreshSubscription ??= messaging.onTokenRefresh.listen(
        (refreshedToken) {
          final currentUserId = supabase.auth.currentUser?.id;
          if (currentUserId != null) {
            unawaited(_saveTokenForUser(currentUserId, refreshedToken));
          }
        },
        onError: (Object error) =>
            debugPrint('FCM token refresh error: $error'),
      );
    } catch (e) {
      _registeredUserId = null;
      debugPrint('FCM registration error: $e');
    }
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<AuthState>? _authSubscription;
  String? _activeUserId;
  bool _isPasswordRecovery = false;

  @override
  void initState() {
    super.initState();

    final existingUser = supabase.auth.currentUser;
    _activeUserId = existingUser?.id;
    if (existingUser != null) {
      unawaited(PushTokenService.registerForUser(existingUser.id));
      unawaited(syncCurrentUserAvatar());
    }

    _authSubscription = supabase.auth.onAuthStateChange.listen((authState) {
      final nextUserId = authState.session?.user.id;
      if (nextUserId != _activeUserId) {
        ProfilePhotoService.clearCache();
        _activeUserId = nextUserId;
      }
      if (authState.event == AuthChangeEvent.passwordRecovery && mounted) {
        setState(() => _isPasswordRecovery = true);
      }
      if (authState.event == AuthChangeEvent.signedOut && mounted) {
        ProfilePhotoService.clearCache();
        globalUnreadNoticeCount.value = 0;
        setState(() => _isPasswordRecovery = false);
      }
      if (authState.event == AuthChangeEvent.signedIn) {
        final user = authState.session?.user;
        if (user != null) {
          unawaited(PushTokenService.registerForUser(user.id));
          unawaited(syncCurrentUserAvatar());
        }
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: supabase.auth.onAuthStateChange,
      builder: (context, snapshot) {
        if (_isPasswordRecovery) {
          return PasswordRecoveryScreen(
            onCompleted: () {
              if (mounted) setState(() => _isPasswordRecovery = false);
            },
          );
        }
        final session = supabase.auth.currentSession;
        if (session != null) {
          return MainNavigationScaffold(key: ValueKey<String>(session.user.id));
        }
        return const OnboardingScreen();
      },
    );
  }
}

class PasswordRecoveryScreen extends StatefulWidget {
  final VoidCallback onCompleted;
  const PasswordRecoveryScreen({super.key, required this.onCompleted});

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _showPassword = false;
  bool _showConfirmPassword = false;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_password.text.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password must contain at least 8 characters.'),
        ),
      );
      return;
    }
    if (_password.text != _confirm.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The passwords do not match.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await supabase.auth.updateUser(UserAttributes(password: _password.text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password updated successfully.')),
      );
      widget.onCompleted();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not update password: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Set a New Password'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                const Text(
                  'Password recovery',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                const Text('Choose a new password for your My Sadhna account.'),
                const SizedBox(height: 20),
                TextField(
                  controller: _password,
                  obscureText: !_showPassword,
                  decoration: InputDecoration(
                    labelText: 'New password (8+ characters)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _showPassword
                          ? 'Hide password'
                          : 'Show password',
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                      icon: Icon(
                        _showPassword ? Icons.visibility_off : Icons.visibility,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirm,
                  obscureText: !_showConfirmPassword,
                  decoration: InputDecoration(
                    labelText: 'Confirm new password',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _showConfirmPassword
                          ? 'Hide password'
                          : 'Show password',
                      onPressed: () => setState(
                        () => _showConfirmPassword = !_showConfirmPassword,
                      ),
                      icon: Icon(
                        _showConfirmPassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const CircularProgressIndicator()
                      : const Text('Update Password'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingDetailsScreen extends StatefulWidget {
  final VoidCallback onCompleted;
  final String? initialPreacherId;
  final String userRole;

  const OnboardingDetailsScreen({
    super.key,
    required this.onCompleted,
    required this.userRole,
    this.initialPreacherId,
  });

  @override
  State<OnboardingDetailsScreen> createState() =>
      _OnboardingDetailsScreenState();
}

class _OnboardingDetailsScreenState extends State<OnboardingDetailsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _cityFieldKey = GlobalKey<FormFieldState<String>>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _otherProfessionController = TextEditingController();
  final _otherEducationController = TextEditingController();
  final _customCityController = TextEditingController();
  final _localAreaController = TextEditingController();
  final _initialPasswordController = TextEditingController();
  final _confirmInitialPasswordController = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();

  String? _selectedState;
  String? _selectedCity;
  String? _selectedProfession;
  String? _selectedEducation;
  String? _retiredProfessionValue;
  String? _retiredEducationValue;
  String? _retiredCityValue;
  bool _needsLocationCompletion = true;
  bool _needsPreacherSelection = false;
  bool _needsNameField = true;
  bool _needsPhoneField = true;
  bool _needsDobField = true;
  bool _needsProfessionField = true;
  bool _needsEducationField = true;
  String? _profileAvatarUrl;
  String? _fallbackProfileAvatarUrl;
  bool _hasPrivateProfilePhoto = false;
  Uint8List? _profilePhotoBytes;
  bool _isPickingProfilePhoto = false;
  DateTime? _selectedDob;
  String? _selectedPreacherId;
  String? _selectedGeographyUnitId;
  String? _initialGeographyUnitId;
  GeographySelection? _geographySelection;
  bool _geographySchemaAvailable = false;
  List<dynamic> _preachers = [];
  bool _isLoading = true;
  bool _isSaving = false;
  bool _showInitialPassword = false;
  bool _showConfirmInitialPassword = false;
  String? _loadError;

  bool get _needsPreacher => widget.userRole == 'counselee';

  bool get _googleAccountNeedsPassword {
    final providers = supabase.auth.currentUser?.appMetadata['providers'];
    if (providers is! List) return false;
    final names = providers.map((value) => value.toString()).toSet();
    return names.contains('google') && !names.contains('email');
  }

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _otherProfessionController.dispose();
    _otherEducationController.dispose();
    _customCityController.dispose();
    _localAreaController.dispose();
    _initialPasswordController.dispose();
    _confirmInitialPasswordController.dispose();
    super.dispose();
  }

  String? _addressCity(Map<String, dynamic> profile) {
    final city = profile['city']?.toString().trim();
    if (city != null && city.isNotEmpty) return city;
    final address = profile['address']?.toString().trim();
    if (address == null || address.isEmpty) return null;
    return address.split(',').first.trim();
  }

  Future<void> _loadInitialData() async {
    try {
      await refreshGlobalOptionLists();
      if (!kProfileOptionCatalogReady) {
        throw StateError(
          'Current registration options could not be loaded. Connect to the internet and retry.',
        );
      }
      final user = supabase.auth.currentUser;
      Map<String, dynamic>? profile;
      if (user != null) {
        try {
          profile = await supabase
              .from('profiles')
              .select(
                'id, role, full_name, phone_number, profession, education, address, city, state, date_of_birth, preacher_id, geography_unit_id, avatar_url, avatar_storage_path',
              )
              .eq('id', user.id)
              .maybeSingle();
          _geographySchemaAvailable = true;
        } catch (_) {
          // Build 38 remains compatible until the geography SQL migration is applied.
          profile = await supabase
              .from('profiles')
              .select(
                'id, role, full_name, phone_number, profession, education, address, city, state, date_of_birth, preacher_id, avatar_url, avatar_storage_path',
              )
              .eq('id', user.id)
              .maybeSingle();
        }
      }
      if (!mounted) return;

      if (profile != null) {
        _hasPrivateProfilePhoto =
            profile['avatar_storage_path']?.toString().trim().isNotEmpty ==
            true;
        _nameController.text =
            profile['full_name']?.toString() ??
            user?.userMetadata?['full_name']?.toString() ??
            user?.userMetadata?['name']?.toString() ??
            '';
        _phoneController.text = profile['phone_number']?.toString() ?? '';

        final profession = profile['profession']?.toString().trim() ?? '';
        final activeProfession = kProfessionOptions.where(
          (value) => value.toLowerCase() == profession.toLowerCase(),
        );
        if (activeProfession.isNotEmpty && activeProfession.first != 'Other') {
          _selectedProfession = activeProfession.first;
        } else if (profession.isNotEmpty) {
          // Do not silently convert a retired value into a new active Other value.
          _retiredProfessionValue = profession;
          _selectedProfession = null;
        }

        final rawEducation = profile['education']?.toString().trim() ?? '';
        final education = rawEducation == 'Undergraduate'
            ? 'Currently pursuing Graduation'
            : rawEducation;
        final activeEducation = kEducationOptions.where(
          (value) => value.toLowerCase() == education.toLowerCase(),
        );
        if (activeEducation.isNotEmpty && activeEducation.first != 'Other') {
          _selectedEducation = activeEducation.first;
        } else if (education.isNotEmpty) {
          _retiredEducationValue = education;
          _selectedEducation = null;
        }
        _profileAvatarUrl = profile['avatar_url']?.toString();

        final state = profile['state']?.toString();
        if (state != null && kIndiaStatesAndCities.containsKey(state)) {
          _selectedState = state;
        }
        final city = _addressCity(profile);
        _localAreaController.text = _extractLocalAreaFromAddress(
          profile['address']?.toString(),
          profile['city']?.toString(),
          profile['state']?.toString(),
        );
        if (city != null && city.isNotEmpty) {
          if (_geographySchemaAvailable) {
            // Official geography_unit_id is authoritative on the current schema;
            // keep the denormalized city label for profile payload compatibility.
            _selectedCity = city;
          } else {
            final cities = _selectedState == null
                ? const <String>[]
                : (kIndiaStatesAndCities[_selectedState] ?? const <String>[]);
            if (cities.contains(city) && city != 'Other') {
              _selectedCity = city;
            } else {
              _selectedCity = null;
              _retiredCityValue = city;
              _customCityController.clear();
            }
          }
        }

        final dob = profile['date_of_birth']?.toString();
        if (dob != null && dob.isNotEmpty) {
          _selectedDob = DateTime.tryParse(dob);
        }

        // Existing profile assignment always wins over an invite URL.
        // A referral is only passed here when no profile row existed.
        _selectedPreacherId = profile['preacher_id']?.toString();
        _selectedGeographyUnitId = profile['geography_unit_id']?.toString();
        _initialGeographyUnitId = _selectedGeographyUnitId;
      } else {
        _nameController.text =
            user?.userMetadata?['full_name']?.toString() ??
            user?.userMetadata?['name']?.toString() ??
            '';
        _selectedPreacherId = widget.initialPreacherId;
      }
      _fallbackProfileAvatarUrl =
          ProfilePhotoService.isSafeExternalUrl(
            profile?['avatar_url']?.toString(),
          )
          ? profile!['avatar_url']!.toString().trim()
          : avatarUrlForUser(user);
      _profileAvatarUrl =
          ProfilePhotoService.isSafeExternalUrl(_profileAvatarUrl)
          ? _profileAvatarUrl!.trim()
          : _fallbackProfileAvatarUrl;
      if (user != null) {
        final expectedUserId = user.id;
        final resolvedPhoto = await ProfilePhotoService.resolve(
          supabase,
          user.id,
        );
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        if (ProfilePhotoService.isSafeExternalUrl(resolvedPhoto)) {
          _profileAvatarUrl = resolvedPhoto;
        }
      }

      // Detailed local geography is optional. Probe only one active state row;
      // the cascade fetches each selected branch on demand instead of syncing
      // thousands of village/Panchayat rows to every mobile device.
      try {
        await supabase
            .from('geographic_units')
            .select('id')
            .eq('unit_type', 'state')
            .eq('is_active', true)
            .limit(1);
        _geographySchemaAvailable = true;
      } catch (_) {
        _geographySchemaAvailable = false;
      }
      if (_geographySchemaAvailable) {
        var savedGeographyIsActive = false;
        if (_selectedGeographyUnitId != null &&
            _selectedGeographyUnitId!.trim().isNotEmpty) {
          final activeGeography = await supabase
              .from('geographic_units')
              .select('id')
              .eq('id', _selectedGeographyUnitId!)
              .eq('is_active', true)
              .maybeSingle();
          savedGeographyIsActive = activeGeography != null;
        }
        if (!savedGeographyIsActive) {
          _selectedGeographyUnitId = null;
          _initialGeographyUnitId = null;
          _geographySelection = null;
        }
        _needsLocationCompletion =
            !savedGeographyIsActive ||
            (_addressCity(profile ?? const {})?.isNotEmpty != true) ||
            (profile?['state']?.toString().trim().isNotEmpty != true);
      } else {
        _needsLocationCompletion =
            _selectedState == null ||
            _selectedCity == null ||
            _selectedCity == 'Other';
      }

      if (_needsPreacher) {
        final pRes = await supabase
            .from('preachers')
            .select('id, display_title, code_suffix')
            .eq('is_active', true)
            .order('display_title');
        if (!mounted || supabase.auth.currentUser?.id != user?.id) return;
        _preachers = (pRes as List<dynamic>?) ?? [];
        final validIds = _preachers.map((p) => p['id'].toString()).toSet();
        if (_selectedPreacherId == null ||
            !validIds.contains(_selectedPreacherId)) {
          // Never silently assign an unrelated first preacher. The user must
          // select a currently active circle when the saved one is missing/retired.
          _selectedPreacherId = null;
        }
      }
      if (!mounted || supabase.auth.currentUser?.id != user?.id) return;
      // Freeze initial field-visibility flags once profile data loads so inputs
      // never disappear while the user is actively typing or editing.
      _needsPreacherSelection = _needsPreacher && _selectedPreacherId == null;
      _needsNameField = _nameController.text.trim().length < 2;
      _needsPhoneField = !RegExp(r'^[6-9]\d{9}$')
          .hasMatch(_phoneController.text.trim());
      _needsDobField =
          _selectedDob == null || _selectedDob!.isAfter(mySadhnaIstToday());
      _needsProfessionField =
          _selectedProfession == null || _selectedProfession == 'Other';
      _needsEducationField =
          _selectedEducation == null || _selectedEducation == 'Other';
      setState(() => _isLoading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _pickDateOfBirth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDob ?? DateTime(2000, 1, 1),
      firstDate: DateTime(1940),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendar,
    );
    if (picked != null && mounted) setState(() => _selectedDob = picked);
  }

  Future<void> _pickProfilePhoto(ImageSource source) async {
    if (_isPickingProfilePhoto) return;
    setState(() => _isPickingProfilePhoto = true);
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 100,
      );
      if (picked == null) return;

      final original = await picked.readAsBytes();
      final compressed = await ImageOptimizationService.optimizeProfilePhoto(
        original,
      );

      if (!mounted) return;
      setState(() => _profilePhotoBytes = compressed);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Photo prepared: ${(compressed.length / 1024).round()} KB. It will upload when you save your profile.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not prepare photo: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isPickingProfilePhoto = false);
    }
  }

  Future<void> _showProfilePhotoOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_pickProfilePhoto(ImageSource.camera));
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_pickProfilePhoto(ImageSource.gallery));
              },
            ),
            if (_profilePhotoBytes != null ||
                (_profileAvatarUrl?.isNotEmpty ?? false))
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Use existing / no new photo'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  setState(() => _profilePhotoBytes = null);
                },
              ),
            if (_hasPrivateProfilePhoto)
              ListTile(
                leading: const Icon(Icons.delete_forever_outlined),
                title: const Text('Remove uploaded profile photo'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  try {
                    await ProfilePhotoService.deleteOwnPhoto(supabase);
                    if (!mounted) return;
                    setState(() {
                      _hasPrivateProfilePhoto = false;
                      _profilePhotoBytes = null;
                      _profileAvatarUrl =
                          _fallbackProfileAvatarUrl ??
                          avatarUrlForUser(supabase.auth.currentUser);
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Uploaded photo removed. Your Google photo, if available, will be used.',
                        ),
                      ),
                    );
                  } catch (error) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Could not remove photo: $error'),
                        ),
                      );
                    }
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _profilePhotoPicker() {
    final safeAvatarUrl =
        ProfilePhotoService.isSafeExternalUrl(_profileAvatarUrl)
        ? _profileAvatarUrl!.trim()
        : null;
    final Widget avatarVisual = _profilePhotoBytes != null
        ? ClipOval(
            child: Image.memory(
              _profilePhotoBytes!,
              width: 96,
              height: 96,
              fit: BoxFit.cover,
            ),
          )
        : (safeAvatarUrl != null
              ? ClipOval(
                  child: Image.network(
                    safeAvatarUrl,
                    width: 96,
                    height: 96,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.person_outline, size: 42),
                  ),
                )
              : const Icon(Icons.person_outline, size: 42));
    return Center(
      child: Column(
        children: [
          InkWell(
            onTap: _isPickingProfilePhoto ? null : _showProfilePhotoOptions,
            borderRadius: BorderRadius.circular(60),
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                CircleAvatar(
                  radius: 48,
                  backgroundColor: AppColors.borderSubtle,
                  child: avatarVisual,
                ),
                CircleAvatar(
                  radius: 16,
                  backgroundColor: AppColors.saffronDark,
                  child: _isPickingProfilePhoto
                      ? const Padding(
                          padding: EdgeInsets.all(7),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.camera_alt,
                          size: 16,
                          color: Colors.white,
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          TextButton.icon(
            onPressed: _isPickingProfilePhoto ? null : _showProfilePhotoOptions,
            icon: const Icon(Icons.add_a_photo_outlined, size: 18),
            label: const Text('Add profile photo (optional)'),
          ),
          const Text(
            'Automatically resized proportionally (maximum 512 px) and compressed to max 150 KB.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Future<void> _saveDetails() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedDob == null || _selectedDob!.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a valid Date of Birth.')),
      );
      return;
    }
    if (_needsPreacher && _selectedPreacherId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select your Preacher Circle.')),
      );
      return;
    }

    final finalCity =
        _geographySelection?.selectedName ??
        (_selectedCity == 'Other'
            ? _customCityController.text.trim()
            : (_selectedCity ?? ''));
    final finalState = _geographySchemaAvailable
        ? (_geographySelection?.stateName.trim().isNotEmpty == true
              ? _geographySelection!.stateName.trim()
              : (_selectedState ?? ''))
        : (_selectedState ?? '');
    if (_geographySchemaAvailable && _selectedGeographyUnitId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose your district and the place where you live.'),
        ),
      );
      return;
    }
    final finalProfession = _selectedProfession == 'Other'
        ? _otherProfessionController.text.trim()
        : (_selectedProfession ?? '');
    final finalEducation = _selectedEducation == 'Other'
        ? _otherEducationController.text.trim()
        : (_selectedEducation ?? '');
    final user = supabase.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session has expired. Sign in again.'),
        ),
      );
      return;
    }
    final initiatingUserId = user.id;
    await refreshGlobalOptionLists();
    if (supabase.auth.currentUser?.id != initiatingUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session changed. Sign in again to continue.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    if (!kProfileOptionCatalogReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not verify current registration options. Connect and retry.',
          ),
        ),
      );
      return;
    }
    final professionStillActive =
        _selectedProfession == 'Other' ||
        kProfessionOptions.any((value) => value == _selectedProfession);
    final educationStillActive =
        _selectedEducation == 'Other' ||
        kEducationOptions.any((value) => value == _selectedEducation);
    if (!professionStillActive || !educationStillActive) {
      setState(() {
        if (!professionStillActive) {
          _retiredProfessionValue = finalProfession;
          _selectedProfession = null;
        }
        if (!educationStillActive) {
          _retiredEducationValue = finalEducation;
          _selectedEducation = null;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'An option changed while this form was open. Please select a currently active value.',
          ),
        ),
      );
      return;
    }
    if ((_retiredProfessionValue?.toLowerCase() ==
            finalProfession.toLowerCase()) ||
        (_retiredEducationValue?.toLowerCase() ==
            finalEducation.toLowerCase()) ||
        (_retiredCityValue?.toLowerCase() == finalCity.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Your previous option is no longer active. Please choose a current option or enter a different value under Other.',
          ),
        ),
      );
      return;
    }
    try {
      if (_needsPreacher && _selectedPreacherId != null) {
        final activePreacher = await supabase
            .from('preachers')
            .select('id')
            .eq('id', _selectedPreacherId!)
            .eq('is_active', true)
            .maybeSingle();
        if (!mounted) return;
        if (activePreacher == null) {
          setState(() => _selectedPreacherId = null);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Your selected preacher circle is no longer active. Please select an active circle.',
              ),
            ),
          );
          return;
        }
      }
      if (_geographySchemaAvailable && _selectedGeographyUnitId != null) {
        final activePlace = await supabase
            .from('geographic_units')
            .select('id')
            .eq('id', _selectedGeographyUnitId!)
            .eq('is_active', true)
            .maybeSingle();
        if (!mounted) return;
        if (activePlace == null) {
          setState(() {
            _selectedGeographyUnitId = null;
            _initialGeographyUnitId = null;
            _geographySelection = null;
            _needsLocationCompletion = true;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Your saved location is no longer active. Please select a current official location.',
              ),
            ),
          );
          return;
        }
      }
    } catch (validationError) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not verify active profile options: $validationError',
          ),
        ),
      );
      return;
    }
    if (supabase.auth.currentUser?.id != initiatingUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session changed. Sign in again to continue.'),
        ),
      );
      return;
    }
    if (finalCity.isEmpty ||
        finalState.isEmpty ||
        finalProfession.isEmpty ||
        finalEducation.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please complete every required field.')),
      );
      return;
    }
    if (_googleAccountNeedsPassword) {
      final password = _initialPasswordController.text;
      if (password.length < 8) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Create a password with at least 8 characters.'),
          ),
        );
        return;
      }
      if (password != _confirmInitialPasswordController.text) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The passwords do not match.')),
        );
        return;
      }
    }

    setState(() => _isSaving = true);
    try {
      if (!_geographySchemaAvailable && _selectedCity == 'Other') {
        await publishOtherCatalogueValue(
          'city',
          finalCity,
          scopeKey: finalState,
        );
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }
      if (_selectedProfession == 'Other') {
        await publishOtherCatalogueValue('profession', finalProfession);
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }
      if (_selectedEducation == 'Other') {
        await publishOtherCatalogueValue('education', finalEducation);
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }
      if (supabase.auth.currentUser?.id != initiatingUserId) {
        throw StateError('Your session changed. Sign in again to continue.');
      }

      final existing = await supabase
          .from('profiles')
          .select('id, role, preacher_id, avatar_storage_path')
          .eq('id', user.id)
          .maybeSingle();
      if (supabase.auth.currentUser?.id != initiatingUserId) {
        throw StateError('Your session changed. Sign in again to continue.');
      }

      if (_googleAccountNeedsPassword) {
        await supabase.auth.updateUser(
          UserAttributes(password: _initialPasswordController.text),
        );
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }

      final payload = <String, dynamic>{
        'full_name': _nameController.text.trim(),
        'phone_number': _phoneController.text.trim(),
        'profession': finalProfession,
        'education': finalEducation,
        'state': finalState,
        'city': finalCity,
        'address': _composeProfileAddress(
          localArea: _localAreaController.text,
          city: finalCity,
          state: finalState,
        ),
        'date_of_birth': DateFormat('yyyy-MM-dd').format(_selectedDob!),
        'updated_at': DateTime.now().toIso8601String(),
        if (_geographySchemaAvailable)
          'geography_unit_id': _selectedGeographyUnitId,
      };
      final avatarUrl = avatarUrlForUser(user);
      final hasPrivatePhoto =
          existing?['avatar_storage_path']?.toString().trim().isNotEmpty ==
          true;
      if (avatarUrl != null && !hasPrivatePhoto) {
        payload['avatar_url'] = avatarUrl;
      }
      // Existing preacher assignments are protected by the database workflow.
      // New profile INSERTs may carry the validated referral assignment below;
      // ordinary profile UPDATEs must never rewrite preacher_id.
      if (existing == null) {
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
        await supabase.from('profiles').insert({
          'id': user.id,
          'role': 'counselee',
          'hide_name_on_leaderboard': false,
          'is_approved': true,
          'email': user.email ?? '',
          ...payload,
          if (_needsPreacher) 'preacher_id': _selectedPreacherId,
        });
      } else {
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
        await supabase.from('profiles').update(payload).eq('id', user.id);
      }

      if (_profilePhotoBytes != null) {
        try {
          await ProfilePhotoService.uploadOwnPhoto(
            supabase,
            _profilePhotoBytes!,
          );
          _hasPrivateProfilePhoto = true;
          _profileAvatarUrl = await ProfilePhotoService.resolve(
            supabase,
            user.id,
          );
        } catch (photoError) {
          debugPrint('Optional profile photo upload failed: $photoError');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Profile details saved, but photo upload failed: $photoError',
                ),
              ),
            );
          }
        }
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('pending_preacher_referral');
      if (!mounted) return;
      widget.onCompleted();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save profile: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  InputDecoration _decoration(String label, IconData icon) => InputDecoration(
    labelText: '$label *',
    floatingLabelBehavior: FloatingLabelBehavior.always,
    alignLabelWithHint: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 18),
    prefixIcon: Icon(icon, color: AppColors.saffronDark),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.borderSubtle),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Complete Your Profile')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_outlined,
                  size: 42,
                  color: AppColors.saffronDark,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Could not load your profile setup.',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => setState(() {
                    _isLoading = true;
                    _loadError = null;
                    _loadInitialData();
                  }),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Complete Your Profile'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Hare Krishna! 🙏',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: AppColors.saffronDark,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Only missing or outdated details are requested. Existing verified details and valid assignments are preserved.',
                      style: TextStyle(color: AppColors.textMuted, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    _profilePhotoPicker(),
                    if (_retiredProfessionValue != null ||
                        _retiredEducationValue != null ||
                        _retiredCityValue != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.saffronDark.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.saffronDark.withValues(
                              alpha: 0.25,
                            ),
                          ),
                        ),
                        child: const Text(
                          'Some previously saved options are no longer active. Please select a current option or choose Other and enter an updated value.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    if (_needsNameField)
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        onChanged: (_) => setState(() {}),
                        validator: (v) => v == null || v.trim().length < 2
                            ? 'Enter your full name'
                            : null,
                        decoration: _decoration(
                          'Full / Initiated Name',
                          Icons.person_outline,
                        ),
                      ),
                    if (_googleAccountNeedsPassword) ...[
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _initialPasswordController,
                        obscureText: !_showInitialPassword,
                        validator: (v) => v == null || v.length < 8
                            ? 'Create a password with at least 8 characters'
                            : null,
                        decoration:
                            _decoration(
                              'Create Password',
                              Icons.lock_outline,
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: _showInitialPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () => setState(
                                  () => _showInitialPassword =
                                      !_showInitialPassword,
                                ),
                                icon: Icon(
                                  _showInitialPassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                              ),
                            ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _confirmInitialPasswordController,
                        obscureText: !_showConfirmInitialPassword,
                        validator: (v) => v != _initialPasswordController.text
                            ? 'Passwords do not match'
                            : null,
                        decoration:
                            _decoration(
                              'Confirm Password',
                              Icons.lock_reset_outlined,
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: _showConfirmInitialPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () => setState(
                                  () => _showConfirmInitialPassword =
                                      !_showConfirmInitialPassword,
                                ),
                                icon: Icon(
                                  _showConfirmInitialPassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                              ),
                            ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (_needsPreacherSelection) ...[
                      SearchableSelectFormField<String>(
                        key: const ValueKey('onboarding-preacher'),
                        initialValue: _selectedPreacherId,
                        items: _preachers
                            .map((p) => p['id'].toString())
                            .toList(),
                        label: 'Assigned Preacher / Counselor',
                        icon: Icons.temple_hindu_outlined,
                        labelBuilder: (id) {
                          final p = _preachers.firstWhere(
                            (item) => item['id'].toString() == id,
                          );
                          return '${p['display_title']} (${p['code_suffix']})';
                        },
                        onChanged: (value) =>
                            setState(() => _selectedPreacherId = value),
                        validator: (v) =>
                            v == null ? 'Choose your preacher circle' : null,
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (_needsPhoneField) ...[
                      TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        onChanged: (_) => setState(() {}),
                        validator: (v) =>
                            RegExp(r'^[6-9]\d{9}$').hasMatch(v?.trim() ?? '')
                            ? null
                            : 'Enter a valid 10-digit Indian mobile number',
                        decoration: _decoration(
                          'WhatsApp Mobile Number',
                          Icons.phone_outlined,
                        ).copyWith(counterText: ''),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (_needsDobField) ...[
                      InkWell(
                        onTap: _pickDateOfBirth,
                        borderRadius: BorderRadius.circular(14),
                        child: InputDecorator(
                          decoration:
                              _decoration(
                                'Date of Birth',
                                Icons.cake_outlined,
                              ).copyWith(
                                errorText:
                                    _selectedDob == null ||
                                        _selectedDob!.isAfter(DateTime.now())
                                    ? 'Required'
                                    : null,
                              ),
                          child: Text(
                            _selectedDob == null
                                ? 'Select date'
                                : DateFormat('dd MMM yyyy')
                                      .format(_selectedDob!),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (_needsProfessionField) ...[
                      SearchableSelectFormField<String>(
                        key: const ValueKey('onboarding-profession'),
                        initialValue: _selectedProfession,
                        items: kProfessionOptions,
                        label: 'Profession / Occupation',
                        icon: Icons.work_outline,
                        labelBuilder: (value) => value,
                        onChanged: (v) =>
                            setState(() => _selectedProfession = v),
                        validator: (v) =>
                            v == null ? 'Select your profession' : null,
                      ),
                      if (_selectedProfession == 'Other') ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _otherProfessionController,
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Enter your profession'
                              : null,
                          decoration: _decoration(
                            'Specify Profession',
                            Icons.edit_outlined,
                          ),
                        ),
                      ],
                    ],
                    if (_needsEducationField) ...[
                      const SizedBox(height: 14),
                      SearchableSelectFormField<String>(
                        key: const ValueKey('onboarding-education'),
                        initialValue: _selectedEducation,
                        items: kEducationOptions,
                        label: 'Qualification',
                        icon: Icons.school_outlined,
                        labelBuilder: (value) => value,
                        onChanged: (v) =>
                            setState(() => _selectedEducation = v),
                        validator: (v) =>
                            v == null ? 'Select your qualification' : null,
                      ),
                      if (_selectedEducation == 'Other') ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _otherEducationController,
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Enter your qualification'
                              : null,
                          decoration: _decoration(
                            'Specify Qualification',
                            Icons.edit_outlined,
                          ),
                        ),
                      ],
                    ],
                    if (_needsLocationCompletion) ...[
                      const SizedBox(height: 14),
                      if (_geographySchemaAvailable) ...[
                        const Text(
                          'Address',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        GeographyCascadePicker(
                          key: ValueKey(
                            _initialGeographyUnitId ??
                                'new-profile-address-area',
                          ),
                          client: supabase,
                          initialUnitId: _initialGeographyUnitId,
                          title: 'Select your official address area',
                          helperText: 'Select your official State, District, Sub-district (Tehsil), and Village/Town below, then enter your local colony, mohalla, or area (e.g. Bajaria, Mantown, Thingla, Balmandir, Rajnagar, Keshav Nagar) in the colony field.',
                          onChanged: (id) => setState(() {
                            _selectedGeographyUnitId = id;
                          }),
                          onSelectionChanged: (selection) => setState(() {
                            _geographySelection = selection;
                            _selectedGeographyUnitId = selection?.unitId;
                            _selectedState = selection?.stateName;
                            _selectedCity = selection?.selectedName;
                            _customCityController.clear();
                          }),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _localAreaController,
                          textCapitalization: TextCapitalization.words,
                          decoration:
                              _decoration(
                                'Colony / Mohalla / Street / Landmark (optional)',
                                Icons.home_work_outlined,
                              ).copyWith(
                                labelText: 'Colony / Mohalla / Street / Landmark (optional)',
                              ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Your selected official place is saved automatically. Add only the smaller local area or address detail above.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ] else ...[
                        if (_selectedState == null)
                          SearchableSelectFormField<String>(
                            key: const ValueKey('onboarding-state'),
                            initialValue: _selectedState,
                            items: kIndiaStatesAndCities.keys.toList(),
                            label: 'State / Union Territory',
                            icon: Icons.map_outlined,
                            labelBuilder: (value) => value,
                            onChanged: (v) {
                              setState(() {
                                _selectedState = v;
                                _selectedCity = null;
                                _customCityController.clear();
                              });
                              _cityFieldKey.currentState?.didChange(null);
                            },
                            validator: (v) =>
                                v == null ? 'Select your state / UT' : null,
                          )
                        else
                          InputDecorator(
                            decoration: _decoration(
                              'State / Union Territory',
                              Icons.map_outlined,
                            ),
                            child: Text(_selectedState!),
                          ),
                        const SizedBox(height: 14),
                        SearchableSelectFormField<String>(
                          key: _cityFieldKey,
                          initialValue: _selectedCity,
                          items: _selectedState == null
                              ? const <String>[]
                              : (kIndiaStatesAndCities[_selectedState] ??
                                    const <String>[]),
                          label: 'City / Town / Village',
                          icon: Icons.location_city_outlined,
                          labelBuilder: (value) => value,
                          onChanged: (v) => setState(() => _selectedCity = v),
                          validator: (v) =>
                              v == null ? 'Select your city' : null,
                        ),
                        if (_selectedCity == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: _customCityController,
                            textCapitalization: TextCapitalization.words,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter your city / town / village'
                                : null,
                            decoration: _decoration(
                              'Enter City / Town / Village',
                              Icons.edit_location_alt_outlined,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _localAreaController,
                          textCapitalization: TextCapitalization.words,
                          decoration: _decoration(
                            'Colony / Mohalla / Street / Landmark (optional)',
                            Icons.home_work_outlined,
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: _isSaving ? null : _saveDetails,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline),
                        label: Text(
                          _isSaving ? 'Saving…' : 'Save Details & Continue',
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.saffronDark,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _isLoginMode = true;
  bool _isLoading = false;
  bool _obscurePassword = true;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleGoogleSignIn() async {
    const webClientId =
        '680972598415-sjt80ptiff10qbjt0661s2dnfdtqoorp.apps.googleusercontent.com';

    try {
      setState(() => _isLoading = true);

      if (kIsWeb) {
        // Preserve a referral through Google OAuth and email-confirmation
        // redirects. It is consumed only when this auth user has no profile.
        final referral = Uri.base.queryParameters['preacher']?.trim();
        if (referral != null && referral.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('pending_preacher_referral', referral);
        }
        final redirectUri = referral == null || referral.isEmpty
            ? Uri.parse('https://mysadhna.vercel.app')
            : Uri.https('mysadhna.vercel.app', '/', {'preacher': referral});
        await supabase.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: redirectUri.toString(),
          queryParams: const {'prompt': 'select_account'},
        );
        return;
      }

      final GoogleSignIn googleSignIn = GoogleSignIn(
        serverClientId: webClientId,
      );
      // Clear the previous Google selection so the user can choose a
      // different Google account rather than silently reusing the last one.
      await googleSignIn.signOut();
      final googleUser = await googleSignIn.signIn();
      if (googleUser == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final googleAuth = await googleUser.authentication;
      final accessToken = googleAuth.accessToken;
      final idToken = googleAuth.idToken;

      if (idToken == null) {
        throw Exception('No ID Token received from Google Play Services.');
      }

      await supabase.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
        accessToken: accessToken,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.sacredRed,
            content: Text('Google Sign-In failed: ' + e.toString()),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _forgotPassword() async {
    final emailController = TextEditingController(
      text: _emailController.text.trim(),
    );
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reset your password'),
        content: TextField(
          controller: emailController,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Account email address'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, emailController.text.trim()),
            child: const Text('Send reset link'),
          ),
        ],
      ),
    );
    emailController.dispose();
    if (email == null || email.isEmpty) return;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid email address.')),
        );
      return;
    }
    try {
      await supabase.auth.resetPasswordForEmail(
        email,
        redirectTo: kIsWeb
            ? 'https://mysadhna.vercel.app'
            : 'mysadhna://login-callback',
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Password reset link sent. Check your email.'),
          ),
        );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not send reset link: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
    }
  }

  Future<void> _handleAuth() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter both email and password.')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      if (_isLoginMode) {
        await supabase.auth.signInWithPassword(
          email: email,
          password: password,
        );
      } else {
        final authRes = await supabase.auth.signUp(
          email: email,
          password: password,
        );
        if (authRes.user != null && kIsWeb) {
          final referral = Uri.base.queryParameters['preacher']?.trim();
          if (referral != null && referral.isNotEmpty) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('pending_preacher_referral', referral);
          }
        }
        // Do not create/update a partial profile here. The mandatory
        // onboarding form creates it once all required fields are supplied.
      }
    } catch (e) {
      if (mounted) {
        final raw = e.toString();
        final message =
            raw.contains('invalid_credentials') ||
                raw.contains('Invalid login credentials')
            ? 'Email or password is incorrect. Check your details or use Forgot password.'
            : raw.replaceAll('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.sacredRed,
            content: Text(message),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final isDesktop = size.width > 600;

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
          child: Container(
            constraints: BoxConstraints(maxWidth: isDesktop ? 440 : size.width),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.borderSubtle),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 4),
                const VaishnavaTilakLogo(size: 60, showText: true),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.creamBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _isLoginMode = false),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: !_isLoginMode
                                  ? AppColors.saffronDark
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Register',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: !_isLoginMode
                                    ? Colors.white
                                    : AppColors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _isLoginMode = true),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _isLoginMode
                                  ? AppColors.saffronDark
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Sign In',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: _isLoginMode
                                    ? Colors.white
                                    : AppColors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _emailController,
                  style: const TextStyle(color: AppColors.textDark),
                  decoration: InputDecoration(
                    labelText: 'Email Address',
                    labelStyle: const TextStyle(color: AppColors.textMuted),
                    prefixIcon: const Icon(
                      Icons.email_outlined,
                      color: AppColors.saffronDark,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.borderSubtle,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  style: const TextStyle(color: AppColors.textDark),
                  decoration: InputDecoration(
                    labelText: 'Password (6+ chars)',
                    labelStyle: const TextStyle(color: AppColors.textMuted),
                    prefixIcon: const Icon(
                      Icons.lock_outline,
                      color: AppColors.saffronDark,
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                        color: AppColors.textMuted,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.borderSubtle,
                      ),
                    ),
                  ),
                  onFieldSubmitted: (_) => _handleAuth(),
                ),
                if (_isLoginMode)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _isLoading ? null : _forgotPassword,
                      child: const Text('Forgot password?'),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.saffronDark,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _isLoading ? null : _handleAuth,
                    child: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            _isLoginMode ? 'Sign In' : 'Register & Continue',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 46),
                    side: const BorderSide(color: AppColors.borderSubtle),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(
                    Icons.account_circle,
                    color: AppColors.saffronDark,
                  ),
                  label: const Text(
                    'Choose Google Account',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textDark,
                    ),
                  ),
                  onPressed: _isLoading ? null : _handleGoogleSignIn,
                ),
                const SizedBox(height: 14),
                const Text(
                  'Only your name and email are used for sadhana records.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MainNavigationScaffold extends StatefulWidget {
  const MainNavigationScaffold({super.key});

  @override
  State<MainNavigationScaffold> createState() => _MainNavigationScaffoldState();
}

class _MainNavigationScaffoldState extends State<MainNavigationScaffold> {
  int _currentIndex = 0;
  String _userRole = 'counselee';
  String? _userPreacherId;
  String? _userPreacherTitle;
  String? _newAccountReferralPreacherId;
  String? _profileLoadError;
  bool _isLoading = true;
  bool _needsOnboarding = false;
  StreamSubscription<RemoteMessage>? _fcmForegroundSub;
  StreamSubscription<RemoteMessage>? _fcmOpenedSub;
  StreamSubscription<List<ConnectivityResult>>? _offlineSyncConnectivitySub;
  bool _isSyncingOffline = false;

  @override
  void initState() {
    super.initState();
    _checkRoleAndProfile();
    _setupForegroundPushListeners();
    _syncOfflineQueues();
    try {
      _offlineSyncConnectivitySub = Connectivity().onConnectivityChanged.listen(
        (results) {
          if (results.any((result) => result != ConnectivityResult.none)) {
            _syncOfflineQueues();
          }
        },
        onError: (Object error) =>
            debugPrint('Connectivity listener error: $error'),
      );
    } catch (_) {}
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final user = supabase.auth.currentUser;
      if (user != null && mounted) {
        unawaited(PushTokenService.requestAtStartup(context, user.id));
      }
    });
  }

  Future<void> _syncOfflineQueues() async {
    if (_isSyncingOffline || !mounted) return;
    _isSyncingOffline = true;
    final messenger = ScaffoldMessenger.of(context);
    var sadhanaCount = 0;
    var lifeJourneyCount = 0;
    try {
      try {
        sadhanaCount = await OfflineSadhanaSyncManager.syncCachedOfferings();
      } catch (error) {
        debugPrint('Offline Sadhana queue sync failed: $error');
      }
      try {
        lifeJourneyCount =
            await OfflineLifeJourneySyncManager.syncCachedRecordsForCurrentUser(
              supabase,
            );
      } catch (error) {
        debugPrint('Offline Life Journey queue sync failed: $error');
      }
      if (!mounted) return;
      if ((sadhanaCount + lifeJourneyCount) > 0) {
        final messages = <String>[];
        if (sadhanaCount > 0) {
          messages.add(
            '$sadhanaCount offline Sadhana ${sadhanaCount == 1 ? 'entry' : 'entries'}',
          );
        }
        if (lifeJourneyCount > 0) {
          messages.add(
            '$lifeJourneyCount Life Journey ${lifeJourneyCount == 1 ? 'activity' : 'activities'}',
          );
        }
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppColors.tulsiGreen,
            content: Text('${messages.join(' and ')} synchronized.'),
          ),
        );
      } else if (OfflineSadhanaSyncManager.lastNonNetworkError != null) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppColors.saffronDark,
            content: Text(
              'Some offline Sadhana records could not sync automatically: ${OfflineSadhanaSyncManager.lastNonNetworkError}',
            ),
          ),
        );
      }
    } finally {
      _isSyncingOffline = false;
    }
  }

  void _setupForegroundPushListeners() {
    try {
      _fcmForegroundSub = FirebaseMessaging.onMessage.listen((message) {
        if (!mounted) return;
        final title =
            message.notification?.title ??
            message.data['title']?.toString() ??
            'New Notice';
        final body =
            message.notification?.body ??
            message.data['body']?.toString() ??
            '';
        globalUnreadNoticeCount.value = globalUnreadNoticeCount.value + 1;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.saffronDark,
            content: Text(body.isEmpty ? title : '$title: $body'),
          ),
        );
      });
      _fcmOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen((_) {
        if (!mounted) return;
        setState(() => _currentIndex = 2);
      });
      unawaited(
        FirebaseMessaging.instance
            .getInitialMessage()
            .then((initialMessage) {
              if (initialMessage != null && mounted) {
                setState(() => _currentIndex = 2);
              }
            })
            .catchError((_) {}),
      );
    } catch (_) {
      // Firebase may be uninitialized in headless tests or unsupported hosts.
    }
  }

  @override
  void dispose() {
    _offlineSyncConnectivitySub?.cancel();
    _fcmForegroundSub?.cancel();
    _fcmOpenedSub?.cancel();
    super.dispose();
  }

  bool _isProfileComplete(
    Map<String, dynamic> profile,
    String role, {
    required bool geographyIsActive,
    required bool preacherIsActive,
  }) {
    // Admin accounts are provisioned administratively, not through devotee onboarding.
    if (role == 'admin' || role == 'super_admin') return true;

    final name = profile['full_name']?.toString().trim() ?? '';
    final phone = profile['phone_number']?.toString().trim() ?? '';
    final dob = DateTime.tryParse(profile['date_of_birth']?.toString() ?? '');
    final city = (profile['city'] ?? '').toString().trim();
    final state = profile['state']?.toString().trim() ?? '';
    final profession = profile['profession']?.toString().trim() ?? '';
    final rawEducation = profile['education']?.toString().trim() ?? '';
    final education = rawEducation == 'Undergraduate'
        ? 'Currently pursuing Graduation'
        : rawEducation;
    final validProfession = kProfessionOptions.any(
      (value) =>
          value != 'Other' && value.toLowerCase() == profession.toLowerCase(),
    );
    final validEducation = kEducationOptions.any(
      (value) =>
          value != 'Other' && value.toLowerCase() == education.toLowerCase(),
    );
    final hasOfficialGeographyField = profile.containsKey('geography_unit_id');
    final locationComplete = hasOfficialGeographyField
        ? geographyIsActive && city.isNotEmpty && state.isNotEmpty
        : city.isNotEmpty && state.isNotEmpty;
    final circleComplete = role != 'counselee' || preacherIsActive;
    final validDob = dob != null && !dob.isAfter(DateTime.now());
    return name.length >= 2 &&
        RegExp(r'^[6-9]\d{9}$').hasMatch(phone) &&
        validDob &&
        locationComplete &&
        validProfession &&
        validEducation &&
        circleComplete;
  }

  Future<void> _checkRoleAndProfile() async {
    final user = supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final expectedUserId = user.id;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      final queryReferral = kIsWeb
          ? Uri.base.queryParameters['preacher']?.trim()
          : null;
      final storedReferral = prefs
          .getString('pending_preacher_referral')
          ?.trim();
      final referral = queryReferral != null && queryReferral.isNotEmpty
          ? queryReferral
          : storedReferral;

      Map<String, dynamic>? profile;
      try {
        profile = await supabase
            .from('profiles')
            .select(
              'role, preacher_id, full_name, phone_number, date_of_birth, profession, education, city, state, geography_unit_id, preachers(display_title)',
            )
            .eq('id', user.id)
            .maybeSingle();
      } catch (_) {
        profile = await supabase
            .from('profiles')
            .select(
              'role, preacher_id, full_name, phone_number, date_of_birth, profession, education, city, state, preachers(display_title)',
            )
            .eq('id', user.id)
            .maybeSingle();
      }

      if (!mounted) return;
      if (profile == null) {
        // Persist a pending profile immediately after first authentication.
        // This makes incomplete Google/email registrations visible to Super Admin
        // and to the invited preacher without granting access to the dashboard.
        String? validPreacherId;
        if (referral != null && referral.trim().isNotEmpty) {
          try {
            final preacher = await supabase
                .from('preachers')
                .select('id')
                .eq('id', referral.trim())
                .eq('is_active', true)
                .maybeSingle();
            validPreacherId = preacher?['id']?.toString();
          } catch (error) {
            debugPrint('Referral validation failed: $error');
          }
        }

        final metadata = user.userMetadata ?? <String, dynamic>{};
        final email = user.email?.trim() ?? '';
        final displayName = (metadata['full_name'] ?? metadata['name'] ?? '')
            .toString()
            .trim();
        final fallbackName = email.contains('@')
            ? email.split('@').first
            : 'New devotee';
        final avatarUrl = avatarUrlForUser(user);
        final nowIso = DateTime.now().toIso8601String();

        await supabase
            .from('profiles')
            .upsert(
              {
                'id': user.id,
                'role': 'counselee',
                'full_name': displayName.isEmpty ? fallbackName : displayName,
                'email': email,
                'preacher_id': validPreacherId,
                'hide_name_on_leaderboard': false,
                'is_approved': true,
                'created_at': nowIso,
                'updated_at': nowIso,
                if (avatarUrl != null) 'avatar_url': avatarUrl,
              },
              onConflict: 'id',
              ignoreDuplicates: true,
            );

        final createdProfile = await supabase
            .from('profiles')
            .select('role, preacher_id, preachers(display_title)')
            .eq('id', user.id)
            .maybeSingle();
        if (!mounted) return;
        final assignedPreacherId = createdProfile?['preacher_id']?.toString();
        final assignedRelation =
            createdProfile?['preachers'] as Map<String, dynamic>?;
        await prefs.remove('pending_preacher_referral');
        setState(() {
          _userRole = 'counselee';
          _userPreacherId = assignedPreacherId;
          _userPreacherTitle = assignedRelation?['display_title']?.toString();
          _newAccountReferralPreacherId = assignedPreacherId;
          _needsOnboarding = true;
          _profileLoadError = null;
          _isLoading = false;
        });
        return;
      }

      var resolvedProfile = Map<String, dynamic>.from(profile);

      // Verify canonical active roles server-side rather than trusting stale
      // legacy profiles.role strings when an assignment or role is disabled.
      final roleChecks = await Future.wait<dynamic>([
        supabase.rpc('my_sadhna_is_super_admin'),
        supabase.rpc('my_sadhna_is_admin'),
        supabase.rpc(
          'my_sadhna_has_permission',
          params: {'p_permission_code': 'devotees.view'},
        ),
      ]);
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      final isCanonicalSuperAdmin = roleChecks[0] == true;
      final isCanonicalAdmin = isCanonicalSuperAdmin || roleChecks[1] == true;
      final canViewDevotees = roleChecks[2] == true;

      final String role;
      if (isCanonicalSuperAdmin) {
        role = 'super_admin';
      } else if (isCanonicalAdmin) {
        role = 'admin';
      } else if (canViewDevotees) {
        role = 'preacher';
      } else {
        role = 'counselee';
      }

      var pId = resolvedProfile['preacher_id']?.toString().trim();

      // Admin roles do not depend on devotee registration-option data.
      if (role != 'admin' && role != 'super_admin') {
        await refreshGlobalOptionLists();
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        if (!kProfileOptionCatalogReady) {
          throw StateError(
            'Current registration options could not be verified. Connect to the internet and retry.',
          );
        }
      }

      // Preserve any existing assignment. Only an unassigned counselee can
      // receive the valid circle from a fresh invite/referral URL.
      if (role == 'counselee' &&
          (pId == null || pId.isEmpty) &&
          referral != null &&
          referral.isNotEmpty) {
        try {
          final preacher = await supabase
              .from('preachers')
              .select('id, display_title')
              .eq('id', referral)
              .eq('is_active', true)
              .maybeSingle();
          final validPreacherId = preacher?['id']?.toString();
          if (validPreacherId != null && validPreacherId.isNotEmpty) {
            await supabase.rpc(
              'my_sadhna_set_own_preacher_referral',
              params: {'p_preacher_id': validPreacherId},
            );
            pId = validPreacherId;
            resolvedProfile['preacher_id'] = validPreacherId;
            resolvedProfile['preachers'] = {
              'display_title': preacher?['display_title'],
            };
          }
        } catch (error) {
          debugPrint('Could not apply pending preacher referral: $error');
        }
      }

      await prefs.remove('pending_preacher_referral');
      final relation = resolvedProfile['preachers'] as Map<String, dynamic>?;
      var geographyIsActive = role == 'admin' || role == 'super_admin';
      if (role != 'admin' &&
          role != 'super_admin' &&
          resolvedProfile.containsKey('geography_unit_id')) {
        final geographyId = resolvedProfile['geography_unit_id']
            ?.toString()
            .trim();
        if (geographyId != null && geographyId.isNotEmpty) {
          final geographyRow = await supabase
              .from('geographic_units')
              .select('id')
              .eq('id', geographyId)
              .eq('is_active', true)
              .maybeSingle();
          geographyIsActive = geographyRow != null;
        }
      }
      var preacherIsActive = role != 'counselee';
      if (role == 'counselee') {
        final preacherId = resolvedProfile['preacher_id']?.toString().trim();
        if (preacherId != null && preacherId.isNotEmpty) {
          final preacherRow = await supabase
              .from('preachers')
              .select('id')
              .eq('id', preacherId)
              .eq('is_active', true)
              .maybeSingle();
          preacherIsActive = preacherRow != null;
        }
      }
      final complete = _isProfileComplete(
        resolvedProfile,
        role,
        geographyIsActive: geographyIsActive,
        preacherIsActive: preacherIsActive,
      );
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      setState(() {
        _userRole = role;
        _userPreacherId = pId;
        _userPreacherTitle = relation?['display_title']?.toString();
        _newAccountReferralPreacherId = null;
        _needsOnboarding = !complete;
        _profileLoadError = null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _profileLoadError = error.toString();
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_profileLoadError != null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.sync_problem_outlined,
                    size: 42,
                    color: AppColors.saffronDark,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Unable to load your profile',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Your data has not been changed. Check the profile schema and connection, then retry.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _profileLoadError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () {
                      setState(() {
                        _isLoading = true;
                        _profileLoadError = null;
                      });
                      unawaited(_checkRoleAndProfile());
                    },
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (_needsOnboarding) {
      return OnboardingDetailsScreen(
        userRole: _userRole,
        initialPreacherId: _newAccountReferralPreacherId,
        onCompleted: () {
          setState(() => _isLoading = true);
          unawaited(_checkRoleAndProfile());
        },
      );
    }

    final isSuperAdmin = _userRole == 'super_admin' || _userRole == 'admin';
    final isPreacher = _userRole == 'preacher';

    List<Widget> screens;
    List<NavigationDestination> destinations;

    if (isSuperAdmin) {
      screens = [
        SuperAdminConsoleScreen(userRole: _userRole),
        LeaderboardScreen(
          userRole: _userRole,
          userPreacherId: _userPreacherId,
          userPreacherTitle: _userPreacherTitle,
        ),
        CommunicationsCalendarScreen(client: supabase),
        ProfileDashboardScreen(userRole: _userRole),
      ];
      destinations = const [
        NavigationDestination(
          icon: Icon(Icons.admin_panel_settings_outlined),
          selectedIcon: Icon(
            Icons.admin_panel_settings,
            color: AppColors.saffronDark,
          ),
          label: 'Admin',
        ),
        NavigationDestination(
          icon: Icon(Icons.emoji_events_outlined),
          selectedIcon: Icon(Icons.emoji_events, color: AppColors.saffronDark),
          label: 'Standings',
        ),
        NavigationDestination(
          icon: Icon(Icons.calendar_month_outlined),
          selectedIcon: Icon(
            Icons.calendar_month,
            color: AppColors.saffronDark,
          ),
          label: 'Calendar',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppColors.saffronDark),
          label: 'Profile',
        ),
      ];
    } else if (isPreacher) {
      screens = [
        PreacherConsoleScreen(
          userRole: _userRole,
          preacherCircleId: _userPreacherId,
        ),
        LeaderboardScreen(
          userRole: _userRole,
          userPreacherId: _userPreacherId,
          userPreacherTitle: _userPreacherTitle ?? 'My Circle',
        ),
        CommunicationsCalendarScreen(client: supabase),
        ProfileDashboardScreen(userRole: _userRole),
      ];
      destinations = const [
        NavigationDestination(
          icon: Icon(Icons.temple_hindu_outlined),
          selectedIcon: Icon(Icons.temple_hindu, color: AppColors.saffronDark),
          label: 'Counselees',
        ),
        NavigationDestination(
          icon: Icon(Icons.emoji_events_outlined),
          selectedIcon: Icon(Icons.emoji_events, color: AppColors.saffronDark),
          label: 'Standings',
        ),
        NavigationDestination(
          icon: Icon(Icons.calendar_month_outlined),
          selectedIcon: Icon(
            Icons.calendar_month,
            color: AppColors.saffronDark,
          ),
          label: 'Calendar',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppColors.saffronDark),
          label: 'Profile',
        ),
      ];
    } else {
      screens = [
        DevoteeSelfDashboardScreen(userRole: _userRole),
        LeaderboardScreen(
          userRole: _userRole,
          userPreacherId: _userPreacherId,
          userPreacherTitle: _userPreacherTitle,
        ),
        CommunicationsCalendarScreen(client: supabase),
        ProfileDashboardScreen(userRole: _userRole),
      ];
      destinations = const [
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home, color: AppColors.saffronDark),
          label: 'Home',
        ),
        NavigationDestination(
          icon: Icon(Icons.emoji_events_outlined),
          selectedIcon: Icon(Icons.emoji_events, color: AppColors.saffronDark),
          label: 'Standings',
        ),
        NavigationDestination(
          icon: Icon(Icons.calendar_month_outlined),
          selectedIcon: Icon(
            Icons.calendar_month,
            color: AppColors.saffronDark,
          ),
          label: 'Calendar',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person, color: AppColors.saffronDark),
          label: 'Profile',
        ),
      ];
    }

    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        indicatorColor: AppColors.saffronPrimary.withValues(alpha: 0.15),
        destinations: destinations,
      ),
    );
  }
}

class SukritiBadgesCard extends StatefulWidget {
  final int consecutiveDays;

  const SukritiBadgesCard({super.key, required this.consecutiveDays});

  @override
  State<SukritiBadgesCard> createState() => _SukritiBadgesCardState();
}

class _SukritiBadgesCardState extends State<SukritiBadgesCard> {
  late Future<List<Map<String, dynamic>>> _badgesFuture;

  @override
  void initState() {
    super.initState();
    _badgesFuture = _loadBadges();
    globalSadhanaRefreshNotifier.addListener(_onSadhanaRefresh);
  }

  void _onSadhanaRefresh() {
    if (!mounted) return;
    setState(() {
      _badgesFuture = _loadBadges();
    });
  }

  @override
  void didUpdateWidget(covariant SukritiBadgesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.consecutiveDays != widget.consecutiveDays) {
      _badgesFuture = _loadBadges();
    }
  }

  @override
  void dispose() {
    globalSadhanaRefreshNotifier.removeListener(_onSadhanaRefresh);
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadBadges() async {
    final results = await Future.wait<dynamic>([
      supabase
          .from('my_sadhna_achievement_definitions')
          .select(
            'id,code,title,description,icon,award_type,metric_code,threshold,display_order',
          )
          .eq('is_active', true)
          .order('display_order')
          .order('title'),
      supabase.rpc('my_sadhna_list_my_achievements'),
    ]);
    final definitions = (results[0] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final awards = (results[1] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final earnedIds = awards
        .map((row) => row['achievement_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    return definitions.map((definition) {
      return <String, dynamic>{
        ...definition,
        'unlocked': earnedIds.contains(definition['id']?.toString()),
      };
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Text('🏆', style: TextStyle(fontSize: 18)),
                    SizedBox(width: 8),
                    Text(
                      'Sukriti Milestone Badges',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textDark,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${widget.consecutiveDays} Day Streak 🔥',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.saffronDark,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _badgesFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Achievements could not be loaded. Please try again.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Retry',
                        onPressed: () =>
                            setState(() => _badgesFuture = _loadBadges()),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  );
                }
                final badges = snapshot.data ?? const <Map<String, dynamic>>[];
                if (badges.isEmpty) {
                  return const Text(
                    'No active achievements are currently published.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  );
                }
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: badges.map((badge) {
                      final unlocked = badge['unlocked'] == true;
                      final title = badge['title']?.toString() ?? 'Achievement';
                      final description =
                          badge['description']?.toString() ?? '';
                      final metric = badge['metric_code']?.toString();
                      final threshold = badge['threshold'];
                      final requirement =
                          badge['award_type'] == 'automatic' &&
                              threshold != null
                          ? '${metric == 'consecutive_sadhana_days' ? 'Consecutive days' : 'Lifetime rounds'}: $threshold'
                          : (description.isNotEmpty
                                ? description
                                : (badge['award_type']?.toString() ??
                                      'Achievement'));
                      return Container(
                        constraints: const BoxConstraints(maxWidth: 205),
                        margin: const EdgeInsets.only(right: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: unlocked
                              ? const Color(0xFFFEF3C7)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: unlocked
                                ? AppColors.saffronPrimary
                                : Colors.grey.shade300,
                            width: unlocked ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Opacity(
                              opacity: unlocked ? 1 : 0.38,
                              child: Text(
                                badge['icon']?.toString() ?? '🏆',
                                style: const TextStyle(fontSize: 22),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: unlocked
                                          ? AppColors.textDark
                                          : Colors.grey.shade600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    unlocked ? '✓ Earned' : '🔒 $requirement',
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: unlocked
                                          ? AppColors.tulsiGreen
                                          : Colors.grey.shade600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class DevoteeSelfDashboardScreen extends StatefulWidget {
  final String userRole;
  const DevoteeSelfDashboardScreen({super.key, required this.userRole});

  @override
  State<DevoteeSelfDashboardScreen> createState() =>
      _DevoteeSelfDashboardScreenState();
}

class _DevoteeSelfDashboardScreenState
    extends State<DevoteeSelfDashboardScreen> {
  late Future<PersonalStats> _statsFuture;

  @override
  void initState() {
    super.initState();
    // Initialize the Future directly during initState. Do not return a Future
    // from a setState callback.
    _statsFuture = _fetchPersonalStats(supabase.auth.currentUser?.id);
    globalSadhanaRefreshNotifier.addListener(_onGlobalSadhanaRefresh);
  }

  void _onGlobalSadhanaRefresh() {
    if (!mounted) return;
    _refreshStats();
  }

  @override
  void dispose() {
    globalSadhanaRefreshNotifier.removeListener(_onGlobalSadhanaRefresh);
    super.dispose();
  }

  void _refreshStats() {
    final user = supabase.auth.currentUser;
    final nextStatsFuture = _fetchPersonalStats(user?.id);
    if (!mounted) return;
    setState(() {
      _statsFuture = nextStatsFuture;
    });
  }

  Future<PersonalStats> _fetchPersonalStats(String? userId) async {
    if (userId == null) {
      return const PersonalStats(
        totalSP: 0,
        avgSP: 0,
        totalRounds: 0,
        count: 0,
        currentStreak: 0,
        longestStreak: 0,
        hasLoggedToday: false,
        todayEntry: null,
        recent: [],
      );
    }
    final userProf = await supabase
        .from('profiles')
        .select(
          'full_name, preacher_id, date_of_birth, preachers(display_title)',
        )
        .eq('id', userId)
        .single();
    if (supabase.auth.currentUser?.id != userId) {
      throw StateError('Signed-in account changed while loading dashboard.');
    }
    final pTitle =
        (userProf['preachers'] as Map<String, dynamic>?)?['display_title']
            ?.toString();
    final pId = userProf['preacher_id']?.toString();
    final dob = userProf['date_of_birth']?.toString();

    final res = await supabase
        .from('sadhana_entries')
        .select(
          'id, entry_date, wake_up_time, bed_time, wake_up_time_recorded, bed_time_recorded, wake_up_sp, bed_time_sp, chanting_rounds, sp_book_reading_minutes, sp_lecture_hearing_minutes, other_hearing_minutes, shlokas_memorized, calculated_score, is_streak_freeze',
        )
        .eq('user_id', userId)
        .order('entry_date', ascending: false)
        .limit(60);
    if (supabase.auth.currentUser?.id != userId) {
      throw StateError('Signed-in account changed while loading dashboard.');
    }

    final List<dynamic> raw = (res as List<dynamic>?) ?? [];
    final istToday = mySadhnaIstToday();
    final todayStr = mySadhnaIstDateString(istToday);
    final List<DailyLogData> entries = raw
        .map((r) => DailyLogData.fromMap(r as Map<String, dynamic>))
        .toList();
    final todayRecord = entries.cast<DailyLogData?>().firstWhere(
      (entry) => entry?.entryDate == todayStr,
      orElse: () => null,
    );

    // The RPC calculates full history on the database; recent entries keep at
    // least 60 days so full 31-day months render cleanly on the heatmap.
    Map<String, dynamic>? aggregate;
    try {
      // The authenticated wrapper derives auth.uid() server-side; clients
      // cannot request another person's private all-time statistics.
      final aggregateResult = await supabase.rpc(
        'get_my_personal_sadhana_summary',
      );
      if (aggregateResult is List && aggregateResult.isNotEmpty) {
        aggregate = Map<String, dynamic>.from(aggregateResult.first as Map);
      } else if (aggregateResult is Map) {
        aggregate = Map<String, dynamic>.from(aggregateResult);
      }
    } catch (error) {
      debugPrint(
        'All-time sadhana summary RPC unavailable; using recent fallback: $error',
      );
    }

    final recentSP = entries.fold<double>(
      0,
      (sum, e) => sum + e.calculatedScore,
    );
    final recentRounds = entries.fold<int>(
      0,
      (sum, e) => sum + e.chantingRounds,
    );
    final recentDates = entries.map((e) => e.entryDate).toSet();
    var recentCurrentStreak = 0;
    var cursor = DateTime.utc(istToday.year, istToday.month, istToday.day);
    if (!recentDates.contains(mySadhnaIstDateString(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    while (recentDates.contains(mySadhnaIstDateString(cursor))) {
      recentCurrentStreak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    var recentLongestStreak = 0;
    var runningStreak = 0;
    DateTime? previousDate;
    final sortedEntries = [...entries]
      ..sort((a, b) => a.entryDate.compareTo(b.entryDate));
    for (final entry in sortedEntries) {
      final date = mySadhnaParseCalendarDateUtc(entry.entryDate);
      if (date == null) continue;
      if (previousDate != null && date.difference(previousDate).inDays == 1) {
        runningStreak++;
      } else {
        runningStreak = 1;
      }
      if (runningStreak > recentLongestStreak) {
        recentLongestStreak = runningStreak;
      }
      previousDate = date;
    }

    final totalSP =
        double.tryParse(aggregate?['total_sp']?.toString() ?? '') ?? recentSP;
    final averageSP =
        double.tryParse(aggregate?['average_sp']?.toString() ?? '') ??
        (entries.isEmpty ? 0 : recentSP / entries.length);
    final totalRounds =
        int.tryParse(aggregate?['total_rounds']?.toString() ?? '') ??
        recentRounds;
    final totalDays =
        int.tryParse(aggregate?['total_days']?.toString() ?? '') ??
        entries.length;
    final currentStreak =
        int.tryParse(aggregate?['current_streak']?.toString() ?? '') ??
        recentCurrentStreak;
    final longestStreak =
        int.tryParse(aggregate?['longest_streak']?.toString() ?? '') ??
        recentLongestStreak;

    return PersonalStats(
      totalSP: totalSP,
      avgSP: averageSP,
      totalRounds: totalRounds,
      count: totalDays,
      currentStreak: currentStreak,
      longestStreak: longestStreak,
      hasLoggedToday: todayRecord != null,
      todayEntry: todayRecord,
      recent: entries,
      counselorTitle: pTitle,
      counselorId: pId,
      dateOfBirth: dob,
    );
  }

  Widget _buildHeatmapGrid(List<DailyLogData> entries) {
    final now = mySadhnaIstToday();
    final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);
    final monthName = DateFormat('MMMM yyyy').format(now);

    final Map<int, DailyLogData> dayMap = {};
    for (final e in entries) {
      try {
        final parsed = DateTime.parse(e.entryDate);
        if (parsed.year == now.year && parsed.month == now.month) {
          dayMap[parsed.day] = e;
        }
      } catch (_) {}
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Monthly Sadhana Heatmap',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: AppColors.textDark,
                ),
              ),
              Text(
                monthName,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: AppColors.saffronDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(daysInMonth, (index) {
              final dayNum = index + 1;
              final entry = dayMap[dayNum];
              final isPast = dayNum <= now.day;

              Color cellColor = Colors.grey.shade100;
              Color borderCol = AppColors.borderSubtle;
              if (entry != null) {
                if (entry.isStreakFreeze) {
                  cellColor = const Color(0xFFE0F2FE);
                  borderCol = const Color(0xFF38BDF8);
                } else if (entry.calculatedScore >= 70) {
                  cellColor = const Color(0xFFD1FAE5);
                  borderCol = const Color(0xFF10B981);
                } else {
                  cellColor = const Color(0xFFFEF3C7);
                  borderCol = const Color(0xFFF59E0B);
                }
              } else if (isPast) {
                cellColor = const Color(0xFFFEE2E2);
                borderCol = const Color(0xFFFCA5A5);
              }

              return Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cellColor,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: borderCol, width: 1.2),
                ),
                child: Text(
                  dayNum.toString(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: entry != null ? AppColors.textDark : Colors.black45,
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  void _showMonthPickerAndDownload(BuildContext context) {
    unawaited(MonthlySadhanaPdfExport.showPicker(context));
  }

  @override
  Widget build(BuildContext context) {
    final nectar = PrabhupadaNectar.getQuoteForToday();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            VaishnavaTilakLogo(size: 22),
            SizedBox(width: 8),
            Text(
              'My Sadhna',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        actions: [
          ..._buildCommonAppBarActions(context, widget.userRole),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refreshStats),
        ],
      ),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 800),
          child: FutureBuilder<PersonalStats>(
            future: _statsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError && !snapshot.hasData) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_outlined,
                          size: 42,
                          color: AppColors.saffronDark,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Could not load your Sadhana dashboard',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Check your internet connection and retry.',
                          style: const TextStyle(color: AppColors.textMuted),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _refreshStats,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              final stats =
                  snapshot.data ??
                  const PersonalStats(
                    totalSP: 0,
                    avgSP: 0,
                    totalRounds: 0,
                    count: 0,
                    currentStreak: 0,
                    longestStreak: 0,
                    hasLoggedToday: false,
                    todayEntry: null,
                    recent: [],
                  );

              final istNow = mySadhnaIstToday();
              final todayStr = mySadhnaIstDateString(istNow);
              final yestStr = mySadhnaIstDateString(
                istNow.subtract(const Duration(days: 1)),
              );
              final hasToday = stats.recent.any((e) => e.entryDate == todayStr);
              final hasYest = stats.recent.any((e) => e.entryDate == yestStr);
              final bool bothSubmitted = hasToday && hasYest;
              final namesCount = stats.totalRounds * 1728;

              return RefreshIndicator(
                onRefresh: () async {
                  _refreshStats();
                  await _statsFuture;
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  children: [
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF3C7).withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.saffronPrimary.withValues(
                            alpha: 0.3,
                          ),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('🪷', style: TextStyle(fontSize: 22)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  nectar['en'] ?? '',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textDark,
                                    height: 1.35,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '— ' + (nectar['ref'] ?? ''),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.saffronDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFD97706)
                                .withValues(alpha: 0.25),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'ACCUMULATED SUKRITI POINTS',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            stats.totalSP.toStringAsFixed(0),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 36,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            'Avg: ' +
                                stats.avgSP.toStringAsFixed(1) +
                                ' SP / day • ' +
                                stats.count.toString() +
                                ' Days Logged (All-Time)',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Container(
                      decoration: BoxDecoration(
                        color: stats.hasLoggedToday
                            ? const Color(0xFFF0FDF4)
                            : const Color(0xFFFFF7ED),
                        border: Border.all(
                          color: stats.hasLoggedToday
                              ? const Color(0xFF10B981)
                              : AppColors.saffronPrimary,
                        ),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: stats.hasLoggedToday
                                ? AppColors.tulsiGreen
                                : AppColors.saffronPrimary,
                            foregroundColor: Colors.white,
                            child: Icon(
                              stats.hasLoggedToday
                                  ? Icons.check_circle_outline
                                  : Icons.edit_calendar,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  bothSubmitted
                                      ? 'Sadhana Offered (Today & Yesterday)'
                                      : (hasToday
                                            ? 'Today Offered • Yesterday Pending'
                                            : "Today's Sadhana Pending"),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: AppColors.textDark,
                                  ),
                                ),
                                Text(
                                  stats.hasLoggedToday
                                      ? 'Offering recorded for today'
                                      : 'Log before midnight to keep your active streak',
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: stats.hasLoggedToday
                                  ? AppColors.tulsiGreen
                                  : AppColors.saffronDark,
                              foregroundColor: Colors.white,
                              elevation: 0,
                            ),
                            onPressed: () async {
                              final result = await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => DailySadhanaEntryScreen(
                                    existingRecord: stats.todayEntry,
                                  ),
                                ),
                              );
                              if (result == true) _refreshStats();
                            },
                            child: Text(
                              bothSubmitted ? 'Edit Sadhna' : 'Submit Sadhna',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.local_fire_department,
                                      color: Color(0xFFEA580C),
                                      size: 20,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Active Streak',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  stats.currentStreak.toString() + ' Days',
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFEA580C),
                                  ),
                                ),
                                Text(
                                  'Best: ' +
                                      stats.longestStreak.toString() +
                                      ' Days',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.donut_large,
                                      color: AppColors.tulsiGreen,
                                      size: 20,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'All-Time Rounds',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  stats.totalRounds.toString(),
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.tulsiGreen,
                                  ),
                                ),
                                Text(
                                  formatIndianNumber(namesCount) +
                                      ' Holy Names',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SadhanaTrendCard(entries: stats.recent),
                    const SizedBox(height: 18),
                    SukritiBadgesCard(consecutiveDays: stats.currentStreak),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.insights_rounded),
                      label: const Text(
                        'View / Download / Share Weekly Stats (JPG)',
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.saffronDark,
                        side: const BorderSide(color: AppColors.borderSubtle),
                        minimumSize: const Size(double.infinity, 46),
                      ),
                      onPressed: () async {
                        final user = supabase.auth.currentUser;
                        String displayName =
                            user?.userMetadata?['name']?.toString() ??
                            'Devotee';
                        if (user != null) {
                          try {
                            final profile = await supabase
                                .from('profiles')
                                .select(
                                  'full_name, created_at, preachers(display_title)',
                                )
                                .eq('id', user.id)
                                .maybeSingle();
                            displayName =
                                profile?['full_name']?.toString() ??
                                displayName;
                            final relation =
                                profile?['preachers'] as Map<String, dynamic>?;
                            final preacherName =
                                relation?['display_title']?.toString() ?? '';
                            if (!context.mounted) return;
                            final from = DateTime.now().subtract(
                              const Duration(days: 6),
                            );
                            final weekly = stats.recent.where((entry) {
                              final date = DateTime.tryParse(entry.entryDate);
                              return date != null &&
                                  !date.isBefore(
                                    DateTime(from.year, from.month, from.day),
                                  );
                            }).toList();
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => WeeklyStatsReportScreen(
                                  userName: displayName,
                                  subtitle: 'Personal weekly progress',
                                  preacherName: preacherName,
                                  entries: weekly,
                                ),
                              ),
                            );
                            return;
                          } catch (_) {}
                        }
                        final from = DateTime.now().subtract(
                          const Duration(days: 6),
                        );
                        final weekly = stats.recent.where((entry) {
                          final date = DateTime.tryParse(entry.entryDate);
                          return date != null &&
                              !date.isBefore(
                                DateTime(from.year, from.month, from.day),
                              );
                        }).toList();
                        if (!context.mounted) return;
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => WeeklyStatsReportScreen(
                              userName: displayName,
                              subtitle: 'Personal weekly progress',
                              entries: weekly,
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    _buildHeatmapGrid(stats.recent),
                    const SizedBox(height: 18),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 46),
                        side: const BorderSide(color: AppColors.saffronDark),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(
                        Icons.picture_as_pdf,
                        color: AppColors.saffronDark,
                      ),
                      label: const Text(
                        'View / Download / Share Monthly Sadhana PDF',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.saffronDark,
                        ),
                      ),
                      onPressed: () => _showMonthPickerAndDownload(context),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 46),
                        side: const BorderSide(color: AppColors.borderSubtle),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(
                        Icons.calendar_view_month_rounded,
                        color: AppColors.saffronDark,
                      ),
                      label: const Text(
                        'View / Download / Share Yearly Sadhana PDF • Apr–Mar',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.saffronDark,
                        ),
                      ),
                      onPressed: () =>
                          MonthlySadhanaPdfExport.showYearlyReport(context),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

pw.Widget _pdfMetric(String label, String value) => pw.Container(
  width: 116,
  padding: const pw.EdgeInsets.all(8),
  decoration: pw.BoxDecoration(
    color: PdfColors.orange50,
    borderRadius: pw.BorderRadius.circular(7),
    border: pw.Border.all(color: PdfColors.orange100, width: 0.5),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        label,
        style: const pw.TextStyle(fontSize: 7, color: PdfColors.brown700),
      ),
      pw.SizedBox(height: 3),
      pw.Text(
        value,
        style: pw.TextStyle(
          fontSize: 11,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.brown900,
        ),
      ),
    ],
  ),
);

class MonthlySadhanaPdfExport {
  static const _entryColumns =
      'id, entry_date, wake_up_time, bed_time, wake_up_time_recorded, bed_time_recorded, wake_up_sp, bed_time_sp, chanting_rounds, sp_book_reading_minutes, sp_lecture_hearing_minutes, other_hearing_minutes, shlokas_memorized, calculated_score, is_streak_freeze';

  static String _safeFilePart(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return cleaned.isEmpty ? 'Devotee' : cleaned;
  }

  static Future<Map<String, String>> _identity(String userId) async {
    final profile = await supabase
        .from('profiles')
        .select('full_name, created_at, preachers(display_title)')
        .eq('id', userId)
        .maybeSingle();
    final relation = profile?['preachers'] as Map<String, dynamic>?;
    return {
      'name':
          profile?['full_name']?.toString() ??
          supabase.auth.currentUser?.email ??
          'Devotee',
      'preacher': relation?['display_title']?.toString() ?? '',
      'created_at': profile?['created_at']?.toString() ?? '',
    };
  }

  static Future<void> showPicker(BuildContext context) async {
    final user = supabase.auth.currentUser;
    if (user == null) return;
    try {
      final identity = await _identity(user.id);
      final now = DateTime.now();
      final from = DateTime(now.year, now.month - 11, 1);
      final response = await supabase
          .from('sadhana_entries')
          .select(_entryColumns)
          .eq('user_id', user.id)
          .gte('entry_date', DateFormat('yyyy-MM-dd').format(from))
          .lte('entry_date', DateFormat('yyyy-MM-dd').format(now))
          .order('entry_date', ascending: false);
      final records = (response as List<dynamic>? ?? [])
          .map(
            (row) =>
                DailyLogData.fromMap(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
      final grouped = <String, List<DailyLogData>>{};
      for (final entry in records) {
        final date = DateTime.tryParse(entry.entryDate);
        if (date == null) continue;
        final key = DateFormat('yyyy-MM').format(date);
        (grouped[key] ??= []).add(entry);
      }
      final monthKeys = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
      if (!context.mounted) return;
      if (monthKeys.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No Sadhana records found in the last 12 months.'),
          ),
        );
        return;
      }
      final selected = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: const Color(0xFFFFFCF9),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.72,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.borderSubtle,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Choose a month',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    itemCount: monthKeys.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 18, endIndent: 18),
                    itemBuilder: (context, index) {
                      final key = monthKeys[index];
                      final month = DateTime(
                        int.parse(key.substring(0, 4)),
                        int.parse(key.substring(5, 7)),
                      );
                      final entries = grouped[key]!;
                      return ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.calendar_month_rounded,
                          color: AppColors.saffronDark,
                        ),
                        title: Text(
                          DateFormat('MMMM yyyy').format(month),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          '${entries.length} days offered',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(sheetContext, key),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!context.mounted || selected == null) return;
      final month = DateTime(
        int.parse(selected.substring(0, 4)),
        int.parse(selected.substring(5, 7)),
      );
      final joinedAt = DateTime.tryParse(identity['created_at'] ?? '');
      final monthStart = DateTime(month.year, month.month, 1);
      final monthEnd = DateTime(month.year, month.month + 1, 0);
      final today = DateTime.now();
      final reportStart = joinedAt != null && joinedAt.isAfter(monthStart)
          ? DateTime(joinedAt.year, joinedAt.month, joinedAt.day)
          : monthStart;
      final reportEnd = month.year == today.year && month.month == today.month
          ? DateTime(today.year, today.month, today.day)
          : monthEnd;
      final entries =
          (grouped[selected]!
                ..sort((a, b) => a.entryDate.compareTo(b.entryDate)))
              .where((entry) {
                final day = DateTime.tryParse(entry.entryDate);
                return day != null &&
                    !day.isBefore(reportStart) &&
                    !day.isAfter(reportEnd);
              })
              .toList();
      await _buildAndPreview(
        context,
        reportTitle: 'Monthly Sadhana Report',
        periodLabel: DateFormat('MMMM yyyy').format(month),
        startDate: reportStart,
        endDate: reportEnd,
        entries: entries,
        userName: identity['name']!,
        preacherName: identity['preacher']!,
        annual: false,
      );
    } catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not prepare monthly PDF: $error')),
        );
    }
  }

  static Future<void> showYearlyReport(BuildContext context) async {
    final user = supabase.auth.currentUser;
    if (user == null) return;
    try {
      final profile = await supabase
          .from('profiles')
          .select('full_name, created_at, preachers(display_title)')
          .eq('id', user.id)
          .maybeSingle();
      final relation = profile?['preachers'] as Map<String, dynamic>?;
      final userName =
          profile?['full_name']?.toString() ?? user.email ?? 'Devotee';
      final preacherName = relation?['display_title']?.toString() ?? '';
      final today = DateTime.now();
      final fyStartYear = today.month >= 4 ? today.year : today.year - 1;
      final fyStart = DateTime(fyStartYear, 4, 1);
      final fyEnd = DateTime(fyStartYear + 1, 3, 31);
      final joinedAt = DateTime.tryParse(
        profile?['created_at']?.toString() ?? '',
      );
      final startDate = joinedAt != null && joinedAt.isAfter(fyStart)
          ? DateTime(joinedAt.year, joinedAt.month, joinedAt.day)
          : fyStart;
      final endDate = today.isBefore(fyEnd)
          ? DateTime(today.year, today.month, today.day)
          : fyEnd;
      if (startDate.isAfter(endDate)) {
        if (context.mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No financial-year period is available for this account yet.',
              ),
            ),
          );
        return;
      }
      final response = await supabase
          .from('sadhana_entries')
          .select(_entryColumns)
          .eq('user_id', user.id)
          .gte('entry_date', DateFormat('yyyy-MM-dd').format(startDate))
          .lte('entry_date', DateFormat('yyyy-MM-dd').format(endDate))
          .order('entry_date', ascending: true);
      final entries = (response as List<dynamic>? ?? [])
          .map(
            (row) =>
                DailyLogData.fromMap(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
      if (!context.mounted) return;
      if (entries.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No Sadhana records found in this financial year.'),
          ),
        );
        return;
      }
      final fyLabel =
          '$fyStartYear-${(fyStartYear + 1).toString().substring(2)}';
      await _buildAndPreview(
        context,
        reportTitle: 'Yearly Sadhana Report',
        periodLabel: 'Financial Year $fyLabel',
        startDate: startDate,
        endDate: endDate,
        entries: entries,
        userName: userName,
        preacherName: preacherName,
        annual: true,
      );
    } catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not prepare yearly PDF: $error')),
        );
    }
  }

  static Future<void> _buildAndPreview(
    BuildContext context, {
    required String reportTitle,
    required String periodLabel,
    required DateTime startDate,
    required DateTime endDate,
    required List<DailyLogData> entries,
    required String userName,
    required String preacherName,
    required bool annual,
  }) async {
    final doc = pw.Document();
    final totalSP = entries.fold<double>(
      0,
      (sum, entry) => sum + entry.calculatedScore,
    );
    final totalWakeUpSP = entries.fold<double>(
      0,
      (sum, entry) => sum + entry.wakeUpSP,
    );
    final totalBedTimeSP = entries.fold<double>(
      0,
      (sum, entry) => sum + entry.bedTimeSP,
    );
    final totalRounds = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.chantingRounds,
    );
    final totalBook = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.spBookReadingMinutes,
    );
    final totalLecture = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.spLectureMinutes,
    );
    final totalOther = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.otherHearingMinutes,
    );
    final totalShlokas = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.shlokasMemorized,
    );
    final offeredDays = entries.map((entry) => entry.entryDate).toSet().length;
    final average = offeredDays == 0 ? 0.0 : totalSP / offeredDays;
    final periodDays = max(1, endDate.difference(startDate).inDays + 1);
    final consistency = offeredDays / periodDays * 100;
    final filePeriod = annual ? 'Yearly_$periodLabel' : 'Monthly_$periodLabel';
    final safeName = _safeFilePart(userName);

    final chartGroups = <String, double>{};
    if (annual) {
      // Show only months inside this user's actual report window. If an account
      // joined in November, the chart starts in November rather than displaying
      // six empty months from before the account existed.
      var month = DateTime(startDate.year, startDate.month, 1);
      final lastMonth = DateTime(endDate.year, endDate.month, 1);
      while (!month.isAfter(lastMonth)) {
        chartGroups[DateFormat('MMM').format(month)] = 0;
        month = DateTime(month.year, month.month + 1, 1);
      }
      for (final entry in entries) {
        final date = DateTime.tryParse(entry.entryDate);
        if (date == null) continue;
        final key = DateFormat('MMM').format(DateTime(date.year, date.month));
        chartGroups[key] = (chartGroups[key] ?? 0) + entry.calculatedScore;
      }
    } else {
      // Plot every calendar date in the report period, including days with no
      // offering, so the monthly chart communicates consistency rather than
      // showing a single isolated bar for a single submitted entry.
      var day = DateTime(startDate.year, startDate.month, startDate.day);
      final lastDay = DateTime(endDate.year, endDate.month, endDate.day);
      while (!day.isAfter(lastDay)) {
        chartGroups[DateFormat('d').format(day)] = 0;
        day = day.add(const Duration(days: 1));
      }
      for (final entry in entries) {
        final date = DateTime.tryParse(entry.entryDate);
        if (date != null) {
          chartGroups[DateFormat('d').format(date)] = entry.calculatedScore;
        }
      }
    }
    final chartMax = chartGroups.values.fold<double>(
      1,
      (maxValue, value) => value > maxValue ? value : maxValue,
    );
    final chartBars = chartGroups.entries.map((item) {
      final barHeight = (item.value / chartMax * 68)
          .clamp(item.value == 0 ? 2.0 : 4.0, 68.0)
          .toDouble();
      return pw.Expanded(
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2),
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.end,
            children: [
              pw.Text(
                item.value == 0 ? '-' : item.value.toStringAsFixed(0),
                style: const pw.TextStyle(
                  fontSize: 6,
                  color: PdfColors.grey700,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Container(
                height: barHeight,
                width: annual ? 26 : 14,
                decoration: const pw.BoxDecoration(
                  color: PdfColors.orange700,
                  borderRadius: pw.BorderRadius.only(
                    topLeft: pw.Radius.circular(2),
                    topRight: pw.Radius.circular(2),
                  ),
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                item.key,
                style: const pw.TextStyle(
                  fontSize: 6,
                  color: PdfColors.grey700,
                ),
              ),
            ],
          ),
        ),
      );
    }).toList();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(26, 22, 26, 26),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'My Sadhna',
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
            pw.Text(
              'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
            ),
          ],
        ),
        build: (ctx) => [
          // Devotee is the report subject; app branding is intentionally reduced to the footer.
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            decoration: pw.BoxDecoration(
              color: PdfColors.orange50,
              borderRadius: pw.BorderRadius.circular(10),
              border: pw.Border.all(color: PdfColors.orange100, width: 0.7),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  userName,
                  style: pw.TextStyle(
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.brown900,
                  ),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  '$reportTitle | $periodLabel',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.brown700,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  '${DateFormat('dd MMM yyyy').format(startDate)} to ${DateFormat('dd MMM yyyy').format(endDate)}',
                  style: const pw.TextStyle(
                    fontSize: 8.5,
                    color: PdfColors.grey700,
                  ),
                ),
                if (preacherName.trim().isNotEmpty)
                  pw.Text(
                    'Preacher / Counselor: $preacherName',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.grey700,
                    ),
                  ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Performance Summary',
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.brown900,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.Wrap(
            spacing: 7,
            runSpacing: 6,
            children: [
              _pdfMetric('Total SP', totalSP.toStringAsFixed(1)),
              _pdfMetric('Average SP / Day', average.toStringAsFixed(1)),
              _pdfMetric('Days Offered', offeredDays.toString()),
              _pdfMetric('Japa Rounds', totalRounds.toString()),
              _pdfMetric('Holy Names', formatIndianNumber(totalRounds * 1728)),
              _pdfMetric(
                'Early Wake Bonus',
                '${totalWakeUpSP.toStringAsFixed(1)} SP',
              ),
              _pdfMetric(
                'Early Bedtime Bonus',
                '${totalBedTimeSP.toStringAsFixed(1)} SP',
              ),
              _pdfMetric('Reading', '$totalBook min'),
              _pdfMetric('SP Hearing', '$totalLecture min'),
              _pdfMetric('Other Hearing', '$totalOther min'),
              _pdfMetric('Shlokas', totalShlokas.toString()),
              _pdfMetric('Consistency', '${consistency.toStringAsFixed(0)}%'),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            annual ? 'Monthly Sukriti Points' : 'Daily Sukriti Points',
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.brown900,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            height: 104,
            padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 5),
            decoration: pw.BoxDecoration(
              color: PdfColors.orange50,
              borderRadius: pw.BorderRadius.circular(7),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: chartBars,
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Daily Offering Details',
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.brown900,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.TableHelper.fromTextArray(
            headers: [
              'Date',
              'Wake-up',
              'Wake SP',
              'Bedtime',
              'Bed SP',
              'Rounds',
              'SP Book',
              'SP Lecture',
              'Other Hearing',
              'Shlokas',
              'Score',
            ],
            data: entries
                .map(
                  (entry) => [
                    entry.entryDate,
                    entry.wakeUpTimeRecorded
                        ? (entry.wakeUpTime.length >= 5
                              ? entry.wakeUpTime.substring(0, 5)
                              : entry.wakeUpTime)
                        : '—',
                    entry.wakeUpSP.toStringAsFixed(1),
                    entry.bedTimeRecorded
                        ? (entry.bedTime.length >= 5
                              ? entry.bedTime.substring(0, 5)
                              : entry.bedTime)
                        : '—',
                    entry.bedTimeSP.toStringAsFixed(1),
                    entry.chantingRounds.toString(),
                    '${entry.spBookReadingMinutes}m',
                    '${entry.spLectureMinutes}m',
                    '${entry.otherHearingMinutes}m',
                    entry.shlokasMemorized.toString(),
                    entry.calculatedScore.toStringAsFixed(1),
                  ],
                )
                .toList(),
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 6.5,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.brown700),
            cellStyle: const pw.TextStyle(fontSize: 6.5),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 3,
              vertical: 4,
            ),
            cellAlignment: pw.Alignment.center,
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.orange50),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.35),
          ),
        ],
      ),
    );

    final bytes = await doc.save();
    if (!context.mounted) return;
    final fileName =
        'MySadhna_${safeName}_${filePeriod.replaceAll(' ', '_').replaceAll('|', '')}.pdf';
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SadhanaPdfPreviewScreen(
          title: annual ? 'Yearly Sadhana PDF' : 'Monthly Sadhana PDF',
          fileName: fileName,
          pdfBytes: bytes,
        ),
      ),
    );
  }
}

class SadhanaPdfPreviewScreen extends StatelessWidget {
  final String title;
  final String fileName;
  final Uint8List pdfBytes;

  const SadhanaPdfPreviewScreen({
    super.key,
    required this.title,
    required this.fileName,
    required this.pdfBytes,
  });

  Future<void> _download(BuildContext context) async {
    try {
      await FileSaver.instance.saveToDownloads(
        name: fileName.replaceAll('.pdf', ''),
        bytes: pdfBytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
        subfolder: 'My Sadhna',
      );
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF saved to Downloads / My Sadhna.')),
        );
    } catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('PDF download failed: $error')));
    }
  }

  Future<void> _share() async {
    await SharePlus.instance.share(
      ShareParams(
        title: title,
        files: [XFile.fromData(pdfBytes, mimeType: 'application/pdf')],
        fileNameOverrides: [fileName],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: SafeArea(
      child: PdfPreview(
        build: (_) async => pdfBytes,
        allowPrinting: false,
        allowSharing: false,
        canChangeOrientation: false,
        canChangePageFormat: false,
        canDebug: false,
        useActions: false,
        pdfFileName: fileName,
        actions: const [],
        maxPageWidth: 900,
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _download(context),
                icon: const Icon(Icons.download_rounded),
                label: const Text('Download PDF'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share PDF'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CircleMetric extends StatelessWidget {
  final String label;
  final String value;
  const _CircleMetric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 112),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.borderSubtle),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w900,
            color: AppColors.saffronDark,
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            color: AppColors.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class WeeklyStatsReportScreen extends StatefulWidget {
  final String userName;
  final String subtitle;
  final String preacherName;
  final List<DailyLogData> entries;
  const WeeklyStatsReportScreen({
    super.key,
    required this.userName,
    required this.subtitle,
    this.preacherName = '',
    required this.entries,
  });

  @override
  State<WeeklyStatsReportScreen> createState() =>
      _WeeklyStatsReportScreenState();
}

class _WeeklyStatsReportScreenState extends State<WeeklyStatsReportScreen> {
  final GlobalKey _reportKey = GlobalKey();
  bool _isExporting = false;

  List<DailyLogData?> get _days {
    final map = {for (final e in widget.entries) e.entryDate: e};
    final today = DateTime.now();
    return List.generate(7, (index) {
      final date = DateTime(
        today.year,
        today.month,
        today.day,
      ).subtract(Duration(days: 6 - index));
      return map[DateFormat('yyyy-MM-dd').format(date)];
    });
  }

  double get _totalSP =>
      widget.entries.fold<double>(0, (sum, e) => sum + e.calculatedScore);
  int get _totalRounds =>
      widget.entries.fold<int>(0, (sum, e) => sum + e.chantingRounds);
  double get _totalWakeUpSP =>
      widget.entries.fold<double>(0, (sum, e) => sum + e.wakeUpSP);
  double get _totalBedTimeSP =>
      widget.entries.fold<double>(0, (sum, e) => sum + e.bedTimeSP);
  int get _totalMinutes => widget.entries.fold<int>(
    0,
    (sum, e) =>
        sum +
        e.spBookReadingMinutes +
        e.spLectureMinutes +
        e.otherHearingMinutes,
  );

  Future<Uint8List> _createJpg() async {
    final boundary =
        _reportKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) throw StateError('Report is not ready to export.');
    final captured = await boundary.toImage(pixelRatio: 3.0);
    try {
      final data = await captured.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('Could not render the weekly report.');
      final decoded = img.decodePng(data.buffer.asUint8List());
      if (decoded == null)
        throw StateError('Could not encode the report image.');
      return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
    } finally {
      captured.dispose();
    }
  }

  Future<void> _downloadJpg() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _createJpg();
      final safeName = widget.userName
          .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_|_$'), '');
      await FileSaver.instance.saveToDownloads(
        name: 'MySadhna_Weekly_${safeName.isEmpty ? 'Devotee' : safeName}',
        bytes: bytes,
        fileExtension: 'jpg',
        mimeType: MimeType.jpeg,
        subfolder: 'My Sadhna',
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Weekly JPG saved to Downloads / My Sadhna.'),
          ),
        );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save weekly JPG: $error')),
        );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _shareJpg() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final bytes = await _createJpg();
      final safeName = widget.userName
          .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_|_$'), '');
      await SharePlus.instance.share(
        ShareParams(
          title: 'My Sadhna Weekly Stats',
          text: 'My Sadhna • Weekly Sadhana Summary',
          files: [XFile.fromData(bytes, mimeType: 'image/jpeg')],
          fileNameOverrides: [
            'MySadhna_Weekly_${safeName.isEmpty ? 'Devotee' : safeName}.jpg',
          ],
        ),
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not share weekly JPG: $error')),
        );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = _days;
    final maxSP = days.fold<double>(
      1,
      (maxValue, entry) => entry != null && entry.calculatedScore > maxValue
          ? entry.calculatedScore
          : maxValue,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Weekly Sadhana Report')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: RepaintBoundary(
                key: _reportKey,
                child: Container(
                  width: min(MediaQuery.of(context).size.width - 32, 560),
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFCF8),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.userName,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textDark,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'WEEKLY SADHANA SUMMARY',
                        style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w800,
                          color: AppColors.saffronDark,
                        ),
                      ),
                      Text(
                        widget.subtitle,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const Text(
                        'Hare Krishna 🙏',
                        style: TextStyle(
                          fontSize: 10,
                          color: AppColors.textMuted,
                        ),
                      ),
                      if (widget.preacherName.trim().isNotEmpty)
                        Text(
                          'Preacher / Counselor: ${widget.preacherName}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _reportMetric(
                            'Weekly SP',
                            _totalSP.toStringAsFixed(1),
                          ),
                          _reportMetric('Rounds', _totalRounds.toString()),
                          _reportMetric(
                            'Holy Names',
                            formatIndianNumber(_totalRounds * 1728),
                          ),
                          _reportMetric(
                            'Days Offered',
                            widget.entries
                                .map((e) => e.entryDate)
                                .toSet()
                                .length
                                .toString(),
                          ),
                          _reportMetric(
                            'Early Wake Bonus',
                            '${_totalWakeUpSP.toStringAsFixed(1)} SP',
                          ),
                          _reportMetric(
                            'Early Bedtime Bonus',
                            '${_totalBedTimeSP.toStringAsFixed(1)} SP',
                          ),
                          _reportMetric(
                            'Hearing + Reading',
                            '$_totalMinutes min',
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Daily Sukriti Points',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textDark,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 132,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: List.generate(7, (i) {
                            final entry = days[i];
                            final date = DateTime.now().subtract(
                              Duration(days: 6 - i),
                            );
                            final height = entry == null
                                ? 3.0
                                : (entry.calculatedScore / maxSP * 58)
                                      .clamp(4.0, 58.0)
                                      .toDouble();
                            return Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    SizedBox(
                                      height: 11,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          entry?.calculatedScore
                                                  .toStringAsFixed(0) ??
                                              '–',
                                          style: const TextStyle(
                                            fontSize: 9,
                                            color: AppColors.textMuted,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Container(
                                      height: height,
                                      decoration: BoxDecoration(
                                        color: entry == null
                                            ? const Color(0xFFE8E2DC)
                                            : AppColors.saffronPrimary,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SizedBox(
                                      height: 11,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          DateFormat('E').format(date),
                                          style: const TextStyle(
                                            fontSize: 9,
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      height: 11,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          DateFormat('d').format(date),
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.textDark,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Divider(color: AppColors.borderSubtle),
                      Text(
                        'Reading: ${widget.entries.fold<int>(0, (sum, e) => sum + e.spBookReadingMinutes)} min  |  SP Hearing: ${widget.entries.fold<int>(0, (sum, e) => sum + e.spLectureMinutes)} min  |  Other Hearing: ${widget.entries.fold<int>(0, (sum, e) => sum + e.otherHearingMinutes)} min',
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          'My Sadhna',
                          style: TextStyle(
                            fontSize: 9,
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: _isExporting ? null : _downloadJpg,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Download JPG'),
                ),
                OutlinedButton.icon(
                  onPressed: _isExporting ? null : _shareJpg,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share JPG'),
                ),
              ],
            ),
            if (_isExporting)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}

class SadhanaTrendCard extends StatelessWidget {
  final List<DailyLogData> entries;
  const SadhanaTrendCard({super.key, required this.entries});

  @override
  Widget build(BuildContext context) {
    final map = {for (final e in entries) e.entryDate: e};
    final now = DateTime.now();
    final days = List.generate(7, (index) {
      final date = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: 6 - index));
      return (date, map[DateFormat('yyyy-MM-dd').format(date)]);
    });
    final maxScore = days.fold<double>(
      1,
      (maxValue, row) => row.$2 != null && row.$2!.calculatedScore > maxValue
          ? row.$2!.calculatedScore
          : maxValue,
    );
    final total = days.fold<double>(
      0,
      (sum, row) => sum + (row.$2?.calculatedScore ?? 0),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Sadhana Trend',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textDark,
                ),
              ),
              Text(
                '${total.toStringAsFixed(1)} SP • 7 days',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.saffronDark,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 104,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: days.map((row) {
                  final entry = row.$2;
                  final height = entry == null
                      ? 3.0
                      : (entry.calculatedScore / maxScore * 34)
                            .clamp(4.0, 34.0)
                            .toDouble();
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 10,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                entry?.calculatedScore.toStringAsFixed(0) ??
                                    '-',
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            height: height,
                            decoration: BoxDecoration(
                              color: entry == null
                                  ? const Color(0xFFE8E2DC)
                                  : AppColors.saffronPrimary,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 2),
                          SizedBox(
                            height: 10,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                DateFormat('E').format(row.$1),
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _reportMetric(String label, String value) => Container(
  constraints: const BoxConstraints(minWidth: 92),
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
  decoration: BoxDecoration(
    color: const Color(0xFFFFF1E5),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: AppColors.borderSubtle),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w900,
          color: AppColors.saffronDark,
        ),
      ),
      Text(
        label,
        style: const TextStyle(
          fontSize: 9,
          color: AppColors.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  ),
);

class DailySadhanaEntryScreen extends StatefulWidget {
  final DailyLogData? existingRecord;
  const DailySadhanaEntryScreen({super.key, this.existingRecord});

  @override
  State<DailySadhanaEntryScreen> createState() =>
      _DailySadhanaEntryScreenState();
}

class _DailySadhanaEntryScreenState extends State<DailySadhanaEntryScreen> {
  DateTime _selectedDate = mySadhnaIstToday();
  TimeOfDay? _wakeUpTime;
  TimeOfDay? _bedTime;
  bool _wakeTimeRecorded = true;
  bool _bedTimeRecorded = true;

  int _rounds = 0;
  int _spReadingMinutes = 0;
  int _spLectureMinutes = 0;
  int _otherHearingMinutes = 0;
  int _shlokasMemorized = 0;
  bool _isStreakFreeze = false;
  bool _isSaving = false;
  bool _itemsReady = false;
  int _dateLoadGeneration = 0;
  String? _devoteeId;
  String? _identityUserId;
  String? _currentSadhanaEntryId;
  List<SadhanaItemDraft> _dailySadhanaItems = <SadhanaItemDraft>[];
  int _sevaMinutes = 0;
  TimeOfDay _wakeBonusCutoff = const TimeOfDay(hour: 4, minute: 30);
  double _wakeBonusPoints = 30.0;
  int _wakeBonusMinRounds = 16;
  TimeOfDay _bedBonusCutoff = const TimeOfDay(hour: 21, minute: 30);
  double _bedBonusPoints = 25.0;

  @override
  void initState() {
    super.initState();
    _loadDevoteeAndScoringRule();
    _currentSadhanaEntryId = widget.existingRecord?.id;
    if (widget.existingRecord != null) {
      final rec = widget.existingRecord!;
      _selectedDate = DateTime.tryParse(rec.entryDate) ?? mySadhnaIstToday();
      _rounds = rec.chantingRounds;
      _spReadingMinutes = rec.spBookReadingMinutes;
      _spLectureMinutes = rec.spLectureMinutes;
      _otherHearingMinutes = rec.otherHearingMinutes;
      _shlokasMemorized = rec.shlokasMemorized;
      _isStreakFreeze = rec.isStreakFreeze;
      _wakeTimeRecorded = rec.wakeUpTimeRecorded;
      _bedTimeRecorded = rec.bedTimeRecorded;

      final wakeParts = rec.wakeUpTime.split(':');
      _wakeUpTime = !rec.wakeUpTimeRecorded || wakeParts.length < 2
          ? null
          : TimeOfDay(
              hour: int.tryParse(wakeParts[0]) ?? 4,
              minute: int.tryParse(wakeParts[1]) ?? 0,
            );
      final bedParts = rec.bedTime.split(':');
      _bedTime = !rec.bedTimeRecorded || bedParts.length < 2
          ? null
          : TimeOfDay(
              hour: int.tryParse(bedParts[0]) ?? 21,
              minute: int.tryParse(bedParts[1]) ?? 45,
            );
    } else {
      _loadExistingOfferingForDate(_selectedDate);
    }
  }

  TimeOfDay _parseScoringTime(dynamic value, TimeOfDay fallback) {
    if (value == null) return fallback;
    final parts = value.toString().split(':');
    if (parts.length < 2) return fallback;
    return TimeOfDay(
      hour: int.tryParse(parts[0]) ?? fallback.hour,
      minute: int.tryParse(parts[1]) ?? fallback.minute,
    );
  }

  Future<void> _loadDevoteeAndScoringRule() async {
    final user = supabase.auth.currentUser;
    if (user == null) return;
    try {
      // Reuse canonical identity resolution with transport-failure cache
      // fallback so offline Sadhana submissions remain unblocked.
      final devoteeId =
          await OfflineLifeJourneySyncManager.resolveCanonicalDevoteeId(
            supabase,
          );
      if (!mounted || supabase.auth.currentUser?.id != user.id) return;
      setState(() {
        _devoteeId = devoteeId;
        _identityUserId = user.id;
      });
    } catch (error) {
      debugPrint('Could not load devotee identity/scoring rule: $error');
    }

    // These rules are intentionally loaded separately so a missing scoring table
    // never blocks profile identity or the daily Sadhana form.
    try {
      final rules = await supabase
          .from('sadhana_time_scoring_rules')
          .select('rule_code,cutoff_time,points,minimum_rounds')
          .eq('is_active', true)
          .inFilter('rule_code', [
            'wake_up_before_cutoff',
            'bed_time_before_cutoff',
          ]);
      if (!mounted || supabase.auth.currentUser?.id != user.id) return;
      for (final raw in (rules as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        if (row['rule_code'] == 'wake_up_before_cutoff') {
          setState(() {
            _wakeBonusCutoff = _parseScoringTime(
              row['cutoff_time'],
              _wakeBonusCutoff,
            );
            _wakeBonusPoints =
                (row['points'] as num?)?.toDouble() ?? _wakeBonusPoints;
            _wakeBonusMinRounds =
                (row['minimum_rounds'] as num?)?.toInt() ?? _wakeBonusMinRounds;
          });
        } else if (row['rule_code'] == 'bed_time_before_cutoff') {
          setState(() {
            _bedBonusCutoff = _parseScoringTime(
              row['cutoff_time'],
              _bedBonusCutoff,
            );
            _bedBonusPoints =
                (row['points'] as num?)?.toDouble() ?? _bedBonusPoints;
          });
        }
      }
    } catch (error) {
      debugPrint('Using default wake/bed scoring rules: $error');
    }
  }

  void _onDailyItemsChanged(List<SadhanaItemDraft> items) {
    final bookMinutes = items
        .where((item) => item.itemType == 'book')
        .fold<int>(0, (sum, item) => sum + item.durationMinutes);
    final sevaMinutes = items
        .where((item) => item.itemType == 'seva')
        .fold<int>(0, (sum, item) => sum + item.durationMinutes);
    if (!mounted) return;
    setState(() {
      _dailySadhanaItems = items;
      _spReadingMinutes = bookMinutes;
      _sevaMinutes = sevaMinutes;
      _itemsReady = true;
    });
  }

  void _loadExistingOfferingForDate(DateTime date) async {
    final user = supabase.auth.currentUser;
    if (user == null) return;
    final requestGeneration = ++_dateLoadGeneration;
    if (mounted) {
      setState(() {
        _rounds = 0;
        _spReadingMinutes = 0;
        _spLectureMinutes = 0;
        _otherHearingMinutes = 0;
        _shlokasMemorized = 0;
        _isStreakFreeze = false;
        _wakeUpTime = null;
        _bedTime = null;
        _wakeTimeRecorded = true;
        _bedTimeRecorded = true;
        _currentSadhanaEntryId = null;
        _itemsReady = false;
        _dailySadhanaItems = <SadhanaItemDraft>[];
      });
    }
    final dateStr = DateFormat('yyyy-MM-dd').format(date);
    try {
      final res = await supabase
          .from('sadhana_entries')
          .select()
          .eq('user_id', user.id)
          .eq('entry_date', dateStr)
          .maybeSingle();
      if (!mounted ||
          requestGeneration != _dateLoadGeneration ||
          supabase.auth.currentUser?.id != user.id) {
        return;
      }
      if (res != null) {
        final rec = DailyLogData.fromMap(res);
        setState(() {
          _currentSadhanaEntryId = rec.id;
          _rounds = rec.chantingRounds;
          _spReadingMinutes = rec.spBookReadingMinutes;
          _spLectureMinutes = rec.spLectureMinutes;
          _otherHearingMinutes = rec.otherHearingMinutes;
          _shlokasMemorized = rec.shlokasMemorized;
          _isStreakFreeze = rec.isStreakFreeze;
          _wakeTimeRecorded = rec.wakeUpTimeRecorded;
          _bedTimeRecorded = rec.bedTimeRecorded;
          final wakeParts = rec.wakeUpTime.split(':');
          _wakeUpTime = !rec.wakeUpTimeRecorded || wakeParts.length < 2
              ? null
              : TimeOfDay(
                  hour: int.tryParse(wakeParts[0]) ?? 0,
                  minute: int.tryParse(wakeParts[1]) ?? 0,
                );
          final bedParts = rec.bedTime.split(':');
          _bedTime = !rec.bedTimeRecorded || bedParts.length < 2
              ? null
              : TimeOfDay(
                  hour: int.tryParse(bedParts[0]) ?? 0,
                  minute: int.tryParse(bedParts[1]) ?? 0,
                );
        });
      } else {
        setState(() {
          _currentSadhanaEntryId = null;
          _rounds = 0;
          _spReadingMinutes = 0;
          _spLectureMinutes = 0;
          _otherHearingMinutes = 0;
          _shlokasMemorized = 0;
          _isStreakFreeze = false;
          _wakeUpTime = null;
          _bedTime = null;
        });
      }
    } catch (error) {
      debugPrint('Could not load Sadhana for selected date: $error');
      if (mounted &&
          requestGeneration == _dateLoadGeneration &&
          supabase.auth.currentUser?.id == user.id) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not load the saved offering. Please check your connection before submitting.',
            ),
          ),
        );
      }
    }
  }

  int _timeOfDayMinutes(TimeOfDay value) => value.hour * 60 + value.minute;

  double get _wakeUpBonusSP {
    if (_isStreakFreeze ||
        !_wakeTimeRecorded ||
        _wakeUpTime == null ||
        _rounds < _wakeBonusMinRounds)
      return 0;
    return _timeOfDayMinutes(_wakeUpTime!) <=
            _timeOfDayMinutes(_wakeBonusCutoff)
        ? _wakeBonusPoints
        : 0;
  }

  double get _bedTimeBonusSP {
    if (!_bedTimeRecorded || _bedTime == null) return 0;
    final bedtimeMinutes = _timeOfDayMinutes(_bedTime!);
    // A 00:00–11:59 entry is after midnight, not an early evening bedtime.
    if (bedtimeMinutes < 12 * 60) return 0;
    return bedtimeMinutes <= _timeOfDayMinutes(_bedBonusCutoff)
        ? _bedBonusPoints
        : 0;
  }

  Future<void> _submitDailySadhana() async {
    // Prevent rapid repeated taps and concurrent submissions.
    if (_isSaving) return;

    if ((_wakeTimeRecorded && _wakeUpTime == null) ||
        (_bedTimeRecorded && _bedTime == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Select each recorded time, or mark it as not recorded.',
          ),
        ),
      );
      return;
    }

    if (!_itemsReady || _devoteeId == null || _devoteeId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Book and seva selections are still loading. Please try again.',
          ),
        ),
      );
      return;
    }

    final user = supabase.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session has expired. Please sign in again.'),
        ),
      );
      return;
    }

    final submittingUserId = user.id;
    final submittingDevoteeId = _devoteeId!;

    setState(() => _isSaving = true);

    try {
      // The identity loader binds the devotee ID to the account that loaded it.
      // This local check also allows the offline queue to work without a
      // second profile request requiring an active network connection.
      if (supabase.auth.currentUser?.id != submittingUserId) {
        throw StateError(
          'Account changed during submission. Please reopen the offering.',
        );
      }

      if (_identityUserId != submittingUserId) {
        throw StateError(
          'Devotee identity is not loaded for this account. Please reopen the offering.',
        );
      }

      final dateString = DateFormat('yyyy-MM-dd').format(_selectedDate);

      final dailyItemsPayload = _dailySadhanaItems
          .map((item) => item.toJson())
          .toList();

      final payload = <String, dynamic>{
        'user_id': submittingUserId,
        'devotee_id': submittingDevoteeId,
        'entry_date': dateString,
        'wake_up_time': _wakeTimeRecorded
            ? '${_wakeUpTime!.hour.toString().padLeft(2, '0')}:${_wakeUpTime!.minute.toString().padLeft(2, '0')}:00'
            : '00:00:00',
        'bed_time': _bedTimeRecorded
            ? '${_bedTime!.hour.toString().padLeft(2, '0')}:${_bedTime!.minute.toString().padLeft(2, '0')}:00'
            : '00:00:00',
        'wake_up_time_recorded': _wakeTimeRecorded,
        'bed_time_recorded': _bedTimeRecorded,
        'chanting_rounds': _rounds,
        'sp_book_reading_minutes': _spReadingMinutes,
        'seva_minutes': _sevaMinutes,
        'sp_lecture_hearing_minutes': _spLectureMinutes,
        'other_hearing_minutes': _otherHearingMinutes,
        'shlokas_memorized': _shlokasMemorized,
        'is_streak_freeze': _isStreakFreeze,
      };

      try {
        await supabase.rpc(
          'my_sadhna_bulk_upsert_sadhana',
          params: {
            'p_entries': [
              {
                'devotee_id': submittingDevoteeId,
                'entry_date': dateString,
                'wake_up_time': payload['wake_up_time'],
                'bed_time': payload['bed_time'],
                'wake_up_time_recorded': _wakeTimeRecorded,
                'bed_time_recorded': _bedTimeRecorded,
                'chanting_rounds': _rounds,
                'sp_lecture_hearing_minutes': _spLectureMinutes,
                'other_hearing_minutes': _otherHearingMinutes,
                'shlokas_memorized': _shlokasMemorized,
                'is_streak_freeze': _isStreakFreeze,
                'items': dailyItemsPayload,
              },
            ],
          },
        );

        if (!mounted) return;

        // Do not update or navigate a screen belonging to another account.
        if (supabase.auth.currentUser?.id != submittingUserId) {
          return;
        }

        globalSadhanaRefreshNotifier.value++;
        HapticFeedback.mediumImpact();

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.tulsiGreen,
            content: Text('🙏 Sadhana offering recorded successfully!'),
          ),
        );

        Navigator.pop(context, true);
      } on PostgrestException catch (error) {
        debugPrint('Sadhana submission rejected by database: $error');
        rethrow;
      } on AuthException catch (error) {
        debugPrint('Sadhana submission authentication failure: $error');
        rethrow;
      } catch (error) {
        if (!OfflineSadhanaSyncManager.isLikelyNetworkFailure(error)) {
          rethrow;
        }

        // The queue is keyed by the original authenticated account and date.
        await OfflineSadhanaSyncManager.saveLocalOffering({
          ...payload,
          '_sadhana_items': dailyItemsPayload,
        });

        if (!mounted) return;

        if (supabase.auth.currentUser?.id != submittingUserId) {
          return;
        }

        HapticFeedback.selectionClick();

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.goldAccent,
            content: Text(
              '📡 Saved locally (Offline). Will auto-sync when online.',
            ),
          ),
        );

        Navigator.pop(context, true);
      }
    } catch (error) {
      debugPrint('Daily Sadhana submission failed: $error');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text('Could not save Sadhana offering: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildSliderStepperCard({
    required String title,
    required int value,
    required int min,
    required int max,
    required int step,
    required String unit,
    required ValueChanged<int> onChanged,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                Text(
                  value.toString() + ' ' + unit,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.saffronDark,
                  ),
                ),
              ],
            ),
            Slider(
              value: value.toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: (max - min) ~/ step,
              onChanged: (newVal) => onChanged(newVal.round()),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = mySadhnaIstToday();
    final yest = now.subtract(const Duration(days: 1));
    final bool isYesterday = DateUtils.isSameDay(_selectedDate, yest);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existingRecord != null
              ? 'Edit Sadhana Record'
              : 'Record Daily Sadhana',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                36 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7).withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.saffronPrimary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🪷', style: TextStyle(fontSize: 22)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              PrabhupadaNectar.getQuoteForToday()['en'] ?? '',
                              style: const TextStyle(
                                fontSize: 13,
                                fontStyle: FontStyle.italic,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textDark,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '— ' +
                                  (PrabhupadaNectar.getQuoteForToday()['ref'] ??
                                      ''),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppColors.saffronDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: Text(
                            'Today (' + DateFormat('dd MMM').format(now) + ')',
                          ),
                          selected: !isYesterday,
                          selectedColor: AppColors.saffronPrimary,
                          labelStyle: TextStyle(
                            color: !isYesterday
                                ? Colors.white
                                : AppColors.textDark,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (val) {
                            setState(() => _selectedDate = now);
                            _loadExistingOfferingForDate(now);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: Text(
                            'Yesterday (' +
                                DateFormat('dd MMM').format(yest) +
                                ')',
                          ),
                          selected: isYesterday,
                          selectedColor: AppColors.saffronPrimary,
                          labelStyle: TextStyle(
                            color: isYesterday
                                ? Colors.white
                                : AppColors.textDark,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (val) {
                            setState(() => _selectedDate = yest);
                            _loadExistingOfferingForDate(yest);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Record the times you know. Untick a time if it was not recorded.',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _wakeTimeRecorded,
                          title: const Text('Wake-up time recorded'),
                          onChanged: (value) => setState(() {
                            _wakeTimeRecorded = value ?? false;
                            if (!_wakeTimeRecorded) _wakeUpTime = null;
                          }),
                        ),
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _bedTimeRecorded,
                          title: const Text('Bedtime recorded'),
                          onChanged: (value) => setState(() {
                            _bedTimeRecorded = value ?? false;
                            if (!_bedTimeRecorded) _bedTime = null;
                          }),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: !_wakeTimeRecorded
                                    ? null
                                    : () async {
                                        final picked = await showTimePicker(
                                          context: context,
                                          initialTime:
                                              _wakeUpTime ??
                                              const TimeOfDay(
                                                hour: 0,
                                                minute: 0,
                                              ),
                                        );
                                        if (picked != null)
                                          setState(() => _wakeUpTime = picked);
                                      },
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      '🌅 Wake-up Time',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      !_wakeTimeRecorded
                                          ? 'Not recorded'
                                          : (_wakeUpTime?.format(context) ??
                                                'Tap to choose time'),
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.saffronDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Container(
                              height: 40,
                              width: 1,
                              color: AppColors.borderSubtle,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: !_bedTimeRecorded
                                    ? null
                                    : () async {
                                        final picked = await showTimePicker(
                                          context: context,
                                          initialTime:
                                              _bedTime ??
                                              const TimeOfDay(
                                                hour: 0,
                                                minute: 0,
                                              ),
                                        );
                                        if (picked != null)
                                          setState(() => _bedTime = picked);
                                      },
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      '🌙 Bedtime',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      !_bedTimeRecorded
                                          ? 'Not recorded'
                                          : (_bedTime?.format(context) ??
                                                'Tap to choose time'),
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.tulsiGreen,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.saffronPrimary.withOpacity(0.07),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Wake-up bonus: ${_wakeBonusPoints.toStringAsFixed(0)} SP by ${_wakeBonusCutoff.format(context)} with ${_wakeBonusMinRounds}+ rounds — earned ${_wakeUpBonusSP.toStringAsFixed(0)} SP',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Bedtime bonus: ${_bedBonusPoints.toStringAsFixed(0)} SP by ${_bedBonusCutoff.format(context)} — earned ${_bedTimeBonusSP.toStringAsFixed(0)} SP',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Japa Meditation Rounds',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              _rounds.toString() + ' rounds',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: AppColors.saffronDark,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [16, 20, 25, 32, 64].map((preset) {
                            final isSelected = _rounds == preset;
                            return ChoiceChip(
                              label: Text(preset.toString()),
                              selected: isSelected,
                              selectedColor: AppColors.saffronPrimary,
                              labelStyle: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : AppColors.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                              onSelected: (_) =>
                                  setState(() => _rounds = preset),
                            );
                          }).toList(),
                        ),
                        Slider(
                          value: _rounds.toDouble(),
                          min: 0,
                          max: 64,
                          divisions: 64,
                          onChanged: (newVal) =>
                              setState(() => _rounds = newVal.round()),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SadhanaItemsEditor(
                  key: ValueKey(
                    'sadhana-items-${DateFormat('yyyy-MM-dd').format(_selectedDate)}-${_currentSadhanaEntryId ?? 'new'}',
                  ),
                  client: supabase,
                  devoteeId: _devoteeId,
                  sadhanaEntryId: _currentSadhanaEntryId,
                  onChanged: _onDailyItemsChanged,
                ),
                const SizedBox(height: 12),
                _buildSliderStepperCard(
                  title: 'SP Lecture Hearing',
                  value: _spLectureMinutes,
                  min: 0,
                  max: 180,
                  step: 5,
                  unit: 'mins',
                  onChanged: (v) => setState(() => _spLectureMinutes = v),
                ),
                _buildSliderStepperCard(
                  title: 'Other Spiritual Hearing',
                  value: _otherHearingMinutes,
                  min: 0,
                  max: 180,
                  step: 5,
                  unit: 'mins',
                  onChanged: (v) => setState(() => _otherHearingMinutes = v),
                ),
                _buildSliderStepperCard(
                  title: 'Shlokas Memorized Today',
                  value: _shlokasMemorized,
                  min: 0,
                  max: 20,
                  step: 1,
                  unit: 'verses',
                  onChanged: (v) => setState(() => _shlokasMemorized = v),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.saffronDark,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: _isSaving ? null : _submitDailySadhana,
              child: _isSaving
                  ? const CircularProgressIndicator(color: Colors.white)
                  : Text(
                      widget.existingRecord != null
                          ? 'Update Offering'
                          : 'Submit Offering',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class SuperAdminConsoleScreen extends StatefulWidget {
  final String userRole;
  const SuperAdminConsoleScreen({super.key, required this.userRole});

  @override
  State<SuperAdminConsoleScreen> createState() =>
      _SuperAdminConsoleScreenState();
}

class _SuperAdminConsoleScreenState extends State<SuperAdminConsoleScreen>
    with SingleTickerProviderStateMixin {
  Future<void> _showAdminSadhanaManagementModal(
    DevoteeProfileItem devotee,
  ) async {
    final isSuper = await supabase.rpc('my_sadhna_is_super_admin');
    if (!mounted) return;
    if (isSuper != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only Super Admin can reset Sadhana records.'),
        ),
      );
      return;
    }
    final istToday = mySadhnaIstToday();
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Manage Sadhana: ' + devotee.fullName,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Reset entries, streaks, and scores for this devotee.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const Divider(height: 24),
              ListTile(
                leading: const Icon(Icons.today, color: AppColors.saffronDark),
                title: const Text('Delete Single Date Entry'),
                subtitle: const Text(
                  'Remove a mistaken entry for one specific day',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: istToday,
                    firstDate: DateTime(2023),
                    lastDate: istToday,
                    initialEntryMode: DatePickerEntryMode.calendar,
                  );
                  if (picked != null) {
                    final dateStr = DateFormat('yyyy-MM-dd').format(picked);
                    await _adminDeleteSadhanaSingleDate(
                      devotee.id,
                      dateStr,
                      devoteeId: devotee.canonicalDevoteeId,
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.date_range, color: Colors.orange),
                title: const Text('Delete Date Range'),
                subtitle: const Text(
                  'Select start and end dates with clean calendar navigation',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final pickedStart = await showDatePicker(
                    context: context,
                    initialDate: istToday.subtract(const Duration(days: 7)),
                    firstDate: DateTime(2023),
                    lastDate: istToday,
                    helpText: 'SELECT START DATE',
                    initialEntryMode: DatePickerEntryMode.calendar,
                  );
                  if (pickedStart != null && mounted) {
                    final pickedEnd = await showDatePicker(
                      context: context,
                      initialDate: istToday,
                      firstDate: pickedStart,
                      lastDate: istToday,
                      helpText: 'SELECT END DATE',
                      initialEntryMode: DatePickerEntryMode.calendar,
                    );
                    if (pickedEnd != null) {
                      await _adminDeleteSadhanaRange(
                        devotee.id,
                        pickedStart,
                        pickedEnd,
                        devoteeId: devotee.canonicalDevoteeId,
                      );
                    }
                  }
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_forever,
                  color: AppColors.sacredRed,
                ),
                title: const Text(
                  'Wipe All-Time Sadhana (Full Reset)',
                  style: TextStyle(
                    color: AppColors.sacredRed,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text(
                  'Resets points to 0 and recalculates streaks',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: const Text('Confirm Full Reset'),
                      content: Text(
                        'Are you sure you want to permanently delete all sadhana records for ' +
                            devotee.fullName +
                            '?',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dCtx, false),
                          child: const Text('Cancel'),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.sacredRed,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.pop(dCtx, true),
                          child: const Text('Delete All Records'),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await _adminDeleteSadhanaAllTime(
                      devotee.id,
                      devoteeId: devotee.canonicalDevoteeId,
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _adminDeleteSadhanaSingleDate(
    String userId,
    String date, {
    String? devoteeId,
  }) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final isSuper = await supabase.rpc('my_sadhna_is_super_admin');
    if (!mounted) return;
    if (isSuper != true) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Only Super Admin can reset Sadhana records.'),
        ),
      );
      return;
    }

    final cleanDevoteeId = devoteeId?.trim() ?? '';
    if (userId.trim().isEmpty && cleanDevoteeId.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid devotee account.')),
      );
      return;
    }

    final parsedDate = DateTime.tryParse(date);
    if (parsedDate == null ||
        DateFormat('yyyy-MM-dd').format(parsedDate) != date) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid Sadhana date.')),
      );
      return;
    }

    try {
      var query = supabase.from('sadhana_entries').delete();
      query = cleanDevoteeId.isNotEmpty
          ? query.eq('devotee_id', cleanDevoteeId)
          : query.eq('user_id', userId);
      final deleted = await query.eq('entry_date', date).select('id');

      if (!mounted) return;
      final count = (deleted as List).length;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Deleted $count Sadhana entry for $date'
                : 'No Sadhana entry found for $date',
          ),
        ),
      );
      if (count > 0) globalSadhanaRefreshNotifier.value++;
      _refresh();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text('Unable to delete Sadhana entry: $e'),
        ),
      );
    }
  }

  Future<void> _adminDeleteSadhanaRange(
    String userId,
    DateTime start,
    DateTime end, {
    String? devoteeId,
  }) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final isSuper = await supabase.rpc('my_sadhna_is_super_admin');
    if (!mounted) return;
    if (isSuper != true) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Only Super Admin can reset Sadhana records.'),
        ),
      );
      return;
    }

    final cleanDevoteeId = devoteeId?.trim() ?? '';
    if (userId.trim().isEmpty && cleanDevoteeId.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid devotee account.')),
      );
      return;
    }

    final firstDate = DateTime(start.year, start.month, start.day);
    final lastDate = DateTime(end.year, end.month, end.day);

    if (firstDate.isAfter(lastDate)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid date range.')),
      );
      return;
    }

    final sStr = DateFormat('yyyy-MM-dd').format(firstDate);
    final eStr = DateFormat('yyyy-MM-dd').format(lastDate);

    try {
      var query = supabase.from('sadhana_entries').delete();
      query = cleanDevoteeId.isNotEmpty
          ? query.eq('devotee_id', cleanDevoteeId)
          : query.eq('user_id', userId);
      final deleted = await query
          .gte('entry_date', sStr)
          .lte('entry_date', eStr)
          .select('id');

      if (!mounted) return;
      final count = (deleted as List).length;
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted $count entries from $sStr to $eStr')),
      );
      if (count > 0) globalSadhanaRefreshNotifier.value++;
      _refresh();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text('Unable to reset date range: $e'),
        ),
      );
    }
  }

  Future<void> _adminDeleteSadhanaAllTime(
    String userId, {
    String? devoteeId,
  }) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final isSuper = await supabase.rpc('my_sadhna_is_super_admin');
    if (!mounted) return;
    if (isSuper != true) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Only Super Admin can reset Sadhana records.'),
        ),
      );
      return;
    }

    final cleanDevoteeId = devoteeId?.trim() ?? '';
    if (userId.trim().isEmpty && cleanDevoteeId.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid devotee account.')),
      );
      return;
    }

    try {
      var query = supabase.from('sadhana_entries').delete();
      query = cleanDevoteeId.isNotEmpty
          ? query.eq('devotee_id', cleanDevoteeId)
          : query.eq('user_id', userId);
      final deleted = await query.select('id');

      if (!mounted) return;
      final count = (deleted as List).length;
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted $count Sadhana records for user.')),
      );
      if (count > 0) globalSadhanaRefreshNotifier.value++;
      _refresh();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text('Unable to reset all Sadhana records: $e'),
        ),
      );
    }
  }

  late Future<AdminStats> _adminFuture;
  late TabController _tabController;
  String _searchFilter = '';
  String _selectedCityFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _adminFuture = _fetchStats();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _refresh() {
    final nextAdminFuture = _fetchStats();
    if (!mounted) return;
    setState(() {
      _adminFuture = nextAdminFuture;
    });
  }

  Future<AdminStats> _fetchStats() async {
    try {
      // Use the canonical `devotees` table for the devotee count — not the
      // legacy `profiles.role == 'counselee'` filter, which misses devotees
      // who have been promoted to secondary staff roles.
      final devoteesCount = await supabase
          .from('devotees')
          .count(CountOption.exact)
          .eq('is_active', true);
      final preachersCount = await supabase
          .from('preachers')
          .count(CountOption.exact);

      final pRes = await supabase
          .from('preachers')
          .select('id, code_suffix, display_title, is_active')
          .order('created_at', ascending: false);
      final pList = (pRes as List<dynamic>)
          .map((e) => PreacherItem.fromMap(e as Map<String, dynamic>))
          .toList();

      // Load the full devotee roster from `devotees` joined to `profiles` via
      // `account_user_id` so the list includes all devotees regardless of their
      // current `profiles.role` value (which may be a staff role).
      final dRes = await supabase
          .from('devotees')
          .select(
            'id, full_name, contact_email, preacher_circle_id, is_active, '
            'profiles!account_user_id(id, email, phone_number, profession, education, address, city, state, hide_name_on_leaderboard, hide_photo_on_leaderboard, hide_diksha_guru_suffix_on_leaderboard, role, preacher_id, date_of_birth, preachers(display_title, code_suffix))',
          )
          .eq('is_active', true)
          .order('full_name', ascending: true);

      // The query returns devotees rows; linked profile data lives in the
      // nested `profiles` object (may be null for unlinked/unclaimed devotees).
      final dList = (dRes as List<dynamic>).map((e) {
        final devoteeMap = e as Map<String, dynamic>;
        // `profiles` is returned as a single object (via !account_user_id) or null.
        final profileRaw = devoteeMap['profiles'];
        final p = profileRaw is Map<String, dynamic> ? profileRaw : null;
        final pr = p?['preachers'] as Map<String, dynamic>?;
        final devoteeId = devoteeMap['id']?.toString() ?? '';
        final profileId = p?['id']?.toString() ?? devoteeId;
        return DevoteeProfileItem(
          // Use profile `id` (auth user id) for account-level operations;
          // fall back to devotee id for unlinked records.
          id: profileId,
          fullName:
              devoteeMap['full_name']?.toString() ??
              p?['full_name']?.toString() ??
              'Devotee',
          email:
              p?['email']?.toString() ??
              devoteeMap['contact_email']?.toString() ??
              '',
          phoneNumber: p?['phone_number']?.toString() ?? '',
          profession: p?['profession']?.toString() ?? '',
          education: p?['education']?.toString() ?? '',
          address: p?['address']?.toString() ?? '',
          hideName: p?['hide_name_on_leaderboard'] == true,
          hidePhoto: p?['hide_photo_on_leaderboard'] == true,
          hideDikshaGuruSuffix:
              p?['hide_diksha_guru_suffix_on_leaderboard'] == true,
          // The canonical devotee ID is authoritative from the `devotees` row.
          canonicalDevoteeId: devoteeId,
          role: p?['role']?.toString() ?? 'counselee',
          preacherId: p?['preacher_id']?.toString(),
          preacherTitle:
              pr?['display_title']?.toString() ??
              (p?['preacher_id'] == null ? 'Unassigned' : 'Assigned Circle'),
          preacherSuffix: pr?['code_suffix']?.toString() ?? '',
          dateOfBirth: p?['date_of_birth']?.toString(),
          city: (() {
            final c = p?['city']?.toString().trim() ?? '';
            if (c.isNotEmpty) return c;
            final addr = p?['address']?.toString() ?? '';
            return addr.split(',').first.trim();
          })(),
          state: p?['state']?.toString() ?? '',
        );
      }).toList();

      return AdminStats(
        devotees: devoteesCount,
        preachers: preachersCount,
        devoteesList: dList,
        preachersList: pList,
      );
    } catch (_) {
      return const AdminStats(
        devotees: 0,
        preachers: 0,
        devoteesList: [],
        preachersList: [],
      );
    }
  }

  void _showCreateCounseleeDialog(List<PreacherItem> preachers) {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final otherProfessionCtrl = TextEditingController();
    final otherEducationCtrl = TextEditingController();
    final customCityCtrl = TextEditingController();
    String? selectedPreacherId = preachers.isNotEmpty
        ? preachers.first.id
        : null;
    String? selectedProfession;
    String? selectedEducation;
    String? selectedState;
    String? selectedCity;
    var isSaving = false;
    final messenger = ScaffoldMessenger.of(context);

    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final cities = selectedState == null
                ? const <String>[]
                : (kIndiaStatesAndCities[selectedState] ?? const <String>[]);
            return AlertDialog(
              title: const Text('Register New Counselee'),
              content: SizedBox(
                width: 520,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          controller: nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          validator: (v) => v == null || v.trim().length < 2
                              ? 'Enter the full / initiated name'
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Full / Initiated Name *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          validator: (v) =>
                              RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                  .hasMatch(v?.trim() ?? '')
                              ? null
                              : 'Enter a valid login email',
                          decoration: const InputDecoration(
                            labelText: 'Login Email *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          maxLength: 10,
                          validator: (v) =>
                              RegExp(r'^[6-9]\d{9}$').hasMatch(v?.trim() ?? '')
                              ? null
                              : 'Enter a valid 10-digit mobile number',
                          decoration: const InputDecoration(
                            labelText: 'WhatsApp Mobile Number *',
                            border: OutlineInputBorder(),
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-add-preacher'),
                          initialValue: selectedPreacherId,
                          items: preachers.map((p) => p.id).toList(),
                          label: 'Preacher Circle',
                          labelBuilder: (id) {
                            final p = preachers.firstWhere(
                              (item) => item.id == id,
                            );
                            return '${p.displayTitle} (${p.codeSuffix})';
                          },
                          onChanged: (v) =>
                              setDialogState(() => selectedPreacherId = v),
                          validator: (v) =>
                              v == null ? 'Assign a preacher circle' : null,
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-add-profession'),
                          initialValue: selectedProfession,
                          items: kProfessionOptions,
                          label: 'Profession / Occupation',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedProfession = v),
                          validator: (v) =>
                              v == null ? 'Select profession' : null,
                        ),
                        if (selectedProfession == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherProfessionCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify profession'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Profession *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-add-education'),
                          initialValue: selectedEducation,
                          items: kEducationOptions,
                          label: 'Qualification',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedEducation = v),
                          validator: (v) =>
                              v == null ? 'Select qualification' : null,
                        ),
                        if (selectedEducation == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherEducationCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify qualification'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Qualification *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-add-state'),
                          initialValue: selectedState,
                          items: kIndiaStatesAndCities.keys.toList(),
                          label: 'State / Union Territory',
                          labelBuilder: (v) => v,
                          onChanged: (v) => setDialogState(() {
                            selectedState = v;
                            selectedCity = null;
                            customCityCtrl.clear();
                          }),
                          validator: (v) =>
                              v == null ? 'Select state / UT' : null,
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: ValueKey(
                            'admin-add-city-${selectedState ?? 'none'}',
                          ),
                          initialValue: selectedCity,
                          items: cities,
                          label: 'City / Town / Village',
                          labelBuilder: (v) => v,
                          onChanged: (v) => setDialogState(() {
                            selectedCity = v;
                            if (v != 'Other') customCityCtrl.clear();
                          }),
                          validator: (v) =>
                              v == null ? 'Select city / town / village' : null,
                        ),
                        if (selectedCity == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: customCityCtrl,
                            textCapitalization: TextCapitalization.words,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter city / town / village'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Enter City / Town / Village *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        const Text(
                          'The counselee will complete Date of Birth and confirm these details during mandatory first sign-in onboarding.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          final city = selectedCity == 'Other'
                              ? customCityCtrl.text.trim()
                              : (selectedCity ?? '');
                          final profession = selectedProfession == 'Other'
                              ? otherProfessionCtrl.text.trim()
                              : (selectedProfession ?? '');
                          final education = selectedEducation == 'Other'
                              ? otherEducationCtrl.text.trim()
                              : (selectedEducation ?? '');
                          if (city.isEmpty ||
                              selectedState == null ||
                              selectedPreacherId == null)
                            return;
                          setDialogState(() => isSaving = true);
                          try {
                            if (selectedCity == 'Other') {
                              await publishOtherCatalogueValue(
                                'city',
                                city,
                                scopeKey: selectedState,
                              );
                            }
                            if (selectedProfession == 'Other') {
                              await publishOtherCatalogueValue(
                                'profession',
                                profession,
                              );
                            }
                            if (selectedEducation == 'Other') {
                              await publishOtherCatalogueValue(
                                'education',
                                education,
                              );
                            }
                            await supabase.functions.invoke(
                              'create-counselee',
                              body: {
                                'full_name': nameCtrl.text.trim(),
                                'email': emailCtrl.text.trim().toLowerCase(),
                                'phone_number': phoneCtrl.text.trim(),
                                'preacher_id': selectedPreacherId,
                                'profession': profession,
                                'education': education,
                                'address': '$city, $selectedState',
                                'city': city,
                                'state': selectedState,
                              },
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Counselee invitation/profile created. Date of Birth is required at first sign-in.',
                                  ),
                                ),
                              );
                              _refresh();
                            }
                          } catch (error) {
                            if (ctx.mounted)
                              setDialogState(() => isSaving = false);
                            if (mounted)
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not create counselee: $error',
                                  ),
                                ),
                              );
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Create Counselee'),
                ),
              ],
            );
          },
        ),
      ).whenComplete(() {
        nameCtrl.dispose();
        emailCtrl.dispose();
        phoneCtrl.dispose();
        otherProfessionCtrl.dispose();
        otherEducationCtrl.dispose();
        customCityCtrl.dispose();
      }),
    );
  }

  void _showAddOrEditPreacherDialog([PreacherItem? existing]) {
    final titleCtrl = TextEditingController(text: existing?.displayTitle ?? '');
    final suffixCtrl = TextEditingController(text: existing?.codeSuffix ?? '');
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            existing != null ? 'Edit Preacher Circle' : 'Add Preacher Circle',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Display Name (e.g. Dayalu Gaura Das)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: suffixCtrl,
                decoration: const InputDecoration(
                  labelText: 'Code Suffix (e.g. DGD)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.tulsiGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final title = titleCtrl.text.trim();
                final suffix = suffixCtrl.text.trim();
                if (title.isNotEmpty && suffix.isNotEmpty) {
                  if (existing != null) {
                    await supabase
                        .from('preachers')
                        .update({'display_title': title, 'code_suffix': suffix})
                        .eq('id', existing.id);
                  } else {
                    await supabase.from('preachers').insert({
                      'display_title': title,
                      'code_suffix': suffix,
                      'is_active': true,
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  _refresh();
                }
              },
              child: Text(existing != null ? 'Save Changes' : 'Add Circle'),
            ),
          ],
        ),
      ).whenComplete(() {
        titleCtrl.dispose();
        suffixCtrl.dispose();
      }),
    );
  }

  void _showEditDevoteeDialog(
    DevoteeProfileItem devotee,
    List<PreacherItem> preachers,
  ) {
    final formKey = GlobalKey<FormState>();
    final cityFieldKey = GlobalKey<FormFieldState<String>>();
    final nameCtrl = TextEditingController(text: devotee.fullName);
    final phoneCtrl = TextEditingController(text: devotee.phoneNumber);
    final otherProfessionCtrl = TextEditingController();
    final otherEducationCtrl = TextEditingController();
    final customCityCtrl = TextEditingController();
    String selectedRole = devotee.role;
    String? selectedPreacher = devotee.preacherId;
    String? selectedState = kIndiaStatesAndCities.containsKey(devotee.state)
        ? devotee.state
        : null;
    String? selectedCity;
    String? selectedProfession;
    String? selectedEducation;
    DateTime? selectedDob = devotee.dateOfBirth == null
        ? null
        : DateTime.tryParse(devotee.dateOfBirth!);
    var isSaving = false;

    final profession = devotee.profession.trim();
    if (kProfessionOptions.contains(profession)) {
      selectedProfession = profession;
    } else if (profession.isNotEmpty) {
      selectedProfession = 'Other';
      otherProfessionCtrl.text = profession;
    }
    final rawEducation = devotee.education.trim();
    final education = rawEducation == 'Undergraduate'
        ? 'Currently pursuing Graduation'
        : rawEducation;
    if (kEducationOptions.contains(education)) {
      selectedEducation = education;
    } else if (education.isNotEmpty) {
      selectedEducation = 'Other';
      otherEducationCtrl.text = education;
    }
    final cityValue = devotee.city.trim();
    if (cityValue.isNotEmpty) {
      final choices = selectedState == null
          ? const <String>[]
          : (kIndiaStatesAndCities[selectedState] ?? const <String>[]);
      if (choices.contains(cityValue)) {
        selectedCity = cityValue;
      } else {
        selectedCity = 'Other';
        customCityCtrl.text = cityValue.split(',').first.trim();
      }
    }
    if (selectedPreacher == null &&
        preachers.isNotEmpty &&
        selectedRole == 'counselee') {
      selectedPreacher = preachers.first.id;
    }

    final messenger = ScaffoldMessenger.of(context);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final cities = selectedState == null
                ? const <String>[]
                : (kIndiaStatesAndCities[selectedState] ?? const <String>[]);
            final cityValueForDropdown = cities.contains(selectedCity)
                ? selectedCity
                : null;
            final needsPreacher = selectedRole == 'counselee';
            return AlertDialog(
              title: Text('Edit Devotee: ${devotee.fullName}'),
              content: SizedBox(
                width: 520,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            UserAvatar(
                              userId: devotee.id,
                              name: devotee.fullName,
                              size: 48,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                devotee.email,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ProfilePrivacyControls(
                          targetUserId: devotee.id,
                          hideName: devotee.hideName,
                          hidePhoto: devotee.hidePhoto,
                          hideDikshaGuruSuffix: devotee.hideDikshaGuruSuffix,
                          heading: 'Leaderboard privacy settings',
                          onSaved: _refresh,
                        ),
                        const Divider(height: 20),
                        TextFormField(
                          controller: nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          validator: (v) => v == null || v.trim().length < 2
                              ? 'Enter full name'
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Full / Initiated Name *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          maxLength: 10,
                          validator: (v) =>
                              RegExp(r'^[6-9]\d{9}$').hasMatch(v?.trim() ?? '')
                              ? null
                              : 'Enter a valid 10-digit mobile number',
                          decoration: const InputDecoration(
                            labelText: 'WhatsApp Mobile Number *',
                            border: OutlineInputBorder(),
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: ValueKey('admin-edit-role-$selectedRole'),
                          initialValue: selectedRole,
                          items: const [
                            'counselee',
                            'preacher',
                            'admin',
                            'super_admin',
                          ],
                          label: 'Role',
                          labelBuilder: (v) => switch (v) {
                            'counselee' => 'Counselee',
                            'preacher' => 'Preacher',
                            'admin' => 'Admin',
                            _ => 'Super Admin',
                          },
                          onChanged: (v) => setDialogState(() {
                            selectedRole = v ?? selectedRole;
                            if (selectedRole != 'counselee')
                              selectedPreacher = null;
                          }),
                          validator: (v) => v == null ? 'Select role' : null,
                        ),
                        const SizedBox(height: 10),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: selectedDob ?? DateTime(2000, 1, 1),
                              firstDate: DateTime(1940),
                              lastDate: DateTime.now(),
                            );
                            if (picked != null)
                              setDialogState(() => selectedDob = picked);
                          },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Date of Birth *',
                              border: const OutlineInputBorder(),
                              errorText: selectedDob == null
                                  ? 'Required'
                                  : null,
                            ),
                            child: Text(
                              selectedDob == null
                                  ? 'Select date'
                                  : DateFormat('dd MMM yyyy')
                                        .format(selectedDob!),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-edit-profession'),
                          initialValue: selectedProfession,
                          items: kProfessionOptions,
                          label: 'Profession / Occupation',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedProfession = v),
                          validator: (v) =>
                              v == null ? 'Select profession' : null,
                        ),
                        if (selectedProfession == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherProfessionCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify profession'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Profession *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-edit-education'),
                          initialValue: selectedEducation,
                          items: kEducationOptions,
                          label: 'Qualification',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedEducation = v),
                          validator: (v) =>
                              v == null ? 'Select qualification' : null,
                        ),
                        if (selectedEducation == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherEducationCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify qualification'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Qualification *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('admin-edit-state'),
                          initialValue: selectedState,
                          items: kIndiaStatesAndCities.keys.toList(),
                          label: 'State / Union Territory',
                          labelBuilder: (v) =>
                              v == 'Delhi NCR' ? 'Delhi (legacy)' : v,
                          onChanged: (v) {
                            setDialogState(() {
                              selectedState = v;
                              selectedCity = null;
                              customCityCtrl.clear();
                            });
                            cityFieldKey.currentState?.didChange(null);
                          },
                          validator: (v) =>
                              v == null ? 'Select state / UT' : null,
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: cityFieldKey,
                          initialValue: cityValueForDropdown,
                          items: cities,
                          label: 'City / Town / Village',
                          labelBuilder: (v) => v,
                          onChanged: (v) => setDialogState(() {
                            selectedCity = v;
                            if (v != 'Other') customCityCtrl.clear();
                          }),
                          validator: (v) => v == null ? 'Select city' : null,
                        ),
                        if (selectedCity == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: customCityCtrl,
                            textCapitalization: TextCapitalization.words,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter city / town / village'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Enter City / Town / Village *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        if (needsPreacher) ...[
                          const SizedBox(height: 10),
                          SearchableSelectFormField<String>(
                            key: const ValueKey('admin-edit-preacher'),
                            initialValue: selectedPreacher,
                            items: preachers.map((p) => p.id).toList(),
                            label: 'Assigned Preacher Circle',
                            labelBuilder: (id) {
                              final p = preachers.firstWhere(
                                (item) => item.id == id,
                              );
                              return '${p.displayTitle} (${p.codeSuffix})';
                            },
                            onChanged: (v) =>
                                setDialogState(() => selectedPreacher = v),
                            validator: (v) => needsPreacher && v == null
                                ? 'Choose preacher circle'
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          if (selectedDob == null) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text('Select date of birth.'),
                              ),
                            );
                            return;
                          }
                          final city = selectedCity == 'Other'
                              ? customCityCtrl.text.trim()
                              : (selectedCity ?? '');
                          final professionValue = selectedProfession == 'Other'
                              ? otherProfessionCtrl.text.trim()
                              : (selectedProfession ?? '');
                          final educationValue = selectedEducation == 'Other'
                              ? otherEducationCtrl.text.trim()
                              : (selectedEducation ?? '');
                          if (city.isEmpty ||
                              selectedState == null ||
                              professionValue.isEmpty ||
                              educationValue.isEmpty ||
                              (needsPreacher && selectedPreacher == null))
                            return;
                          setDialogState(() => isSaving = true);
                          try {
                            if (selectedCity == 'Other') {
                              await publishOtherCatalogueValue(
                                'city',
                                city,
                                scopeKey: selectedState,
                              );
                            }
                            if (selectedProfession == 'Other') {
                              await publishOtherCatalogueValue(
                                'profession',
                                professionValue,
                              );
                            }
                            if (selectedEducation == 'Other') {
                              await publishOtherCatalogueValue(
                                'education',
                                educationValue,
                              );
                            }
                            await supabase.rpc(
                              'my_sadhna_admin_update_profile',
                              params: {
                                'p_target_user_id': devotee.id,
                                'p_full_name': nameCtrl.text.trim(),
                                'p_phone_number': phoneCtrl.text.trim(),
                                'p_profession': professionValue,
                                'p_education': educationValue,
                                'p_date_of_birth': DateFormat('yyyy-MM-dd')
                                    .format(selectedDob!),
                                'p_city': city,
                                'p_state': selectedState,
                                'p_address': '$city, $selectedState',
                                'p_role': selectedRole,
                                'p_preacher_id': needsPreacher
                                    ? selectedPreacher
                                    : null,
                              },
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text('Devotee details updated.'),
                                ),
                              );
                              _refresh();
                            }
                          } catch (error) {
                            if (ctx.mounted)
                              setDialogState(() => isSaving = false);
                            if (mounted)
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not update devotee: $error',
                                  ),
                                ),
                              );
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save Details'),
                ),
              ],
            );
          },
        ),
      ).whenComplete(() {
        nameCtrl.dispose();
        phoneCtrl.dispose();
        otherProfessionCtrl.dispose();
        otherEducationCtrl.dispose();
        customCityCtrl.dispose();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Super Admin Console'),
        actions: [
          ..._buildCommonAppBarActions(context, widget.userRole),
          IconButton(
            tooltip: 'Diksha Guru management',
            icon: const Icon(Icons.school_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DikshaGuruAdminScreen(client: supabase),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Achievement Studio',
            icon: const Icon(Icons.emoji_events_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AchievementStudioScreen(client: supabase),
                ),
              );
            },
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.saffronDark,
          labelColor: AppColors.saffronDark,
          tabs: const [
            Tab(icon: Icon(Icons.people), text: 'Devotees'),
            Tab(icon: Icon(Icons.temple_hindu), text: 'Preachers & Circles'),
          ],
        ),
      ),
      body: FutureBuilder<AdminStats>(
        future: _adminFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting)
            return const Center(child: CircularProgressIndicator());
          final stats =
              snapshot.data ??
              const AdminStats(
                devotees: 0,
                preachers: 0,
                devoteesList: [],
                preachersList: [],
              );

          final allAdminCities =
              stats.devoteesList
                  .map((e) => e.city)
                  .where((c) => c.isNotEmpty)
                  .toSet()
                  .toList()
                ..sort();

          final filteredDevotees = stats.devoteesList.where((d) {
            if (_selectedCityFilter != 'all' &&
                d.city.toLowerCase() != _selectedCityFilter.toLowerCase())
              return false;
            if (_searchFilter.isEmpty) return true;
            final query = _searchFilter.toLowerCase();
            return d.fullName.toLowerCase().contains(query) ||
                d.email.toLowerCase().contains(query) ||
                d.phoneNumber.contains(query) ||
                d.city.toLowerCase().contains(query);
          }).toList();

          return TabBarView(
            controller: _tabController,
            children: [
              ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Total Devotees',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textMuted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                stats.devotees.toString(),
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.saffronDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.saffronDark,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          icon: const Icon(Icons.person_add, size: 18),
                          label: const Text(
                            'Add Counselee',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: () =>
                              _showCreateCounseleeDialog(stats.preachersList),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (allAdminCities.isNotEmpty) ...[
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on,
                          color: AppColors.saffronDark,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Filter by City:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SearchableChoice<String>(
                            title: 'Filter by city',
                            icon: Icons.location_city_outlined,
                            showTitleLabel: false,
                            selectedValue: _selectedCityFilter,
                            items: ['all', ...allAdminCities],
                            labelBuilder: (value) =>
                                value == 'all' ? 'All Cities' : value,
                            onChanged: (value) =>
                                setState(() => _selectedCityFilter = value),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    decoration: InputDecoration(
                      hintText:
                          'Search devotees by name, email, phone, city...',
                      prefixIcon: const Icon(
                        Icons.search,
                        color: AppColors.saffronDark,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onChanged: (val) =>
                        setState(() => _searchFilter = val.trim()),
                  ),
                  const SizedBox(height: 14),
                  ...filteredDevotees.map(
                    (d) => Card(
                      child: ListTile(
                        leading: UserAvatar(
                          userId: d.id,
                          name: d.fullName,
                          size: 42,
                        ),
                        title: Text(
                          d.fullName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'Email: ' +
                              d.email +
                              '\nRole: ' +
                              d.role +
                              ' • Circle: ' +
                              (d.preacherSuffix.isNotEmpty
                                  ? d.preacherSuffix
                                  : d.preacherTitle) +
                              (d.city.isNotEmpty ? ' • City: ' + d.city : '') +
                              (d.needsProfileCompletion
                                  ? '\n⚠ Profile incomplete — waiting for first sign-in details'
                                  : ''),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.edit_note_rounded,
                                color: AppColors.saffronDark,
                                size: 26,
                              ),
                              tooltip: 'Edit Devotee Details',
                              onPressed: () => _showEditDevoteeDialog(
                                d,
                                stats.preachersList,
                              ),
                            ),
                            if (widget.userRole == 'super_admin')
                              IconButton(
                                icon: const Icon(
                                  Icons.auto_delete_outlined,
                                  color: AppColors.sacredRed,
                                  size: 22,
                                ),
                                tooltip: 'Manage / Reset Sadhana',
                                onPressed: () =>
                                    _showAdminSadhanaManagementModal(d),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.tulsiGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Add Preacher / Counselor Circle'),
                    onPressed: () => _showAddOrEditPreacherDialog(),
                  ),
                  const SizedBox(height: 16),
                  ...stats.preachersList.map(
                    (p) => Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: p.isActive
                              ? AppColors.tulsiGreen
                              : Colors.grey,
                          foregroundColor: Colors.white,
                          child: Text(p.codeSuffix),
                        ),
                        title: Text(
                          p.displayTitle,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'Status: ' + (p.isActive ? "Active" : "Inactive"),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, size: 20),
                              onPressed: () => _showAddOrEditPreacherDialog(p),
                            ),
                            Switch(
                              value: p.isActive,
                              onChanged: (val) async {
                                await supabase
                                    .from('preachers')
                                    .update({'is_active': val})
                                    .eq('id', p.id);
                                _refresh();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class PreacherConsoleScreen extends StatefulWidget {
  final String userRole;
  final String? preacherCircleId;
  const PreacherConsoleScreen({
    super.key,
    required this.userRole,
    this.preacherCircleId,
  });

  @override
  State<PreacherConsoleScreen> createState() => _PreacherConsoleScreenState();
}

class _PreacherConsoleScreenState extends State<PreacherConsoleScreen> {
  List<double> _circleDailyScores = List<double>.filled(7, 0);
  String? _myCircleId;
  String? _loadError;

  void _showPreacherAddCounseleeDialog() {
    final formKey = GlobalKey<FormState>();
    // This key lets the city field reset its FormFieldState when the state changes.
    final cityFieldKey = GlobalKey<FormFieldState<String>>();
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final otherProfessionCtrl = TextEditingController();
    final otherEducationCtrl = TextEditingController();
    final customCityCtrl = TextEditingController();
    String? selectedProfession;
    String? selectedEducation;
    String? selectedState;
    String? selectedCity;
    var isSaving = false;
    final messenger = ScaffoldMessenger.of(context);

    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final cities = selectedState == null
                ? const <String>[]
                : (kIndiaStatesAndCities[selectedState] ?? const <String>[]);
            return AlertDialog(
              title: const Text('Add Counselee to My Circle'),
              content: SizedBox(
                width: 520,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          controller: nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          validator: (v) => v == null || v.trim().length < 2
                              ? 'Enter full name'
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Full / Initiated Name *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          validator: (v) =>
                              RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                  .hasMatch(v?.trim() ?? '')
                              ? null
                              : 'Enter a valid login email',
                          decoration: const InputDecoration(
                            labelText: 'Login Email *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          maxLength: 10,
                          validator: (v) =>
                              RegExp(r'^[6-9]\d{9}$').hasMatch(v?.trim() ?? '')
                              ? null
                              : 'Enter a valid 10-digit mobile number',
                          decoration: const InputDecoration(
                            labelText: 'WhatsApp Mobile Number *',
                            border: OutlineInputBorder(),
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('preacher-add-profession'),
                          initialValue: selectedProfession,
                          items: kProfessionOptions,
                          label: 'Profession / Occupation',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedProfession = v),
                          validator: (v) =>
                              v == null ? 'Select profession' : null,
                        ),
                        if (selectedProfession == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherProfessionCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify profession'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Profession *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('preacher-add-education'),
                          initialValue: selectedEducation,
                          items: kEducationOptions,
                          label: 'Qualification',
                          labelBuilder: (v) => v,
                          onChanged: (v) =>
                              setDialogState(() => selectedEducation = v),
                          validator: (v) =>
                              v == null ? 'Select qualification' : null,
                        ),
                        if (selectedEducation == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: otherEducationCtrl,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Specify qualification'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Specify Qualification *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: const ValueKey('preacher-add-state'),
                          initialValue: selectedState,
                          items: kIndiaStatesAndCities.keys.toList(),
                          label: 'State / Union Territory',
                          labelBuilder: (v) => v,
                          onChanged: (v) {
                            setDialogState(() {
                              selectedState = v;
                              selectedCity = null;
                              customCityCtrl.clear();
                            });
                            cityFieldKey.currentState?.didChange(null);
                          },
                          validator: (v) =>
                              v == null ? 'Select state / UT' : null,
                        ),
                        const SizedBox(height: 10),
                        SearchableSelectFormField<String>(
                          key: cityFieldKey,
                          initialValue: selectedCity,
                          items: cities,
                          label: 'City / Town / Village',
                          labelBuilder: (v) => v,
                          onChanged: (v) => setDialogState(() {
                            selectedCity = v;
                            if (v != 'Other') customCityCtrl.clear();
                          }),
                          validator: (v) =>
                              v == null ? 'Select city / town / village' : null,
                        ),
                        if (selectedCity == 'Other') ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: customCityCtrl,
                            textCapitalization: TextCapitalization.words,
                            validator: (v) => v == null || v.trim().isEmpty
                                ? 'Enter city / town / village'
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Enter City / Town / Village *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        const Text(
                          'Date of Birth is completed by the counselee during mandatory first sign-in onboarding.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          final city = selectedCity == 'Other'
                              ? customCityCtrl.text.trim()
                              : (selectedCity ?? '');
                          final profession = selectedProfession == 'Other'
                              ? otherProfessionCtrl.text.trim()
                              : (selectedProfession ?? '');
                          final education = selectedEducation == 'Other'
                              ? otherEducationCtrl.text.trim()
                              : (selectedEducation ?? '');
                          final preacherId = _myCircleId;
                          if (city.isEmpty ||
                              selectedState == null ||
                              preacherId == null ||
                              preacherId.isEmpty) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Your preacher circle is not linked. Refresh or ask Super Admin to assign your circle.',
                                ),
                              ),
                            );
                            return;
                          }
                          setDialogState(() => isSaving = true);
                          try {
                            if (selectedCity == 'Other') {
                              await publishOtherCatalogueValue(
                                'city',
                                city,
                                scopeKey: selectedState,
                              );
                            }
                            if (selectedProfession == 'Other') {
                              await publishOtherCatalogueValue(
                                'profession',
                                profession,
                              );
                            }
                            if (selectedEducation == 'Other') {
                              await publishOtherCatalogueValue(
                                'education',
                                education,
                              );
                            }
                            await supabase.functions.invoke(
                              'create-counselee',
                              body: {
                                'full_name': nameCtrl.text.trim(),
                                'email': emailCtrl.text.trim().toLowerCase(),
                                'phone_number': phoneCtrl.text.trim(),
                                'preacher_id': preacherId,
                                'profession': profession,
                                'education': education,
                                'address': '$city, $selectedState',
                                'city': city,
                                'state': selectedState,
                              },
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Counselee added. Date of Birth will be required at first sign-in.',
                                  ),
                                ),
                              );
                              _fetchCounselees();
                            }
                          } catch (error) {
                            if (ctx.mounted)
                              setDialogState(() => isSaving = false);
                            if (mounted)
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not add counselee: $error',
                                  ),
                                ),
                              );
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add to Circle'),
                ),
              ],
            );
          },
        ),
      ).whenComplete(() {
        nameCtrl.dispose();
        emailCtrl.dispose();
        phoneCtrl.dispose();
        otherProfessionCtrl.dispose();
        otherEducationCtrl.dispose();
        customCityCtrl.dispose();
      }),
    );
  }

  Future<void> _openDevoteeWeeklyReport(DevoteeProfileItem devotee) async {
    try {
      final fromDate = DateFormat('yyyy-MM-dd')
          .format(DateTime.now().subtract(const Duration(days: 6)));
      final response = await supabase
          .from('sadhana_entries')
          .select(
            'id, entry_date, wake_up_time, bed_time, wake_up_time_recorded, bed_time_recorded, wake_up_sp, bed_time_sp, chanting_rounds, sp_book_reading_minutes, sp_lecture_hearing_minutes, other_hearing_minutes, shlokas_memorized, calculated_score, is_streak_freeze',
          )
          .eq('user_id', devotee.id)
          .gte('entry_date', fromDate)
          .order('entry_date', ascending: true);
      final entries = (response as List<dynamic>? ?? [])
          .map(
            (row) =>
                DailyLogData.fromMap(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
      final currentUser = supabase.auth.currentUser;
      String preacherName = 'My Sadhna Preacher';
      if (currentUser != null) {
        final preacherProfile = await supabase
            .from('profiles')
            .select('full_name')
            .eq('id', currentUser.id)
            .maybeSingle();
        preacherName =
            preacherProfile?['full_name']?.toString() ?? preacherName;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WeeklyStatsReportScreen(
            userName: devotee.fullName,
            subtitle:
                'Preacher circle • ${devotee.city.isEmpty ? 'Location not set' : devotee.city}',
            preacherName: preacherName,
            entries: entries,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load weekly report: $error')),
        );
      }
    }
  }

  void _showDevoteeDetailsModal(DevoteeProfileItem devotee) async {
    var canManagePrivacy = false;
    final canonicalDevoteeId = devotee.canonicalDevoteeId;
    if (canonicalDevoteeId != null && canonicalDevoteeId.isNotEmpty) {
      try {
        final isAdmin = await supabase.rpc('my_sadhna_is_admin');
        if (isAdmin == true) {
          canManagePrivacy = true;
        } else {
          final permissionResult = await supabase.rpc(
            'my_sadhna_can_manage_devotee',
            params: {'p_target_devotee_id': canonicalDevoteeId},
          );
          canManagePrivacy = permissionResult == true;
        }
      } catch (error) {
        debugPrint('Counselee privacy permission check failed: $error');
      }
    }
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.7,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  UserAvatar(
                    userId: devotee.id,
                    name: devotee.fullName,
                    size: 54,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          devotee.fullName,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textDark,
                          ),
                        ),
                        Text(
                          devotee.email,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    label: Text(
                      '${devotee.last7Sp.toStringAsFixed(1)} SP • 7 days',
                    ),
                  ),
                  Chip(label: Text('${devotee.last7Rounds} rounds')),
                  Chip(label: Text('${devotee.last7Days}/7 days offered')),
                ],
              ),
              if (canManagePrivacy) ...[
                ProfilePrivacyControls(
                  targetUserId: devotee.id,
                  hideName: devotee.hideName,
                  hidePhoto: devotee.hidePhoto,
                  hideDikshaGuruSuffix: devotee.hideDikshaGuruSuffix,
                  heading: 'Leaderboard privacy settings',
                  onSaved: () => unawaited(_fetchCounselees()),
                ),
                const Divider(height: 18),
              ],
              OutlinedButton.icon(
                onPressed: () => _openDevoteeWeeklyReport(devotee),
                icon: const Icon(Icons.bar_chart_rounded),
                label: const Text('View / Download / Share Weekly Stats'),
              ),
              const Divider(height: 18),
              Wrap(
                spacing: 8,
                children: [
                  Chip(
                    label: Text(
                      'Phone: ' +
                          (devotee.phoneNumber.isNotEmpty
                              ? devotee.phoneNumber
                              : 'Not set'),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'City: ' +
                          (devotee.city.isNotEmpty ? devotee.city : 'Not set'),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'Profession: ' +
                          (devotee.profession.isNotEmpty
                              ? devotee.profession
                              : 'Devotee'),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              const Text(
                'Recent Sadhana Offerings (Last 14 Days)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: FutureBuilder(
                  future: supabase
                      .from('sadhana_entries')
                      .select()
                      .eq('user_id', devotee.id)
                      .order('entry_date', ascending: false)
                      .limit(14),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final list = (snapshot.data as List<dynamic>?) ?? [];
                    if (list.isEmpty) {
                      return const Center(
                        child: Text(
                          'No sadhana logged yet.',
                          style: TextStyle(color: AppColors.textMuted),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final entry = list[idx];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            entry['entry_date'].toString(),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            'Rounds: ' +
                                entry['chanting_rounds'].toString() +
                                ' • Wake: ' +
                                entry['wake_up_time'].toString().substring(
                                  0,
                                  5,
                                ) +
                                ' • Reading: ' +
                                entry['sp_book_reading_minutes'].toString() +
                                'm',
                          ),
                          trailing: Text(
                            (entry['calculated_score'] ?? 0).toString() + ' SP',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.saffronDark,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<DevoteeProfileItem> _counselees = [];
  bool _isLoading = true;
  String _search = '';
  String _filter = 'all';
  String _selectedCityFilter = 'all';

  @override
  void initState() {
    super.initState();
    _fetchCounselees();
  }

  Future<void> _fetchCounselees() async {
    final user = supabase.auth.currentUser;
    if (user == null) {
      if (mounted)
        setState(() {
          _isLoading = false;
          _loadError = 'No signed-in user.';
        });
      return;
    }

    if (mounted)
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    try {
      // profiles.preacher_id references preachers.id (the circle), not auth.users.id.
      // Resolve the signed-in preacher's circle once and use it for every circle query.
      final ownProfile = await supabase
          .from('profiles')
          .select('role, preacher_id')
          .eq('id', user.id)
          .maybeSingle();
      var circleId = ownProfile?['preacher_id']?.toString().trim();
      if (circleId == null || circleId.isEmpty) {
        circleId = widget.preacherCircleId?.trim();
      }

      // Backward compatibility for installations where preachers.id was set to auth user id.
      if (circleId == null || circleId.isEmpty) {
        final legacy = await supabase
            .from('preachers')
            .select('id')
            .eq('id', user.id)
            .maybeSingle();
        circleId = legacy?['id']?.toString();
      }
      if (circleId == null || circleId.isEmpty) {
        throw StateError(
          'This preacher account is not linked to an active preacher circle. Ask Super Admin to assign the correct circle in your profile.',
        );
      }
      final circle = await supabase
          .from('preachers')
          .select('id')
          .eq('id', circleId)
          .maybeSingle();
      if (circle == null) {
        throw StateError(
          'Your saved preacher circle could not be found. The circle assignment needs to be checked by Super Admin.',
        );
      }
      _myCircleId = circleId;

      final expectedUserId = user.id;
      final res = await supabase
          .from('profiles')
          .select(
            'id, devotee_id, full_name, email, phone_number, profession, education, address, city, state, hide_name_on_leaderboard, hide_photo_on_leaderboard, hide_diksha_guru_suffix_on_leaderboard, role, preacher_id, date_of_birth',
          )
          .eq('preacher_id', circleId)
          .order('full_name', ascending: true);
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;

      final rawProfiles = (res as List<dynamic>?) ?? [];
      final userIds = rawProfiles
          .map((e) => (e as Map<String, dynamic>)['id'].toString())
          .toList();
      final logsByUser = <String, List<Map<String, dynamic>>>{};
      if (userIds.isNotEmpty) {
        final istToday = mySadhnaIstToday();
        final fromDate = mySadhnaIstDateString(
          istToday.subtract(const Duration(days: 6)),
        );
        final logs = await supabase
            .from('sadhana_entries')
            .select('user_id, entry_date, calculated_score, chanting_rounds')
            .inFilter('user_id', userIds)
            .gte('entry_date', fromDate)
            .order('entry_date', ascending: false);
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        final weekDates = List.generate(7, (index) {
          return mySadhnaIstDateString(
            istToday.subtract(Duration(days: 6 - index)),
          );
        });
        final circleTotals = <String, double>{
          for (final date in weekDates) date: 0,
        };
        for (final row in (logs as List<dynamic>? ?? [])) {
          final map = Map<String, dynamic>.from(row as Map);
          (logsByUser[map['user_id'].toString()] ??= []).add(map);
          final entryDate = map['entry_date']?.toString() ?? '';
          if (circleTotals.containsKey(entryDate)) {
            circleTotals[entryDate] =
                (circleTotals[entryDate] ?? 0) +
                ((map['calculated_score'] as num?)?.toDouble() ?? 0);
          }
        }
        _circleDailyScores = weekDates
            .map((date) => circleTotals[date] ?? 0)
            .toList();
      } else {
        _circleDailyScores = List<double>.filled(7, 0);
      }

      final list = rawProfiles.map((e) {
        final m = e as Map<String, dynamic>;
        final entries =
            logsByUser[m['id'].toString()] ?? <Map<String, dynamic>>[];
        final lastDate = entries.isNotEmpty
            ? entries.first['entry_date']?.toString()
            : null;
        final weekSP = entries.fold<double>(
          0,
          (sum, row) =>
              sum + ((row['calculated_score'] as num?)?.toDouble() ?? 0),
        );
        final weekRounds = entries.fold<int>(
          0,
          (sum, row) => sum + ((row['chanting_rounds'] as num?)?.toInt() ?? 0),
        );
        final uniqueDays = entries
            .map((row) => row['entry_date']?.toString())
            .whereType<String>()
            .toSet()
            .length;
        return DevoteeProfileItem(
          id: m['id']?.toString() ?? '',
          fullName: m['full_name']?.toString() ?? 'Devotee',
          email: m['email']?.toString() ?? '',
          phoneNumber: m['phone_number']?.toString() ?? '',
          profession: m['profession']?.toString() ?? '',
          education: m['education']?.toString() ?? '',
          address: m['address']?.toString() ?? '',
          hideName: m['hide_name_on_leaderboard'] == true,
          hidePhoto: m['hide_photo_on_leaderboard'] == true,
          hideDikshaGuruSuffix:
              m['hide_diksha_guru_suffix_on_leaderboard'] == true,
          canonicalDevoteeId: m['devotee_id']?.toString(),
          role: m['role']?.toString() ?? 'counselee',
          preacherId: m['preacher_id']?.toString(),
          preacherTitle: 'My Circle',
          latestEntryDate: lastDate,
          dateOfBirth: m['date_of_birth']?.toString(),
          city: (m['city'] ?? m['address'])?.toString() ?? '',
          state: m['state']?.toString() ?? '',
          last7Sp: weekSP,
          last7Rounds: weekRounds,
          last7Days: uniqueDays,
        );
      }).toList();

      if (!mounted) return;
      setState(() {
        _counselees = list;
        _isLoading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = error.toString();
        _counselees = [];
        _circleDailyScores = List<double>.filled(7, 0);
      });
    }
  }

  bool _isNeedsAttention(DevoteeProfileItem c) {
    if (c.latestEntryDate == null) return true;
    final last = mySadhnaParseCalendarDateUtc(c.latestEntryDate);
    if (last == null) return true;
    final istToday = mySadhnaIstToday();
    final todayUtc = DateTime.utc(istToday.year, istToday.month, istToday.day);
    final diff = todayUtc.difference(last).inDays;
    return diff >= 3;
  }

  bool _isOfferedToday(DevoteeProfileItem c) {
    if (c.latestEntryDate == null) return false;
    return c.latestEntryDate == mySadhnaIstDateString();
  }

  @override
  Widget build(BuildContext context) {
    final attentionCount = _counselees
        .where((c) => _isNeedsAttention(c))
        .length;
    final allCities =
        _counselees
            .map((e) => e.city)
            .where((c) => c.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final filtered = _counselees.where((c) {
      if (_filter == 'needs_attention' && !_isNeedsAttention(c)) return false;
      if (_filter == 'offered_today' && !_isOfferedToday(c)) return false;
      if (_selectedCityFilter != 'all' &&
          c.city.toLowerCase() != _selectedCityFilter.toLowerCase())
        return false;

      if (_search.isEmpty) return true;
      final q = _search.toLowerCase();
      return c.fullName.toLowerCase().contains(q) ||
          c.email.toLowerCase().contains(q) ||
          c.phoneNumber.contains(q) ||
          c.city.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Preacher Console'),
        actions: [
          ..._buildCommonAppBarActions(context, widget.userRole),
          IconButton(
            tooltip: 'Preacher reports',
            icon: const Icon(Icons.assessment_outlined),
            onPressed: _myCircleId == null
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PreacherReportsScreen(
                          client: supabase,
                          preacherCircleId: _myCircleId!,
                        ),
                      ),
                    );
                  },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchCounselees,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'My Counselees (' + _counselees.length.toString() + ')',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.saffronDark,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.person_add, size: 16),
                      label: const Text('Add Counselee'),
                      onPressed: _myCircleId == null
                          ? null
                          : () => _showPreacherAddCounseleeDialog(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_loadError != null) ...[
                  Card(
                    color: const Color(0xFFFFF1E5),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Preacher circle could not be loaded',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppColors.sacredRed,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _loadError!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textMuted,
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: _fetchCounselees,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Card(
                  elevation: 0,
                  color: const Color(0xFFFFF4EA),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Circle Overview • Last 7 Days',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _CircleMetric(
                              label: 'Counselees',
                              value: _counselees.length.toString(),
                            ),
                            _CircleMetric(
                              label: 'Offered Today',
                              value: _counselees
                                  .where(_isOfferedToday)
                                  .length
                                  .toString(),
                            ),
                            _CircleMetric(
                              label: 'Active This Week',
                              value: _counselees
                                  .where((c) => c.last7Days > 0)
                                  .length
                                  .toString(),
                            ),
                            _CircleMetric(
                              label: 'Circle SP',
                              value: _counselees
                                  .fold<double>(0, (sum, c) => sum + c.last7Sp)
                                  .toStringAsFixed(1),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                CircleSadhanaTrendCard(dailyScores: _circleDailyScores),
                const SizedBox(height: 14),
                if (allCities.isNotEmpty) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on,
                        color: AppColors.saffronDark,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Filter by City:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SearchableChoice<String>(
                          title: 'Filter by city',
                          icon: Icons.location_city_outlined,
                          showTitleLabel: false,
                          selectedValue: _selectedCityFilter,
                          items: ['all', ...allCities],
                          labelBuilder: (value) =>
                              value == 'all' ? 'All Cities' : value,
                          onChanged: (value) =>
                              setState(() => _selectedCityFilter = value),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search counselees by name, phone, city...',
                    prefixIcon: const Icon(
                      Icons.search,
                      color: AppColors.saffronDark,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onChanged: (val) => setState(() => _search = val.trim()),
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChoiceChip(
                        label: Text(
                          'All (' + _counselees.length.toString() + ')',
                        ),
                        selected: _filter == 'all',
                        selectedColor: AppColors.saffronPrimary,
                        labelStyle: TextStyle(
                          color: _filter == 'all'
                              ? Colors.white
                              : AppColors.textDark,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (_) => setState(() => _filter = 'all'),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('⚠️ Needs Attention'),
                            if (attentionCount > 0) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.sacredRed,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  attentionCount.toString(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        selected: _filter == 'needs_attention',
                        selectedColor: AppColors.sacredRed,
                        labelStyle: TextStyle(
                          color: _filter == 'needs_attention'
                              ? Colors.white
                              : AppColors.textDark,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (_) =>
                            setState(() => _filter = 'needs_attention'),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('✅ Offered Today'),
                        selected: _filter == 'offered_today',
                        selectedColor: AppColors.tulsiGreen,
                        labelStyle: TextStyle(
                          color: _filter == 'offered_today'
                              ? Colors.white
                              : AppColors.textDark,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (_) =>
                            setState(() => _filter = 'offered_today'),
                      ),
                      const SizedBox(width: 16),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(28),
                    alignment: Alignment.center,
                    child: Text(
                      _filter == 'needs_attention'
                          ? '🎉 No counselees are currently inactive!'
                          : 'No counselees found matching your criteria.',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else
                  ...filtered.map((c) {
                    final needsAttention = _isNeedsAttention(c);
                    final offeredToday = _isOfferedToday(c);

                    return Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: needsAttention
                              ? AppColors.sacredRed.withValues(alpha: 0.5)
                              : (offeredToday
                                    ? AppColors.tulsiGreen.withValues(
                                        alpha: 0.4,
                                      )
                                    : AppColors.borderSubtle),
                          width: needsAttention ? 1.5 : 1.0,
                        ),
                      ),
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        onTap: () => _showDevoteeDetailsModal(c),
                        leading: UserAvatar(
                          userId: c.id,
                          name: c.fullName,
                          size: 46,
                        ),
                        title: Text(
                          c.fullName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'Phone: ${c.phoneNumber.isNotEmpty ? c.phoneNumber : "None"}\n7-day: ${c.last7Sp.toStringAsFixed(1)} SP • ${c.last7Rounds} rounds • ${c.last7Days} days'
                          '${c.needsProfileCompletion ? '\n⚠ Profile incomplete — awaiting devotee details' : ''}',
                          style: TextStyle(
                            color: needsAttention
                                ? AppColors.sacredRed
                                : AppColors.textMuted,
                            fontWeight: needsAttention
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          color: AppColors.textMuted,
                        ),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}

class LeaderboardScreen extends StatefulWidget {
  final String userRole;
  final String? userPreacherId;
  final String? userPreacherTitle;

  const LeaderboardScreen({
    super.key,
    required this.userRole,
    this.userPreacherId,
    this.userPreacherTitle,
  });

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  String _periodType = 'weekly';
  String? _selectedPreacherId;
  List<PreacherItem> _preachers = [];
  bool _hideMyName = false;
  bool _hideMyPhoto = false;
  bool _hideMyDikshaGuruSuffix = false;
  late Future<List<RankingItem>> _rankingsFuture;

  void _refreshRankings() {
    if (!mounted) return;
    setState(() {
      _rankingsFuture = _fetchTopRankings();
    });
    unawaited(_fetchPreachersAndProfile());
  }

  Future<void> _refreshAndAwaitRankings() async {
    final nextFuture = _fetchTopRankings();
    if (mounted) {
      setState(() {
        _rankingsFuture = nextFuture;
      });
    }
    unawaited(_fetchPreachersAndProfile());
    await nextFuture.catchError((_) => const <RankingItem>[]);
  }

  @override
  void initState() {
    super.initState();
    _rankingsFuture = _fetchTopRankings();
    globalSadhanaRefreshNotifier.addListener(_onSadhanaChanged);
    ProfilePhotoService.photoUpdates.addListener(_onSadhanaChanged);
    _fetchPreachersAndProfile();
  }

  void _onSadhanaChanged() {
    if (!mounted) return;
    _refreshRankings();
  }

  @override
  void dispose() {
    globalSadhanaRefreshNotifier.removeListener(_onSadhanaChanged);
    ProfilePhotoService.photoUpdates.removeListener(_onSadhanaChanged);
    super.dispose();
  }

  Future<void> _fetchPreachersAndProfile() async {
    final user = supabase.auth.currentUser;
    final expectedUserId = user?.id;
    if (user != null) {
      try {
        final p = await supabase
            .from('profiles')
            .select(
              'hide_name_on_leaderboard, hide_photo_on_leaderboard, hide_diksha_guru_suffix_on_leaderboard',
            )
            .eq('id', user.id)
            .maybeSingle();
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        if (p != null) {
          setState(() {
            _hideMyName = p['hide_name_on_leaderboard'] == true;
            _hideMyPhoto = p['hide_photo_on_leaderboard'] == true;
            _hideMyDikshaGuruSuffix =
                p['hide_diksha_guru_suffix_on_leaderboard'] == true;
          });
        }
      } catch (_) {}
    }
    if (widget.userRole == 'admin' || widget.userRole == 'super_admin') {
      try {
        final res = await supabase
            .from('preachers')
            .select()
            .eq('is_active', true);
        if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
        setState(
          () => _preachers = (res as List<dynamic>)
              .map((e) => PreacherItem.fromMap(e as Map<String, dynamic>))
              .toList(),
        );
      } catch (_) {}
    }
  }

  Future<List<RankingItem>> _fetchTopRankings() async {
    final expectedUserId = supabase.auth.currentUser?.id;
    final res = await supabase.rpc(
      'my_sadhna_get_leaderboard_page',
      params: {
        'p_period_type': _periodType,
        'p_preacher_id':
            (widget.userRole == 'admin' || widget.userRole == 'super_admin')
            ? _selectedPreacherId
            : widget.userPreacherId,
        'p_limit': 100,
        'p_offset': 0,
      },
    );
    if (supabase.auth.currentUser?.id != expectedUserId) {
      return const <RankingItem>[];
    }
    final List<dynamic> data = (res as List<dynamic>?) ?? [];
    if (data.isEmpty) return [];
    final ids = data
        .map((e) => (e as Map<String, dynamic>)['user_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    var avatars = const <String, String?>{};
    try {
      avatars = await ProfilePhotoService.resolveMany(
        supabase,
        ids,
        context: 'leaderboard',
      );
    } catch (_) {
      // Photo resolution is optional. Rankings remain available if the photo
      // service is temporarily unavailable or a profile hides its photo.
    }
    final visible = data.map((entry) {
      final map = Map<String, dynamic>.from(entry as Map);
      map['avatar_url'] = avatars[map['user_id']?.toString() ?? ''];
      return map;
    }).toList();
    // Rank, circle title and suffix are authoritative server fields. Do not
    // recompute ranks on a partial client result or overwrite suffix privacy.
    return visible.map((map) => RankingItem.fromMap(map)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final bool isAdmin =
        widget.userRole == 'admin' || widget.userRole == 'super_admin';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Top Rankings'),
        actions: [
          ..._buildCommonAppBarActions(context, widget.userRole),
          IconButton(
            tooltip: 'Refresh rankings',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refreshRankings,
          ),
        ],
      ),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 650),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'weekly', label: Text('Weekly')),
                          ButtonSegment(
                            value: 'monthly',
                            label: Text('Monthly'),
                          ),
                        ],
                        selected: {_periodType},
                        onSelectionChanged: (val) {
                          if (val.isEmpty || val.first == _periodType) return;
                          setState(() {
                            _periodType = val.first;
                            _rankingsFuture = _fetchTopRankings();
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (isAdmin)
                      SizedBox(
                        width: 190,
                        child: SearchableChoice<String>(
                          title: 'Leaderboard circle',
                          selectedValue: _selectedPreacherId ?? '',
                          items: ['', ..._preachers.map((p) => p.id)],
                          showSearch: false,
                          labelBuilder: (id) => id.isEmpty
                              ? 'All Circles (Global)'
                              : _preachers
                                    .firstWhere((p) => p.id == id)
                                    .codeSuffix,
                          onChanged: (id) {
                            setState(
                              () =>
                                  _selectedPreacherId = id.isEmpty ? null : id,
                            );
                            _refreshRankings();
                          },
                        ),
                      )
                    else
                      SizedBox(
                        width: 170,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.black12),
                          ),
                          child: Text(
                            widget.userPreacherId == null
                                ? 'No Circle Assigned'
                                : (widget.userPreacherTitle
                                              ?.trim()
                                              .isNotEmpty ==
                                          true
                                      ? widget.userPreacherTitle!.trim()
                                      : 'My Circle'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<List<RankingItem>>(
                  future: _rankingsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError && !snapshot.hasData) {
                      return RefreshIndicator(
                        onRefresh: _refreshAndAwaitRankings,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            const SizedBox(height: 110),
                            const Icon(
                              Icons.cloud_off_outlined,
                              size: 40,
                              color: AppColors.saffronDark,
                            ),
                            const SizedBox(height: 10),
                            const Center(
                              child: Text(
                                'Could not load rankings right now.',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Center(
                              child: FilledButton.icon(
                                onPressed: _refreshRankings,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    final rankings = snapshot.data ?? [];
                    if (rankings.isEmpty) {
                      return RefreshIndicator(
                        onRefresh: _refreshAndAwaitRankings,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 120),
                            Center(
                              child: Text('No sadhana offerings logged yet.'),
                            ),
                          ],
                        ),
                      );
                    }

                    return RefreshIndicator(
                      onRefresh: _refreshAndAwaitRankings,
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: rankings.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final item = rankings[index];
                          final suffix = item.dikshaGuruSuffix.isNotEmpty
                              ? ' - ' + item.dikshaGuruSuffix
                              : '';
                          final displayName =
                              (item.isCurrentUser
                                  ? item.devoteeName + ' (You)'
                                  : item.devoteeName) +
                              suffix;

                          return ListTile(
                            tileColor: item.isCurrentUser
                                ? AppColors.saffronPrimary.withValues(
                                    alpha: 0.12,
                                  )
                                : null,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: SizedBox(
                              width: 50,
                              height: 50,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Positioned.fill(
                                    child: UserAvatar(
                                      imageUrl: item.avatarUrl,
                                      name: item.devoteeName,
                                      size: 48,
                                    ),
                                  ),
                                  Positioned(
                                    right: -4,
                                    bottom: -4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: item.rank == 1
                                            ? AppColors.goldAccent
                                            : (item.rank == 2
                                                  ? const Color(0xFF9CA3AF)
                                                  : (item.rank == 3
                                                        ? const Color(
                                                            0xFFCD7F32,
                                                          )
                                                        : AppColors.textMuted)),
                                        borderRadius: BorderRadius.circular(9),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Text(
                                        '#${item.rank}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            title: Text(
                              displayName,
                              style: TextStyle(
                                fontWeight: item.isCurrentUser
                                    ? FontWeight.w900
                                    : FontWeight.bold,
                                fontSize: 15,
                                color: AppColors.textDark,
                              ),
                            ),
                            trailing: Text(
                              item.totalSP.toStringAsFixed(1) + ' SP',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: AppColors.saffronDark,
                                fontSize: 15,
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
              if (supabase.auth.currentUser != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                  child: ProfilePrivacyControls(
                    targetUserId: supabase.auth.currentUser!.id,
                    hideName: _hideMyName,
                    hidePhoto: _hideMyPhoto,
                    hideDikshaGuruSuffix: _hideMyDikshaGuruSuffix,
                    onSaved: _refreshRankings,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class DownloadLandingPage extends StatelessWidget {
  const DownloadLandingPage({super.key});

  static const _ink = Color(0xFF29364A);
  static const _saffron = Color(0xFFD97706);
  static const _gold = Color(0xFFC69A4A);
  static const _paper = Color(0xFFFFFBF3);
  static const _muted = Color(0xFF6F706D);
  static const _androidUrl = kVercelApkDownloadUrl;
  static const _websiteUrl = 'https://mysadhna.vercel.app/';

  Future<void> _open(
    BuildContext context,
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
  }) async {
    try {
      final opened = await launchUrl(uri, mode: mode);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open this link. Please try again.'),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open this link: $error')),
        );
      }
    }
  }

  Widget _contactAction(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Uri uri,
  }) {
    return TextButton.icon(
      onPressed: () =>
          _open(context, uri, mode: LaunchMode.externalApplication),
      icon: Icon(icon, size: 19, color: _ink),
      label: Text(
        label,
        style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _heroCopy(bool compact) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .58),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: _gold.withValues(alpha: .55)),
        ),
        child: const Text(
          'A SPACE FOR YOUR DAILY SADHANA',
          style: TextStyle(
            color: _saffron,
            fontSize: 10,
            letterSpacing: 1.2,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      const SizedBox(height: 20),
      Text(
        'Make room for what matters.',
        style: TextStyle(
          color: _ink,
          fontSize: compact ? 38 : 54,
          height: 1.08,
          fontWeight: FontWeight.w900,
          letterSpacing: -1.5,
        ),
      ),
      const SizedBox(height: 16),
      const Text(
        'A thoughtful companion for recording your practice, nurturing consistency and staying connected in devotional life.',
        style: TextStyle(color: Color(0xFF5E5C55), fontSize: 16, height: 1.65),
      ),
    ],
  );

  Widget _heroEmblem(bool compact) => Center(
    child: Container(
      width: compact ? 190 : 245,
      height: compact ? 190 : 245,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _paper,
        border: Border.all(color: _gold, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: _gold.withValues(alpha: .18),
            blurRadius: 38,
            spreadRadius: 3,
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: compact ? 158 : 205,
            height: compact ? 158 : 205,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _gold.withValues(alpha: .55)),
            ),
          ),
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.self_improvement_rounded, size: 57, color: _saffron),
              SizedBox(height: 9),
              Text(
                'साधना',
                style: TextStyle(
                  color: _ink,
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'A DAILY PRACTICE',
                style: TextStyle(
                  color: _muted,
                  fontSize: 9,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 720;
    return Scaffold(
      backgroundColor: _paper,
      body: SelectionArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFFF1D8),
                      Color(0xFFF7E5C8),
                      Color(0xFFEAD8B8),
                    ],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 22 : 48,
                          vertical: compact ? 26 : 42,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: _paper,
                                    borderRadius: BorderRadius.circular(15),
                                    border: Border.all(
                                      color: _gold.withValues(alpha: .65),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.spa_rounded,
                                    color: _saffron,
                                    size: 27,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Text(
                                  'MY SADHNA',
                                  style: TextStyle(
                                    color: _ink,
                                    fontSize: 15,
                                    letterSpacing: 2,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: compact ? 36 : 54),
                            compact
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _heroCopy(compact),
                                      const SizedBox(height: 32),
                                      _heroEmblem(compact),
                                    ],
                                  )
                                : Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Expanded(child: _heroCopy(compact)),
                                      const SizedBox(width: 42),
                                      Expanded(child: _heroEmblem(compact)),
                                    ],
                                  ),
                            const SizedBox(height: 42),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1060),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 20 : 34,
                      38,
                      compact ? 20 : 34,
                      0,
                    ),
                    child: Column(
                      children: [
                        Text(
                          'A steady practice, one day at a time',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _ink,
                            fontSize: compact ? 23 : 28,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Keep your commitments in view and reflect on your spiritual journey.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _muted,
                            height: 1.5,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 27),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 14,
                          runSpacing: 14,
                          children: const [
                            _SadhnaFeatureCard(
                              icon: Icons.calendar_month_rounded,
                              title: 'Daily Sadhana',
                              detail: 'Keep a mindful record of your daily practice.',
                            ),
                            _SadhnaFeatureCard(
                              icon: Icons.menu_book_rounded,
                              title: 'Japa & Reading',
                              detail: 'Track chanting, reading and hearing.',
                            ),
                            _SadhnaFeatureCard(
                              icon: Icons.diversity_3_rounded,
                              title: 'Sadhana Circle',
                              detail:
                                  'Stay connected with your counsellor circle.',
                            ),
                          ],
                        ),
                        const SizedBox(height: 34),
                        Container(
                          width: double.infinity,
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 18 : 30,
                            vertical: 27,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1DA),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: _gold.withValues(alpha: .55),
                            ),
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'Choose how you would like to continue',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: _ink,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Use My Sadhna on the web or install the Android app.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: _muted, height: 1.5),
                              ),
                              const SizedBox(height: 20),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _saffron,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 22,
                                        vertical: 16,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                      ),
                                    ),
                                    onPressed: () => _open(
                                      context,
                                      Uri.parse(_androidUrl),
                                      mode: LaunchMode.externalApplication,
                                    ),
                                    icon: const Icon(Icons.android_rounded),
                                    label: const Text('Download Android App'),
                                  ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: _ink,
                                      side: const BorderSide(color: _gold),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 22,
                                        vertical: 16,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                      ),
                                    ),
                                    onPressed: () =>
                                        _open(context, Uri.parse(_websiteUrl)),
                                    icon: const Icon(Icons.language_rounded),
                                    label: const Text('Use Website'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 30),
                        const Text(
                          'हरे कृष्ण हरे कृष्ण कृष्ण कृष्ण हरे हरे',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF9A713D),
                            fontWeight: FontWeight.w700,
                            height: 1.8,
                          ),
                        ),
                        const Text(
                          'हरे राम हरे राम राम राम हरे हरे',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF9A713D),
                            fontWeight: FontWeight.w700,
                            height: 1.8,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Container(
                          height: 1,
                          color: _gold.withValues(alpha: .35),
                        ),
                        const SizedBox(height: 17),
                        const Text(
                          'Dedicated to HG Dayalu Gaura Prabhuji',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF9A713D),
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'KINDLY FOLLOW',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            _contactAction(
                              context,
                              icon: Icons.camera_alt_outlined,
                              label: 'Instagram',
                              uri: Uri.parse(
                                'https://www.instagram.com/dayalugauradas/',
                              ),
                            ),
                            _contactAction(
                              context,
                              icon: Icons.facebook,
                              label: 'Facebook',
                              uri: Uri.parse(
                                'https://www.facebook.com/dayalugauradas',
                              ),
                            ),
                            _contactAction(
                              context,
                              icon: Icons.play_circle_outline,
                              label: 'YouTube',
                              uri: Uri.parse(
                                'https://www.youtube.com/@dayalugauradas',
                              ),
                            ),
                            _contactAction(
                              context,
                              icon: Icons.chat_outlined,
                              label: 'WhatsApp Channel',
                              uri: Uri.parse(
                                'https://whatsapp.com/channel/0029VasVWmlHbFVCdPSnMH06',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        const Text(
                          'My Sadhna',
                          style: TextStyle(
                            color: Color(0xFF9A9284),
                            letterSpacing: 2,
                            fontWeight: FontWeight.w900,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 30),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SadhnaFeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  const _SadhnaFeatureCard({
    required this.icon,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 285,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(19),
      border: Border.all(color: const Color(0xFFE9DFCF)),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF6C573A).withValues(alpha: .045),
          blurRadius: 16,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 27, color: const Color(0xFFD97706)),
        const SizedBox(height: 13),
        Text(
          title,
          style: const TextStyle(
            color: Color(0xFF29364A),
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          detail,
          style: const TextStyle(color: Color(0xFF6F706D), height: 1.45),
        ),
      ],
    ),
  );
}

class WebApkDownloadBanner extends StatelessWidget {
  const WebApkDownloadBanner({super.key});

  Future<void> _triggerDownload(BuildContext context) async {
    final apkUrl = Uri.base.resolve('downloads/my_sadhna.apk').toString();
    try {
      await FileSaver.instance.downloadLink(
        link: LinkDetails(link: apkUrl),
        name: 'My_Sadhna.apk',
      );
    } catch (error) {
      debugPrint('APK download fallback: $error');
      final fallback = Uri.parse(kVercelApkDownloadUrl);
      if (context.mounted) {
        await launchUrl(fallback, mode: LaunchMode.externalApplication);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: [
          const Icon(Icons.android, color: AppColors.tulsiGreen, size: 28),
          const SizedBox(width: 14),
          const Expanded(
            child: Text(
              'Get the Android App for offline tracking',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.tulsiGreen,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            onPressed: () => _triggerDownload(context),
            child: const Text('Download APK'),
          ),
        ],
      ),
    );
  }
}

class CircleSadhanaTrendCard extends StatelessWidget {
  final List<double> dailyScores;
  const CircleSadhanaTrendCard({super.key, required this.dailyScores});

  @override
  Widget build(BuildContext context) {
    final values = dailyScores.length == 7
        ? dailyScores
        : List<double>.filled(7, 0);
    final maxScore = values.fold<double>(
      1,
      (maxValue, score) => score > maxValue ? score : maxValue,
    );
    final total = values.fold<double>(0, (sum, score) => sum + score);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Circle Sadhana Trend',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textDark,
                ),
              ),
              Text(
                '${total.toStringAsFixed(1)} SP',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.saffronDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 100,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: List.generate(7, (index) {
                  final score = values[index];
                  final height = score <= 0
                      ? 3.0
                      : (score / maxScore * 32).clamp(4.0, 32.0).toDouble();
                  final date = DateTime.now().subtract(
                    Duration(days: 6 - index),
                  );
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 9,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                score.toStringAsFixed(0),
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            height: height,
                            decoration: BoxDecoration(
                              color: score <= 0
                                  ? const Color(0xFFE8E2DC)
                                  : AppColors.saffronPrimary,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                          const SizedBox(height: 2),
                          SizedBox(
                            height: 9,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                DateFormat('E').format(date),
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Combined daily SP across your counselees • last 7 days',
            style: TextStyle(fontSize: 10, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class ProfileEditDialog extends StatefulWidget {
  final Map<String, dynamic> profile;
  final String userRole;
  final List<dynamic> preachers;

  const ProfileEditDialog({
    super.key,
    required this.profile,
    required this.userRole,
    required this.preachers,
  });

  @override
  State<ProfileEditDialog> createState() => _ProfileEditDialogState();
}

class _ProfileEditDialogState extends State<ProfileEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _newPasswordController;
  late final TextEditingController _confirmPasswordController;
  late final TextEditingController _phoneController;
  late final TextEditingController _otherProfessionController;
  late final TextEditingController _otherEducationController;
  late final TextEditingController _localAreaController;
  String? _selectedGeographyUnitId;
  String? _initialGeographyUnitId;
  GeographySelection? _geographySelection;
  String? _selectedState;
  String? _selectedCity;
  String? _selectedProfession;
  String? _selectedEducation;
  DateTime? _selectedDob;
  bool _isSaving = false;
  bool _showNewPassword = false;
  bool _showConfirmPassword = false;

  bool get _needsPreacher => widget.userRole == 'counselee';

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    _nameController = TextEditingController(
      text: p['full_name']?.toString() ?? '',
    );
    _emailController = TextEditingController(
      text: supabase.auth.currentUser?.email ?? p['email']?.toString() ?? '',
    );
    _newPasswordController = TextEditingController();
    _confirmPasswordController = TextEditingController();
    _phoneController = TextEditingController(
      text: p['phone_number']?.toString() ?? '',
    );
    _otherProfessionController = TextEditingController();
    _otherEducationController = TextEditingController();
    _localAreaController = TextEditingController();
    _selectedGeographyUnitId = p['geography_unit_id']?.toString();
    _initialGeographyUnitId = _selectedGeographyUnitId;
    _localAreaController.text = _extractLocalAreaFromAddress(
      p['address']?.toString(),
      p['city']?.toString(),
      p['state']?.toString(),
    );

    _applyProfessionAndEducationSelections();
    unawaited(_refreshOptionsAndSync());

    final storedState = p['state']?.toString().trim() ?? '';
    if (storedState.isNotEmpty) _selectedState = storedState;

    final storedCity = p['city']?.toString().trim() ?? '';
    if (storedCity.isNotEmpty) _selectedCity = storedCity;

    final dob = p['date_of_birth']?.toString();
    if (dob != null && dob.isNotEmpty) _selectedDob = DateTime.tryParse(dob);
  }

  void _applyProfessionAndEducationSelections() {
    final p = widget.profile;
    final profession = p['profession']?.toString().trim() ?? '';
    if (kProfessionOptions.contains(profession)) {
      _selectedProfession = profession;
      _otherProfessionController.clear();
    } else if (profession.isNotEmpty) {
      _selectedProfession = 'Other';
      _otherProfessionController.text = profession;
    }

    final rawEducation = p['education']?.toString().trim() ?? '';
    final education = rawEducation == 'Undergraduate'
        ? 'Currently pursuing Graduation'
        : rawEducation;
    if (kEducationOptions.contains(education)) {
      _selectedEducation = education;
      _otherEducationController.clear();
    } else if (education.isNotEmpty) {
      _selectedEducation = 'Other';
      _otherEducationController.text = education;
    }
  }

  Future<void> _refreshOptionsAndSync() async {
    await refreshGlobalOptionLists();
    if (!mounted) return;
    setState(_applyProfessionAndEducationSelections);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    _phoneController.dispose();
    _otherProfessionController.dispose();
    _otherEducationController.dispose();
    _localAreaController.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String label, IconData icon) => InputDecoration(
    labelText: '$label *',
    floatingLabelBehavior: FloatingLabelBehavior.always,
    alignLabelWithHint: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 18),
    prefixIcon: Icon(icon, color: AppColors.saffronDark),
    filled: true,
    fillColor: const Color(0xFFFFFCFA),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(13),
      borderSide: const BorderSide(color: AppColors.borderSubtle),
    ),
  );

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedDob == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select your Date of Birth.')),
      );
      return;
    }
    final city = _geographySelection?.selectedName ?? (_selectedCity ?? '');
    final state =
        (_geographySelection?.stateName.trim().isNotEmpty == true
            ? _geographySelection!.stateName.trim()
            : null) ??
        _selectedState ??
        '';
    if ((_selectedGeographyUnitId == null && city.isEmpty) || state.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choose your state, district and the place where you live.',
          ),
        ),
      );
      return;
    }
    final profession = _selectedProfession == 'Other'
        ? _otherProfessionController.text.trim()
        : (_selectedProfession ?? '');
    final education = _selectedEducation == 'Other'
        ? _otherEducationController.text.trim()
        : (_selectedEducation ?? '');
    if (city.isEmpty || profession.isEmpty || education.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please complete every required field.')),
      );
      return;
    }
    final newEmail = _emailController.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(newEmail)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid email address.')),
      );
      return;
    }
    final newPassword = _newPasswordController.text;
    if (newPassword.isNotEmpty && newPassword.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('New password must contain at least 8 characters.'),
        ),
      );
      return;
    }
    if (newPassword.isNotEmpty &&
        newPassword != _confirmPasswordController.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The new passwords do not match.')),
      );
      return;
    }

    final user = supabase.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session has expired. Please sign in again.'),
        ),
      );
      return;
    }
    final initiatingUserId = user.id;
    setState(() => _isSaving = true);
    try {
      if (_selectedProfession == 'Other') {
        await publishOtherCatalogueValue('profession', profession);
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }
      if (_selectedEducation == 'Other') {
        await publishOtherCatalogueValue('education', education);
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }
      if (supabase.auth.currentUser?.id != initiatingUserId) {
        throw StateError('Your session changed. Sign in again to continue.');
      }
      final currentEmail = (user.email ?? '').trim().toLowerCase();
      if (newEmail != currentEmail || newPassword.isNotEmpty) {
        await supabase.auth.updateUser(
          UserAttributes(
            email: newEmail != currentEmail ? newEmail : null,
            password: newPassword.isNotEmpty ? newPassword : null,
          ),
        );
        if (supabase.auth.currentUser?.id != initiatingUserId) {
          throw StateError('Your session changed. Sign in again to continue.');
        }
      }

      final payload = <String, dynamic>{
        'full_name': _nameController.text.trim(),
        'phone_number': _phoneController.text.trim(),
        'profession': profession,
        'education': education,
        'city': city,
        'state': state,
        'address': _composeProfileAddress(
          localArea: _localAreaController.text,
          city: city,
          state: state,
        ),
        'geography_unit_id': _selectedGeographyUnitId,
        'date_of_birth': DateFormat('yyyy-MM-dd').format(_selectedDob!),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      // Email changes are handled by Supabase Auth above. Preacher assignment
      // is a protected system workflow and is not part of profile-detail edits.
      // Photo URLs are synchronized separately from this profile payload.
      if (supabase.auth.currentUser?.id != initiatingUserId) {
        throw StateError('Your session changed. Sign in again to continue.');
      }
      await supabase.from('profiles').update(payload).eq('id', user.id);
      if (!mounted) return;
      final emailChanged = newEmail != currentEmail;
      Navigator.of(context).pop(true);
      if (emailChanged) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Email change requested. Confirm the new address from your inbox before using it to sign in.',
            ),
          ),
        );
      } else if (newPassword.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password updated successfully.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save profile: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      backgroundColor: const Color(0xFFFFF8F3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Edit Profile Details',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textDark,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    children: [
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        validator: (v) => v == null || v.trim().length < 2
                            ? 'Enter your full name'
                            : null,
                        decoration: _decoration(
                          'Full / Initiated Name',
                          Icons.person_outline,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        validator: (value) =>
                            RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                .hasMatch(value?.trim() ?? '')
                            ? null
                            : 'Enter a valid email address',
                        decoration: _decoration(
                          'Login Email Address',
                          Icons.email_outlined,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _newPasswordController,
                        obscureText: !_showNewPassword,
                        decoration:
                            _decoration(
                              'New Password (leave blank to keep current)',
                              Icons.lock_outline,
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: _showNewPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () => setState(
                                  () => _showNewPassword = !_showNewPassword,
                                ),
                                icon: Icon(
                                  _showNewPassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                              ),
                            ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _confirmPasswordController,
                        obscureText: !_showConfirmPassword,
                        decoration:
                            _decoration(
                              'Confirm New Password',
                              Icons.lock_reset_outlined,
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: _showConfirmPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () => setState(
                                  () => _showConfirmPassword =
                                      !_showConfirmPassword,
                                ),
                                icon: Icon(
                                  _showConfirmPassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                              ),
                            ),
                        validator: (value) =>
                            _newPasswordController.text.isEmpty ||
                                value == _newPasswordController.text
                            ? null
                            : 'Passwords do not match',
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        validator: (v) =>
                            RegExp(r'^[6-9]\d{9}$').hasMatch(v?.trim() ?? '')
                            ? null
                            : 'Enter a valid 10-digit Indian mobile number',
                        decoration: _decoration(
                          'WhatsApp Mobile Number',
                          Icons.phone_outlined,
                        ).copyWith(counterText: ''),
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _selectedDob ?? DateTime(2000, 1, 1),
                            firstDate: DateTime(1940),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null)
                            setState(() => _selectedDob = picked);
                        },
                        child: InputDecorator(
                          decoration:
                              _decoration(
                                'Date of Birth',
                                Icons.cake_outlined,
                              ).copyWith(
                                errorText: _selectedDob == null
                                    ? 'Required'
                                    : null,
                              ),
                          child: Text(
                            _selectedDob == null
                                ? 'Select date'
                                : DateFormat('dd MMM yyyy')
                                      .format(_selectedDob!),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SearchableSelectFormField<String>(
                        key: const ValueKey('profile-profession'),
                        initialValue: _selectedProfession,
                        items: kProfessionOptions,
                        label: 'Profession / Occupation',
                        icon: Icons.work_outline,
                        labelBuilder: (value) => value,
                        onChanged: (v) =>
                            setState(() => _selectedProfession = v),
                        validator: (v) =>
                            v == null ? 'Select profession' : null,
                      ),
                      if (_selectedProfession == 'Other') ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _otherProfessionController,
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Specify profession'
                              : null,
                          decoration: _decoration(
                            'Specify Profession',
                            Icons.edit_outlined,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SearchableSelectFormField<String>(
                        key: const ValueKey('profile-education'),
                        initialValue: _selectedEducation,
                        items: kEducationOptions,
                        label: 'Qualification',
                        icon: Icons.school_outlined,
                        labelBuilder: (value) => value,
                        onChanged: (v) =>
                            setState(() => _selectedEducation = v),
                        validator: (v) =>
                            v == null ? 'Select qualification' : null,
                      ),
                      if (_selectedEducation == 'Other') ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _otherEducationController,
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Specify qualification'
                              : null,
                          decoration: _decoration(
                            'Specify Qualification',
                            Icons.edit_outlined,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      const Text(
                        'Address',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      GeographyCascadePicker(
                        key: ValueKey(
                          _initialGeographyUnitId ?? 'profile-address-area',
                        ),
                        client: supabase,
                        initialUnitId: _initialGeographyUnitId,
                        title: 'Official address area',
                        helperText: 'Select your official State, District, Sub-district (Tehsil), and Village/Town below, then enter your local colony, mohalla, or area (e.g. Bajaria, Mantown, Thingla, Balmandir, Rajnagar, Keshav Nagar) in the colony field.',
                        onChanged: (id) =>
                            setState(() => _selectedGeographyUnitId = id),
                        onSelectionChanged: (selection) => setState(() {
                          _geographySelection = selection;
                          _selectedGeographyUnitId = selection?.unitId;
                          _selectedState = selection?.stateName;
                          _selectedCity = selection?.selectedName;
                        }),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _localAreaController,
                        textCapitalization: TextCapitalization.words,
                        decoration:
                            _decoration(
                              'Colony / Mohalla / Street / Landmark (optional)',
                              Icons.home_work_outlined,
                            ).copyWith(
                              labelText: 'Colony / Mohalla / Street / Landmark (optional)',
                            ),
                      ),
                      if (_needsPreacher) ...[
                        const SizedBox(height: 12),
                        InputDecorator(
                          decoration: _decoration(
                            'Assigned Preacher / Counselor',
                            Icons.groups_outlined,
                          ),
                          child: Text(
                            'Your counsellor assignment is managed through an authorised workflow.',
                            style: const TextStyle(color: AppColors.textDark),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSaving
                            ? null
                            : () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _isSaving ? null : _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.saffronDark,
                          foregroundColor: Colors.white,
                        ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Save Details'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ProfilePhotoEditor extends StatefulWidget {
  final String userId;
  final String name;

  const ProfilePhotoEditor({
    super.key,
    required this.userId,
    required this.name,
  });

  @override
  State<ProfilePhotoEditor> createState() => _ProfilePhotoEditorState();
}

class _ProfilePhotoEditorState extends State<ProfilePhotoEditor> {
  bool _hasPrivatePhoto = false;
  bool _saving = false;
  int _refreshKey = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPrivatePhotoStatus());
  }

  @override
  void didUpdateWidget(covariant ProfilePhotoEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _hasPrivatePhoto = false;
      _refreshKey++;
      unawaited(_loadPrivatePhotoStatus());
    }
  }

  Future<void> _loadPrivatePhotoStatus() async {
    final targetUserId = widget.userId;
    try {
      final row = await supabase
          .from('profiles')
          .select('avatar_storage_path')
          .eq('id', targetUserId)
          .maybeSingle();
      if (!mounted ||
          targetUserId != widget.userId ||
          supabase.auth.currentUser?.id != targetUserId) {
        return;
      }
      setState(() {
        _hasPrivatePhoto =
            row?['avatar_storage_path']?.toString().trim().isNotEmpty == true;
      });
    } catch (error) {
      debugPrint('Private profile photo status unavailable: $error');
    }
  }

  void _showOptions() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_pickAndUpload(ImageSource.camera));
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_pickAndUpload(ImageSource.gallery));
              },
            ),
            if (_hasPrivatePhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text('Remove uploaded photo'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  unawaited(_removePhoto());
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndUpload(ImageSource source) async {
    final targetUserId = widget.userId;
    if (supabase.auth.currentUser?.id != targetUserId) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 100,
      );
      if (picked == null) return;

      final original = await picked.readAsBytes();
      final jpegBytes = await ImageOptimizationService.optimizeProfilePhoto(
        original,
      );

      if (!mounted ||
          targetUserId != widget.userId ||
          supabase.auth.currentUser?.id != targetUserId) {
        return;
      }
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Preview profile photo'),
          content: SizedBox(
            width: 240,
            height: 240,
            child: ClipOval(child: Image.memory(jpegBytes, fit: BoxFit.cover)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Upload photo'),
            ),
          ],
        ),
      );
      if (approved != true ||
          !mounted ||
          targetUserId != widget.userId ||
          supabase.auth.currentUser?.id != targetUserId) {
        return;
      }

      setState(() => _saving = true);
      await ProfilePhotoService.uploadOwnPhoto(supabase, jpegBytes);
      if (!mounted ||
          targetUserId != widget.userId ||
          supabase.auth.currentUser?.id != targetUserId) {
        return;
      }
      setState(() {
        _hasPrivatePhoto = true;
        _refreshKey++;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile photo updated securely.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not update profile photo: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removePhoto() async {
    final targetUserId = widget.userId;
    if (supabase.auth.currentUser?.id != targetUserId) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove uploaded photo?'),
        content: const Text(
          'Your private uploaded photo will be removed. Your Google profile photo, if available, will remain as the fallback.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove photo'),
          ),
        ],
      ),
    );
    if (approved != true ||
        !mounted ||
        targetUserId != widget.userId ||
        supabase.auth.currentUser?.id != targetUserId) {
      return;
    }

    setState(() => _saving = true);
    try {
      await ProfilePhotoService.deleteOwnPhoto(supabase);
      if (!mounted ||
          targetUserId != widget.userId ||
          supabase.auth.currentUser?.id != targetUserId) {
        return;
      }
      setState(() {
        _hasPrivatePhoto = false;
        _refreshKey++;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Uploaded profile photo removed.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not remove profile photo: $error'),
            backgroundColor: AppColors.sacredRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        UserAvatar(
          key: ValueKey(_refreshKey),
          userId: widget.userId,
          name: widget.name,
          size: 88,
        ),
        Positioned(
          right: -5,
          bottom: -5,
          child: Material(
            color: AppColors.saffronDark,
            shape: const CircleBorder(),
            elevation: 2,
            child: SizedBox(
              width: 34,
              height: 34,
              child: _saving
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: 'Change profile photo',
                      onPressed: _showOptions,
                      icon: const Icon(
                        Icons.camera_alt_outlined,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class ProfileDashboardScreen extends StatefulWidget {
  final String userRole;
  const ProfileDashboardScreen({super.key, required this.userRole});

  @override
  State<ProfileDashboardScreen> createState() => _ProfileDashboardScreenState();
}

class _ProfileDashboardScreenState extends State<ProfileDashboardScreen> {
  Map<String, dynamic>? _profileData;
  bool _isLoading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    unawaited(syncCurrentUserAvatar());
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    final user = supabase.auth.currentUser;
    if (user == null) {
      if (mounted)
        setState(() {
          _isLoading = false;
          _loadError = 'No signed-in user.';
        });
      return;
    }
    final expectedUserId = user.id;
    if (mounted)
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    try {
      final res = await supabase
          .from('profiles')
          .select(
            'id, full_name, email, phone_number, profession, education, address, city, state, geography_unit_id, date_of_birth, role, preacher_id, preachers(display_title, code_suffix)',
          )
          .eq('id', expectedUserId)
          .single();
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      setState(() {
        _profileData = res;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || supabase.auth.currentUser?.id != expectedUserId) return;
      setState(() {
        _loadError = error.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _shareAppOrPreacherInvite() async {
    final user = supabase.auth.currentUser;
    final isPreacher = widget.userRole == 'preacher';
    final circleId = _profileData?['preacher_id']?.toString().trim();
    if (isPreacher && (circleId == null || circleId.isEmpty)) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Your preacher circle is not linked. Ask Super Admin to assign it before sharing an invite.',
            ),
          ),
        );
      return;
    }
    final shareUrl = isPreacher && user != null
        ? 'https://mysadhna.vercel.app/?preacher=$circleId'
        : 'https://mysadhna.vercel.app';
    final shareText =
        'Hare Krishna! Track and offer your daily sadhana on My Sadhna app:\n$shareUrl';
    await SharePlus.instance.share(
      ShareParams(text: shareText, title: 'My Sadhna'),
    );
  }

  void _showAdminSecurityModal() {
    final emailCtrl = TextEditingController(
      text: supabase.auth.currentUser?.email ?? '',
    );
    final passCtrl = TextEditingController();
    var showAdminPassword = false;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Update Admin Credentials'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Admin Email',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passCtrl,
                  obscureText: !showAdminPassword,
                  decoration: InputDecoration(
                    labelText: 'New Password (6+ chars)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: showAdminPassword
                          ? 'Hide password'
                          : 'Show password',
                      onPressed: () => setDialogState(
                        () => showAdminPassword = !showAdminPassword,
                      ),
                      icon: Icon(
                        showAdminPassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  try {
                    final current = supabase.auth.currentUser;
                    final proposedEmail = emailCtrl.text.trim();
                    if (current != null &&
                        proposedEmail.isNotEmpty &&
                        proposedEmail != current.email) {
                      await supabase.auth.updateUser(
                        UserAttributes(email: proposedEmail),
                      );
                    }
                    if (passCtrl.text.trim().isNotEmpty) {
                      if (passCtrl.text.trim().length < 6)
                        throw ArgumentError(
                          'Password must contain at least 6 characters.',
                        );
                      await supabase.auth.updateUser(
                        UserAttributes(password: passCtrl.text.trim()),
                      );
                    }
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Credentials update submitted. Email changes may require confirmation.',
                        ),
                      ),
                    );
                  } catch (error) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('Error: $error'),
                        backgroundColor: AppColors.sacredRed,
                      ),
                    );
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.saffronDark,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Update'),
              ),
            ],
          ),
        ),
      ).whenComplete(() {
        emailCtrl.dispose();
        passCtrl.dispose();
      }),
    );
  }

  Future<void> _postAppUpdateAnnouncement({
    required String title,
    required String message,
    required String apkDownloadUrl,
    required int targetBuildCode,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await supabase
          .from('announcements')
          .update({'is_active': false})
          .eq('type', 'update');
      await supabase.from('announcements').insert({
        'title': title,
        'message': message,
        'type': 'update',
        'action_label': 'Download Update',
        'action_url': apkDownloadUrl,
        'min_version_code': targetBuildCode,
        'is_active': true,
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Update announcement published.')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Error: $error'),
          backgroundColor: AppColors.sacredRed,
        ),
      );
    }
  }

  Future<void> _openAccountClaimScreen() async {
    final claimed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DevoteeAccountClaimScreen(client: supabase),
      ),
    );
    if (claimed == true) {
      globalSadhanaRefreshNotifier.value++;
      await _fetchProfile();
    }
  }

  Future<void> _editProfile() async {
    final current = _profileData;
    if (current == null) return;
    List<dynamic> preachers = [];
    if (widget.userRole == 'counselee') {
      try {
        preachers = await supabase
            .from('preachers')
            .select('id, display_title, code_suffix')
            .eq('is_active', true)
            .order('display_title');
      } catch (error) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not load preacher circles: $error')),
          );
        return;
      }
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ProfileEditDialog(
        profile: current,
        userRole: widget.userRole,
        preachers: preachers,
      ),
    );
    if (saved == true) await _fetchProfile();
  }

  @override
  Widget build(BuildContext context) {
    final user = supabase.auth.currentUser;
    final isSuperAdmin =
        widget.userRole == 'super_admin' || widget.userRole == 'admin';
    final isPreacher = widget.userRole == 'preacher';
    final relation = _profileData?['preachers'] as Map<String, dynamic>?;
    final name =
        _profileData?['full_name']?.toString() ??
        user?.userMetadata?['name']?.toString() ??
        'Devotee';
    if (_isLoading)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.person_off_outlined,
                  size: 42,
                  color: AppColors.saffronDark,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Profile could not be loaded',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your saved information has not been deleted. Please retry after the profile schema is updated.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 8),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _fetchProfile,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: _buildCommonAppBarActions(context, widget.userRole),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              Center(
                child: user == null
                    ? UserAvatar(name: name, size: 88)
                    : ProfilePhotoEditor(userId: user.id, name: name),
              ),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textDark,
                  ),
                ),
              ),
              Center(
                child: Text(
                  user?.email ?? '',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (isSuperAdmin) ...[
                FilledButton.icon(
                  onPressed: _showAdminSecurityModal,
                  icon: const Icon(Icons.security),
                  label: const Text('Change Admin Email / Password'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.saffronDark,
                    foregroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: () => _postAppUpdateAnnouncement(
                    title:
                        'My Sadhna v$kCurrentAppVersionName - Update Available',
                    message: 'A new My Sadhna update is available. Please update to the latest version.',
                    apkDownloadUrl: kVercelApkDownloadUrl,
                    targetBuildCode: kCurrentInstalledVersionCode,
                  ),
                  icon: const Icon(Icons.campaign_outlined),
                  label: const Text('Publish App Update Notice'),
                ),
                const SizedBox(height: 12),
              ],
              Card(
                elevation: 0,
                color: const Color(0xFFFFF2E9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: AppColors.borderSubtle),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _profileDetailRow(
                        'Role',
                        widget.userRole.replaceAll('_', ' ').toUpperCase(),
                      ),
                      const Divider(height: 1),
                      _profileDetailRow(
                        'WhatsApp',
                        _profileData?['phone_number']?.toString() ?? 'Not set',
                      ),
                      const Divider(height: 1),
                      _profileDetailRow(
                        'Profession',
                        _profileData?['profession']?.toString() ?? 'Not set',
                      ),
                      const Divider(height: 1),
                      _profileDetailRow(
                        'Qualification',
                        _profileData?['education']?.toString() ?? 'Not set',
                      ),
                      const Divider(height: 1),
                      _profileDetailRow('Date of Birth', () {
                        final rawDob = _profileData?['date_of_birth']
                            ?.toString()
                            .trim();
                        if (rawDob == null || rawDob.isEmpty) {
                          return 'Not set';
                        }
                        final parsed = DateTime.tryParse(rawDob);
                        return parsed == null
                            ? rawDob
                            : DateFormat('dd MMM yyyy').format(parsed);
                      }()),
                      const Divider(height: 1),
                      _profileDetailRow(
                        'City',
                        _profileData?['city']?.toString() ?? 'Not set',
                      ),
                      const Divider(height: 1),
                      _profileDetailRow(
                        'State / UT',
                        _profileData?['state']?.toString() ?? 'Not set',
                      ),
                      if (!isPreacher && !isSuperAdmin) ...[
                        const Divider(height: 1),
                        _profileDetailRow(
                          'Preacher Circle',
                          relation == null
                              ? 'Not assigned'
                              : '${relation['display_title']} (${relation['code_suffix']})',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.link_rounded,
                            color: AppColors.saffronDark,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Link an existing devotee record',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Use this only when your counsellor has already created a login-free devotee record for you. It links that record and preserves its Sadhana, book and seva history. It does not grant a role or extra permissions; roles are assigned separately by authorised administrators.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _openAccountClaimScreen,
                        icon: const Icon(Icons.verified_user_outlined),
                        label: const Text('Link existing record'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                elevation: 0,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFFFF2E9),
                    child: Icon(
                      Icons.calendar_month_rounded,
                      color: AppColors.saffronDark,
                    ),
                  ),
                  title: const Text(
                    'Communications & Vaishnava Calendar',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text(
                    'Local events, area notices and private counselling comments',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          CommunicationsCalendarScreen(client: supabase),
                    ),
                  ),
                ),
              ),
              if (isPreacher || isSuperAdmin) ...[
                const SizedBox(height: 10),
                Card(
                  elevation: 0,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFFFF2E9),
                      child: Icon(
                        Icons.self_improvement_rounded,
                        color: AppColors.saffronDark,
                      ),
                    ),
                    title: const Text(
                      'My Personal Sadhana',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: const Text(
                      'Offer and review your own daily Sadhana entries',
                      style: TextStyle(fontSize: 12),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const DailySadhanaEntryScreen(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  elevation: 0,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFE8F5E9),
                      child: Icon(
                        Icons.auto_stories_outlined,
                        color: AppColors.tulsiGreen,
                      ),
                    ),
                    title: const Text(
                      'My Life Journey',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: const Text(
                      'View your personal activities, follow-ups and history',
                      style: TextStyle(fontSize: 12),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => LifeJourneyScreen(
                          client: supabase,
                          userRole: widget.userRole,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _editProfile,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit My Profile Details'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.saffronPrimary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: 10),
              // Weekly JPG and monthly/yearly PDF exports are grouped on Home to avoid duplicate actions.
              if (isPreacher) ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _shareAppOrPreacherInvite,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share Preacher Circle Invite Link'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.tulsiGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ],
              if (kIsWeb) const WebApkDownloadBanner(),
              const SizedBox(height: 18),
              OutlinedButton(
                onPressed: PushTokenService.signOutSafely,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.sacredRed,
                  side: const BorderSide(color: AppColors.sacredRed),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Sign Out'),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Dedicated to HG Dayalu Gaura Prabhuji',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Center(
                child: Text(
                  'KINDLY FOLLOW',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w900,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.instagram.com/dayalugauradas/'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Instagram'),
                  ),
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.facebook.com/dayalugauradas'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.facebook),
                    label: const Text('Facebook'),
                  ),
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.youtube.com/@dayalugauradas'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.play_circle_outline),
                    label: const Text('YouTube'),
                  ),
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse(
                        'https://whatsapp.com/channel/0029VasVWmlHbFVCdPSnMH06',
                      ),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.chat_outlined),
                    label: const Text('WhatsApp Channel'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(
                child: Text(
                  'My Sadhna v$kCurrentAppVersionName (Build $kCurrentInstalledVersionCode)',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profileDetailRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 13),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textDark,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value.isEmpty ? 'Not set' : value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
        ),
      ],
    ),
  );
}

class CompactUpdateStrip extends StatefulWidget {
  const CompactUpdateStrip({super.key});

  @override
  State<CompactUpdateStrip> createState() => _CompactUpdateStripState();
}

class _CompactUpdateStripState extends State<CompactUpdateStrip> {
  String? _message;
  String? _url;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _checkForUpdate();
  }

  Future<void> _checkForUpdate() async {
    if (kIsWeb) return;
    try {
      final result = await supabase
          .from('announcements')
          .select('message, action_url, min_version_code')
          .eq('type', 'update')
          .eq('is_active', true)
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
      final target = (result?['min_version_code'] as num?)?.toInt() ?? 0;
      if (mounted && result != null && target > kCurrentInstalledVersionCode) {
        setState(() {
          _message =
              result['message']?.toString() ??
              'A new My Sadhna update is available.';
          _url = result['action_url']?.toString() ?? kVercelApkDownloadUrl;
          _checking = false;
        });
        return;
      }
    } catch (error) {
      debugPrint('Update check failed: $error');
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _downloadUpdate() async {
    final url = _url;
    if (url == null || url.isEmpty) return;
    try {
      await FileSaver.instance.downloadLink(
        link: LinkDetails(link: url),
        name: 'MySadhna_Update.apk',
      );
    } catch (error) {
      debugPrint('Native update download failed: $error');
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || _checking || _message == null) return const SizedBox.shrink();
    return Material(
      color: AppColors.saffronPrimary,
      child: InkWell(
        onTap: _downloadUpdate,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.system_update_alt_rounded,
                color: Colors.white,
                size: 17,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${_message!} • Tap to download',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
