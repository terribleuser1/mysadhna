import 'package:flutter_test/flutter_test.dart';
import 'package:my_sadhna/services/selection_option_index.dart';

class TestOption {
  const TestOption(this.id, this.name);

  final int id;
  final String name;
}

void main() {
  group('SelectionOptionIndex', () {
    final jaipur = TestOption(1, 'Jaipur');
    final duplicateJaipur = TestOption(2, 'Jaipur');
    final kota = TestOption(3, 'Kota');
    final other = TestOption(4, 'Other');

    test('preserves distinct options with duplicate labels', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [jaipur, duplicateJaipur, kota],
        labelBuilder: (item) => item.name,
      );

      expect(index.options, hasLength(3));
      expect(index.options[0].value, same(jaipur));
      expect(index.options[1].value, same(duplicateJaipur));
    });

    test('filters case-insensitively', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [jaipur, kota, other],
        labelBuilder: (item) => item.name,
      );

      final results = index.filter('kOt');

      expect(results, hasLength(1));
      expect(results.single.value, same(kota));
    });

    test('sorts alphabetically and keeps Other last', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [other, kota, jaipur],
        labelBuilder: (item) => item.name,
      );

      expect(index.options.map((option) => option.label).toList(), [
        'Jaipur',
        'Kota',
        'Other',
      ]);
    });

    test('returns original objects rather than reconstructed values', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [jaipur, kota],
        labelBuilder: (item) => item.name,
      );

      expect(index.filter('jaipur').single.value, same(jaipur));
    });

    test('returns all options for an empty query', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [jaipur, kota, other],
        labelBuilder: (item) => item.name,
      );

      expect(index.filter(''), hasLength(3));
      expect(index.filter('   '), hasLength(3));
    });

    test('returns no options for an unmatched query', () {
      final index = SelectionOptionIndex<TestOption>(
        items: [jaipur, kota],
        labelBuilder: (item) => item.name,
      );

      expect(index.filter('Mumbai'), isEmpty);
    });
  });
}
