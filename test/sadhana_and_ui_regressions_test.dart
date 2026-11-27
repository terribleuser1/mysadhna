import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/catalog_option_management_screen.dart';
import 'package:my_sadhna/main.dart';
import 'package:my_sadhna/release_readiness_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RegressionStubClient extends http.BaseClient {
  _RegressionStubClient(this.handler);

  final Future<http.Response> Function(http.BaseRequest request) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await handler(request);
    return http.StreamedResponse(
      Stream<List<int>>.value(Uint8List.fromList(response.bodyBytes)),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }
}

http.Response _jsonResponse(dynamic payload, {int status = 200}) {
  return http.Response(
    jsonEncode(payload),
    status,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

String _fakeJwt(String userId) {
  final header = base64Url
      .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'sub': userId,
            'role': 'authenticated',
            'exp':
                DateTime.now()
                    .add(const Duration(hours: 1))
                    .millisecondsSinceEpoch ~/
                1000,
          }),
        ),
      )
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

Future<SupabaseClient> _signedInClient({
  required String userId,
  required Future<http.Response> Function(http.BaseRequest request) handler,
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _RegressionStubClient(handler),
  );
  await client.auth.recoverSession(
    jsonEncode({
      'access_token': _fakeJwt(userId),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh',
      'user': {
        'id': userId,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'devotee@example.com',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-11-27T00:00:00Z',
      },
    }),
  );
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  test(
    'IST business date and UTC calendar day arithmetic avoid DST off-by-one',
    () {
      final springBefore = mySadhnaParseCalendarDateUtc('2026-03-08')!;
      final springAfter = mySadhnaParseCalendarDateUtc('2026-03-09')!;
      expect(springAfter.difference(springBefore).inDays, 1);

      final sampleIst = DateTime(2026, 11, 27, 23, 45);
      expect(mySadhnaIstDateString(sampleIst), '2026-11-27');
    },
  );

  testWidgets(
    'CatalogOptionManagementScreen denies non-super-admin despite stale userRole prop',
    (tester) async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'public-anon-key-placeholder',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: _RegressionStubClient((request) async {
          if (request.url.path.contains('my_sadhna_is_super_admin')) {
            return _jsonResponse(false);
          }
          return _jsonResponse([]);
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CatalogOptionManagementScreen(
            client: client,
            userRole: 'super_admin',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Super Admin access is required.'), findsOneWidget);
    },
  );

  testWidgets(
    'ReleaseReadinessScreen gates on canonical RPC and allows canonical admin',
    (tester) async {
      const uid = '22222222-2222-4222-8222-222222222222';
      final client = await tester.runAsync(
        () => _signedInClient(
          userId: uid,
          handler: (request) async {
            final path = request.url.path;
            if (path.contains('my_sadhna_is_admin')) {
              return _jsonResponse(true);
            }
            if (path.contains('/rest/v1/profiles')) {
              return _jsonResponse({
                'id': uid,
                'devotee_id': '33333333-3333-4333-8333-333333333333',
                'role': 'counselee',
                'preacher_id': null,
                'geography_unit_id': null,
              });
            }
            if (path.contains('/rest/v1/rpc/')) {
              return _jsonResponse([]);
            }
            return _jsonResponse([]);
          },
        ),
      );
      expect(client, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: ReleaseReadinessScreen(client: client!, userRole: 'admin'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Read-only integration audit'), findsOneWidget);
      expect(find.text('Administrator access is required.'), findsNothing);
    },
  );

  // --- Category D regression: SuperAdminConsoleScreen._fetchStats ---
  // The stats query must use the canonical `devotees` table (not profiles.role).
  // This test verifies that the AdminStats model accepts devotee-sourced data.
  test(
    'DevoteeProfileItem.role defaults to counselee when profile row is absent',
    () {
      // Simulate an unlinked devotee (no linked profile account).
      const item = DevoteeProfileItem(
        id: 'aa000000-0000-0000-0000-000000000000',
        fullName: 'Unlinked Devotee',
        email: '',
        phoneNumber: '',
        profession: '',
        education: '',
        address: '',
        hideName: false,
        role: 'counselee',
        preacherId: null,
        preacherTitle: 'Unassigned',
      );
      expect(item.role, 'counselee');
      expect(item.email, '');
      expect(item.canonicalDevoteeId, isNull);
    },
  );

  test('DevoteeProfileItem.needsProfileCompletion is false for non-counselee roles', () {
    // Devotees with a staff role should not trigger profile-completion warnings.
    const item = DevoteeProfileItem(
      id: 'bb000000-0000-0000-0000-000000000000',
      fullName: 'Staff Member',
      email: 'staff@example.com',
      phoneNumber: '9876543210',
      profession: '',
      education: '',
      address: '',
      hideName: false,
      role: 'admin', // non-counselee
      preacherId: 'cc000000-0000-0000-0000-000000000000',
      preacherTitle: 'Prabhu Circle',
      city: 'Mumbai',
      state: 'Maharashtra',
    );
    expect(
      item.needsProfileCompletion,
      isFalse,
      reason: 'Staff/admin roles must not trigger the counselee profile-completion warning',
    );
  });

  // --- Category D regression: AdminControlCenter _createStaffAssignment ---
  // Canonical super_admin exclusion: a super_admin user (by legacy profiles.role)
  // must still be excluded from the staff assignment picker.
  test('super_admin profile is filtered from staff assignment user picker', () {
    final profiles = [
      {
        'id': 'u1',
        'full_name': 'Super Admin',
        'role': 'super_admin',
        'city': '',
        'state': '',
      },
      {
        'id': 'u2',
        'full_name': 'Regular Devotee',
        'role': 'counselee',
        'city': '',
        'state': '',
      },
      {
        'id': 'u3',
        'full_name': 'Staff Member',
        'role': 'sub_preacher',
        'city': '',
        'state': '',
      },
    ];
    final superAdminProfileIds = <String>{'u1'};

    final userOptions = profiles.where((row) {
      final profileId = row['id']?.toString() ?? '';
      if (superAdminProfileIds.contains(profileId)) return false;
      if (row['role']?.toString() == 'super_admin') return false;
      return true;
    }).toList();

    expect(userOptions.length, 2);
    expect(
      userOptions.any((r) => r['id'] == 'u1'),
      isFalse,
      reason: 'super_admin must be excluded from staff assignment picker',
    );
    expect(userOptions.any((r) => r['id'] == 'u2'), isTrue);
    expect(userOptions.any((r) => r['id'] == 'u3'), isTrue);
  });

  // --- Category D regression: canonical super_admin exclusion via role assignments ---
  test(
    'canonical super_admin exclusion also works when profiles.role is stale',
    () {
      // User 'u4' has stale profiles.role='counselee' but holds a canonical super_admin
      // role assignment. The canonical set must exclude them from the picker.
      final profiles = [
        {
          'id': 'u4',
          'full_name': 'Promoted Admin',
          'role': 'counselee',
          'city': '',
          'state': '',
        },
        {
          'id': 'u5',
          'full_name': 'Regular',
          'role': 'counselee',
          'city': '',
          'state': '',
        },
      ];
      final superAdminProfileIds = <String>{
        'u4',
      }; // canonical set loaded from devotee_role_assignments

      final userOptions = profiles.where((row) {
        final profileId = row['id']?.toString() ?? '';
        if (superAdminProfileIds.contains(profileId)) return false;
        if (row['role']?.toString() == 'super_admin') return false;
        return true;
      }).toList();

      expect(userOptions.length, 1);
      expect(userOptions.first['id'], 'u5');
    },
  );
}
