import 'package:flutter/material.dart';

import '../../shared/widgets/dashboard_backdrop.dart';
import '../messaging/messaging_pages.dart';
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
    title: Text(
      order.number,
      style: vendorText(
        16,
        weight: FontWeight.w600,
        color: order.cancelled ? VendorColors.muted : VendorColors.ink,
      ),
    ),
    subtitle: Text(
      '${order.customerName}\n'
      '${vendorDateTime(order.cancelledAt ?? order.placedAt)} · '
      '${vendorOrderMoney(order.total)}',
      style: vendorText(13, color: VendorColors.muted),
    ),
    trailing: Icon(
      Icons.chevron_right,
      color: order.cancelled ? VendorColors.muted : null,
    ),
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

typedef VendorDeliveryFooterBuilder = Widget? Function(VendorOrderMenu menu);

Widget _withDeliveryFooter(Widget content, Widget? footer) {
  if (footer == null) return content;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: content),
      footer,
    ],
  );
}

class VendorOrdersPage extends StatefulWidget {
  const VendorOrdersPage({
    super.key,
    required this.repository,
    this.menu,
    this.deliveryFooter,
  });
  final VendorOrderDataSource repository;
  final VendorOrderMenu? menu;
  final VendorDeliveryFooterBuilder? deliveryFooter;

  @override
  State<VendorOrdersPage> createState() => _VendorOrdersPageState();
}

class _VendorOrdersPageState extends State<VendorOrdersPage> {
  late Future<(List<VendorReceivedOrder>, List<VendorReceivedOrder>)> _orders;
  late final void Function() _stopWatching;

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

  Future<(List<VendorReceivedOrder>, List<VendorReceivedOrder>)>
  _loadOrders() => (
    widget.repository.orders(menuId: widget.menu?.id),
    widget.repository.orders(menuId: widget.menu?.id, cancelled: true),
  ).wait;

  Future<void> _refreshOrders() async {
    if (!mounted) return;
    final orders = _loadOrders();
    // Block body: an arrow would hand the Future back to setState, which
    // Flutter rejects, so live updates failed to refresh the list.
    setState(() {
      _orders = orders;
    });
    await orders.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  }

  /// Opens every confirmed order's slip to view, print or download.
  void _openSlips(VendorOrderMenu menu, List<VendorReceivedOrder> confirmed) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => VendorOrderSlipsPage(
            orders: confirmed,
            menu: menu,
            preview: widget.repository.isPreview,
          ),
        ),
      );

  Widget _orderRow(VendorReceivedOrder order) => VendorOrderRow(
    order: order,
    onTap: () => openVendorOrder(
      context,
      widget.repository,
      order.id,
      initialOrder: order,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final menu = widget.menu;
    final body =
        FutureBuilder<(List<VendorReceivedOrder>, List<VendorReceivedOrder>)>(
          future: _orders,
          builder: (context, snapshot) {
            final (confirmed, cancelled) =
                snapshot.data ??
                (const <VendorReceivedOrder>[], const <VendorReceivedOrder>[]);
            return RefreshIndicator(
              onRefresh: _refreshOrders,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  if (menu == null) const VendorSectionTitle('Orders'),
                  if (widget.repository.isPreview)
                    const VendorOrderPreviewBanner(),
                  if (snapshot.connectionState != ConnectionState.done &&
                      !snapshot.hasData)
                    const Center(child: CircularProgressIndicator())
                  else if (snapshot.hasError)
                    TextButton(
                      onPressed: _refreshOrders,
                      child: const Text('Could not load orders. Retry'),
                    )
                  else if (menu == null) ...[
                    if (confirmed.isEmpty && cancelled.isEmpty)
                      const VendorPanel(child: Text('No received orders yet'))
                    else
                      ..._menuCards(confirmed, cancelled),
                  ] else ...[
                    Text(
                      'Total orders · ${confirmed.length}',
                      style: vendorText(16, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => _PreparationPage(
                                menu: menu,
                                repository: widget.repository,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.checklist),
                          label: const Text('Preparation summary'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('vendor-order-slips'),
                          // Nothing to print until an order is confirmed;
                          // the list below says so.
                          onPressed: confirmed.isEmpty
                              ? null
                              : () => _openSlips(menu, confirmed),
                          icon: const Icon(Icons.print_outlined),
                          label: Text(
                            confirmed.isEmpty
                                ? 'Order slips'
                                : 'Order slips (${confirmed.length})',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (confirmed.isEmpty)
                      const VendorPanel(child: Text('No confirmed orders')),
                    for (final order in confirmed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: VendorPanel(
                          padding: EdgeInsets.zero,
                          child: _orderRow(order),
                        ),
                      ),
                    if (cancelled.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Material(
                        color: VendorColors.sage,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: Text(
                                'Cancelled orders · ${cancelled.length}',
                                style: vendorText(
                                  16,
                                  weight: FontWeight.w600,
                                  color: VendorColors.muted,
                                ),
                              ),
                            ),
                            for (final order in cancelled) _orderRow(order),
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            );
          },
        );
    return menu == null
        ? body
        : VendorOrderScaffold(
            title: vendorOrderMenuLabel(menu),
            body: _withDeliveryFooter(body, widget.deliveryFooter?.call(menu)),
          );
  }

  List<Widget> _menuCards(
    List<VendorReceivedOrder> confirmed,
    List<VendorReceivedOrder> cancelled,
  ) {
    final totals = <VendorOrderMenu, int>{};
    for (final order in confirmed) {
      totals.update(order.menu, (count) => count + 1, ifAbsent: () => 1);
    }
    final cancelledTotals = <VendorOrderMenu, int>{};
    for (final order in cancelled) {
      totals.putIfAbsent(order.menu, () => 0);
      cancelledTotals.update(
        order.menu,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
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
                'Total orders · ${entry.value}'
                '${cancelledTotals.containsKey(entry.key) ? ' · ${cancelledTotals[entry.key]} cancelled' : ''}',
                style: vendorText(14, color: VendorColors.muted),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openVendorMenuOrders(
                context,
                widget.repository,
                entry.key,
                deliveryFooter: widget.deliveryFooter,
              ),
            ),
          ),
        ),
    ];
  }
}

Future<void> openVendorMenuOrders(
  BuildContext context,
  VendorOrderDataSource repository,
  VendorOrderMenu menu, {
  VendorDeliveryFooterBuilder? deliveryFooter,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => VendorOrdersPage(
      repository: repository,
      menu: menu,
      deliveryFooter: deliveryFooter,
    ),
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
                  Text(
                    order.customerName,
                    style: vendorText(16, weight: FontWeight.w600),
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
                                        option.name,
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
                  if (order.voucherAmount > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${vendorOrderMoney(order.voucherAmount)} paid by voucher',
                      style: vendorText(13, color: VendorColors.muted),
                    ),
                  ],
                ],
              ),
            ),
            // Lets the vendor reach the customer about this order, e.g. when
            // an item runs out or delivery is late.
            const SizedBox(height: 16),
            MessageCustomerButton(
              orderId: order.id,
              customerName: order.customerName,
            ),
            // Print just this order, e.g. to replace a lost or late slip.
            // Cancelled orders are not prepared, so they have no slip.
            if (!order.cancelled) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('print-order-slip'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => VendorOrderSlipsPage(
                      orders: [order],
                      menu: order.menu,
                      preview: widget.repository.isPreview,
                    ),
                  ),
                ),
                icon: const Icon(Icons.print_outlined),
                label: const Text('Print slip'),
              ),
            ],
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

class _PreparationPage extends StatefulWidget {
  const _PreparationPage({required this.menu, required this.repository});

  final VendorOrderMenu menu;
  final VendorOrderDataSource repository;

  @override
  State<_PreparationPage> createState() => _PreparationPageState();
}

class _PreparationPageState extends State<_PreparationPage> {
  late Future<List<VendorReceivedOrder>> _orders = _loadOrders();

  Future<List<VendorReceivedOrder>> _loadOrders() =>
      widget.repository.orders(menuId: widget.menu.id);

  Future<void> _refresh() async {
    final orders = _loadOrders();
    // Block body: an arrow would hand the Future back to setState, which
    // Flutter rejects, so live updates failed to refresh the list.
    setState(() {
      _orders = orders;
    });
    await orders.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  }

  @override
  Widget build(BuildContext context) => VendorOrderScaffold(
    title: 'Preparation summary',
    body: FutureBuilder<List<VendorReceivedOrder>>(
      future: _orders,
      builder: (context, snapshot) {
        final orders = [
          for (final order in snapshot.data ?? const <VendorReceivedOrder>[])
            if (!order.cancelled) order,
        ];
        final totals = vendorPreparationTotals(orders);
        final foods = totals.keys.toList()
          ..sort((a, b) => a.name.compareTo(b.name));
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.repository.isPreview) const VendorOrderPreviewBanner(),
              VendorSectionTitle(vendorOrderMenuLabel(widget.menu)),
              if (snapshot.connectionState != ConnectionState.done)
                const Center(child: CircularProgressIndicator())
              else if (snapshot.hasError)
                TextButton(
                  onPressed: _refresh,
                  child: const Text('Could not load preparation totals. Retry'),
                )
              else if (foods.isEmpty)
                const VendorPanel(
                  child: Text('No confirmed food items to prepare'),
                )
              else ...[
                Text(
                  orders.length == 1
                      ? '1 confirmed order'
                      : '${orders.length} confirmed orders',
                  style: vendorText(14, color: VendorColors.muted),
                ),
                const SizedBox(height: 12),
                for (final food in foods)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: VendorPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${totals[food]!.quantity} × ${food.name}',
                            style: vendorText(18, weight: FontWeight.w600),
                          ),
                          for (final option in totals[food]!.options.entries)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${option.value} × ${option.key.name}',
                                style: vendorText(
                                  14,
                                  color: VendorColors.muted,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    ),
  );
}
