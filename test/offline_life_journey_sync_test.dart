import 'package:flutter_test/flutter_test.dart';
import 'package:my_sadhna/offline_life_journey_sync.dart';

void main() {
  group('Offline Life Journey account ownership', () {
    const authUserId = '11111111-1111-4111-8111-111111111111';
    const canonicalDevoteeId = '22222222-2222-4222-8222-222222222222';

    test('accepts records using the canonical devotee ID', () {
      expect(
        OfflineLifeJourneySyncManager.belongsToAccount(
          {'devotee_id': canonicalDevoteeId, 'recorded_by': authUserId},
          devoteeId: canonicalDevoteeId,
          authUserId: authUserId,
        ),
        isTrue,
      );
    });

    test('accepts legacy queued records after an account claim', () {
      expect(
        OfflineLifeJourneySyncManager.belongsToAccount(
          {'devotee_id': authUserId, 'recorded_by': authUserId},
          devoteeId: canonicalDevoteeId,
          authUserId: authUserId,
        ),
        isTrue,
      );
    });

    test('does not accept another account\'s queued record', () {
      expect(
        OfflineLifeJourneySyncManager.belongsToAccount(
          {
            'devotee_id': canonicalDevoteeId,
            'recorded_by': '33333333-3333-4333-8333-333333333333',
          },
          devoteeId: canonicalDevoteeId,
          authUserId: authUserId,
        ),
        isFalse,
      );
    });

    test('does not accept a different devotee recorded by this user', () {
      expect(
        OfflineLifeJourneySyncManager.belongsToAccount(
          {
            'devotee_id': '44444444-4444-4444-8444-444444444444',
            'recorded_by': authUserId,
          },
          devoteeId: canonicalDevoteeId,
          authUserId: authUserId,
        ),
        isFalse,
      );
    });
  });
}
