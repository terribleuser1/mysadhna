import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/admin_control_center_screen.dart';
import 'package:my_sadhna/donation_manager_workspace.dart';
import 'package:my_sadhna/role_permission_management_screen.dart';
import 'package:my_sadhna/staff_workspace_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RequestInspector = dynamic Function(
  String method,
  Uri uri,
  Map<String, dynamic> body,
);

class _StubHttpClient extends http.BaseClient {
  final RequestInspector inspector;

  _StubHttpClient(this.inspector);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var body = <String, dynamic>{};
    if (request is http.Request && request.body.isNotEmpty) {
      final decoded = jsonDecode(request.body);
      if (decoded is Map<String, dynamic>) {
        body = decoded;
      }
    }
    final payload = inspector(request.method, request.url, body);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
      request: request,
    );
  }
}

SupabaseClient _buildStubClient(RequestInspector inspector) {
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _StubHttpClient(inspector),
  );
}

void main() {
  group('Accountant & donation workspace authorization', () {
    testWidgets(
      'DonationManagerAppBarButton ignores stale super_admin userRole and uses RPCs + refreshes on didUpdateWidget',
      (tester) async {
        var canView = false;
        final clientA = _buildStubClient((method, uri, body) {
          if (uri.path.endsWith('/my_sadhna_can_view_donations'))
            return canView;
          return false;
        });
        final clientB = _buildStubClient((method, uri, body) {
          if (uri.path.endsWith('/my_sadhna_can_view_donations')) return true;
          return false;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  DonationManagerAppBarButton(
                    client: clientA,
                    userRole: 'super_admin',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byIcon(Icons.volunteer_activism_outlined), findsNothing);

        // Switching to an Accountant client updates the button on didUpdateWidget.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  DonationManagerAppBarButton(
                    client: clientB,
                    userRole: 'counselee',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byIcon(Icons.volunteer_activism_outlined), findsOneWidget);
      },
    );

    testWidgets(
      'DonationManagerWorkspaceScreen fails closed on direct navigation when unauthorized',
      (tester) async {
        final client = _buildStubClient((method, uri, body) => false);

        await tester.pumpWidget(
          MaterialApp(
            home: DonationManagerWorkspaceScreen(
              client: client,
              userRole: 'super_admin',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.text('Donation access could not be verified.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'DonationManagerWorkspaceScreen allows Accountant donation ledger with granted columns only and hides manager assignment',
      (tester) async {
        String? donationSelectParam;
        final client = _buildStubClient((method, uri, body) {
          if (uri.path.contains('/rest/v1/rpc/')) {
            final rpc = uri.path.split('/rest/v1/rpc/').last;
            if (rpc == 'my_sadhna_can_view_donations') return true;
            if (rpc == 'my_sadhna_can_add_donations') return true;
            if (rpc == 'my_sadhna_can_edit_donations') return true;
            if (rpc == 'my_sadhna_is_super_admin') return false;
            return const <dynamic>[];
          }
          if (uri.path.endsWith('/rest/v1/devotee_donations')) {
            donationSelectParam = uri.queryParameters['select'];
            return [
              {
                'id': '11111111-1111-4111-8111-111111111111',
                'devotee_id': null,
                'amount': 501,
                'donation_date': '2026-11-27',
                'purpose': 'Nitya Seva',
                'receipt_number': 'MS-2026-0001',
                'primary_geography_unit_id': null,
                'detail_geography_unit_id': null,
                'preacher_circle_id': null,
              },
            ];
          }
          return const <dynamic>[];
        });

        await tester.pumpWidget(
          MaterialApp(
            home: DonationManagerWorkspaceScreen(
              client: client,
              userRole: 'counselee',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('Private Donation Workspace'), findsOneWidget);
        expect(find.text('₹ 501.00'), findsOneWidget);
        expect(find.textContaining('Anonymous contribution'), findsOneWidget);
        expect(find.byTooltip('Appoint Donation Manager'), findsNothing);
        expect(donationSelectParam, isNotNull);
        expect(donationSelectParam, isNot(contains('currency')));
        expect(donationSelectParam, isNot(contains('payment_method')));
        expect(donationSelectParam, isNot(contains('status')));
      },
    );

    testWidgets(
      'AdminControlCenterScreen and RolePermissionManagementScreen deny direct navigation by Accountant',
      (tester) async {
        final client = _buildStubClient((method, uri, body) => false);

        await tester.pumpWidget(
          MaterialApp(
            home: AdminControlCenterScreen(client: client, userRole: 'admin'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Administrator access is required.'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(home: RolePermissionManagementScreen(client: client)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.textContaining('Super Admin access is required'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'StaffWorkspaceAppBarButton stays hidden for Accountant with no staff permissions',
      (tester) async {
        final client = _buildStubClient((method, uri, body) {
          if (uri.path.contains('/rest/v1/rpc/')) return false;
          return const <dynamic>[];
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  StaffWorkspaceAppBarButton(
                    client: client,
                    userRole: 'counselee',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byTooltip('Staff Workspace'), findsNothing);
      },
    );
  });
}
