import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/communications_calendar_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _RpcHandler = dynamic Function(String rpc, Map<String, dynamic> body);

class _CalendarStubHttpClient extends http.BaseClient {
  _CalendarStubHttpClient({
    required this.onRpc,
    required this.states,
    required this.calendarRegions,
  });

  final _RpcHandler onRpc;
  final List<Map<String, dynamic>> states;
  final List<String> calendarRegions;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var body = <String, dynamic>{};
    if (request is http.Request && request.body.isNotEmpty) {
      final decoded = jsonDecode(request.body);
      if (decoded is Map<String, dynamic>) {
        body = decoded;
      }
    }

    dynamic payload = const <dynamic>[];
    if (request.url.path.contains('/rest/v1/rpc/')) {
      final rpc = request.url.path.split('/rest/v1/rpc/').last;
      payload = onRpc(rpc, body);
    } else if (request.url.path.endsWith('/rest/v1/geographic_units')) {
      payload = states;
    } else if (request.url.path.endsWith(
      '/rest/v1/my_sadhna_vaishnava_calendar_days',
    )) {
      payload = calendarRegions
          .map((code) => <String, dynamic>{'region_code': code})
          .toList();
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

SupabaseClient _createStubClient({
  required _RpcHandler onRpc,
  List<Map<String, dynamic>> states = const [],
  List<String> calendarRegions = const ['IN-RJ'],
}) {
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _CalendarStubHttpClient(
      onRpc: onRpc,
      states: states,
      calendarRegions: calendarRegions,
    ),
  );
}

void main() {
  testWidgets(
    'Super Admin can map a new state calendar region and switch regions',
    (tester) async {
      String? mappedStateId;
      String? mappedRegionCode;
      final requestedCalendarRegions = <String>[];

      final client = _createStubClient(
        states: const [
          {'id': 'state-rj', 'name': 'Rajasthan', 'lgd_code': '8'},
          {'id': 'state-up', 'name': 'Uttar Pradesh', 'lgd_code': '9'},
        ],
        calendarRegions: const ['IN-RJ', 'IN-UP'],
        onRpc: (rpc, body) {
          switch (rpc) {
            case 'my_sadhna_get_communications_capabilities':
              return {
                'is_super_admin': true,
                'can_create_comments': false,
                'can_create_announcements': false,
                'can_create_events': false,
                'can_manage_calendar': true,
              };
            case 'my_sadhna_get_my_calendar_region':
              return [
                {
                  'region_code': 'IN-RJ',
                  'region_name': 'Rajasthan',
                  'calendar_data_available': true,
                },
              ];
            case 'my_sadhna_list_vaishnava_calendar_days':
              final code = body['p_region_code']?.toString() ?? '';
              requestedCalendarRegions.add(code);
              return const <dynamic>[];
            case 'my_sadhna_admin_set_calendar_region':
              mappedStateId = body['p_state_geography_unit_id']?.toString();
              mappedRegionCode = body['p_region_code']?.toString();
              return null;
            default:
              return const <dynamic>[];
          }
        },
      );

      await tester.pumpWidget(
        MaterialApp(home: CommunicationsCalendarScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Map state to calendar region'), findsOneWidget);
      expect(find.text('Admin calendar region view'), findsOneWidget);
      expect(requestedCalendarRegions, contains('IN-RJ'));

      await tester.tap(find.byTooltip('Map state to calendar region'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rajasthan').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uttar Pradesh').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), 'IN-UP');
      await tester.tap(find.text('Save mapping'));
      await tester.pumpAndSettle();

      expect(mappedStateId, 'state-up');
      expect(mappedRegionCode, 'IN-UP');
      expect(requestedCalendarRegions, contains('IN-UP'));
    },
  );

  testWidgets(
    'non-admin devotee does not see calendar admin region mapping controls',
    (tester) async {
      final client = _createStubClient(
        onRpc: (rpc, body) {
          switch (rpc) {
            case 'my_sadhna_get_communications_capabilities':
              return {
                'is_super_admin': false,
                'can_create_comments': false,
                'can_create_announcements': false,
                'can_create_events': false,
                'can_manage_calendar': false,
              };
            case 'my_sadhna_get_my_calendar_region':
              return [
                {
                  'region_code': 'IN-RJ',
                  'region_name': 'Rajasthan',
                  'calendar_data_available': false,
                },
              ];
            default:
              return const <dynamic>[];
          }
        },
      );

      await tester.pumpWidget(
        MaterialApp(home: CommunicationsCalendarScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Map state to calendar region'), findsNothing);
      expect(find.byTooltip('Manage selected date'), findsNothing);
      expect(find.text('Admin calendar region view'), findsNothing);
    },
  );
}
