import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:my_sadhna/additional_guidance_screen.dart';
import 'package:my_sadhna/assisted_sadhana_workspace.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RpcResponder = dynamic Function(
  String rpcName,
  Map<String, dynamic> body,
);

class _StubSupabaseHttpClient extends http.BaseClient {
  RpcResponder responder;

  _StubSupabaseHttpClient(this.responder);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    dynamic payload = <String, dynamic>{};
    if (request is http.Request && request.body.isNotEmpty) {
      final decoded = jsonDecode(request.body);
      if (decoded is Map<String, dynamic>) {
        payload = decoded;
      }
    }

    dynamic responseBody = const <dynamic>[];
    if (path.contains('/rest/v1/rpc/')) {
      final rpcName = path.split('/rest/v1/rpc/').last;
      responseBody = responder(
        rpcName,
        payload is Map<String, dynamic> ? payload : <String, dynamic>{},
      );
    }

    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(responseBody)));
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
      request: request,
    );
  }
}

SupabaseClient _createStubClient(RpcResponder responder) {
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key-placeholder',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: _StubSupabaseHttpClient(responder),
  );
}

void main() {
  group('Disabled-role & capability UI gating', () {
    testWidgets(
      'AssistedSadhanaWorkspaceButton hides when any required permission is denied (disabled/revoked/expired)',
      (tester) async {
        final client = _createStubClient((rpc, body) {
          if (rpc == 'my_sadhna_has_permission') {
            return body['p_permission_code'] == 'devotees.view';
          }
          return false;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [AssistedSadhanaWorkspaceButton(client: client)],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byIcon(Icons.groups_2_outlined), findsNothing);
      },
    );

    testWidgets(
      'AssistedSadhanaWorkspaceButton renders only when all four assisted permissions are active',
      (tester) async {
        final client = _createStubClient(
          (rpc, body) => rpc == 'my_sadhna_has_permission',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [AssistedSadhanaWorkspaceButton(client: client)],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byIcon(Icons.groups_2_outlined), findsOneWidget);
      },
    );

    testWidgets(
      'AdditionalGuidanceScreen fails closed on direct navigation when role is disabled/revoked',
      (tester) async {
        final client = _createStubClient((rpc, body) => false);

        await tester.pumpWidget(
          MaterialApp(home: AdditionalGuidanceScreen(client: client)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.textContaining('restricted to District Counsellors'),
          findsOneWidget,
        );
      },
    );
  });
}
