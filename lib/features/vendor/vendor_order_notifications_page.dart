import 'package:flutter/material.dart';

import 'vendor_orders_page.dart';
import 'vendor_orders_repository.dart';
import 'vendor_ui.dart';

class VendorOrderNotificationsPage extends StatefulWidget {
  const VendorOrderNotificationsPage({
    super.key,
    required this.repository,
    this.previewAlerts = const [],
  });
  final VendorOrderDataSource repository;
  final List<Widget> previewAlerts;

  @override
  State<VendorOrderNotificationsPage> createState() =>
      _VendorOrderNotificationsPageState();
}

class _VendorOrderNotificationsPageState
    extends State<VendorOrderNotificationsPage> {
  late Future<List<VendorNotice>> _notices;
  late final void Function() _stopWatching;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _notices = widget.repository.notifications();
    _stopWatching = widget.repository.watchNotifications((_) => _refresh());
  }

  @override
  void dispose() {
    _stopWatching();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final next = widget.repository.notifications();
    setState(() => _notices = next);
    try {
      await next;
    } on VendorOrdersFailure {
      // The FutureBuilder displays the error and retry action.
    }
  }

  Future<void> _open(VendorNotice notice) async {
    if (_opening) return;
    _opening = true;
    try {
      if (notice.unread) {
        await widget.repository.markRead(notice.id);
        if (!mounted) return;
        await _refresh();
      }
      if (!mounted) return;
      if (notice.referenceId != null &&
          (notice.type == 'new_order' || notice.type == 'order_cancelled')) {
        await openVendorOrder(context, widget.repository, notice.referenceId!);
      } else {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(notice.title),
            content: Text(notice.body),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      }
    } on VendorOrdersFailure catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => VendorOrderScaffold(
    title: 'Notifications',
    actions: [
      IconButton(
        tooltip: 'Refresh notifications',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh),
      ),
    ],
    body: FutureBuilder<List<VendorNotice>>(
      future: _notices,
      builder: (context, snapshot) {
        final notices = snapshot.data ?? const <VendorNotice>[];
        final alerts = widget.previewAlerts;
        final contentOffset =
            alerts.length + (widget.repository.isPreview ? 1 : 0);
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: contentOffset + (notices.isEmpty ? 1 : notices.length),
            itemBuilder: (context, index) {
              if (index < alerts.length) return alerts[index];
              if (index == alerts.length && widget.repository.isPreview) {
                return const VendorOrderPreviewBanner();
              }
              if (notices.isEmpty) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: _refresh,
                    child: const Text('Could not load notifications. Retry'),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return const Center(child: Text('No other notifications'));
              }
              final notice = notices[index - contentOffset];
              final icon = switch (notice.type) {
                'new_order' => Icons.receipt_long_outlined,
                'order_cancelled' => Icons.cancel_outlined,
                'payout_completed' => Icons.check_circle_outline,
                _ => Icons.account_balance_outlined,
              };
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: VendorPanel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(16),
                    leading: Icon(icon, color: VendorColors.green),
                    title: Text(
                      notice.title,
                      style: vendorText(16, weight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${notice.body}\n${vendorDateTime(notice.time)}',
                    ),
                    trailing: notice.unread
                        ? const Tooltip(
                            message: 'Unread',
                            child: Icon(
                              Icons.circle,
                              size: 10,
                              color: VendorColors.green,
                            ),
                          )
                        : null,
                    onTap: () => _open(notice),
                  ),
                ),
              );
            },
          ),
        );
      },
    ),
  );
}
