import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_sadhna/widgets/app_searchable_select.dart';

Finder selectorTapTarget() {
  final selector = find.byWidgetPredicate(
    (widget) => widget is AppSearchableSelect<String>,
  );

  return find.descendant(of: selector, matching: find.byType(GestureDetector));
}

void main() {
  testWidgets('searches options and returns the selected value', (
    tester,
  ) async {
    String? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Center(
                child: AppSearchableSelect<String>(
                  items: const ['Jaipur', 'Sawai Madhopur', 'Kota', 'Jodhpur'],
                  value: selected,
                  itemLabel: (item) => item,
                  onChanged: (value) => setState(() => selected = value),
                  decoration: const InputDecoration(
                    labelText: 'City',
                    hintText: 'Choose city',
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(selectorTapTarget());
    await tester.pumpAndSettle();

    expect(find.text('Jaipur'), findsOneWidget);
    expect(find.text('Sawai Madhopur'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'saw');
    await tester.pumpAndSettle();

    expect(find.text('Jaipur'), findsNothing);
    expect(find.text('Sawai Madhopur'), findsOneWidget);

    await tester.tap(find.text('Sawai Madhopur'));
    await tester.pumpAndSettle();

    expect(selected, 'Sawai Madhopur');
    expect(find.text('Sawai Madhopur'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('shows an empty state when no options match', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSearchableSelect<String>(
            items: const ['Jaipur', 'Kota'],
            itemLabel: (item) => item,
            onChanged: (_) {},
            decoration: const InputDecoration(hintText: 'Choose city'),
            emptyText: 'No cities found.',
          ),
        ),
      ),
    );

    await tester.tap(selectorTapTarget());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'xyz');
    await tester.pumpAndSettle();

    expect(find.text('No cities found.'), findsOneWidget);
  });

  testWidgets('does not open when disabled', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSearchableSelect<String>(
            items: const ['Jaipur'],
            itemLabel: (item) => item,
            onChanged: (_) {},
            decoration: const InputDecoration(hintText: 'Choose city'),
            enabled: false,
          ),
        ),
      ),
    );

    await tester.tap(selectorTapTarget());
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
  });
}
