import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/dashboard_backdrop.dart';
import '../../shared/widgets/sliding_tab_bar.dart';
import '../authentication/auth_page.dart';
import '../error_reports/error_report_pages.dart';
import '../profile/account_page.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart' show ProfileSection;
import '../messaging/messaging_pages.dart';
import '../messaging/messaging_repository.dart';
import '../reviews/review_models.dart';
import '../reviews/review_widgets.dart';
import '../reviews/vendor_reviews_page.dart';
import 'vendor_catalog.dart';
import 'vendor_categories_page.dart';
import 'vendor_delivery_page.dart';
import 'vendor_food_editor.dart';
import 'vendor_food_repository.dart';
import 'vendor_menu_editor.dart';
import 'vendor_menu_schedule_repository.dart';
import 'vendor_order_notifications_page.dart';
import 'vendor_order_preview.dart';
import 'vendor_order_slips.dart' show vendorOrderMoney;
import 'vendor_orders_page.dart';
import 'vendor_orders_repository.dart';
import 'vendor_payout_bank_page.dart';
import 'vendor_ui.dart';

class VendorDashboardPage extends StatefulWidget {
  const VendorDashboardPage({
    super.key,
    required this.name,
    this.catalog,
    this.profileRepository,
    this.messagingRepository,
    this.foodRepository,
    this.scheduleRepository,
    this.ordersRepository,
  });
  final String name;

  /// Injected by tests. When null, the dashboard creates a catalog and loads
  /// the vendor's food items from Supabase.
  final VendorCatalog? catalog;
  final ProfileRepository? profileRepository;
  final MessagingRepository? messagingRepository;

  /// Source of the vendor's food items. Defaults to Supabase when [catalog]
  /// is not injected; with an injected catalog and no repository, the
  /// catalog's own items are shown.
  final VendorFoodRepository? foodRepository;
  final VendorMenuScheduleRepository? scheduleRepository;
  final VendorOrderDataSource? ordersRepository;
  @override
  State<VendorDashboardPage> createState() => _VendorDashboardPageState();
}

class _LatestOrderRow extends StatelessWidget {
  const _LatestOrderRow({required this.order, required this.onTap});

  final VendorReceivedOrder order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('vendor-home-order-${order.id}'),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        order.number,
                        style: vendorText(16, weight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        vendorOrderMoney(order.total),
                        textAlign: TextAlign.end,
                        style:
                            vendorText(
                              16,
                              weight: FontWeight.w600,
                              color: VendorColors.green,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(order.customerName, style: vendorText(14)),
                Text(vendorOrderMenuLabel(order.menu), style: vendorText(14)),
                Text(
                  'Received ${vendorDateTime(order.placedAt)}',
                  style: vendorText(13, color: VendorColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, size: 20, color: VendorColors.muted),
        ],
      ),
    ),
  );
}

class _VendorDashboardPageState extends State<VendorDashboardPage>
    with WidgetsBindingObserver {
  late String _name = widget.name;
  late final VendorCatalog _catalog = widget.catalog ?? VendorCatalog();
  final _scroll = ScrollController();
  static const _ordersTab = 4;
  int _tab = 0;
  VendorMenuFilter _menuFilter = VendorMenuFilter.all;
  String? _category;
  Timer? _menuRefreshTimer;
  final _deliveryPreviews = <String, VendorDeliveryPreview>{};
  final _readDeliveryNotices = <({String id, DateTime closedAt})>{};
  late final VendorFoodRepository? _foodRepository =
      widget.foodRepository ??
      (widget.catalog == null ? SupabaseVendorFoodRepository() : null);
  bool _foodsLoading = false;
  String? _foodsError;
  late final VendorMenuScheduleRepository? _scheduleRepository =
      widget.scheduleRepository ??
      (widget.catalog == null ? VendorMenuScheduleRepository() : null);
  bool _menusLoading = false;
  String? _menusError;
  final _busyMenus = <String>{};
  late final VendorOrderDataSource? _ordersRepository =
      widget.ordersRepository ??
      (widget.catalog == null ? VendorOrdersRepository() : null);
  late final VendorOrderDataSource? _orderPreview =
      widget.ordersRepository ??
      (widget.catalog == null ? VendorOrderPreview() : null);
  Future<List<VendorReceivedOrder>>? _latestOrders;
  Future<bool>? _hasUnread;
  void Function()? _stopWatchingOrders;

  void _selectCategory(String? id) => setState(() => _category = id);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_scheduleRepository != null) _catalog.replaceMenus([]);
    _catalog.removeExpiredClosedMenus(DateTime.now());
    _catalog.addListener(_scheduleMenuRefresh);
    _scheduleMenuRefresh();
    _loadFoods();
    _loadMenus();
    _refreshNotifications();
    _loadLatestOrders();
    _stopWatchingOrders = _ordersRepository?.watchNotifications((type) {
      if (mounted &&
          (type == null || type == 'new_order' || type == 'order_cancelled')) {
        setState(_loadLatestOrders);
      }
    });
  }

  void _refreshNotifications() {
    _hasUnread = _orderPreview?.hasUnreadNotifications();
    _hasUnread?.ignore();
  }

  void _loadLatestOrders() {
    _latestOrders = _ordersRepository?.orders(limit: 3);
    _latestOrders?.ignore();
  }

  Widget _latestReceivedOrders(VendorOrderDataSource repository) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      VendorSectionTitle(
        'Latest received orders',
        action: TextButton(
          onPressed: () => _navigate(_ordersTab),
          child: const Text('View all'),
        ),
      ),
      FutureBuilder<List<VendorReceivedOrder>>(
        future: _latestOrders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return VendorPanel(
              child: TextButton(
                onPressed: () => setState(_loadLatestOrders),
                child: const Text('Could not load orders. Retry'),
              ),
            );
          }
          final orders = snapshot.data;
          if (orders == null) return const LinearProgressIndicator();
          if (orders.isEmpty) {
            return const VendorPanel(child: Text('No received orders yet'));
          }
          return VendorPanel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, order) in orders.indexed) ...[
                  if (index > 0)
                    const Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: VendorColors.line,
                    ),
                  _LatestOrderRow(
                    order: order,
                    onTap: () => openVendorOrder(
                      context,
                      repository,
                      order.id,
                      initialOrder: order,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ],
  );

  void _openMenuOrders(VendorMenu menu) {
    final repository = _ordersRepository;
    if (repository == null) return;
    openVendorMenuOrders(
      context,
      repository,
      _orderMenu(menu),
      deliveryFooter: _buildDeliveryFooter,
    );
  }

  VendorOrderMenu _orderMenu(VendorMenu menu) =>
      (id: menu.id, session: menu.session.name, date: menu.date);

  List<VendorMenu> get _closedMenus {
    final now = DateTime.now();
    return _catalog.menus
        .where((menu) => _deliveryAvailable(menu, now))
        .toList()
      ..sort((a, b) => b.closingAt.compareTo(a.closingAt));
  }

  bool _deliveryAvailable(VendorMenu menu, DateTime now) =>
      menu.isPublished && !now.isBefore(menu.closingAt);

  Widget? _buildDeliveryFooter(VendorOrderMenu orderMenu) {
    final now = DateTime.now();
    final menu = _catalog.menus
        .where((menu) => menu.id == orderMenu.id)
        .firstOrNull;
    // Older closed menus can be absent from the dashboard catalog.
    final closed = menu == null
        ? DateUtils.dateOnly(orderMenu.date).isBefore(DateUtils.dateOnly(now))
        : _deliveryAvailable(menu, now);
    if (!closed) return null;
    return Material(
      color: VendorColors.cream,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton.icon(
          key: ValueKey('manage-delivery-${orderMenu.id}'),
          onPressed: () => _openDelivery(menu: orderMenu),
          icon: const Icon(Icons.local_shipping_outlined),
          label: const Text('Manage Delivery'),
        ),
      ),
    );
  }

  Future<void> _openDelivery({VendorOrderMenu? menu}) {
    final id = menu?.id ?? 'delivery-example';
    final label = menu == null
        ? 'Lunch · Example menu'
        : vendorOrderMenuLabel(menu);
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VendorDeliveryPage(
          menuLabel: label,
          preview: _deliveryPreviews.putIfAbsent(
            id,
            VendorDeliveryPreview.sample,
          ),
        ),
      ),
    );
  }

  Widget _deliveryNotice([VendorMenu? menu]) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: VendorPanel(
      padding: EdgeInsets.zero,
      child: ListTile(
        contentPadding: const EdgeInsets.all(16),
        leading: const Icon(
          Icons.local_shipping_outlined,
          color: VendorColors.green,
        ),
        title: const Text('Menu ordering closed'),
        subtitle: Text(
          menu == null
              ? 'Delivery preview · Example menu'
              : '${menu.session.label} · ${vendorDate(menu.date)}\nPreview · Plan delivery',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          if (menu != null) {
            setState(
              () => _readDeliveryNotices.add((
                id: menu.id,
                closedAt: menu.closingAt,
              )),
            );
          }
          _openDelivery(menu: menu == null ? null : _orderMenu(menu));
        },
      ),
    ),
  );

  Future<void> _openNotifications(VendorOrderDataSource repository) async {
    final closedMenus = _closedMenus;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VendorOrderNotificationsPage(
          repository: repository,
          previewAlerts: [
            if (closedMenus.isEmpty) _deliveryNotice(),
            for (final menu in closedMenus) _deliveryNotice(menu),
          ],
        ),
      ),
    );
    if (mounted) setState(_refreshNotifications);
  }

  /// Where payout bank details are read and saved: the real vendor account,
  /// or the sample data in preview mode.
  VendorOrderDataSource? get _payoutRepository =>
      _ordersRepository ?? _orderPreview;

  /// True when the vendor may create a menu. Without a saved payout bank
  /// account, offers to add one first, since payouts are automatic.
  Future<bool> _hasPayoutAccount() async {
    final repository = _payoutRepository;
    if (repository == null) return true;
    VendorBankDetails? details;
    try {
      details = await repository.bankDetails();
    } on VendorOrdersFailure catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failure.message)));
      }
      return false;
    }
    if (details != null) return true;
    if (!mounted) return false;
    final add = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add your payout bank account'),
        content: const Text(
          'Your earnings from each menu are paid to your bank account '
          'automatically after the menu closes. Add your bank details '
          'before creating a menu.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Add bank account'),
          ),
        ],
      ),
    );
    if (add != true || !mounted) return false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            VendorPayoutBankPage(repository: repository, startEditing: true),
      ),
    );
    try {
      return await repository.bankDetails() != null;
    } on VendorOrdersFailure {
      return false;
    }
  }

  Future<void> _loadMenus() async {
    final repository = _scheduleRepository;
    if (!mounted || repository == null || _menusLoading) return;
    setState(() {
      _menusLoading = true;
      _menusError = null;
    });
    try {
      final menus = await repository.loadMenus();
      if (mounted) {
        _catalog.replaceMenus(menus);
        _catalog.removeExpiredClosedMenus(DateTime.now());
      }
    } on VendorMenuScheduleFailure catch (failure) {
      if (mounted) setState(() => _menusError = failure.message);
    } finally {
      if (mounted) setState(() => _menusLoading = false);
    }
  }

  Future<void> _loadFoods() async {
    final repository = _foodRepository;
    if (repository == null || _foodsLoading) return;
    setState(() {
      _foodsLoading = true;
      _foodsError = null;
    });
    try {
      // Categories first, so food items never show with a missing category.
      final categories = await repository.loadCategories();
      final foods = await repository.loadFoods();
      if (mounted) {
        _catalog
          ..replaceCategories(categories)
          ..replaceFoods(
            foods,
            updatePreviewMenus: _scheduleRepository == null,
          );
      }
    } on VendorFoodFailure catch (failure) {
      if (mounted) setState(() => _foodsError = failure.message);
    } finally {
      if (mounted) setState(() => _foodsLoading = false);
    }
  }

  void _scheduleMenuRefresh() {
    _menuRefreshTimer?.cancel();
    final now = DateTime.now();
    var nextRefresh = DateTime(now.year, now.month, now.day + 1);
    for (final menu in _catalog.menus) {
      if (menu.isPublished &&
          menu.closingAt.isAfter(now) &&
          menu.closingAt.isBefore(nextRefresh)) {
        nextRefresh = menu.closingAt;
      }
    }
    _menuRefreshTimer = Timer(nextRefresh.difference(now), _refreshMenus);
  }

  void _refreshMenus() {
    if (!mounted) return;
    _catalog.removeExpiredClosedMenus(DateTime.now());
    setState(() {});
    _scheduleMenuRefresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {
        _refreshNotifications();
        _loadLatestOrders();
      });
      _refreshMenus();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _menuRefreshTimer?.cancel();
    _catalog.removeListener(_scheduleMenuRefresh);
    _stopWatchingOrders?.call();
    _scroll.dispose();
    if (widget.catalog == null) _catalog.dispose();
    super.dispose();
  }

  void _navigate(int tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      if (tab == 0) _loadLatestOrders();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _openMenuFilter(String id) {
    setState(() {
      _menuFilter = switch (id) {
        'active' => VendorMenuFilter.active,
        'today' => VendorMenuFilter.today,
        _ => VendorMenuFilter.draft,
      };
      _tab = 1;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _openProfile() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => AccountPage(
        repository: widget.profileRepository,
        extraSections: [
          if (_payoutRepository case final repository?)
            ProfileSection(
              title: 'Payouts',
              subtitle:
                  'Earnings are paid here automatically after each menu closes.',
              children: [VendorPayoutAccountSection(repository: repository)],
            ),
        ],
        onUpdated: (profile) {
          if (mounted) setState(() => _name = profile.displayName);
        },
      ),
    ),
  );

  Future<void> _logout() async {
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AuthPage()),
      (_) => false,
    );
  }

  Future<void> _editMenu([VendorMenu? menu]) async {
    if (_menusLoading || _menusError != null) return;
    if (_foodsLoading || _foodsError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_foodsError ?? 'Your food catalog is loading.'),
          action: _foodsError == null
              ? null
              : SnackBarAction(label: 'Retry', onPressed: _loadFoods),
        ),
      );
      return;
    }
    if (menu == null && !await _hasPayoutAccount()) return;
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Theme(
          data: vendorThemeData(context),
          child: VendorMenuEditor(
            catalog: _catalog,
            menu: menu,
            scheduleRepository: _scheduleRepository,
          ),
        ),
      ),
    );
  }

  Future<void> _editFood([VendorFood? food]) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (context) => Theme(
            data: vendorThemeData(context),
            child: VendorFoodEditor(
              catalog: _catalog,
              food: food,
              repository: _foodRepository,
              initialCategoryId:
                  _catalog.categories.any(
                    (category) => category.id == _category,
                  )
                  ? _category
                  : null,
            ),
          ),
        ),
      );
  Future<void> _editCategories() {
    final editorKey = GlobalKey<VendorCategoriesPageState>();
    return showDialog<void>(
      context: context,
      builder: (context) => Theme(
        data: vendorThemeData(context),
        child: Dialog(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 480,
              maxHeight: MediaQuery.sizeOf(context).height * .8,
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Edit categories',
                    style: vendorText(24, weight: FontWeight.w500),
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: SingleChildScrollView(
                      child: ListenableBuilder(
                        listenable: _catalog,
                        builder: (_, _) => VendorCategoriesPage(
                          key: editorKey,
                          catalog: _catalog,
                          showHeading: false,
                          repository: _foodRepository,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () async {
                        // Saves any renamed category that was not saved yet.
                        final saved =
                            await editorKey.currentState?.saveChanges() ?? true;
                        if (saved && context.mounted) Navigator.pop(context);
                      },
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _publish(VendorMenu menu) async {
    const action = 'Publish';
    if (_busyMenus.contains(menu.id)) return;
    final repository = _scheduleRepository;
    final confirmed = await vendorConfirm(
      context,
      title: '$action menu?',
      action: action,
      message:
          '${menu.session.label} · ${vendorDate(menu.date)}\n\n'
          '${repository == null ? 'This changes the local preview only.' : 'Customers will see this meal session. The menu opens during its scheduled ordering window.'}',
    );
    if (!mounted || !confirmed) return;
    String message;
    if (repository == null) {
      message =
          _catalog.setPublished(menu.id, true) ??
          'Menu published in the local preview.';
    } else {
      if (!_busyMenus.add(menu.id)) return;
      setState(() {});
      try {
        final published = await repository.publishMenu(menu.id);
        if (!mounted) return;
        _catalog.putMenu(published);
        message = 'Menu published.';
      } on VendorMenuScheduleFailure catch (failure) {
        message = failure.message;
      } finally {
        _busyMenus.remove(menu.id);
        if (mounted) setState(() {});
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _closeOrders(VendorMenu menu) async {
    final repository = _scheduleRepository;
    final confirmed = await vendorConfirm(
      context,
      title: 'Close orders?',
      action: 'Close Order',
      message: repository == null
          ? 'Stop accepting new orders for this menu? It will remain published. This changes the local preview only.'
          : 'Stop accepting new orders for this menu now? Customers who already ordered keep their orders.',
    );
    if (!mounted || !confirmed) return;
    if (repository != null) {
      if (!_busyMenus.add(menu.id)) return;
      setState(() {});
      String message;
      try {
        _catalog.putMenu(await repository.closeOrdersNow(menu.id));
        message = 'Ordering closed. Customers can no longer order from this menu.';
      } on VendorMenuScheduleFailure catch (failure) {
        message = failure.message;
      } finally {
        _busyMenus.remove(menu.id);
        if (mounted) setState(() {});
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final error = _catalog.closeMenuOrders(menu.id, DateTime.now());
    if (error == null) setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error ?? 'Orders closed in the local preview.')),
    );
  }

  Future<void> _deleteMenu(VendorMenu menu) async {
    final repository = menu.isPublished ? null : _scheduleRepository;
    if (_busyMenus.contains(menu.id)) return;
    final session = menu.session.label.toLowerCase();
    final confirmed = await vendorConfirm(
      context,
      title: 'Delete menu?',
      action: 'Delete',
      message: repository == null
          ? 'Delete this $session menu from the local preview? Your food catalog will be kept.'
          : 'Permanently delete this $session draft? Your food catalog will be kept.',
    );
    if (!mounted || !confirmed) return;
    if (repository != null) {
      if (!_busyMenus.add(menu.id)) return;
      setState(() {});
      try {
        await repository.deleteDraft(menu.id);
      } on VendorMenuScheduleFailure catch (failure) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(failure.message)));
        }
        return;
      } finally {
        _busyMenus.remove(menu.id);
        if (mounted) setState(() {});
      }
      if (!mounted) return;
    }
    _catalog.removeMenu(menu.id);
  }

  Future<void> _removeFood(VendorFood food) async {
    final repository = _foodRepository;
    if (repository == null) {
      if (await vendorConfirm(
        context,
        title: 'Remove food item?',
        action: 'Remove',
        message:
            'Remove “${food.name}” from this preview and its menus? Menus left without food will become drafts. No database records will change.',
      )) {
        _catalog.removeFood(food.id);
      }
      return;
    }
    final confirmed = await vendorConfirm(
      context,
      title: 'Delete food item?',
      action: 'Delete',
      message:
          'Delete “${food.name}”? It will also be removed from any menus that include it. This cannot be undone.',
    );
    if (!mounted || !confirmed) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await repository.deleteFood(food.id);
      if (!mounted) return;
      _catalog.removeFood(
        food.id,
        updatePreviewMenus: _scheduleRepository == null,
      );
      messenger.showSnackBar(
        SnackBar(content: Text('“${food.name}” was deleted.')),
      );
    } on VendorFoodFailure catch (failure) {
      messenger.showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: vendorThemeData(context),
    child: Scaffold(
      backgroundColor: VendorColors.cream,
      // Messages shows its own title bar; the tab bar stays visible.
      appBar: _tab == 3
          ? null
          : AppBar(
              automaticallyImplyLeading: false,
              backgroundColor: VendorColors.cream,
              surfaceTintColor: Colors.transparent,
              toolbarHeight: 72,
              titleSpacing: 16,
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: VendorColors.gold,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.ramen_dining_rounded,
                        size: 28,
                        color: VendorColors.ink,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'What2Eat',
                      style: vendorText(
                        24,
                        weight: FontWeight.w700,
                        color: VendorColors.green,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (_orderPreview case final repository?)
                  FutureBuilder<bool>(
                    future: _hasUnread,
                    builder: (context, snapshot) {
                      final unread =
                          snapshot.data == true ||
                          _closedMenus.any(
                            (menu) => !_readDeliveryNotices.contains((
                              id: menu.id,
                              closedAt: menu.closingAt,
                            )),
                          );
                      return IconButton(
                        tooltip: unread
                            ? 'Notifications, unread updates'
                            : 'Notifications',
                        onPressed: () => _openNotifications(repository),
                        icon: Badge(
                          isLabelVisible: unread,
                          child: const Icon(
                            Icons.notifications_outlined,
                            color: VendorColors.green,
                          ),
                        ),
                      );
                    },
                  ),
                IconButton(
                  key: const ValueKey('report-problem'),
                  tooltip: 'Report a problem',
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ErrorReportsPage(
                        reports: sampleErrorReports(vendor: true),
                      ),
                    ),
                  ),
                  icon: const Icon(
                    Icons.bug_report_outlined,
                    color: VendorColors.green,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Account options',
                  icon: const Icon(
                    Icons.account_circle_outlined,
                    size: 28,
                    color: VendorColors.green,
                  ),
                  onSelected: (value) {
                    if (value == 'profile') _openProfile();
                    if (value == 'logout') _logout();
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'profile',
                      child: Row(
                        children: [
                          Icon(Icons.person_outline, size: 20),
                          SizedBox(width: 12),
                          Text('Profile'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'logout',
                      child: Row(
                        children: [
                          Icon(Icons.logout, size: 20, color: Colors.redAccent),
                          SizedBox(width: 12),
                          Text(
                            'Logout',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
              ],
            ),
      body: _tab == 3
          ? MessagesPage(repository: widget.messagingRepository)
          : CustomPaint(
              painter: DashboardBackdrop(),
              child: SizedBox.expand(
                child: _tab == _ordersTab && _ordersRepository != null
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 850),
                          child: VendorOrdersPage(
                            repository: _ordersRepository,
                            deliveryFooter: _buildDeliveryFooter,
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        key: const ValueKey('vendor-dashboard-scroll'),
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 850),
                            child: ListenableBuilder(
                              listenable: _catalog,
                              builder: (context, _) => Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  switch (_tab) {
                                    1 => _menusPage(),
                                    2 => _foodsPage(),
                                    _ => _home(),
                                  },
                                  if (_tab != 2 && _menusLoading)
                                    const LinearProgressIndicator(),
                                  if (_tab != 2 && _menusError != null) ...[
                                    Text(_menusError!, style: vendorText(15)),
                                    TextButton(
                                      onPressed: _loadMenus,
                                      child: const Text('Retry menus'),
                                    ),
                                  ],
                                  if (_tab == 2
                                      ? _foodRepository == null
                                      : _scheduleRepository == null)
                                    const VendorPreviewNote(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
      bottomNavigationBar: SlidingTabBar(
        keyPrefix: 'vendor',
        selected: _tab,
        onSelected: (index) {
          if (index != _ordersTab || _ordersRepository != null) {
            _navigate(index);
          }
        },
        tabs: const [
          (label: 'Home', icon: Icons.home_outlined),
          (label: 'Menus', icon: Icons.calendar_month_outlined),
          (label: 'Food', icon: Icons.restaurant_menu),
          (label: 'Messages', icon: Icons.chat_bubble_outline),
          (label: 'Orders', icon: Icons.receipt_long_outlined),
        ],
      ),
    ),
  );

  Widget _home() {
    final firstName = _name.trim().isEmpty
        ? 'there'
        : _name.trim().split(RegExp(r'\s+')).first;
    final counts = _catalog.menuCountsAt(DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Welcome back, ',
                style: vendorText(22, color: VendorColors.muted),
              ),
              TextSpan(
                text: '$firstName! 👋',
                style: vendorText(28, weight: FontWeight.w700),
              ),
            ],
          ),
          style: vendorText(22),
        ),
        const SizedBox(height: 24),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _summaryCard(
                  'active',
                  'Active menus',
                  'Published and open for orders',
                  counts.active,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _summaryCard(
                  'today',
                  "Today's menus",
                  'Published and scheduled for today',
                  counts.today,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _summaryCard(
                  'draft',
                  'Draft menus',
                  'Not published',
                  counts.draft,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _menusLoading || _menusError != null ? null : _editMenu,
          style: FilledButton.styleFrom(
            backgroundColor: VendorColors.green,
            foregroundColor: VendorColors.cream,
          ),
          icon: const Icon(Icons.add),
          label: const Text('Create menu'),
        ),
        if (_ordersRepository case final repository?) ...[
          const SizedBox(height: 24),
          _latestReceivedOrders(repository),
        ],
        const SizedBox(height: 24),
        _latestReviews(),
      ],
    );
  }

  void _openReviews() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => VendorReviewsPage(
        vendorId: PreviewReviewStore.myVendorKey,
        vendorName: _name,
        forVendor: true,
      ),
    ),
  );

  /// The vendor's rating and newest reviews (preview: sample data).
  /// Vendors can read reviews but not change or delete them.
  Widget _latestReviews() => ListenableBuilder(
    listenable: PreviewReviewStore.instance,
    builder: (context, _) {
      final reviews = PreviewReviewStore.instance.reviewsFor(
        PreviewReviewStore.myVendorKey,
      );
      return Column(
        key: const ValueKey('vendor-latest-reviews'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VendorSectionTitle(
            'Ratings & reviews',
            action: TextButton(
              key: const ValueKey('vendor-reviews-view-all'),
              onPressed: _openReviews,
              child: const Text('View all'),
            ),
          ),
          RatingSummaryCard(summary: VendorRatingSummary.of(reviews)),
          const SizedBox(height: 12),
          if (reviews.isEmpty)
            const VendorPanel(child: Text('No reviews yet'))
          else
            for (final review in reviews.take(2))
              ReviewCard(review: review, markMine: false),
        ],
      );
    },
  );

  Widget _summaryCard(String id, String label, String description, int count) =>
      Semantics(
        label: '$label: $count. $description',
        button: true,
        onTap: () => _openMenuFilter(id),
        excludeSemantics: true,
        child: Tooltip(
          message: description,
          child: Material(
            key: ValueKey('vendor-summary-$id'),
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: VendorColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _openMenuFilter(id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$count',
                      key: ValueKey('vendor-summary-$id-count'),
                      style: vendorText(32, weight: FontWeight.w500).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: vendorText(14, color: VendorColors.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _menusPage() {
    final menus = _catalog.menusFor(_menuFilter, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Menus', style: vendorText(23, weight: FontWeight.w600)),
        const SizedBox(height: 12),
        Tooltip(
          message: 'Create menu',
          child: FilledButton.icon(
            onPressed: _menusLoading || _menusError != null ? null : _editMenu,
            style: FilledButton.styleFrom(
              backgroundColor: VendorColors.green,
              foregroundColor: VendorColors.cream,
            ),
            icon: const Icon(Icons.add),
            label: const Text('Create menu'),
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = (constraints.maxWidth - 24) / 4;
            final minimumWidth = MediaQuery.textScalerOf(context).scale(76);
            final width = availableWidth < minimumWidth
                ? minimumWidth
                : availableWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final filter in VendorMenuFilter.values.where(
                    (filter) => filter != VendorMenuFilter.all,
                  )) ...[
                    if (filter != VendorMenuFilter.active)
                      const SizedBox(width: 8),
                    SizedBox(
                      width: width,
                      child: ChoiceChip(
                        shape: const StadiumBorder(),
                        key: ValueKey('vendor-menu-filter-${filter.name}'),
                        label: SizedBox(
                          width: double.infinity,
                          child: Text(
                            switch (filter) {
                              VendorMenuFilter.active => 'Active',
                              VendorMenuFilter.today => 'Today',
                              VendorMenuFilter.draft => 'Draft',
                              VendorMenuFilter.published => 'Published',
                              VendorMenuFilter.all => 'All',
                            },
                            textAlign: TextAlign.center,
                            style: vendorText(13),
                          ),
                        ),
                        labelPadding: EdgeInsets.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 12,
                        ),
                        showCheckmark: false,
                        selected: _menuFilter == filter,
                        backgroundColor: Colors.white,
                        selectedColor: VendorColors.gold,
                        onSelected: (selected) => setState(
                          () => _menuFilter = selected
                              ? filter
                              : VendorMenuFilter.all,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(
            '${menus.length} ${menus.length == 1 ? 'menu' : 'menus'}',
            style: vendorText(14, color: VendorColors.muted),
          ),
        ),
        const SizedBox(height: 12),
        if (menus.isEmpty)
          const VendorPanel(
            child: Text(
              'No menus in this view. Choose Create menu to add one.',
            ),
          ),
        for (final menu in menus)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _menuCard(menu),
          ),
      ],
    );
  }

  Widget _menuCard(VendorMenu menu) {
    final busy = _busyMenus.contains(menu.id);
    final now = DateTime.now();
    final active = matchesVendorMenuFilter(menu, VendorMenuFilter.active, now);
    final status = !menu.isPublished
        ? 'Draft'
        : active
        ? 'Active'
        : !now.isBefore(menu.closingAt)
        ? 'Orders closed'
        : 'Published';
    final actions = <Widget>[
      FilledButton(
        key: ValueKey('edit-${menu.id}'),
        style: vendorActionStyle(),
        // A published menu can't change once ordering has closed.
        onPressed: busy || (menu.isPublished && !now.isBefore(menu.closingAt))
            ? null
            : () => _editMenu(menu),
        child: const Text('Edit'),
      ),
      if (!menu.isPublished)
        FilledButton(
          key: ValueKey('publish-${menu.id}'),
          style: vendorActionStyle(
            background: VendorColors.gold,
            foreground: VendorColors.ink,
          ),
          onPressed: busy ? null : () => _publish(menu),
          child: const Text('Publish'),
        ),
      if (_menuFilter != VendorMenuFilter.published && active)
        FilledButton(
          key: ValueKey('close-orders-${menu.id}'),
          style: vendorActionStyle(
            background: VendorColors.dangerSurface,
            foreground: VendorColors.danger,
          ),
          onPressed: busy ? null : () => _closeOrders(menu),
          child: const Text('Close Order'),
        )
      else if (menu.isPublished)
        FilledButton(
          key: ValueKey('delete-menu-${menu.id}'),
          style: vendorActionStyle(
            background: VendorColors.dangerSurface,
            foreground: VendorColors.danger,
          ),
          onPressed: () => _deleteMenu(menu),
          child: const Text('Delete'),
        ),
    ];
    return VendorPanel(
      key: ValueKey('vendor-menu-${menu.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Text.rich(
                  key: ValueKey('menu-date-${menu.id}'),
                  TextSpan(
                    children: [
                      TextSpan(text: menu.session.label),
                      TextSpan(
                        text: ' (${vendorDate(menu.date)})',
                        style: vendorText(18, weight: FontWeight.w600),
                      ),
                    ],
                  ),
                  style: vendorText(18, weight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.topRight,
                  child: Container(
                    key: ValueKey('menu-status-${menu.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: menu.isPublished
                          ? VendorColors.sage
                          : VendorColors.draft,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      status,
                      textAlign: TextAlign.center,
                      style: vendorText(12, color: VendorColors.green),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${menu.foodIds.length} ${menu.foodIds.length == 1 ? 'food item' : 'food items'}',
            key: ValueKey('menu-food-count-${menu.id}'),
            style: vendorText(14, weight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          _menuWindow('Ordering opens', menu.openingAt),
          const SizedBox(height: 8),
          _menuWindow('Ordering closes', menu.closingAt),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'Estimated delivery',
                style: vendorText(13, color: VendorColors.muted),
              ),
              Text(
                '${vendorTime(menu.deliveryStart)}–${vendorTime(menu.deliveryEnd)}',
                style: vendorText(16, weight: FontWeight.w500),
              ),
            ],
          ),
          const Divider(height: 24, color: VendorColors.line),
          LayoutBuilder(
            builder: (context, constraints) {
              final minimumWidth = MediaQuery.textScalerOf(context).scale(88);
              final columns = ((constraints.maxWidth + 8) / (minimumWidth + 8))
                  .floor()
                  .clamp(1, actions.length);
              final width =
                  (constraints.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in actions)
                    SizedBox(width: width, child: action),
                ],
              );
            },
          ),
          if (!menu.isPublished) ...[
            const SizedBox(height: 8),
            FilledButton(
              key: ValueKey('delete-menu-${menu.id}'),
              style: vendorActionStyle(
                background: VendorColors.dangerSurface,
                foreground: VendorColors.danger,
              ),
              onPressed: busy ? null : () => _deleteMenu(menu),
              child: const Text('Delete'),
            ),
          ] else if (_ordersRepository?.isPreview == false) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _openMenuOrders(menu),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('View orders'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _menuWindow(String label, DateTime value) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        flex: 2,
        child: Text(label, style: vendorText(13, color: VendorColors.muted)),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 3,
        child: Text(
          '${vendorDate(value)} · ${vendorTime(value.hour * 60 + value.minute)}',
          textAlign: TextAlign.end,
          style: vendorText(13),
        ),
      ),
    ],
  );

  Widget _foodsPage() {
    final selected =
        _category == '' ||
            _catalog.categories.any((category) => category.id == _category)
        ? _category
        : null;
    final foods = _catalog.foods.where(
      (food) => selected == null || (food.categoryId ?? '') == selected,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const VendorSectionTitle('Food & categories'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              shape: const StadiumBorder(),
              label: const Text('All'),
              selected: selected == null,
              selectedColor: VendorColors.gold,
              onSelected: (_) => _selectCategory(null),
            ),
            for (final category in _catalog.categories)
              ChoiceChip(
                shape: const StadiumBorder(),
                label: Text(category.name),
                selected: selected == category.id,
                selectedColor: VendorColors.gold,
                onSelected: (_) => _selectCategory(category.id),
              ),
            ChoiceChip(
              key: const ValueKey('vendor-category-uncategorized'),
              shape: const StadiumBorder(),
              label: const Text('Uncategorized'),
              selected: selected == '',
              selectedColor: VendorColors.gold,
              onSelected: (_) => _selectCategory(''),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton.filledTonal(
                  key: const ValueKey('vendor-add-category'),
                  tooltip: 'Add category',
                  style: IconButton.styleFrom(
                    backgroundColor: VendorColors.sage,
                    foregroundColor: VendorColors.green,
                    minimumSize: const Size(36, 36),
                    fixedSize: const Size(36, 36),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: () => showVendorCategoryDialog(
                    context,
                    _catalog,
                    repository: _foodRepository,
                  ),
                  icon: const Icon(Icons.add),
                ),
                IconButton.filledTonal(
                  key: const ValueKey('vendor-edit-categories'),
                  tooltip: 'Edit categories',
                  style: IconButton.styleFrom(
                    backgroundColor: VendorColors.sage,
                    foregroundColor: VendorColors.green,
                    minimumSize: const Size(36, 36),
                    fixedSize: const Size(36, 36),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    shape: const CircleBorder(),
                  ),
                  onPressed: _editCategories,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('vendor-create-food'),
          onPressed: _editFood,
          style: FilledButton.styleFrom(
            backgroundColor: VendorColors.green,
            foregroundColor: VendorColors.cream,
          ),
          icon: const Icon(Icons.add),
          label: const Text('Create item'),
        ),
        const SizedBox(height: 16),
        if (_foodsLoading)
          const Padding(
            key: ValueKey('vendor-foods-loading'),
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_foodsError != null)
          VendorPanel(
            key: const ValueKey('vendor-foods-error'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_foodsError!, style: vendorText(15)),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('vendor-foods-retry'),
                    onPressed: _loadFoods,
                    child: const Text('Retry'),
                  ),
                ),
              ],
            ),
          )
        else if (foods.isEmpty)
          const VendorPanel(child: Text('No food items in this view yet.')),
        if (!_foodsLoading && _foodsError == null)
          for (final food in foods)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _foodCard(food),
            ),
      ],
    );
  }

  Widget _foodCard(VendorFood food) => VendorPanel(
    key: ValueKey('vendor-food-${food.id}'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VendorFoodImage(
              bytes: food.imageBytes,
              asset: food.assetImage,
              url: food.imageUrl,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    food.name,
                    style: vendorText(19, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'RM ${food.price.toStringAsFixed(2)}',
                    style: vendorText(18, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (food.description.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            food.description,
            style: vendorText(14, color: VendorColors.muted),
          ),
        ],
        if (!food.isAvailable) ...[
          const SizedBox(height: 10),
          Text('Unavailable', style: vendorText(13, color: VendorColors.muted)),
        ],
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          children: [
            IconButton(
              key: ValueKey('edit-food-${food.id}'),
              tooltip: 'Edit ${food.name}',
              onPressed: () => _editFood(food),
              // Set on the button, not the Icon, so it greys out when off.
              color: VendorColors.green,
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              key: ValueKey('remove-food-${food.id}'),
              tooltip: 'Remove ${food.name}',
              onPressed: () => _removeFood(food),
              color: VendorColors.danger,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ],
    ),
  );
}
