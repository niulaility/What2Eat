import 'package:flutter/material.dart';

import '../../student/models/customer_discovery_models.dart';
import '../../student/theme/what2eat_theme.dart';
import '../models/cart_models.dart';

/// White rounded card with an optional title, used across the order screens.
class OrderSectionCard extends StatelessWidget {
  const OrderSectionCard({super.key, this.title, required this.child});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: What2EatTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: What2EatTheme.darkGreenText,
            ),
          ),
          const SizedBox(height: 12),
        ],
        child,
      ],
    ),
  );
}

/// Vendor, menu date / session, delivery window and closing time.
class OrderMenuHeader extends StatelessWidget {
  const OrderMenuHeader({
    super.key,
    required this.vendorName,
    required this.window,
    required this.deliveryTimeRange,
    this.showClosingTime = true,
  });

  final String vendorName, deliveryTimeRange;
  final MenuSessionWindow window;
  final bool showClosingTime;

  @override
  Widget build(BuildContext context) => OrderSectionCard(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: const BoxDecoration(
            color: What2EatTheme.softYellowBadge,
            shape: BoxShape.circle,
          ),
          child: Icon(
            window.session.icon,
            color: What2EatTheme.darkGreenText,
            size: 22,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                vendorName,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: What2EatTheme.darkGreenText,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${window.session.name} · ${formatMenuDate(window.menuDate)}',
                style: const TextStyle(color: What2EatTheme.mutedText),
              ),
              const SizedBox(height: 6),
              _InfoRow(
                icon: Icons.delivery_dining_outlined,
                text: 'Delivery $deliveryTimeRange',
              ),
              if (showClosingTime)
                _InfoRow(
                  icon: Icons.schedule_outlined,
                  text: 'Ordering closes ${formatClock(window.orderClosingAt)}',
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      children: [
        Icon(icon, size: 16, color: What2EatTheme.subtleText),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, color: What2EatTheme.subtleText),
          ),
        ),
      ],
    ),
  );
}

/// Selected customization options, one per line (option name only).
class OrderOptionLines extends StatelessWidget {
  const OrderOptionLines({super.key, required this.options});
  final List<CartLineOption> options;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final option in options)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            '• ${option.optionName}',
            style: const TextStyle(
              fontSize: 13,
              height: 1.35,
              color: What2EatTheme.subtleText,
            ),
          ),
        ),
    ],
  );
}

/// Read-only list of order lines with their totals.
class OrderLinesSummary extends StatelessWidget {
  const OrderLinesSummary({
    super.key,
    required this.lines,
    required this.totalCents,
    this.totalLabel = 'Total',
    this.voucherCents = 0,
  });

  final List<CartLine> lines;

  /// The amount after any voucher.
  final int totalCents;
  final String totalLabel;

  /// Paid by a voucher; shown as a deduction above the total.
  final int voucherCents;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  '${line.quantity}×',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: What2EatTheme.forestGreen,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      line.item.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    OrderOptionLines(options: line.options),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatRm(line.lineTotalCents),
                style: const TextStyle(color: What2EatTheme.darkGreenText),
              ),
            ],
          ),
        ),
      const Divider(color: What2EatTheme.divider, height: 20),
      if (voucherCents > 0) ...[
        _AmountRow(
          label: 'Subtotal',
          value: formatRm(totalCents + voucherCents),
        ),
        _AmountRow(
          label: 'Voucher',
          value: '−${formatRm(voucherCents)}',
          highlight: true,
        ),
        const SizedBox(height: 6),
      ],
      // Label and amount side by side; the amount drops below the label
      // when large text leaves no room.
      SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text(
              totalLabel,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: What2EatTheme.darkGreenText,
              ),
            ),
            Text(
              formatRm(totalCents),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: What2EatTheme.darkGreenText,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label, value;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: What2EatTheme.mutedText),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w400,
            color: highlight
                ? What2EatTheme.forestGreen
                : What2EatTheme.darkGreenText,
          ),
        ),
      ],
    ),
  );
}

/// Full-width primary action pinned to the bottom of a screen.
class OrderBottomAction extends StatelessWidget {
  const OrderBottomAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.trailing,
    this.note,
    this.busy = false,
  });

  final String label;
  final String? trailing, note;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: What2EatTheme.border)),
    ),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (note != null) ...[
            Text(
              note!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: What2EatTheme.mutedText),
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy ? null : onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: What2EatTheme.forestGreen,
                foregroundColor: Colors.white,
                disabledBackgroundColor: What2EatTheme.softSurface,
                padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: What2EatTheme.forestGreen,
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            textAlign: trailing == null
                                ? TextAlign.center
                                : TextAlign.start,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (trailing != null)
                          Text(
                            trailing!,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}
