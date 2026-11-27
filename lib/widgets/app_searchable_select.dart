import 'package:flutter/material.dart';

/// A reusable searchable selector for Android, desktop and web.
///
/// Uses Flutter's built-in dialog and text input components.
/// Does not require additional packages or backend changes.
class AppSearchableSelect<T> extends StatelessWidget {
  const AppSearchableSelect({
    super.key,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
    required this.decoration,
    this.value,
    this.searchHintText = 'Search options...',
    this.emptyText = 'No matching options found.',
    this.enabled = true,
    this.dialogTitle,
  });

  final List<T> items;
  final String Function(T item) itemLabel;
  final ValueChanged<T> onChanged;
  final InputDecoration decoration;
  final T? value;
  final String searchHintText;
  final String emptyText;
  final bool enabled;
  final String? dialogTitle;

  Future<void> _openSelector(BuildContext context) async {
    if (!enabled || items.isEmpty) return;

    final selected = await showDialog<T>(
      context: context,
      builder: (_) => _SearchableSelectDialog<T>(
        items: items,
        itemLabel: itemLabel,
        selectedValue: value,
        title: dialogTitle ?? decoration.labelText ?? 'Select an option',
        searchHintText: searchHintText,
        emptyText: emptyText,
      ),
    );

    if (selected != null) {
      onChanged(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedLabel = value == null ? null : itemLabel(value as T);
    final theme = Theme.of(context);

    return Semantics(
      button: true,
      enabled: enabled,
      label: selectedLabel ?? decoration.hintText ?? decoration.labelText,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => _openSelector(context) : null,
        child: InputDecorator(
          decoration: decoration.copyWith(
            enabled: enabled,
            suffixIcon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: enabled
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.disabledColor,
            ),
          ),
          isEmpty: selectedLabel == null,
          child: Text(
            selectedLabel ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge,
          ),
        ),
      ),
    );
  }
}

class _SearchableSelectDialog<T> extends StatefulWidget {
  const _SearchableSelectDialog({
    required this.items,
    required this.itemLabel,
    required this.selectedValue,
    required this.title,
    required this.searchHintText,
    required this.emptyText,
  });

  final List<T> items;
  final String Function(T item) itemLabel;
  final T? selectedValue;
  final String title;
  final String searchHintText;
  final String emptyText;

  @override
  State<_SearchableSelectDialog<T>> createState() =>
      _SearchableSelectDialogState<T>();
}

class _SearchableSelectDialogState<T>
    extends State<_SearchableSelectDialog<T>> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = _query.trim().toLowerCase();

    final filteredItems = widget.items.where((item) {
      return widget.itemLabel(item).toLowerCase().contains(normalizedQuery);
    }).toList();

    final screenHeight = MediaQuery.sizeOf(context).height;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        height: screenHeight < 600 ? screenHeight * 0.52 : 420,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              onChanged: (query) => setState(() => _query = query),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: widget.searchHintText,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: filteredItems.isEmpty
                  ? Center(
                      child: Text(
                        widget.emptyText,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: filteredItems.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filteredItems[index];
                        final label = widget.itemLabel(item);
                        final isSelected = item == widget.selectedValue;

                        return ListTile(
                          title: Text(label),
                          selected: isSelected,
                          selectedTileColor: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          trailing: isSelected
                              ? const Icon(Icons.check_circle_rounded)
                              : null,
                          onTap: () => Navigator.of(context).pop(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
