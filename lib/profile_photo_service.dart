import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Authenticated profile-photo access. The Edge Function authorizes every
/// requested profile using the caller's JWT before it signs private objects.
class ProfilePhotoService {
  ProfilePhotoService._();

  static const String _functionName = 'profile-photo-access';
  static const Duration _signedUrlCacheDuration = Duration(seconds: 90);
  static final Map<String, _CachedPhoto> _cache = <String, _CachedPhoto>{};
  static final ValueNotifier<int> photoUpdates = ValueNotifier<int>(0);

  static String _cacheKey(String viewerKey, String userId, String context) {
    return '$viewerKey|$context|${userId.trim()}';
  }

  static bool isSafeExternalUrl(String? value) {
    if (value == null || value.length > 2048) return false;
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  static bool isExpectedStoragePath(String userId, String path) {
    final owner = userId.trim();
    if (owner.isEmpty || path.trim() != path) return false;
    if (path == '$owner/profile.jpg') return true;
    final prefix = '$owner/';
    if (!path.startsWith(prefix)) return false;
    final filename = path.substring(prefix.length);
    return RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}\.jpg$',
    ).hasMatch(filename);
  }

  static Future<String?> resolve(
    SupabaseClient client,
    String userId, {
    String context = 'profile',
  }) async {
    final result = await resolveMany(client, <String>[
      userId,
    ], context: context);
    return result[userId.trim()];
  }

  static Future<Map<String, String?>> resolveMany(
    SupabaseClient client,
    Iterable<String> userIds, {
    String context = 'profile',
  }) async {
    if (context != 'profile' && context != 'leaderboard') {
      throw ArgumentError.value(context, 'context');
    }

    final ids = userIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (ids.isEmpty) return <String, String?>{};

    final expectedViewerId = client.auth.currentUser?.id;
    final viewerKey = expectedViewerId ?? 'signed-out';
    final result = <String, String?>{};
    final missing = <String>[];
    final now = DateTime.now();

    for (final id in ids) {
      final key = _cacheKey(viewerKey, id, context);
      final cached = _cache[key];
      if (cached != null && now.isBefore(cached.expiresAt)) {
        result[id] = await cached.future;
      } else {
        if (cached != null) _cache.remove(key);
        missing.add(id);
      }
    }

    if (missing.isEmpty) return result;

    final completers = <String, Completer<String?>>{};
    for (final id in missing) {
      final completer = Completer<String?>();
      completers[id] = completer;
      _cache[_cacheKey(viewerKey, id, context)] = _CachedPhoto(
        completer.future,
        now.add(_signedUrlCacheDuration),
      );
    }

    try {
      final response = await client.functions.invoke(
        _functionName,
        body: <String, dynamic>{
          'action': 'resolve',
          'context': context,
          'user_ids': missing,
        },
      );

      // Discard results if the active account changed while the request ran.
      if (client.auth.currentUser?.id != expectedViewerId) {
        for (final id in missing) {
          _cache.remove(_cacheKey(viewerKey, id, context));
          completers[id]!.complete(null);
          result[id] = null;
        }
        return result;
      }

      final payload = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
      final photos = payload['photos'] is List
          ? payload['photos'] as List
          : const <dynamic>[];
      final resolved = <String, String>{};

      for (final item in photos) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final id = row['user_id']?.toString() ?? '';
        final url = row['url']?.toString().trim() ?? '';
        if (ids.contains(id) && isSafeExternalUrl(url)) {
          resolved[id] = url;
        }
      }

      for (final id in missing) {
        final url = resolved[id];
        completers[id]!.complete(url);
        result[id] = url;
      }
    } catch (error) {
      debugPrint('Profile photo resolution unavailable: $error');
      for (final id in missing) {
        _cache.remove(_cacheKey(viewerKey, id, context));
        completers[id]!.complete(null);
        result[id] = null;
      }
    }

    return result;
  }

  static bool isJpegBytes(Uint8List bytes) {
    return bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;
  }

  static Future<void> uploadOwnPhoto(
    SupabaseClient client,
    Uint8List jpegBytes,
  ) async {
    final initiatingUserId = client.auth.currentUser?.id;
    if (initiatingUserId == null) {
      throw StateError('Your session has expired. Sign in again.');
    }
    if (jpegBytes.isEmpty || jpegBytes.length > 153600) {
      throw ArgumentError('Profile photo must be between 1 byte and 150 KB.');
    }
    if (!isJpegBytes(jpegBytes)) {
      throw ArgumentError('Profile photo must contain valid JPEG data.');
    }
    final response = await client.functions.invoke(
      _functionName,
      body: <String, dynamic>{
        'action': 'upload',
        'image_base64': base64Encode(jpegBytes),
      },
    );
    if (client.auth.currentUser?.id != initiatingUserId) {
      throw StateError('Your session changed. Sign in again to continue.');
    }
    final payload = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{};
    if (payload['success'] != true) {
      throw StateError(
        payload['error']?.toString() ??
            'The profile photo could not be uploaded.',
      );
    }
    invalidate(initiatingUserId);
  }

  static Future<void> deleteOwnPhoto(SupabaseClient client) async {
    final initiatingUserId = client.auth.currentUser?.id;
    if (initiatingUserId == null) {
      throw StateError('Your session has expired. Sign in again.');
    }
    final response = await client.functions.invoke(
      _functionName,
      body: const <String, dynamic>{'action': 'delete'},
    );
    if (client.auth.currentUser?.id != initiatingUserId) {
      throw StateError('Your session changed. Sign in again to continue.');
    }
    final payload = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{};
    if (payload['success'] != true) {
      throw StateError(
        payload['error']?.toString() ??
            'The profile photo could not be removed.',
      );
    }
    invalidate(initiatingUserId);
  }

  static void invalidate(String userId) {
    final targetId = userId.trim();
    _cache.removeWhere((key, _) {
      final parts = key.split('|');
      return parts.length == 3 &&
          (parts[0] == targetId || parts[2] == targetId);
    });
    photoUpdates.value++;
  }

  static void clearCache() {
    _cache.clear();
    photoUpdates.value++;
  }
}

class _CachedPhoto {
  final Future<String?> future;
  final DateTime expiresAt;

  const _CachedPhoto(this.future, this.expiresAt);
}
