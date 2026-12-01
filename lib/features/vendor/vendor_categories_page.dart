import 'package:flutter/material.dart';

import 'vendor_catalog.dart';
import 'vendor_food_repository.dart';
import 'vendor_ui.dart';

/// Adds a category, or renames [category]. With a [repository] the change is
/// saved to Supabase; otherwise it only changes the local preview.
Future<void> showVendorCategoryDialog(
  BuildContext context,
  VendorCatalog catalog, {
  VendorFoodCategory? category,
  VendorFoodRepository? repository,
}) => showDialog<void>(
  context: context,
  builder: (_) => Theme(
    data: vendorThemeData(context),
    child: _CategoryDialog(
      catalog: catalog,
      category: category,
      repository: repository,
    ),
  ),
);

class VendorCategoriesPage extends StatefulWidget {
  const VendorCategoriesPage({
    super.key,
    required this.catalog,
    this.showHeading = true,
    this.repository,
  });
  final VendorCatalog catalog;
  final bool showHeading;

  /// When set, renaming, reordering and deleting are saved to Supabase.
  final VendorFoodRepository? repository;

  @override
  VendorCategoriesPageState createState() => VendorCategoriesPageState();
}

class VendorCategoriesPageState extends State<VendorCategoriesPage> {
  final Map<String, String> _edited = {};
  final Map<String, String> _errors = {};
  final Set<String> _busy = {};

  /// A problem with reordering or deleting, shown above the list.
  String? _listError;

  Future<bool> _saveCategory(VendorFoodCategory category) async {
    final name = _edited[category.id];
    if (name == null || _busy.contains(category.id)) return true;
    final repository = widget.repository;
    if (repository == null) {
      final error = widget.catalog.saveCategory(name, id: category.id);
      setState(() {
        if (error == null) {
          _edited.remove(category.id);
          _errors.remove(category.id);
        } else {
          _errors[category.id] = error;
        }
      });
      return error == null;
    }
    final invalid = widget.catalog.validateCategory(name, id: category.id);
    if (invalid != null) {
      setState(() => _errors[category.id] = invalid);
      return false;
    }
    final normalized = normalizedVendorName(name);
    if (normalized == category.name) {
      setState(() => _edited.remove(category.id));
      return true;
    }
    setState(() => _busy.add(category.id));
    try {
      await repository.renameCategory(category.id, normalized);
      widget.catalog.putCategory(VendorFoodCategory(category.id, normalized));
      if (mounted) {
        setState(() {
          _edited.remove(category.id);
          _errors.remove(category.id);
        });
      }
      return true;
    } on VendorFoodFailure catch (failure) {
      if (mounted) setState(() => _errors[category.id] = failure.message);
      return false;
    } finally {
      if (mounted) setState(() => _busy.remove(category.id));
    }
  }

  /// Saves every renamed category. Returns false if any could not be saved.
  Future<bool> saveChanges() async {
    var valid = true;
    for (final category in widget.catalog.categories) {
      if (!await _saveCategory(category)) valid = false;
    }
    return valid;
  }

  Future<void> _edit(BuildContext context, [VendorFoodCategory? category]) =>
      showVendorCategoryDialog(
        context,
        widget.catalog,
        category: category,
        repository: widget.repository,
      );

  Future<void> _reorder(int oldIndex, int newIndex) async {
    widget.catalog.reorderCategory(oldIndex, newIndex);
    final repository = widget.repository;
    if (repository == null) return;
    setState(() => _listError = null);
    try {
      await repository.reorderCategories([
        for (final category in widget.catalog.categories) category.id,
      ]);
    } on VendorFoodFailure catch (failure) {
      // Show the order the database actually holds.
      try {
        widget.catalog.replaceCategories(await repository.loadCategories());
      } on VendorFoodFailure {
        // Keep the current list; the message below explains the problem.
      }
      if (mounted) setState(() => _listError = failure.message);
    }
  }

  Future<void> _remove(
    BuildContext context,
    VendorFoodCategory category,
  ) async {
    final repository = widget.repository;
    if (repository == null) {
      if (await vendorConfirm(
        context,
        title: 'Remove category?',
        message:
            'Remove “${category.name}” from this preview? Its food items will become Uncategorized. No food items will be deleted.',
        action: 'Remove',
      )) {
        widget.catalog.removeCategory(category.id);
      }
      return;
    }
    final confirmed = await vendorConfirm(
      context,
      title: 'Delete category?',
      message:
          'Delete “${category.name}”? Its food items will become Uncategorized. No food items will be deleted.',
      action: 'Delete',
    );
    if (!mounted || !confirmed) return;
    setState(() {
      _busy.add(category.id);
      _listError = null;
    });
    try {
      await repository.deleteCategory(category.id);
      widget.catalog.removeCategory(category.id);
      _edited.remove(category.id);
      _errors.remove(category.id);
    } on VendorFoodFailure catch (failure) {
      if (mounted) setState(() => _listError = failure.message);
    } finally {
      if (mounted) setState(() => _busy.remove(category.id));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showHeading) ...[
        VendorSectionTitle(
          'Food categories',
          action: IconButton(
            tooltip: 'Add category',
            onPressed: () => _edit(context),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ),
        Text(
          'Organize your food cards so customers can browse your menu easily.',
          style: vendorText(14, color: VendorColors.muted),
        ),
        const SizedBox(height: 20),
      ],
      if (_listError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            _listError!,
            key: const ValueKey('category-list-error'),
            style: const TextStyle(color: VendorColors.danger),
          ),
        ),
      if (widget.catalog.categories.isEmpty)
        const VendorPanel(
          child: Text('No categories yet. Tap + to add your first category.'),
        ),
      ReorderableListView.builder(
        shrinkWrap: true,
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        onReorderItem: _reorder,
        itemCount: widget.catalog.categories.length,
        itemBuilder: (context, index) {
          final category = widget.catalog.categories[index];
          final busy = _busy.contains(category.id);
          return Padding(
            key: ValueKey('category-row-${category.id}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                VendorReorderHandle(
                  key: ValueKey('reorder-category-${category.id}'),
                  index: index,
                  label: category.name,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('edit-category-name-${category.id}'),
                    initialValue: category.name,
                    enabled: !busy,
                    maxLength: 80,
                    style: vendorText(16),
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: 'Category name',
                      counterText: '',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      focusedBorder: const UnderlineInputBorder(
                        borderSide: BorderSide(color: VendorColors.green),
                      ),
                      errorText: _errors[category.id],
                      errorMaxLines: 3,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onChanged: (value) => setState(() {
                      _edited[category.id] = value;
                      _errors.remove(category.id);
                    }),
                    onFieldSubmitted: (_) async {
                      if (await _saveCategory(category) && context.mounted) {
                        FocusScope.of(context).unfocus();
                      }
                    },
                    onTapOutside: (_) {
                      _saveCategory(category);
                      FocusScope.of(context).unfocus();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                if (busy)
                  const SizedBox(
                    width: 48,
                    height: 48,
                    child: Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    key: ValueKey('remove-category-${category.id}'),
                    tooltip: 'Delete ${category.name}',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: VendorColors.danger,
                    ),
                    onPressed: () => _remove(context, category),
                  ),
              ],
            ),
          );
        },
      ),
    ],
  );
}

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog({
    required this.catalog,
    this.category,
    this.repository,
  });
  final VendorCatalog catalog;
  final VendorFoodCategory? category;
  final VendorFoodRepository? repository;
  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  final _form = GlobalKey<FormState>();
  late String _name = widget.category?.name ?? '';
  String? _error;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final repository = widget.repository;
    if (repository == null) {
      final error = widget.catalog.saveCategory(
        _name,
        id: widget.category?.id,
      );
      if (error != null) {
        setState(() => _error = error);
        return;
      }
      Navigator.pop(context);
      return;
    }
    final invalid = widget.catalog.validateCategory(
      _name,
      id: widget.category?.id,
    );
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    final name = normalizedVendorName(_name);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = widget.category;
      if (existing == null) {
        // New categories go to the end of the list.
        widget.catalog.putCategory(await repository.createCategory(name));
      } else {
        await repository.renameCategory(existing.id, name);
        widget.catalog.putCategory(VendorFoodCategory(existing.id, name));
      }
      if (mounted) Navigator.pop(context);
    } on VendorFoodFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.category == null ? 'Add category' : 'Edit category'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('category-name'),
            initialValue: _name,
            maxLength: 80,
            autofocus: true,
            enabled: !_saving,
            decoration: const InputDecoration(labelText: 'Category name'),
            onChanged: (value) => _name = value,
            validator: (value) =>
                (value ?? '').trim().isEmpty ? 'Enter a category name.' : null,
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
    ],
  );
}
