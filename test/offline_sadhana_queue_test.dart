import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_sadhna/offline_sadhana_queue.dart';

void main() {
  group('Offline Sadhana queue preservation', () {
    const userA = '11111111-1111-4111-8111-111111111111';
    const userB = '22222222-2222-4222-8222-222222222222';

    test('keeps malformed JSON instead of silently discarding it', () {
      const malformed = '{legacy queue entry';
      final result = OfflineSadhanaQueue.merge(
        [malformed],
        {'user_id': userA, 'entry_date': '2026-11-24', 'chanting_rounds': 16},
      );

      expect(result, contains(malformed));
      expect(result, hasLength(2));
    });

    test('keeps valid non-map JSON and maps without identity', () {
      const scalar = '"legacy scalar"';
      const noIdentity = '{"chanting_rounds":8}';
      final result = OfflineSadhanaQueue.merge(
        [scalar, noIdentity],
        {'user_id': userA, 'entry_date': '2026-11-24', 'chanting_rounds': 16},
      );

      expect(result, containsAll([scalar, noIdentity]));
      expect(result, hasLength(3));
    });

    test('replaces duplicate user/date with the newest entry', () {
      final old = jsonEncode({
        'user_id': userA,
        'entry_date': '2026-11-24',
        'chanting_rounds': 8,
      });
      final result = OfflineSadhanaQueue.merge(
        [old],
        {'user_id': userA, 'entry_date': '2026-11-24', 'chanting_rounds': 16},
      );

      final matching = result
          .map(OfflineSadhanaQueue.decodeEntry)
          .whereType<Map<String, dynamic>>()
          .where((entry) => entry['user_id'] == userA)
          .toList();

      expect(matching, hasLength(1));
      expect(matching.single['chanting_rounds'], 16);
    });

    test('keeps different accounts separate for the same date', () {
      final result = OfflineSadhanaQueue.merge(
        [
          jsonEncode({
            'user_id': userB,
            'entry_date': '2026-11-24',
            'chanting_rounds': 12,
          }),
        ],
        {'user_id': userA, 'entry_date': '2026-11-24', 'chanting_rounds': 16},
      );

      final decoded = result
          .map(OfflineSadhanaQueue.decodeEntry)
          .whereType<Map<String, dynamic>>()
          .toList();

      expect(decoded, hasLength(2));
      expect(decoded.map((entry) => entry['user_id']).toSet(), {userA, userB});
    });

    test('account ownership check rejects another account', () {
      expect(
        OfflineSadhanaQueue.belongsToUser({'user_id': userA}, userB),
        isFalse,
      );
      expect(
        OfflineSadhanaQueue.belongsToUser({'user_id': userA}, userA),
        isTrue,
      );
    });
  });
}
