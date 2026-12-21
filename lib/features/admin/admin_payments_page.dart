import 'package:flutter/material.dart';

import '../orders/models/cart_models.dart';
import 'vendor_application_repository.dart';

// Interface design for W2E-94 (payments made by customers). Records follow
// the payments table; the data below is sample data until the screen is
// connected to Supabase. Refunds are not shown yet.

const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _muted = Color(0xFF596451);
const _line = Color(0xFFCBD2BE);
const _red = Color(0xFFA3342D);

/// The payment statuses in the payments table (succeeded is shown as Paid).
enum PaymentDisplayStatus {
  paid('Paid'),
  pending('Pending'),
  failed('Failed');

  const PaymentDisplayStatus(this.label);
  final String label;
}

class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.orderNumber,
    required this.customer,
    required this.vendor,
    required this.amountCents,
    required this.method,
    required this.status,
    required this.createdAt,
    this.reference,
    this.failureReason,
  });
  final String id, orderNumber, customer, vendor;
  final int amountCents;
  final PaymentMethodOption method;
  final PaymentDisplayStatus status;
  final DateTime createdAt;
  final String? reference, failureReason;

  String get searchText =>
      '$orderNumber $customer $vendor ${reference ?? ''}'.toLowerCase();
}

final samplePayments = [
  PaymentRecord(
    id: 'p1',
    orderNumber: 'W2E-104582',
    customer: 'Ali Bin Ahmad',
    vendor: 'Mama Siti Kitchen',
    amountCents: 1250,
    method: PaymentMethodOption.onlineBanking,
    status: PaymentDisplayStatus.paid,
    createdAt: DateTime(2026, 12, 21, 11, 42),
    reference: 'FPX-88213045',
  ),
  PaymentRecord(
    id: 'p2',
    orderNumber: 'W2E-104577',
    customer: 'Sarah Lim',
    vendor: 'Dapur Kak Yah',
    amountCents: 890,
    method: PaymentMethodOption.ewallet,
    status: PaymentDisplayStatus.pending,
    createdAt: DateTime(2026, 12, 21, 11, 35),
  ),
  PaymentRecord(
    id: 'p3',
    orderNumber: 'W2E-104561',
    customer: 'Ryan Lee',
    vendor: 'Laksa Demo House',
    amountCents: 1500,
    method: PaymentMethodOption.card,
    status: PaymentDisplayStatus.failed,
    createdAt: DateTime(2026, 12, 21, 10, 58),
    failureReason: 'Card declined by the bank.',
  ),
  PaymentRecord(
    id: 'p6',
    orderNumber: 'W2E-104498',
    customer: 'Ali Bin Ahmad',
    vendor: 'Dapur Kak Yah',
    amountCents: 1120,
    method: PaymentMethodOption.card,
    status: PaymentDisplayStatus.paid,
    createdAt: DateTime(2026, 12, 20, 11, 20),
    reference: 'CARD-40118832',
  ),
];

int _sum<T>(Iterable<T> items, int Function(T) cents) =>
    items.fold(0, (total, item) => total + cents(item));

({Color background, Color foreground}) _paymentColors(PaymentDisplayStatus s) =>
    switch (s) {
      PaymentDisplayStatus.paid => (
        background: const Color(0xFFEEF1E4),
        foreground: _green,
      ),
      PaymentDisplayStatus.pending => (
        background: const Color(0xFFFFF0C0),
        foreground: const Color(0xFF765D12),
      ),
      PaymentDisplayStatus.failed => (
        background: const Color(0xFFFCEAE7),
        foreground: _red,
      ),
    };

/// Home panel: customer payments at a glance, with a link to the list.
class PaymentsOverviewPanel extends StatelessWidget {
  const PaymentsOverviewPanel({super.key, required this.onOpen});

  /// Opens the Payments tab.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final collected = _sum(
      samplePayments.where((p) => p.status == PaymentDisplayStatus.paid),
      (p) => p.amountCents,
    );
    final pending = _sum(
      samplePayments.where((p) => p.status == PaymentDisplayStatus.pending),
      (p) => p.amountCents,
    );
    final failed = samplePayments
        .where((p) => p.status == PaymentDisplayStatus.failed)
        .length;
    return Container(
      key: const ValueKey('payments-panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Customer payments',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
          const SizedBox(height: 16),
          _SummaryGrid(
            tiles: [
              (label: 'Collected', value: formatRm(collected)),
              (label: 'Pending', value: formatRm(pending)),
              (label: 'Failed', value: '$failed'),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            child: TextButton.icon(
              key: const ValueKey('open-payments'),
              onPressed: onOpen,
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('View payments'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Payments made by customers.
/// Shown in the admin dashboard's Payments tab.
class AdminPaymentsPage extends StatelessWidget {
  const AdminPaymentsPage({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Customer payments',
        style: TextStyle(
          fontSize: 25,
          fontWeight: FontWeight.w600,
          color: _ink,
        ),
      ),
      SizedBox(height: 20),
      _PaymentsTab(),
    ],
  );
}

/// List layout: totals, status filter, search and records.
class _MonitorList<T, S extends Enum> extends StatefulWidget {
  const _MonitorList({
    required this.listKey,
    required this.items,
    required this.statuses,
    required this.statusOf,
    required this.statusLabel,
    required this.searchText,
    required this.searchHint,
    required this.summary,
    required this.card,
  });
  final String listKey;
  final List<T> items;
  final List<S> statuses;
  final S Function(T) statusOf;
  final String Function(S) statusLabel;
  final String Function(T) searchText;
  final String searchHint;
  final List<({String label, String value})> summary;
  final Widget Function(T) card;

  @override
  State<_MonitorList<T, S>> createState() => _MonitorListState<T, S>();
}

class _MonitorListState<T, S extends Enum> extends State<_MonitorList<T, S>> {
  S? _status;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final shown = widget.items
        .where(
          (item) =>
              (_status == null || widget.statusOf(item) == _status) &&
              widget.searchText(item).contains(query),
        )
        .toList();
    // Part of the dashboard's scrolling page, like the other admin tabs.
    return Column(
      key: ValueKey(widget.listKey),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SummaryGrid(tiles: widget.summary),
        const SizedBox(height: 16),
        // One swipeable row instead of several wrapped rows of chips.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              for (final status in [null, ...widget.statuses])
                ChoiceChip(
                  key: ValueKey(
                    '${widget.listKey}-filter-${status?.name ?? 'all'}',
                  ),
                  label: Text(
                    status == null
                        ? 'All (${widget.items.length})'
                        : '${widget.statusLabel(status)} '
                              '(${widget.items.where((i) => widget.statusOf(i) == status).length})',
                  ),
                  selected: _status == status,
                  selectedColor: const Color(0xFFFFD85C),
                  onSelected: (_) => setState(() => _status = status),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: ValueKey('${widget.listKey}-search'),
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: widget.searchHint,
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            filled: true,
            fillColor: Colors.white,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '${shown.length} ${shown.length == 1 ? 'record' : 'records'}',
          style: const TextStyle(fontSize: 14, color: _muted),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'No records match your filters.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final item in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: widget.card(item),
          ),
        const SizedBox(height: 8),
        const Text(
          'Sample data · Live payment records will appear here once '
          'checkout is connected.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, height: 1.4, color: _muted),
        ),
      ],
    );
  }
}

class _PaymentsTab extends StatelessWidget {
  const _PaymentsTab();

  @override
  Widget build(BuildContext context) {
    int total(PaymentDisplayStatus s) =>
        _sum(samplePayments.where((p) => p.status == s), (p) => p.amountCents);
    return _MonitorList<PaymentRecord, PaymentDisplayStatus>(
      listKey: 'payments',
      items: samplePayments,
      statuses: PaymentDisplayStatus.values,
      statusOf: (p) => p.status,
      statusLabel: (s) => s.label,
      searchText: (p) => p.searchText,
      searchHint: 'Search orders or names',
      summary: [
        (label: 'Collected', value: formatRm(total(PaymentDisplayStatus.paid))),
        (
          label: 'Pending',
          value: formatRm(total(PaymentDisplayStatus.pending)),
        ),
        (
          label: 'Failed',
          value:
              '${samplePayments.where((p) => p.status == PaymentDisplayStatus.failed).length}',
        ),
      ],
      card: (p) => _RecordCard(
        key: ValueKey('payment-${p.id}'),
        icon: p.method.icon,
        title: 'Order ${p.orderNumber}',
        lines: [
          '${p.customer} → ${p.vendor}',
          '${p.method.label} · ${formatApplicationDate(p.createdAt)}',
        ],
        amount: formatRm(p.amountCents),
        status: p.status.label,
        colors: _paymentColors(p.status),
        onTap: () => _showDetails(context, 'Order ${p.orderNumber}', [
          ('Status', p.status.label),
          ('Amount', formatRm(p.amountCents)),
          ('Customer', p.customer),
          ('Vendor', p.vendor),
          ('Method', p.method.label),
          ('Date', formatApplicationDate(p.createdAt)),
          ('Reference', p.reference ?? '—'),
          if (p.failureReason != null) ('Reason', p.failureReason!),
        ]),
      ),
    );
  }
}

class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({required this.tiles});
  final List<({String label, String value})> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Two per row on phones; all in one row when there is room.
      final perRow = constraints.maxWidth >= 560 ? tiles.length : 2;
      final width = (constraints.maxWidth - 10 * (perRow - 1)) / perRow;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (i, tile) in tiles.indexed)
            Container(
              // A tile left alone on the last row fills it.
              width: i == tiles.length - 1 && tiles.length % perRow == 1
                  ? constraints.maxWidth
                  : width,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF6F7F0),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tile.label,
                    style: const TextStyle(fontSize: 13, color: _muted),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tile.value,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    super.key,
    required this.icon,
    required this.title,
    required this.lines,
    required this.amount,
    required this.status,
    required this.colors,
    required this.onTap,
  });
  final IconData icon;
  final String title, amount, status;
  final List<String> lines;
  final ({Color background, Color foreground}) colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: _line),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF1E4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 22, color: _green),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: _ink,
                    ),
                  ),
                  for (final line in lines)
                    Text(
                      line,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: _muted,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        amount,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colors.background,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: _green),
          ],
        ),
      ),
    ),
  );
}

void _showDetails(
  BuildContext context,
  String title,
  List<(String, String)> rows,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: Colors.white,
  builder: (_) => SafeArea(
    child: SingleChildScrollView(
      key: const ValueKey('record-details'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          const SizedBox(height: 16),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 13, color: _green),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(
                    value,
                    style: const TextStyle(fontSize: 16, color: _ink),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  ),
);
