import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_sadhna/offline_life_journey_sync.dart';

void main() {
  group('Life Journey offline reliability', () {
    test('stops queue sync when the authenticated account changes', () {
      expect(
        OfflineLifeJourneySyncManager.shouldContinueSyncForUser(
          'user-a',
          'user-a',
        ),
        isTrue,
      );
      expect(
        OfflineLifeJourneySyncManager.shouldContinueSyncForUser(
          'user-b',
          'user-a',
        ),
        isFalse,
      );
      expect(
        OfflineLifeJourneySyncManager.shouldContinueSyncForUser(null, 'user-a'),
        isFalse,
      );
    });

    test('recognizes timeout as a retryable transport failure', () {
      expect(
        OfflineLifeJourneySyncManager.isLikelyNetworkFailure(
          TimeoutException('request timed out'),
        ),
        isTrue,
      );
    });

    test('allows cached identity fallback only for transport failures', () {
      expect(
        OfflineLifeJourneySyncManager.shouldUseCachedIdentityFallback(
          TimeoutException('request timed out'),
        ),
        isTrue,
      );
      expect(
        OfflineLifeJourneySyncManager.shouldUseCachedIdentityFallback(
          StateError('unexpected application state'),
        ),
        isFalse,
      );
      expect(
        OfflineLifeJourneySyncManager.shouldUseCachedIdentityFallback(
          ArgumentError('invalid input'),
        ),
        isFalse,
      );
    });

    test('does not queue programming and validation errors as offline', () {
      expect(
        OfflineLifeJourneySyncManager.isLikelyNetworkFailure(
          StateError('invalid state'),
        ),
        isFalse,
      );
      expect(
        OfflineLifeJourneySyncManager.isLikelyNetworkFailure(
          ArgumentError('invalid input'),
        ),
        isFalse,
      );
      expect(
        OfflineLifeJourneySyncManager.isLikelyNetworkFailure(
          FormatException('invalid payload'),
        ),
        isFalse,
      );
    });

    test('does not treat an absent canonical profile identity as valid', () {
      expect(
        OfflineLifeJourneySyncManager.canonicalIdFromProfile(null),
        isNull,
      );
      expect(
        OfflineLifeJourneySyncManager.canonicalIdFromProfile(<String, dynamic>{
          'devotee_id': '   ',
        }),
        isNull,
      );
    });

    test('extracts and trims a canonical profile identity', () {
      expect(
        OfflineLifeJourneySyncManager.canonicalIdFromProfile(<String, dynamic>{
          'devotee_id': '  22222222-2222-4222-8222-222222222222  ',
        }),
        '22222222-2222-4222-8222-222222222222',
      );
    });
  });
}
