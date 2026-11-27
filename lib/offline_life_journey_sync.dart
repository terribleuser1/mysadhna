import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Device-local queue for a devotee's own lifetime activity records.
/// Financial records and counselling notes are deliberately not cached here.
class OfflineLifeJourneySyncManager {
  static const String _queueKey = 'my_sadhna_offline_life_activity_v1';
  static const int _maxPendingRecords = 500;
  static const String _identityCachePrefix = 'my_sadhna_canonical_devotee_id_';

  // Serialize queue mutations so a concurrent save cannot be lost when a
  // sync writes its remaining-record snapshot back to SharedPreferences.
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

  static bool shouldContinueSyncForUser(
    String? currentUserId,
    String expectedUserId,
  ) => currentUserId != null && currentUserId == expectedUserId;

  static bool isLikelyNetworkFailure(Object error) {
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

  static bool shouldUseCachedIdentityFallback(Object error) {
    return isLikelyNetworkFailure(error);
  }

  static String? canonicalIdFromProfile(Map<String, dynamic>? profile) {
    final value = profile?['devotee_id']?.toString().trim();
    return value == null || value.isEmpty ? null : value;
  }

  static Future<void> cacheCanonicalDevoteeId(
    String authUserId,
    String devoteeId,
  ) async {
    final userId = authUserId.trim();
    final canonicalId = devoteeId.trim();
    if (userId.isEmpty || canonicalId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_identityCachePrefix$userId', canonicalId);
  }

  static Future<String?> cachedCanonicalDevoteeId(String authUserId) async {
    final userId = authUserId.trim();
    if (userId.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString('$_identityCachePrefix$userId')?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static Future<String?> resolveCanonicalDevoteeId(
    SupabaseClient client,
  ) async {
    final authUserId = client.auth.currentUser?.id;
    if (authUserId == null) return null;
    try {
      final profile = await client
          .from('profiles')
          .select('devotee_id')
          .eq('id', authUserId)
          .maybeSingle();
      final devoteeId = canonicalIdFromProfile(profile);
      // A successful profile lookup with no canonical identity is authoritative.
      // Do not resurrect an old cached identity in this case.
      if (devoteeId == null) return null;
      try {
        await cacheCanonicalDevoteeId(authUserId, devoteeId);
      } catch (_) {
        // A cache-write failure must not block an online profile lookup.
      }
      return devoteeId;
    } on PostgrestException {
      // Database/RLS/profile errors are not evidence of an offline device.
      return null;
    } catch (error) {
      // Cached identity is safe to use only when the profile lookup failed
      // because of a recognized transport/network problem.
      if (!shouldUseCachedIdentityFallback(error)) return null;
      return cachedCanonicalDevoteeId(authUserId);
    }
  }

  static String newUuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static Future<void> saveLocalActivity(Map<String, dynamic> payload) {
    final id = payload['id']?.toString() ?? '';
    final devoteeId = payload['devotee_id']?.toString() ?? '';
    final recordedBy = payload['recorded_by']?.toString() ?? '';
    if (id.isEmpty || devoteeId.isEmpty || recordedBy.isEmpty) {
      throw ArgumentError(
        'Offline activity must include id, devotee_id and recorded_by.',
      );
    }

    return _withQueueLock(() async {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(_queueKey) ?? <String>[];
      final byId = <String, String>{};
      final unreadable = <String>[];
      for (final item in existing) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is Map) {
            final existingId = decoded['id']?.toString() ?? '';
            if (existingId.isNotEmpty)
              byId[existingId] = item;
            else
              unreadable.add(item);
          } else {
            unreadable.add(item);
          }
        } catch (_) {
          // Preserve unknown queue data rather than silently deleting it.
          unreadable.add(item);
        }
      }

      if (!byId.containsKey(id) && byId.length >= _maxPendingRecords) {
        throw StateError(
          'Offline activity queue is full. Connect to the internet and sync first.',
        );
      }
      byId[id] = jsonEncode(payload);
      final stored = await prefs.setStringList(_queueKey, [
        ...unreadable,
        ...byId.values,
      ]);
      if (!stored) {
        throw StateError(
          'The device could not persist the offline activity. Please retry.',
        );
      }
    });
  }

  /// A queued activity belongs to this account only when the authenticated
  /// user recorded it and its devotee ID is either the current canonical ID
  /// or the legacy Auth ID used by older app builds before account claiming.
  static bool belongsToAccount(
    Map<String, dynamic> payload, {
    required String devoteeId,
    required String authUserId,
  }) {
    final queuedDevoteeId = payload['devotee_id']?.toString();
    final recordedBy = payload['recorded_by']?.toString();
    return recordedBy == authUserId &&
        (queuedDevoteeId == devoteeId || queuedDevoteeId == authUserId);
  }

  static Future<List<Map<String, dynamic>>> pendingForDevotee(
    String devoteeId, {
    required String authUserId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList(_queueKey) ?? <String>[];
    final result = <Map<String, dynamic>>[];
    for (final item in cached) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic> &&
            belongsToAccount(
              decoded,
              devoteeId: devoteeId,
              authUserId: authUserId,
            )) {
          // Display the canonical identity even for a legacy queued record.
          result.add({
            ...decoded,
            'devotee_id': devoteeId,
            '_sync_pending': true,
          });
        }
      } catch (_) {
        // A malformed item is left untouched and is not displayed.
      }
    }
    return result;
  }

  static Future<int> pendingCountForDevotee(
    String devoteeId, {
    required String authUserId,
  }) async =>
      (await pendingForDevotee(devoteeId, authUserId: authUserId)).length;

  static Future<int> syncCachedRecordsForCurrentUser(
    SupabaseClient client,
  ) async {
    final authUserId = client.auth.currentUser?.id;
    if (authUserId == null) return 0;
    final devoteeId = await resolveCanonicalDevoteeId(client);
    if (devoteeId == null ||
        !shouldContinueSyncForUser(client.auth.currentUser?.id, authUserId)) {
      return 0;
    }
    return syncCachedRecords(
      client,
      devoteeId: devoteeId,
      expectedAuthUserId: authUserId,
    );
  }

  /// Uses ON CONFLICT DO NOTHING semantics so retrying after a lost response
  /// cannot create duplicate activity rows. The server table's id is the key.
  /// Legacy queued rows are re-homed only when recorded_by matches this Auth
  /// user; all other accounts' rows remain untouched on the device.
  static Future<int> syncCachedRecords(
    SupabaseClient client, {
    required String devoteeId,
    String? expectedAuthUserId,
  }) async {
    final authUserId = client.auth.currentUser?.id;
    if (!shouldContinueSyncForUser(
      authUserId,
      expectedAuthUserId ?? authUserId ?? '',
    )) {
      return 0;
    }
    if (authUserId == null) return 0;

    return _withQueueLock(() async {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getStringList(_queueKey) ?? <String>[];
      if (cached.isEmpty) return 0;

      var synced = 0;
      final remaining = <String>[];
      for (var index = 0; index < cached.length; index++) {
        if (!shouldContinueSyncForUser(
          client.auth.currentUser?.id,
          authUserId,
        )) {
          remaining.addAll(cached.skip(index));
          break;
        }
        final item = cached[index];
        try {
          final decoded = jsonDecode(item);
          if (decoded is! Map<String, dynamic>) {
            remaining.add(item);
            continue;
          }
          if (!belongsToAccount(
            decoded,
            devoteeId: devoteeId,
            authUserId: authUserId,
          )) {
            remaining.add(item);
            continue;
          }
          final payload = Map<String, dynamic>.from(decoded)
            ..remove('_sync_pending')
            ..['devotee_id'] = devoteeId;
          if (!shouldContinueSyncForUser(
            client.auth.currentUser?.id,
            authUserId,
          )) {
            remaining.addAll(cached.skip(index));
            break;
          }
          await client
              .from('devotee_activity_records')
              .upsert(payload, onConflict: 'id', ignoreDuplicates: true);
          if (!shouldContinueSyncForUser(
            client.auth.currentUser?.id,
            authUserId,
          )) {
            remaining.addAll(cached.skip(index));
            break;
          }
          synced++;
        } catch (error) {
          // Keep the failed record. If the failure is a transport problem,
          // stop immediately and preserve every unattempted record as well.
          remaining.add(item);
          if (isLikelyNetworkFailure(error)) {
            remaining.addAll(cached.skip(index + 1));
            break;
          }
        }
      }

      final stored = await prefs.setStringList(_queueKey, remaining);
      if (!stored) {
        // The previous queue remains the recovery source. Any records
        // already uploaded are safe to retry because server IDs are
        // idempotent and duplicate inserts are ignored.
        throw StateError(
          'Could not update the offline queue. Pending records were retained.',
        );
      }
      return synced;
    });
  }
}
