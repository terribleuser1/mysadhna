import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';

class PreacherReportsScreen extends StatefulWidget {
  final SupabaseClient client;
  final String preacherCircleId;

  const PreacherReportsScreen({
    super.key,
    required this.client,
    required this.preacherCircleId,
  });

  @override
  State<PreacherReportsScreen> createState() => _PreacherReportsScreenState();
}

class _PreacherReportsScreenState extends State<PreacherReportsScreen> {
  static const int _pageSize = 500;
  static const String _entryColumns =
      'id,user_id,entry_date,wake_up_time,bed_time,chanting_rounds,'
      'sp_book_reading_minutes,sp_lecture_hearing_minutes,other_hearing_minutes,'
      'shlokas_memorized,calculated_score,is_streak_freeze,is_locked';

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _minDaysController = TextEditingController();
  final TextEditingController _minRoundsController = TextEditingController();
  final TextEditingController _minBookController = TextEditingController();
  final TextEditingController _minLectureController = TextEditingController();
  final TextEditingController _minOtherController = TextEditingController();
  final TextEditingController _minShlokasController = TextEditingController();
  final TextEditingController _minScoreController = TextEditingController();

  DateTime _fromDate = DateTime.now().subtract(const Duration(days: 29));
  DateTime _toDate = DateTime.now();
  String _period = 'last30';
  String _city = 'all';
  String _state = 'all';
  String _geography = 'all';
  String _activity = 'all';
  bool _streakFreezeOnly = false;
  bool _lockedOnly = false;
  bool _isLoading = true;
  bool _isExportingPdf = false;
  bool _isExportingCsv = false;
  String? _error;
  List<_ReportPerson> _people = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _minDaysController.dispose();
    _minRoundsController.dispose();
    _minBookController.dispose();
    _minLectureController.dispose();
    _minOtherController.dispose();
    _minShlokasController.dispose();
    _minScoreController.dispose();
    super.dispose();
  }

  String _date(DateTime value) => DateFormat('yyyy-MM-dd').format(value);

  Future<void> _applyPeriod(String value) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    DateTime start;
    DateTime end = day;

    switch (value) {
      case 'last7':
        start = day.subtract(const Duration(days: 6));
        break;
      case 'last30':
        start = day.subtract(const Duration(days: 29));
        break;
      case 'thisMonth':
        start = DateTime(day.year, day.month, 1);
        break;
      case 'lastMonth':
        start = DateTime(day.year, day.month - 1, 1);
        end = DateTime(day.year, day.month, 0);
        break;
      case 'thisFY':
        final fyYear = day.month >= 4 ? day.year : day.year - 1;
        start = DateTime(fyYear, 4, 1);
        break;
      case 'lastFY':
        final fyYear = day.month >= 4 ? day.year - 1 : day.year - 2;
        start = DateTime(fyYear, 4, 1);
        end = DateTime(fyYear + 1, 3, 31);
        break;
      case 'custom':
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2000),
          lastDate: day,
          initialDateRange: DateTimeRange(start: _fromDate, end: _toDate),
          helpText: 'Choose report period',
        );
        if (!mounted || picked == null) return;
        start = DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        );
        end = DateTime(picked.end.year, picked.end.month, picked.end.day);
        break;
      default:
        start = day.subtract(const Duration(days: 29));
    }

    setState(() {
      _period = value;
      _fromDate = start;
      _toDate = end;
    });
    await _loadData();
  }

  Future<List<Map<String, dynamic>>> _loadProfiles() async {
    final result = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      dynamic page;
      try {
        page = await widget.client
            .from('profiles')
            .select(
              'id,full_name,email,phone_number,city,state,profession,education,'
              'role,preacher_id,date_of_birth,created_at,geography_unit_id,'
              'geographic_unit:geographic_units!profiles_geography_unit_id_fkey(name,unit_type)',
            )
            .eq('preacher_id', widget.preacherCircleId)
            .order('full_name', ascending: true)
            .range(offset, offset + _pageSize - 1);
      } catch (_) {
        page = await widget.client
            .from('profiles')
            .select(
              'id,full_name,email,phone_number,city,state,profession,education,'
              'role,preacher_id,date_of_birth,created_at',
            )
            .eq('preacher_id', widget.preacherCircleId)
            .order('full_name', ascending: true)
            .range(offset, offset + _pageSize - 1);
      }
      final rows = (page as List<dynamic>).map((row) {
        final profile = Map<String, dynamic>.from(row as Map);
        final geo = profile['geographic_unit'];
        if (geo is Map) {
          final name = geo['name']?.toString() ?? '';
          final type = geo['unit_type']?.toString().replaceAll('_', ' ') ?? '';
          profile['geography_label'] = name.isEmpty
              ? ''
              : (type.isEmpty ? name : '$name ($type)');
        } else {
          profile['geography_label'] = '';
        }
        return profile;
      }).toList();
      result.addAll(rows);
      if (rows.length < _pageSize) break;
      offset += _pageSize;
    }
    return result;
  }

  Future<Map<String, List<Map<String, dynamic>>>> _loadEntries(
    List<Map<String, dynamic>> profiles,
  ) async {
    final byUser = <String, List<Map<String, dynamic>>>{};
    final ids = profiles
        .map((profile) => profile['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    for (var start = 0; start < ids.length; start += 100) {
      final batch = ids.skip(start).take(100).toList();
      var offset = 0;
      while (true) {
        final page = await widget.client
            .from('sadhana_entries')
            .select(_entryColumns)
            .inFilter('user_id', batch)
            .gte('entry_date', _date(_fromDate))
            .lte('entry_date', _date(_toDate))
            .order('entry_date', ascending: true)
            .range(offset, offset + 999);
        final rows = (page as List<dynamic>)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        for (final row in rows) {
          final id = row['user_id']?.toString() ?? '';
          (byUser[id] ??= <Map<String, dynamic>>[]).add(row);
        }
        if (rows.length < 1000) break;
        offset += 1000;
      }
    }
    return byUser;
  }

  Future<void> _loadData() async {
    final expectedUserId = widget.client.auth.currentUser?.id;
    if (widget.preacherCircleId.trim().isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'This preacher account is not linked to a circle.';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final profiles = await _loadProfiles();
      final entries = await _loadEntries(profiles);
      final loaded = profiles
          .map(
            (profile) => _ReportPerson(
              profile: profile,
              entries: entries[profile['id']?.toString() ?? ''] ?? const [],
            ),
          )
          .toList();
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      final validCities = <String>{
        'all',
        ...loaded
            .map((p) => p.profile['city']?.toString().trim() ?? '')
            .where((v) => v.isNotEmpty),
      };
      final validStates = <String>{
        'all',
        ...loaded
            .map((p) => p.profile['state']?.toString().trim() ?? '')
            .where((v) => v.isNotEmpty),
      };
      final validGeos = <String>{
        'all',
        ...loaded
            .map((p) => p.profile['geography_label']?.toString().trim() ?? '')
            .where((v) => v.isNotEmpty),
      };
      setState(() {
        _people = loaded;
        if (!validCities.contains(_city)) _city = 'all';
        if (!validStates.contains(_state)) _state = 'all';
        if (!validGeos.contains(_geography)) _geography = 'all';
        _isLoading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || widget.client.auth.currentUser?.id != expectedUserId) {
        return;
      }
      setState(() {
        _people = [];
        _isLoading = false;
        _error = error.toString();
      });
    }
  }

  int _minValue(TextEditingController controller) =>
      int.tryParse(controller.text.trim()) ?? 0;

  double _minDouble(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;

  List<_ReportPerson> get _filteredPeople {
    final query = _searchController.text.trim().toLowerCase();
    final cutoff = _toDate.subtract(const Duration(days: 7));
    return _people.where((person) {
      final profile = person.profile;
      final name = profile['full_name']?.toString() ?? '';
      final email = profile['email']?.toString() ?? '';
      final phone = profile['phone_number']?.toString() ?? '';
      final city = profile['city']?.toString() ?? '';
      final state = profile['state']?.toString() ?? '';
      final geographyLabel = profile['geography_label']?.toString() ?? '';
      if (query.isNotEmpty &&
          !'$name $email $phone $city $state $geographyLabel'
              .toLowerCase()
              .contains(query)) {
        return false;
      }
      if (_city != 'all' && city.toLowerCase() != _city.toLowerCase()) {
        return false;
      }
      if (_state != 'all' && state.toLowerCase() != _state.toLowerCase()) {
        return false;
      }
      if (_geography != 'all' &&
          geographyLabel.toLowerCase() != _geography.toLowerCase()) {
        return false;
      }
      final lastDate = person.latestEntryDate;
      final parsedLastDate = lastDate == null
          ? null
          : DateTime.tryParse(lastDate);
      final hasRecent =
          parsedLastDate != null &&
          !parsedLastDate.isBefore(
            DateTime(cutoff.year, cutoff.month, cutoff.day),
          );
      if (_activity == 'active' && !hasRecent) return false;
      if (_activity == 'inactive' && (hasRecent || person.entries.isEmpty)) {
        return false;
      }
      if (_activity == 'none' && person.entries.isNotEmpty) return false;
      if (person.daysLogged < _minValue(_minDaysController) ||
          person.totalRounds < _minValue(_minRoundsController) ||
          person.bookMinutes < _minValue(_minBookController) ||
          person.lectureMinutes < _minValue(_minLectureController) ||
          person.otherMinutes < _minValue(_minOtherController) ||
          person.shlokas < _minValue(_minShlokasController) ||
          person.totalScore < _minDouble(_minScoreController)) {
        return false;
      }
      if (_streakFreezeOnly && person.streakFreezeCount == 0) return false;
      if (_lockedOnly && person.lockedCount == 0) return false;
      return true;
    }).toList();
  }

  List<String> get _cities =>
      _people
          .map((p) => p.profile['city']?.toString().trim() ?? '')
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

  List<String> get _states =>
      _people
          .map((p) => p.profile['state']?.toString().trim() ?? '')
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

  List<String> get _geographies =>
      _people
          .map(
            (person) =>
                person.profile['geography_label']?.toString().trim() ?? '',
          )
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

  String _safeName(String value) => value
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');

  String _csvCell(Object? value) {
    var text = value?.toString() ?? '';
    if (RegExp(r'^[=+\-@\t\r]').hasMatch(text)) text = "'$text";
    return '"${text.replaceAll('"', '""')}"';
  }

  Future<void> _exportCsv() async {
    final people = _filteredPeople;
    if (people.isEmpty || _isExportingCsv) return;
    setState(() => _isExportingCsv = true);
    try {
      final buffer = StringBuffer('\uFEFF');
      final headers = [
        'devotee_name',
        'email',
        'phone_number',
        'city',
        'state',
        'geographic_area',
        'profession',
        'education',
        'report_from',
        'report_to',
        'period_days_logged',
        'period_total_rounds',
        'period_book_reading_minutes',
        'period_lecture_hearing_minutes',
        'period_other_hearing_minutes',
        'period_shlokas_memorized',
        'period_total_sukriti_points',
        'entry_date',
        'wake_up_time',
        'bed_time',
        'chanting_rounds',
        'sp_book_reading_minutes',
        'sp_lecture_hearing_minutes',
        'other_hearing_minutes',
        'shlokas_memorized',
        'calculated_score',
        'is_streak_freeze',
        'is_locked',
      ];
      buffer.writeln(headers.map(_csvCell).join(','));
      for (final person in people) {
        final profile = person.profile;
        final base = [
          profile['full_name'],
          profile['email'],
          profile['phone_number'],
          profile['city'],
          profile['state'],
          profile['geography_label'],
          profile['profession'],
          profile['education'],
          _date(_fromDate),
          _date(_toDate),
          person.daysLogged,
          person.totalRounds,
          person.bookMinutes,
          person.lectureMinutes,
          person.otherMinutes,
          person.shlokas,
          person.totalScore.toStringAsFixed(2),
        ];
        if (person.entries.isEmpty) {
          buffer.writeln(
            [
              ...base,
              '',
              '',
              '',
              '',
              '',
              '',
              '',
              '',
              '',
              '',
            ].map(_csvCell).join(','),
          );
        } else {
          for (final entry in person.entries) {
            buffer.writeln(
              [
                ...base,
                entry['entry_date'],
                entry['wake_up_time'],
                entry['bed_time'],
                entry['chanting_rounds'],
                entry['sp_book_reading_minutes'],
                entry['sp_lecture_hearing_minutes'],
                entry['other_hearing_minutes'],
                entry['shlokas_memorized'],
                entry['calculated_score'],
                entry['is_streak_freeze'],
                entry['is_locked'],
              ].map(_csvCell).join(','),
            );
          }
        }
      }
      final bytes = Uint8List.fromList(utf8.encode(buffer.toString()));
      final savedPath = await FileSaver.instance.saveToDownloads(
        name:
            'MySadhna_Circle_Daily_Detail_${_date(_fromDate)}_${_date(_toDate)}',
        bytes: bytes,
        fileExtension: 'csv',
        mimeType: MimeType.custom,
        customMimeType: 'text/csv;charset=utf-8',
        subfolder: 'My Sadhna',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            savedPath == null || savedPath.isEmpty
                ? 'CSV export started.'
                : 'CSV saved successfully.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('CSV export failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _isExportingCsv = false);
    }
  }

  pw.Widget _pdfMetric(String title, String value) => pw.Container(
    width: 118,
    padding: const pw.EdgeInsets.all(7),
    decoration: pw.BoxDecoration(
      color: PdfColors.orange50,
      border: pw.Border.all(color: PdfColors.orange100, width: 0.5),
      borderRadius: pw.BorderRadius.circular(5),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          title,
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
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

  Future<void> _exportPdf({_ReportPerson? singlePerson}) async {
    final people = singlePerson == null ? _filteredPeople : [singlePerson];
    if (people.isEmpty || _isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      final document = pw.Document();
      for (final person in people) {
        final profile = person.profile;
        final name = profile['full_name']?.toString().trim().isNotEmpty == true
            ? profile['full_name'].toString()
            : 'Devotee';
        final city = profile['city']?.toString() ?? '';
        final state = profile['state']?.toString() ?? '';
        final geography = profile['geography_label']?.toString() ?? '';
        final location = [
          city,
          state,
          geography,
        ].where((v) => v.trim().isNotEmpty).join(', ');
        final detailRows = person.entries.map((entry) {
          String shortTime(Object? value) {
            final text = value?.toString() ?? '';
            return text.length >= 5 ? text.substring(0, 5) : text;
          }

          return [
            entry['entry_date']?.toString() ?? '',
            shortTime(entry['wake_up_time']),
            shortTime(entry['bed_time']),
            entry['chanting_rounds']?.toString() ?? '0',
            entry['sp_book_reading_minutes']?.toString() ?? '0',
            entry['sp_lecture_hearing_minutes']?.toString() ?? '0',
            entry['other_hearing_minutes']?.toString() ?? '0',
            entry['shlokas_memorized']?.toString() ?? '0',
            entry['calculated_score']?.toString() ?? '0',
            entry['is_streak_freeze'] == true ? 'Yes' : '-',
            entry['is_locked'] == true ? 'Yes' : '-',
          ];
        }).toList();

        document.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4.landscape,
            maxPages: 100,
            margin: const pw.EdgeInsets.fromLTRB(25, 22, 25, 25),
            footer: (ctx) => pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'My Sadhna • Confidential devotee report',
                  style: const pw.TextStyle(
                    fontSize: 7,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.Text(
                  'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                  style: const pw.TextStyle(
                    fontSize: 7,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
            build: (ctx) => [
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 11,
                ),
                decoration: pw.BoxDecoration(
                  color: PdfColors.orange50,
                  border: pw.Border.all(color: PdfColors.orange100, width: 0.7),
                  borderRadius: pw.BorderRadius.circular(8),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      name,
                      style: pw.TextStyle(
                        fontSize: 19,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.brown900,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      'Sadhana Report • ${DateFormat('dd MMM yyyy').format(_fromDate)} to ${DateFormat('dd MMM yyyy').format(_toDate)}',
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.brown700,
                      ),
                    ),
                    if (location.isNotEmpty)
                      pw.Text(
                        'Location: $location',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey700,
                        ),
                      ),
                    if ((profile['phone_number']?.toString() ?? '').isNotEmpty)
                      pw.Text(
                        'Phone: ${profile['phone_number']}',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey700,
                        ),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(height: 9),
              pw.Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _pdfMetric('Days offered', '${person.daysLogged}'),
                  _pdfMetric('Total rounds', '${person.totalRounds}'),
                  _pdfMetric('Book reading', '${person.bookMinutes} min'),
                  _pdfMetric('SP lecture', '${person.lectureMinutes} min'),
                  _pdfMetric('Other hearing', '${person.otherMinutes} min'),
                  _pdfMetric('Shlokas', '${person.shlokas}'),
                  _pdfMetric('Total SP', person.totalScore.toStringAsFixed(1)),
                  _pdfMetric('Streak freezes', '${person.streakFreezeCount}'),
                ],
              ),
              pw.SizedBox(height: 10),
              pw.Text(
                'Daily Sadhana Entries',
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.brown900,
                ),
              ),
              pw.SizedBox(height: 5),
              if (detailRows.isEmpty)
                pw.Text(
                  'No Sadhana entries in the selected period.',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                )
              else
                pw.TableHelper.fromTextArray(
                  headers: [
                    'Date',
                    'Wake',
                    'Bed',
                    'Rounds',
                    'Book min',
                    'Lecture min',
                    'Other min',
                    'Shlokas',
                    'SP',
                    'Freeze',
                    'Locked',
                  ],
                  data: detailRows,
                  headerStyle: pw.TextStyle(
                    fontSize: 7,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                  headerDecoration: const pw.BoxDecoration(
                    color: PdfColors.brown700,
                  ),
                  cellStyle: const pw.TextStyle(fontSize: 6.5),
                  cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 4,
                  ),
                  cellAlignment: pw.Alignment.center,
                  oddRowDecoration: const pw.BoxDecoration(
                    color: PdfColors.orange50,
                  ),
                  border: pw.TableBorder.all(
                    color: PdfColors.grey300,
                    width: 0.35,
                  ),
                ),
            ],
          ),
        );
      }

      final bytes = await document.save();
      final prefix = singlePerson == null
          ? 'Circle'
          : _safeName(singlePerson.name);
      await FileSaver.instance.saveToDownloads(
        name: 'MySadhna_${prefix}_Report_${_date(_fromDate)}_${_date(_toDate)}',
        bytes: bytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
        subfolder: 'My Sadhna',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            singlePerson == null
                ? 'Combined PDF saved for ${people.length} counselees.'
                : 'PDF saved for ${singlePerson.name}.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF export failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
    }
  }

  Widget _numberFilter(String label, TextEditingController controller) =>
      SizedBox(
        width: 148,
        child: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
      );

  Widget _dropdownFilter({
    required String label,
    required String value,
    required List<String> values,
    required String Function(String) labelBuilder,
    required ValueChanged<String?> onChanged,
  }) => SizedBox(
    width: 190,
    child: DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      items: values
          .map(
            (item) => DropdownMenuItem<String>(
              value: item,
              child: Text(labelBuilder(item), overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: onChanged,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPeople;
    final cities = ['all', ..._cities];
    final states = ['all', ..._states];
    final geographies = ['all', ..._geographies];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Preacher Reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh reports',
            onPressed: _isLoading ? null : _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 38),
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _loadData,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1400),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Report period',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 210,
                                      child: DropdownButtonFormField<String>(
                                        value: _period,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Quick period',
                                          isDense: true,
                                          border: OutlineInputBorder(),
                                        ),
                                        items: const [
                                          DropdownMenuItem(
                                            value: 'last7',
                                            child: Text('Last 7 days'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'last30',
                                            child: Text('Last 30 days'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'thisMonth',
                                            child: Text('This month'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'lastMonth',
                                            child: Text('Last month'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'thisFY',
                                            child: Text(
                                              'Current financial year',
                                            ),
                                          ),
                                          DropdownMenuItem(
                                            value: 'lastFY',
                                            child: Text(
                                              'Previous financial year',
                                            ),
                                          ),
                                          DropdownMenuItem(
                                            value: 'custom',
                                            child: Text('Custom range…'),
                                          ),
                                        ],
                                        onChanged: (value) {
                                          if (value != null)
                                            _applyPeriod(value);
                                        },
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () => _applyPeriod('custom'),
                                      icon: const Icon(Icons.date_range),
                                      label: Text(
                                        '${DateFormat('dd MMM yyyy').format(_fromDate)} – ${DateFormat('dd MMM yyyy').format(_toDate)}',
                                      ),
                                    ),
                                  ],
                                ),
                                const Divider(height: 24),
                                const Text(
                                  'Advanced filters',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _searchController,
                                  decoration: const InputDecoration(
                                    labelText:
                                        'Search name, email, phone or location',
                                    prefixIcon: Icon(Icons.search),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    _dropdownFilter(
                                      label: 'State',
                                      value: _state,
                                      values: states,
                                      labelBuilder: (v) =>
                                          v == 'all' ? 'All states' : v,
                                      onChanged: (v) =>
                                          setState(() => _state = v ?? 'all'),
                                    ),
                                    _dropdownFilter(
                                      label: 'City / town / village',
                                      value: _city,
                                      values: cities,
                                      labelBuilder: (v) =>
                                          v == 'all' ? 'All locations' : v,
                                      onChanged: (v) =>
                                          setState(() => _city = v ?? 'all'),
                                    ),
                                    _dropdownFilter(
                                      label: 'Local area',
                                      value: _geography,
                                      values: geographies,
                                      labelBuilder: (v) =>
                                          v == 'all' ? 'All local areas' : v,
                                      onChanged: (v) => setState(
                                        () => _geography = v ?? 'all',
                                      ),
                                    ),
                                    _dropdownFilter(
                                      label: 'Activity',
                                      value: _activity,
                                      values: const [
                                        'all',
                                        'active',
                                        'inactive',
                                        'none',
                                      ],
                                      labelBuilder: (v) => switch (v) {
                                        'active' => 'Active (last 7 days)',
                                        'inactive' => 'Inactive (7+ days)',
                                        'none' => 'No entry in period',
                                        _ => 'All activity',
                                      },
                                      onChanged: (v) => setState(
                                        () => _activity = v ?? 'all',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    _numberFilter(
                                      'Min days offered',
                                      _minDaysController,
                                    ),
                                    _numberFilter(
                                      'Min total rounds',
                                      _minRoundsController,
                                    ),
                                    _numberFilter(
                                      'Min book minutes',
                                      _minBookController,
                                    ),
                                    _numberFilter(
                                      'Min lecture minutes',
                                      _minLectureController,
                                    ),
                                    _numberFilter(
                                      'Min other hearing',
                                      _minOtherController,
                                    ),
                                    _numberFilter(
                                      'Min shlokas',
                                      _minShlokasController,
                                    ),
                                    _numberFilter(
                                      'Min total SP',
                                      _minScoreController,
                                    ),
                                  ],
                                ),
                                Wrap(
                                  spacing: 14,
                                  children: [
                                    FilterChip(
                                      label: const Text(
                                        'Has streak-freeze entry',
                                      ),
                                      selected: _streakFreezeOnly,
                                      onSelected: (value) => setState(
                                        () => _streakFreezeOnly = value,
                                      ),
                                    ),
                                    FilterChip(
                                      label: const Text('Has locked entry'),
                                      selected: _lockedOnly,
                                      onSelected: (value) =>
                                          setState(() => _lockedOnly = value),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => setState(() {
                                        _searchController.clear();
                                        _minDaysController.clear();
                                        _minRoundsController.clear();
                                        _minBookController.clear();
                                        _minLectureController.clear();
                                        _minOtherController.clear();
                                        _minShlokasController.clear();
                                        _minScoreController.clear();
                                        _city = 'all';
                                        _state = 'all';
                                        _geography = 'all';
                                        _activity = 'all';
                                        _streakFreezeOnly = false;
                                        _lockedOnly = false;
                                      }),
                                      icon: const Icon(Icons.clear_all),
                                      label: const Text('Clear filters'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _summaryChip(
                              'Circle counselees',
                              '${_people.length}',
                            ),
                            _summaryChip(
                              'Matching filters',
                              '${filtered.length}',
                            ),
                            _summaryChip(
                              'Days in period',
                              '${_toDate.difference(_fromDate).inDays + 1}',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            FilledButton.icon(
                              onPressed: filtered.isEmpty || _isExportingPdf
                                  ? null
                                  : () => _exportPdf(),
                              icon: _isExportingPdf
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.picture_as_pdf),
                              label: Text(
                                _isExportingPdf
                                    ? 'Preparing PDF…'
                                    : 'Export combined PDF (${filtered.length})',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: filtered.isEmpty || _isExportingCsv
                                  ? null
                                  : _exportCsv,
                              icon: _isExportingCsv
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.table_view),
                              label: Text(
                                _isExportingCsv
                                    ? 'Preparing CSV…'
                                    : 'Export Excel-compatible CSV',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (filtered.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(
                                child: Text(
                                  'No counselees match these filters.',
                                ),
                              ),
                            ),
                          )
                        else
                          ...filtered.map((person) => _personCard(person)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _summaryChip(String label, String value) => Chip(
    avatar: const Icon(Icons.insights, size: 17),
    label: Text('$label: $value'),
  );

  Widget _personCard(_ReportPerson person) {
    final profile = person.profile;
    final name = profile['full_name']?.toString() ?? 'Devotee';
    final city = profile['city']?.toString() ?? '';
    final state = profile['state']?.toString() ?? '';
    final geography = profile['geography_label']?.toString() ?? '';
    final location = [
      city,
      state,
      geography,
    ].where((v) => v.trim().isNotEmpty).join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(child: Icon(Icons.person_outline)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        location.isEmpty ? 'Location not set' : location,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _isExportingPdf
                      ? null
                      : () => _exportPdf(singlePerson: person),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('PDF'),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 5,
              children: [
                _smallMetric('${person.daysLogged} days'),
                _smallMetric('${person.totalRounds} rounds'),
                _smallMetric('${person.bookMinutes} book min'),
                _smallMetric('${person.lectureMinutes} lecture min'),
                _smallMetric('${person.otherMinutes} other min'),
                _smallMetric('${person.shlokas} shlokas'),
                _smallMetric('${person.totalScore.toStringAsFixed(1)} SP'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _smallMetric(String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      value,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
}

class _ReportPerson {
  final Map<String, dynamic> profile;
  final List<Map<String, dynamic>> entries;

  const _ReportPerson({required this.profile, required this.entries});

  String get name => profile['full_name']?.toString() ?? 'Devotee';
  String? get latestEntryDate =>
      entries.isEmpty ? null : entries.last['entry_date']?.toString();
  int get daysLogged => entries
      .map((e) => e['entry_date']?.toString())
      .whereType<String>()
      .toSet()
      .length;
  int _sum(String key) => entries.fold<int>(
    0,
    (sum, entry) => sum + ((entry[key] as num?)?.toInt() ?? 0),
  );
  int get totalRounds => _sum('chanting_rounds');
  int get bookMinutes => _sum('sp_book_reading_minutes');
  int get lectureMinutes => _sum('sp_lecture_hearing_minutes');
  int get otherMinutes => _sum('other_hearing_minutes');
  int get shlokas => _sum('shlokas_memorized');
  double get totalScore => entries.fold<double>(
    0,
    (sum, entry) =>
        sum + ((entry['calculated_score'] as num?)?.toDouble() ?? 0),
  );
  int get streakFreezeCount =>
      entries.where((e) => e['is_streak_freeze'] == true).length;
  int get lockedCount => entries.where((e) => e['is_locked'] == true).length;
}
