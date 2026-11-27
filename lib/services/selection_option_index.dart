/// Prepared and searchable options for the app's selection bottom sheet.
///
/// Labels are calculated and sorted once. Filtering reuses the prepared
/// labels and never removes distinct values with identical display labels.
class SelectionOption<T> {
  const SelectionOption({
    required this.value,
    required this.label,
    required this.normalizedLabel,
  });

  final T value;
  final String label;
  final String normalizedLabel;
}

class SelectionOptionIndex<T> {
  SelectionOptionIndex._(this.options);

  factory SelectionOptionIndex({
    required List<T> items,
    required String Function(T) labelBuilder,
  }) {
    final options = items.map((item) {
      final label = labelBuilder(item).trim();

      return SelectionOption<T>(
        value: item,
        label: label,
        normalizedLabel: label.toLowerCase(),
      );
    }).toList();

    options.sort((a, b) {
      final aOther = a.normalizedLabel == 'other';
      final bOther = b.normalizedLabel == 'other';

      if (aOther != bOther) return aOther ? 1 : -1;

      return a.normalizedLabel.compareTo(b.normalizedLabel);
    });

    return SelectionOptionIndex<T>._(options);
  }

  final List<SelectionOption<T>> options;

  List<SelectionOption<T>> filter(String query) {
    final normalizedQuery = query.trim().toLowerCase();

    if (normalizedQuery.isEmpty) return options;

    return options
        .where((option) => option.normalizedLabel.contains(normalizedQuery))
        .toList(growable: false);
  }
}
