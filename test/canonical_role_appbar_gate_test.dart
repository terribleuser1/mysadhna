import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _RpcResponder = dynamic Function(String rpcName);

class _StubClient extends http.BaseClient {
  _StubClient(this.responder);

  final _RpcResponder responder;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    dynamic payload = false;
    if (request.url.path.contains('/rest/v1/rpc/')) {
      final rpcName = request.url.path.split('/rest/v1/rpc/').last;
      payload = responder(rpcName);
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

SupabaseClient _buildClient(_RpcResponder responder) {
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _StubClient(responder),
  );
}

void main() {
  testWidgets(
    'RolePermissionAppBarButton and AdminControlCenterAppBarButton ignore stale userRole and gate on canonical RPCs',
    (tester) async {
      final deniedClient = _buildClient((_) => false);
      final adminClient = _buildClient(
        (rpcName) => rpcName == 'my_sadhna_is_admin',
      );
      final superAdminClient = _buildClient(
        (rpcName) =>
            rpcName == 'my_sadhna_is_admin' ||
            rpcName == 'my_sadhna_is_super_admin',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                RolePermissionAppBarButton(client: deniedClient),
                AdminControlCenterAppBarButton(
                  client: deniedClient,
                  userRole: 'super_admin',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Roles & Permissions'), findsNothing);
      expect(find.byTooltip('Central Admin Control Center'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                RolePermissionAppBarButton(client: adminClient),
                AdminControlCenterAppBarButton(
                  client: adminClient,
                  userRole: 'counselee',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Roles & Permissions'), findsNothing);
      expect(find.byTooltip('Central Admin Control Center'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                RolePermissionAppBarButton(client: superAdminClient),
                AdminControlCenterAppBarButton(
                  client: superAdminClient,
                  userRole: 'counselee',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Roles & Permissions'), findsOneWidget);
      expect(find.byTooltip('Central Admin Control Center'), findsOneWidget);
    },
  );
}
