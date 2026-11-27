import 'dart:convert';

/// Pure helpers for preserving and merging locally queued Sadhana records.
class OfflineSadhanaQueue {
  const OfflineSadhanaQueue._();

  static String? entryKey(Map<String, dynamic> entry) {
    final userId = entry['user_id']?.toString().trim() ?? '';
    final entryDate = entry['entry_date']?.toString().trim() ?? '';
    if (userId.isEmpty || entryDate.isEmpty) return null;
    return '$userId|$entryDate';
  }

  static Map<String, dynamic>? decodeEntry(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Caller deliberately retains unparseable data for manual recovery.
    }
    return null;
  }

  static bool belongsToUser(Map<String, dynamic> entry, String userId) {
    return entry['user_id']?.toString() == userId;
  }

  /// Replaces the latest record for a user/date while retaining every legacy
  /// item that cannot safely be interpreted.
  static List<String> merge(
    List<String> cached,
    Map<String, dynamic> newEntry,
  ) {
    final key = entryKey(newEntry);
    if (key == null) {
      throw ArgumentError(
        'Offline sadhana entry must include user_id and entry_date.',
      );
    }

    final preserved = <String>[];
    final byEntry = <String, String>{};

    for (final raw in cached) {
      final decoded = decodeEntry(raw);
      if (decoded == null) {
        preserved.add(raw);
        continue;
      }
      final existingKey = entryKey(decoded);
      if (existingKey == null) {
        preserved.add(raw);
        continue;
      }
      byEntry[existingKey] = raw;
    }

    byEntry[key] = jsonEncode(newEntry);
    return <String>[...preserved, ...byEntry.values];
  }
}
