import 'package:flutter/material.dart';

import 'vendor_catalog.dart';
import 'vendor_menu_schedule_repository.dart';
import 'vendor_ui.dart';

class VendorMenuFoodSelectionPage extends StatefulWidget {
  const VendorMenuFoodSelectionPage({
    super.key,
    required this.catalog,
    required this.draft,
    required this.selection,
    this.unavailableSelection,
    this.scheduleRepository,
    this.isNewMenu = false,
    this.lockSelection = false,
  });

  final VendorCatalog catalog;
  final VendorMenu draft;
  // Shared only with the unsaved editor so Back preserves the selection.
  final Set<String> selection;
  final Set<String>? unavailableSelection;
  final VendorMenuScheduleRepository? scheduleRepository;
  final bool isNewMenu;

  /// Ordering is open: items can't be added or removed, only marked sold out
  /// or available.
  final bool lockSelection;

  @override
  State<VendorMenuFoodSelectionPage> createState() =>
      _VendorMenuFoodSelectionPageState();
}

class _VendorMenuFoodSelectionPageState
    extends State<VendorMenuFoodSelectionPage> {
  String? _error;
  String? _category;
  bool _saving = false;
  late final Set<String> _unavailable =
      widget.unavailableSelection ?? widget.draft.unavailableFoodIds.toSet();

  Future<void> _save({required bool publish}) async {
    if (_saving) return;
    final selection = widget.selection.toList();
    final unavailable = _unavailable.where(widget.selection.contains).toList();
    final repository = widget.scheduleRepository;
    if (repository != null) {
      if (widget.draft.isPublished) {
        await _savePublished(repository, selection, unavailable);
        return;
      }
      final draft = widget.draft.copyWith(
        foodIds: selection,
        unavailableFoodIds: unavailable,
        isPublished: false,
      );
      final error = publish
          ? widget.catalog.validateMenu(draft)
          : widget.catalog.validateMenuSchedule(draft);
      setState(() => _error = error);
      if (error != null) return;
      setState(() => _saving = true);
      try {
        VendorMenu saved;
        if (publish) {
          saved = await repository.publishMenu(
            draft.id,
            draft: draft,
            create: widget.isNewMenu,
          );
        } else {
          await repository.saveDraft(draft, create: widget.isNewMenu);
          saved = draft;
        }
        if (!mounted) return;
        widget.catalog.putMenu(saved);
        if (publish) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Menu published.')));
        }
        Navigator.pop(context, true);
      } on VendorMenuScheduleFailure catch (failure) {
        if (mounted) setState(() => _error = failure.message);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      return;
    }
    final error = widget.catalog.saveMenu(
      widget.draft.copyWith(
        foodIds: selection,
        unavailableFoodIds: unavailable,
        isPublished: publish,
      ),
    );
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, true);
  }

  /// Saves changes to a published menu (schedule, items or availability,
  /// depending on whether ordering has opened).
  Future<void> _savePublished(
    VendorMenuScheduleRepository repository,
    List<String> selection,
    List<String> unavailable,
  ) async {
    final menu = widget.draft.copyWith(
      foodIds: selection,
      unavailableFoodIds: unavailable,
    );
    final error = widget.catalog.validateMenu(menu);
    setState(() => _error = error);
    if (error != null) return;
    setState(() => _saving = true);
    try {
      final saved = await repository.savePublishedMenu(menu);
      if (!mounted) return;
      widget.catalog.putMenu(saved);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Menu updated.')));
      Navigator.pop(context, true);
    } on VendorMenuScheduleFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _foodCard(VendorFood food) {
    final selected = widget.selection.contains(food.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: selected ? VendorColors.sage : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected ? VendorColors.green : VendorColors.line,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            CheckboxListTile(
              key: ValueKey('menu-food-${food.id}'),
              value: selected,
              contentPadding: const EdgeInsets.all(12),
              controlAffinity: ListTileControlAffinity.trailing,
              title: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VendorFoodImage(
                    bytes: food.imageBytes,
                    asset: food.assetImage,
                    url: food.imageUrl,
                    size: 64,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          food.name,
                          style: vendorText(16, weight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'RM ${food.price.toStringAsFixed(2)}',
                          style: vendorText(15),
                        ),
                        Text(
                          widget.catalog.categoryName(food.categoryId),
                          style: vendorText(13, color: VendorColors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              onChanged: _saving || widget.lockSelection
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        widget.selection.add(food.id);
                      } else {
                        widget.selection.remove(food.id);
                        _unavailable.remove(food.id);
                      }
                      _error = null;
                    }),
            ),
            if (selected) ...[
              const Divider(
                height: 1,
                indent: 12,
                endIndent: 12,
                color: VendorColors.line,
              ),
              SwitchListTile.adaptive(
                key: ValueKey('menu-food-availability-${food.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                title: Text(
                  'Availability',
                  style: vendorText(14, weight: FontWeight.w500),
                ),
                subtitle: Text(
                  _unavailable.contains(food.id) ? 'Sold out' : 'Available',
                  style: vendorText(13, color: VendorColors.muted),
                ),
                value: !_unavailable.contains(food.id),
                activeTrackColor: VendorColors.green,
                onChanged: _saving
                    ? null
                    : (available) => setState(() {
                        if (available) {
                          _unavailable.remove(food.id);
                        } else {
                          _unavailable.add(food.id);
                        }
                      }),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      backgroundColor: VendorColors.cream,
      appBar: AppBar(
        title: const Text('Menu food items'),
        backgroundColor: VendorColors.cream,
      ),
      body: SingleChildScrollView(
        key: const ValueKey('menu-food-scroll'),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Select food items',
                  style: vendorText(20, weight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.lockSelection
                      ? 'Ordering is open, so items can no longer be added or '
                            'removed. You can still mark them sold out or '
                            'available.'
                      : 'Choose which items customers can order from this menu.',
                  style: vendorText(14, color: VendorColors.muted),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      shape: const StadiumBorder(),
                      key: const ValueKey('menu-category-all'),
                      label: const Text('All'),
                      selected: _category == null,
                      onSelected: (_) => setState(() => _category = null),
                    ),
                    for (final category in widget.catalog.categories)
                      ChoiceChip(
                        shape: const StadiumBorder(),
                        key: ValueKey('menu-category-${category.id}'),
                        label: Text(category.name),
                        selected: _category == category.id,
                        onSelected: (_) =>
                            setState(() => _category = category.id),
                      ),
                    if (widget.catalog.foods.any(
                      (food) => food.categoryId == null,
                    ))
                      ChoiceChip(
                        shape: const StadiumBorder(),
                        key: const ValueKey('menu-category-uncategorized'),
                        label: const Text('Uncategorized'),
                        selected: _category == '',
                        onSelected: (_) => setState(() => _category = ''),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  '${widget.selection.length} selected',
                  style: vendorText(14),
                ),
                const SizedBox(height: 12),
                if (widget.catalog.foods.isEmpty)
                  const Text('Add a food item in Food before creating a menu.'),
                if (widget.catalog.foods.isNotEmpty &&
                    !widget.catalog.foods.any(
                      (food) =>
                          _category == null ||
                          (food.categoryId ?? '') == _category,
                    ))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'No food items in this category yet.',
                      style: vendorText(14, color: VendorColors.muted),
                    ),
                  ),
                for (final food in widget.catalog.foods)
                  if (_category == null || (food.categoryId ?? '') == _category)
                    _foodCard(food),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                const SizedBox(height: 12),
                if (widget.draft.isPublished &&
                    widget.scheduleRepository != null)
                  FilledButton(
                    key: const ValueKey('save-published-menu'),
                    style: vendorActionStyle(),
                    onPressed: _saving ? null : () => _save(publish: false),
                    child: const Text('Save changes'),
                  )
                else
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('save-menu'),
                        style: vendorActionStyle(),
                        onPressed: _saving ? null : () => _save(publish: false),
                        child: const Text('Save draft'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('publish-menu'),
                        style: vendorActionStyle(
                          background: VendorColors.gold,
                          foreground: VendorColors.ink,
                        ),
                        onPressed: _saving ? null : () => _save(publish: true),
                        child: const Text('Publish'),
                      ),
                    ),
                  ],
                ),
                VendorPreviewNote(
                  message: widget.scheduleRepository == null
                      ? null
                      : widget.draft.isPublished
                      ? 'Changes to a published menu are visible to customers '
                            'straight away.'
                      : 'Publish makes this menu visible to customers.',
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
