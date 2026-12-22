import 'package:flutter/material.dart';

import '../../shared/widgets/dashboard_backdrop.dart';
import 'vendor_order_slips.dart';
import 'vendor_orders_repository.dart';
import 'vendor_ui.dart';

class VendorOrderScaffold extends StatelessWidget {
  const VendorOrderScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
  });
  final String title;
  final Widget body;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Theme(
    data: vendorThemeData(context),
    child: Scaffold(
      appBar: AppBar(
        title: Text(title),
        backgroundColor: VendorColors.cream,
        actions: actions,
      ),
      body: SafeArea(
        child: CustomPaint(painter: DashboardBackdrop(), child: body),
      ),
    ),
  );
}

class VendorOrderRow extends StatelessWidget {
  const VendorOrderRow({super.key, required this.order, required this.onTap});
  final VendorReceivedOrder order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey('vendor-order-${order.id}'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    onTap: onTap,
    title: Text(order.number, style: vendorText(16, weight: FontWeight.w600)),
    subtitle: Text(
      '${vendorDateTime(order.cancelledAt ?? order.placedAt)} · '
      '${vendorOrderMoney(order.total)}',
      style: vendorText(13, color: VendorColors.muted),
    ),
    trailing: const Icon(Icons.chevron_right),
  );
}

class VendorOrderPreviewBanner extends StatelessWidget {
  const VendorOrderPreviewBanner({
    super.key,
    this.message = 'Preview · Sample vendor data',
  });
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: VendorColors.sage,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(message, style: vendorText(14, color: VendorColors.muted)),
  );
}

class VendorOrdersPage extends StatefulWidget {
  const VendorOrdersPage({super.key, required this.repository, this.menu});
  final VendorOrderDataSource repository;
  final VendorOrderMenu? menu;

  @override
  State<VendorOrdersPage> createState() => _VendorOrdersPageState();
}

class _VendorOrdersPageState extends State<VendorOrdersPage> {
  late Future<List<VendorReceivedOrder>> _orders;
  late final void Function() _stopWatching;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _orders = _loadOrders();
    _stopWatching = widget.repository.watchNotifications((type) {
      if (type == null || type == 'new_order' || type == 'order_cancelled') {
        _refreshOrders();
      }
    });
  }

  @override
  void dispose() {
    _stopWatching();
    super.dispose();
  }

  Future<List<VendorReceivedOrder>> _loadOrders() =>
      widget.repository.orders(menuId: widget.menu?.id);

  void _refreshOrders() {
    if (mounted) setState(() => _orders = _loadOrders());
  }

  Future<void> _openKitchenReport({required bool slips}) async {
    final menu = widget.menu;
    if (menu == null || _working) return;
    setState(() => _working = true);
    try {
      final orders = await widget.repository.orders(menuId: menu.id);
      if (!mounted) return;
      if (orders.isEmpty) {
        _message('This menu has no confirmed orders.');
        return;
      }
      if (slips) {
        final bytes = await buildVendorOrderSlips(
          orders.reversed.toList(),
          preview: widget.repository.isPreview,
        );
        if (!mounted) return;
        final date = menu.date.toIso8601String().split('T').first;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => VendorOrderSlipsPage(
              bytes: bytes,
              fileName:
                  'what2eat-${widget.repository.isPreview ? 'sample-' : ''}order-slips-$date-${menu.session}.pdf',
            ),
          ),
        );
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _PreparationPage(menu: menu, orders: orders),
          ),
        );
      }
    } on VendorOrdersFailure catch (failure) {
      if (mounted) _message(failure.message);
    } catch (_) {
      if (mounted) _message('Could not prepare the order slips. Try again.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Widget _actions() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        onPressed: _working || widget.repository.isPreview
            ? null
            : () => _openKitchenReport(slips: false),
        icon: const Icon(Icons.checklist),
        label: const Text('Preparation summary'),
      ),
      OutlinedButton.icon(
        onPressed: _working || widget.repository.isPreview
            ? null
            : () => _openKitchenReport(slips: true),
        icon: const Icon(Icons.print_outlined),
        label: const Text('Order slips'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final menu = widget.menu;
    final body = FutureBuilder<List<VendorReceivedOrder>>(
      future: _orders,
      builder: (context, snapshot) {
        final orders = snapshot.data ?? const <VendorReceivedOrder>[];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (menu == null) const VendorSectionTitle('Orders'),
            if (widget.repository.isPreview) const VendorOrderPreviewBanner(),
            if (snapshot.connectionState != ConnectionState.done)
              const Center(child: CircularProgressIndicator())
            else if (snapshot.hasError)
              TextButton(
                onPressed: _refreshOrders,
                child: const Text('Could not load orders. Retry'),
              )
            else if (orders.isEmpty)
              const VendorPanel(child: Text('No received orders yet'))
            else if (menu == null)
              ..._menuCards(orders)
            else ...[
              Text(
                'Total orders · ${orders.length}',
                style: vendorText(16, weight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _actions(),
              if (_working) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              for (final order in orders)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: VendorPanel(
                    padding: EdgeInsets.zero,
                    child: VendorOrderRow(
                      order: order,
                      onTap: () => openVendorOrder(
                        context,
                        widget.repository,
                        order.id,
                        initialOrder: order,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
    return menu == null
        ? body
        : VendorOrderScaffold(title: vendorOrderMenuLabel(menu), body: body);
  }

  List<Widget> _menuCards(List<VendorReceivedOrder> orders) {
    final totals = <VendorOrderMenu, int>{};
    for (final order in orders) {
      totals.update(order.menu, (count) => count + 1, ifAbsent: () => 1);
    }
    return [
      for (final entry in totals.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: VendorPanel(
            padding: EdgeInsets.zero,
            child: ListTile(
              key: ValueKey('vendor-menu-orders-${entry.key.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              title: Text(
                vendorOrderMenuLabel(entry.key),
                style: vendorText(18, weight: FontWeight.w600),
              ),
              subtitle: Text(
                'Total orders · ${entry.value}',
                style: vendorText(14, color: VendorColors.muted),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  openVendorMenuOrders(context, widget.repository, entry.key),
            ),
          ),
        ),
    ];
  }
}

Future<void> openVendorMenuOrders(
  BuildContext context,
  VendorOrderDataSource repository,
  VendorOrderMenu menu,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => VendorOrdersPage(repository: repository, menu: menu),
  ),
);

Future<void> openVendorOrder(
  BuildContext context,
  VendorOrderDataSource repository,
  String id, {
  VendorReceivedOrder? initialOrder,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _OrderDetailsPage(
      repository: repository,
      id: id,
      initialOrder: initialOrder,
    ),
  ),
);

class _OrderDetailsPage extends StatefulWidget {
  const _OrderDetailsPage({
    required this.repository,
    required this.id,
    this.initialOrder,
  });
  final VendorOrderDataSource repository;
  final String id;
  final VendorReceivedOrder? initialOrder;

  @override
  State<_OrderDetailsPage> createState() => _OrderDetailsPageState();
}

class _OrderDetailsPageState extends State<_OrderDetailsPage> {
  late Future<VendorReceivedOrder> _order = widget.repository.order(widget.id);

  @override
  Widget build(BuildContext context) => VendorOrderScaffold(
    title: 'Order details',
    body: FutureBuilder<VendorReceivedOrder>(
      future: _order,
      initialData: widget.initialOrder,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () =>
                  setState(() => _order = widget.repository.order(widget.id)),
              child: Text(
                snapshot.error is VendorOrdersFailure
                    ? (snapshot.error as VendorOrdersFailure).message
                    : 'Could not open the order. Retry',
              ),
            ),
          );
        }
        final order = snapshot.data;
        if (order == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            VendorPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    order.number,
                    style: vendorText(24, weight: FontWeight.w700),
                  ),
                  Text(vendorOrderMenuLabel(order.menu), style: vendorText(15)),
                  const SizedBox(height: 8),
                  Text(
                    order.cancelled ? 'Cancelled' : 'Confirmed',
                    style: vendorText(
                      14,
                      weight: FontWeight.w600,
                      color: order.cancelled
                          ? VendorColors.danger
                          : VendorColors.green,
                    ),
                  ),
                  if (order.cancelledAt case final time?)
                    Text(vendorDateTime(time), style: vendorText(14)),
                  if (order.cancellationReason case final reason?
                      when reason.isNotEmpty)
                    Text(reason, style: vendorText(14)),
                  const SizedBox(height: 8),
                  Text(
                    'Delivery block ${order.block}',
                    style: vendorText(16, weight: FontWeight.w600),
                  ),
                  if (order.note case final note? when note.isNotEmpty)
                    Text(note, style: vendorText(14)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            VendorPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const VendorSectionTitle('Order items'),
                  for (final item in order.items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${item.quantity} × ${item.name}'),
                      subtitle: item.options.isEmpty
                          ? null
                          : Text(
                              item.options
                                  .map(
                                    (option) =>
                                        '${option.group} · ${option.name}',
                                  )
                                  .join('\n'),
                            ),
                      trailing: Text(vendorOrderMoney(item.total)),
                    ),
                  const Divider(),
                  Text(
                    'Total ${vendorOrderMoney(order.total)}',
                    style: vendorText(17, weight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

typedef VendorPreparationLine = ({
  int quantity,
  Map<VendorOrderOption, int> options,
});
typedef VendorPreparationFood = ({String? id, String name});

Map<VendorPreparationFood, VendorPreparationLine> vendorPreparationTotals(
  List<VendorReceivedOrder> orders,
) {
  final totals = <VendorPreparationFood, VendorPreparationLine>{};
  for (final order in orders.where((order) => !order.cancelled)) {
    for (final item in order.items) {
      final food = (id: item.foodId, name: item.name);
      final existing = totals[food];
      final options = existing?.options ?? <VendorOrderOption, int>{};
      for (final option in item.options) {
        options.update(
          option,
          (count) => count + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
      totals[food] = (
        quantity: (existing?.quantity ?? 0) + item.quantity,
        options: options,
      );
    }
  }
  return totals;
}

class _PreparationPage extends StatelessWidget {
  const _PreparationPage({required this.menu, required this.orders});
  final VendorOrderMenu menu;
  final List<VendorReceivedOrder> orders;

  @override
  Widget build(BuildContext context) {
    final totals = vendorPreparationTotals(orders);
    final foods = totals.keys.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return VendorOrderScaffold(
      title: 'Preparation summary',
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: foods.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                '${vendorOrderMenuLabel(menu)}\n${orders.length} confirmed orders',
                style: vendorText(16, weight: FontWeight.w600),
              ),
            );
          }
          final food = foods[index - 1];
          final total = totals[food]!;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: VendorPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${total.quantity} × ${food.name}',
                    style: vendorText(18, weight: FontWeight.w600),
                  ),
                  for (final option in total.options.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${option.value} × ${option.key.group} · ${option.key.name}',
                        style: vendorText(14, color: VendorColors.muted),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
