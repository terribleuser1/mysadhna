import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/geography_cascade_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _GeographyStubHttpClient extends http.BaseClient {
  _GeographyStubHttpClient(this.units);

  final List<Map<String, dynamic>> units;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    dynamic payload = const <dynamic>[];
    if (request.url.path.endsWith('/rest/v1/geographic_units')) {
      final params = request.url.queryParameters;
      var filtered = units.toList();

      final idFilter = params['id'];
      if (idFilter != null && idFilter.startsWith('eq.')) {
        final targetId = idFilter.substring(3);
        filtered = filtered.where((row) => row['id'] == targetId).toList();
      } else if (idFilter != null && idFilter.startsWith('in.(')) {
        final ids = idFilter
            .substring(4, idFilter.length - 1)
            .split(',')
            .map((value) => value.replaceAll('"', '').trim())
            .toSet();
        filtered = filtered.where((row) => ids.contains(row['id'])).toList();
      }

      final parentFilter = params['parent_id'];
      if (parentFilter != null && parentFilter.startsWith('eq.')) {
        final targetParent = parentFilter.substring(3);
        filtered = filtered
            .where((row) => row['parent_id'] == targetParent)
            .toList();
      }

      final typeFilter = params['unit_type'];
      if (typeFilter != null && typeFilter.startsWith('eq.')) {
        final targetType = typeFilter.substring(3);
        filtered = filtered
            .where((row) => row['unit_type'] == targetType)
            .toList();
      } else if (typeFilter != null && typeFilter.startsWith('in.(')) {
        final types = typeFilter
            .substring(4, typeFilter.length - 1)
            .split(',')
            .map((value) => value.replaceAll('"', '').trim())
            .toSet();
        filtered = filtered
            .where((row) => types.contains(row['unit_type']))
            .toList();
      }

      final activeFilter = params['is_active'];
      if (activeFilter == 'eq.true') {
        filtered = filtered.where((row) => row['is_active'] == true).toList();
      }

      if (request.headers['accept']?.contains('vnd.pgrst.object') == true) {
        payload = filtered.isEmpty ? null : filtered.first;
      } else {
        payload = filtered;
      }
    }

    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
      request: request,
    );
  }
}

SupabaseClient _buildStubClient(List<Map<String, dynamic>> units) {
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _GeographyStubHttpClient(units),
  );
}

void main() {
  setUp(GeographyCascadePicker.clearCache);

  testWidgets(
    'auto-selects sole active state and reports stateName on district selection',
    (tester) async {
      final client = _buildStubClient(const [
        {
          'id': 'state-rj',
          'parent_id': null,
          'name': 'Rajasthan',
          'local_name': null,
          'unit_type': 'state',
          'lgd_code': '8',
          'code_source': 'lgd',
          'is_active': true,
          'is_provisional': false,
        },
        {
          'id': 'dist-jpr',
          'parent_id': 'state-rj',
          'name': 'Jaipur',
          'local_name': null,
          'unit_type': 'district',
          'lgd_code': '110',
          'code_source': 'lgd',
          'is_active': true,
          'is_provisional': false,
        },
      ]);

      GeographySelection? latestSelection;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GeographyCascadePicker(
                client: client,
                onChanged: (_) {},
                onSelectionChanged: (selection) => latestSelection = selection,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rajasthan'), findsOneWidget);

      await tester.tap(find.text('Choose district'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jaipur'));
      await tester.pumpAndSettle();

      expect(latestSelection, isNotNull);
      expect(latestSelection!.stateId, 'state-rj');
      expect(latestSelection!.stateName, 'Rajasthan');
      expect(latestSelection!.districtName, 'Jaipur');
      expect(latestSelection!.path, 'Rajasthan › Jaipur');
    },
  );

  testWidgets(
    'supports multiple states, ignores provisional states, and restores non-Rajasthan initialUnitId',
    (tester) async {
      final client = _buildStubClient(const [
        {
          'id': 'state-rj',
          'parent_id': null,
          'name': 'Rajasthan',
          'local_name': null,
          'unit_type': 'state',
          'lgd_code': '8',
          'code_source': 'lgd',
          'is_active': true,
          'is_provisional': false,
        },
        {
          'id': 'state-up',
          'parent_id': null,
          'name': 'Uttar Pradesh',
          'local_name': null,
          'unit_type': 'state',
          'lgd_code': '9',
          'code_source': 'lgd',
          'is_active': true,
          'is_provisional': false,
        },
        {
          'id': 'state-prov',
          'parent_id': null,
          'name': 'Draft State',
          'local_name': null,
          'unit_type': 'state',
          'lgd_code': null,
          'code_source': 'manual',
          'is_active': true,
          'is_provisional': true,
        },
        {
          'id': 'dist-mtr',
          'parent_id': 'state-up',
          'name': 'Mathura',
          'local_name': null,
          'unit_type': 'district',
          'lgd_code': '165',
          'code_source': 'lgd',
          'is_active': true,
          'is_provisional': false,
        },
        {
          'id': 'teh-vrn',
          'parent_id': 'dist-mtr',
          'name': 'Vrindavan',
          'local_name': null,
          'unit_type': 'tehsil',
          'lgd_code': '901',
          'code_source': 'manual',
          'is_active': true,
          'is_provisional': false,
        },
      ]);

      GeographySelection? latestSelection;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GeographyCascadePicker(
                client: client,
                initialUnitId: 'teh-vrn',
                onChanged: (_) {},
                onSelectionChanged: (selection) => latestSelection = selection,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(latestSelection, isNotNull);
      expect(latestSelection!.stateId, 'state-up');
      expect(latestSelection!.stateName, 'Uttar Pradesh');
      expect(latestSelection!.districtName, 'Mathura');
      expect(latestSelection!.selectedName, 'Vrindavan');
      expect(latestSelection!.path, 'Uttar Pradesh › Mathura › Vrindavan');

      await tester.tap(find.text('Uttar Pradesh'));
      await tester.pumpAndSettle();
      expect(find.text('Draft State'), findsNothing);
      expect(find.text('Rajasthan'), findsOneWidget);
    },
  );
}
