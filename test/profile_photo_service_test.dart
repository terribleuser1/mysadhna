import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_sadhna/profile_photo_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('ProfilePhotoService validation', () {
    test('accepts JPEG signature', () {
      expect(
        ProfilePhotoService.isJpegBytes(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
        ),
        isTrue,
      );
    });

    test('rejects empty, truncated, and non-JPEG data', () {
      expect(ProfilePhotoService.isJpegBytes(Uint8List(0)), isFalse);
      expect(
        ProfilePhotoService.isJpegBytes(Uint8List.fromList([0xFF, 0xD8])),
        isFalse,
      );
      expect(
        ProfilePhotoService.isJpegBytes(
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
        ),
        isFalse,
      );
    });

    test('accepts HTTPS photo URLs only', () {
      expect(
        ProfilePhotoService.isSafeExternalUrl(
          'https://lh3.googleusercontent.com/example-photo',
        ),
        isTrue,
      );
      expect(
        ProfilePhotoService.isSafeExternalUrl('http://example.com/photo.jpg'),
        isFalse,
      );
      expect(
        ProfilePhotoService.isSafeExternalUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(ProfilePhotoService.isSafeExternalUrl(null), isFalse);
    });

    test("restricts storage paths to the owner's fixed profile object", () {
      const owner = '11111111-1111-4111-8111-111111111111';
      expect(
        ProfilePhotoService.isExpectedStoragePath(owner, '$owner/profile.jpg'),
        isTrue,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(
          owner,
          '22222222-2222-4222-8222-222222222222/profile.jpg',
        ),
        isFalse,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(
          owner,
          '$owner/550e8400-e29b-41d4-a716-446655440000.jpg',
        ),
        isTrue,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(
          owner,
          '22222222-2222-4222-8222-222222222222/550e8400-e29b-41d4-a716-446655440000.jpg',
        ),
        isFalse,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(
          owner,
          '$owner/550e8400-e29b-11d4-a716-446655440000.jpg',
        ),
        isFalse,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(
          owner,
          '$owner/not-a-uuid.jpg',
        ),
        isFalse,
      );
      expect(
        ProfilePhotoService.isExpectedStoragePath(owner, '$owner/other.jpg'),
        isFalse,
      );
    });
  });

  group('ProfilePhotoService cache isolation', () {
    String fakeJwt(String sub) {
      final header = base64Url
          .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
          .replaceAll('=', '');
      final payload = base64Url
          .encode(
            utf8.encode(
              jsonEncode({
                'sub': sub,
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

    test(
      'clearCache and invalidate notify listeners and drop cached URLs',
      () async {
        ProfilePhotoService.clearCache();
        const owner = '11111111-1111-4111-8111-111111111111';
        var calls = 0;
        final client = SupabaseClient(
          'https://example.supabase.co',
          'anon-key',
          httpClient: MockClient((request) async {
            calls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'photos': [
                  {
                    'user_id': owner,
                    'url': 'https://example.supabase.co/signed-$calls.jpg',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        await client.auth.recoverSession(
          jsonEncode({
            'access_token': fakeJwt(owner),
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'refresh',
            'user': {
              'id': owner,
              'aud': 'authenticated',
              'role': 'authenticated',
              'email': 'owner@example.com',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-11-27T00:00:00Z',
            },
          }),
        );

        final beforeEvents = ProfilePhotoService.photoUpdates.value;
        final url1 = await ProfilePhotoService.resolve(client, owner);
        expect(url1, 'https://example.supabase.co/signed-1.jpg');

        // Cached hit does not hit the edge function again.
        final url1Cached = await ProfilePhotoService.resolve(client, owner);
        expect(url1Cached, 'https://example.supabase.co/signed-1.jpg');
        expect(calls, 1);

        ProfilePhotoService.clearCache();
        expect(
          ProfilePhotoService.photoUpdates.value,
          greaterThan(beforeEvents),
        );

        final url2 = await ProfilePhotoService.resolve(client, owner);
        expect(url2, 'https://example.supabase.co/signed-2.jpg');
        expect(calls, 2);

        ProfilePhotoService.invalidate(owner);
        final url3 = await ProfilePhotoService.resolve(client, owner);
        expect(url3, 'https://example.supabase.co/signed-3.jpg');
        expect(calls, 3);
        await client.dispose();
      },
    );
  });
}
