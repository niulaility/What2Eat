import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../student/theme/what2eat_theme.dart';
import 'data/order_repository.dart';
import 'models/cart_models.dart';
import 'order_confirmation_page.dart';
import 'order_navigation.dart';
import 'widgets/order_widgets.dart';

/// Select a payment method and pay for a 'pending_payment' order on
/// Xendit's payment page. The order's status, amount and deadline are read
/// from the database; only Xendit's callback marks the order paid.
class PaymentPage extends StatefulWidget {
  const PaymentPage({super.key, required this.order});
  final PlacedOrder order;

  @override
  State<PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends State<PaymentPage>
    with WidgetsBindingObserver {
  final _orders = OrderRepository();

  /// The Xendit payment page opened most recently, if any.
  PaymentLink? _link;

  /// Checking every few seconds for Xendit's confirmation after the
  /// customer comes back from the payment page.
  Timer? _waitTimer;
  int _waitChecks = 0;
  static const _waitInterval = Duration(seconds: 3);
  static const _maxWaitChecks = 20; // about a minute
  bool get _waiting => _waitTimer != null;
  bool _confirmationShown = false;

  PaymentMethodOption? _method;
  bool _paying = false;
  String? _error;
  late Duration _remaining;
  Timer? _ticker;

  /// The order as last read from the database.
  OrderPaymentState? _state;
  bool _loading = true;
  String? _loadError;

  /// `orders.status`; pending until the database says otherwise.
  String get _status => _state?.status ?? 'pending_payment';
  int get _totalCents => _state?.totalCents ?? widget.order.totalCents;

  /// No longer payable: time is up, or the order isn't pending payment.
  bool get _expired => _remaining <= Duration.zero;

  @override
  void initState() {
    super.initState();
    _remaining = _timeLeft();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    WidgetsBinding.instance.addObserver(this);
    _fetch();
  }

  /// Back from the Xendit page: wait for the payment to be confirmed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _link != null) {
      _startWaiting();
    }
  }

  /// Xendit tells the server (xendit-callback), not the app, so the order
  /// is read again every few seconds until it is confirmed, the payment
  /// fails, or about a minute has passed.
  void _startWaiting() {
    _waitTimer?.cancel();
    _waitChecks = 0;
    setState(() {
      _error = null;
      _waitTimer = Timer.periodic(_waitInterval, (_) => _checkPayment());
    });
    _checkPayment();
  }

  void _stopWaiting() {
    _waitTimer?.cancel();
    _waitTimer = null;
  }

  Future<void> _checkPayment() async {
    if (!mounted || _loading) return;
    _waitChecks++;
    await _fetch();
    if (!mounted || !_waiting) return;
    if (_waitChecks >= _maxWaitChecks) {
      setState(() {
        _stopWaiting();
        _error = 'We have not received your payment yet. If you paid, it '
            'can take a moment: pull down to check again. Otherwise tap '
            'Open payment page to finish paying.';
      });
    }
  }

  /// The order is paid: show the confirmation with the saved details.
  Future<void> _showConfirmation() async {
    if (_confirmationShown) return;
    _confirmationShown = true;
    _stopWaiting();
    _ticker?.cancel();
    await Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute(
        builder: (_) => OrderConfirmationPage(placed: widget.order),
      ),
      isOrderMenuRoute,
    );
  }

  /// Pull to refresh: reads the order again.
  Future<void> _load() {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    return _fetch();
  }

  /// Reads the order's status, amount, payment deadline and the method of
  /// the last payment attempt from the database.
  Future<void> _fetch() async {
    try {
      final state = await _orders.loadPaymentState(widget.order.id);
      if (!mounted) return;
      setState(() {
        _state = state;
        _loading = false;
        _loadError = null;
        // Pre-select the method the customer chose last time.
        _method ??= state.lastMethod;
        _remaining = _timeLeft();
        if (!state.isPendingPayment) {
          _stopWaiting();
        } else if (_link != null && state.lastPaymentStatus == 'failed') {
          // The Xendit link expired or was cancelled without payment.
          _stopWaiting();
          _link = null;
          _error = 'Your payment was not completed. Please try again or '
              'choose another payment method.';
        }
      });
      if (state.isConfirmed) unawaited(_showConfirmation());
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = failure.message;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopWaiting();
    _ticker?.cancel();
    super.dispose();
  }

  /// Time left to pay; zero once the payment window or the menu has closed.
  Duration _timeLeft() {
    final now = DateTime.now();
    final state = _state;
    if (state != null) {
      return widget.order.window.isOpenAt(now)
          ? state.timeLeftAt(now)
          : Duration.zero;
    }
    final remaining = widget.order.paymentExpiresAt.difference(now);
    final closed = !widget.order.window.isOpenAt(now);
    return closed || remaining.isNegative ? Duration.zero : remaining;
  }

  void _tick() {
    if (!mounted || _paying) return;
    setState(() => _remaining = _timeLeft());
  }

  /// The link already opened for [method] that can still be paid, if any.
  PaymentLink? _openLinkFor(PaymentMethodOption method) {
    final link = _link;
    return link != null &&
            link.method == method &&
            link.isUsableAt(DateTime.now())
        ? link
        : null;
  }

  /// Opens Xendit's payment page for the chosen method. The same method
  /// reopens the page already created; another method creates a new one
  /// (the server cancels the old link).
  Future<void> _pay() async {
    final method = _method;
    if (method == null) {
      setState(() => _error = 'Choose a payment method to continue.');
      return;
    }
    if (_paying || _loading || _loadError != null || _expired) return;
    _stopWaiting();
    setState(() {
      _paying = true;
      _error = null;
    });

    try {
      final link =
          _openLinkFor(method) ??
          await _orders.startPayment(orderId: widget.order.id, method: method);
      if (!mounted) return;
      setState(() => _link = link);

      // In-app browser (Custom Tab / Safari view), so bank and e-wallet
      // apps can hand back to the payment page.
      final opened = await launchUrl(
        link.url,
        mode: LaunchMode.inAppBrowserView,
      ).catchError((Object _) => false);
      if (!opened && mounted) {
        setState(
          () => _error =
              'Could not open the payment page. Please try again.',
        );
      }
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = failure.message);
      // The order may have expired or the menu closed: show its real state.
      unawaited(_load());
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _confirmLeave() async {
    if (_paying) return;
    if (_expired || _loading || _loadError != null) {
      Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave payment?'),
        content: Text(
          'Order ${widget.order.orderNumber} has not been paid. It will '
          'expire if it is not paid within ${_countdown(_remaining)}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Leave'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: FilledButton.styleFrom(
              backgroundColor: What2EatTheme.forestGreen,
            ),
            child: const Text('Continue paying'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final payable = !_loading && _loadError == null && !_expired;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: What2EatTheme.creamBackground,
        appBar: AppBar(
          backgroundColor: What2EatTheme.creamBackground,
          foregroundColor: What2EatTheme.darkGreenText,
          title: const Text('Payment'),
        ),
        body: RefreshIndicator(
          color: What2EatTheme.forestGreen,
          onRefresh: _load,
          child: ListView(
          key: const ValueKey('payment-content'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _AmountCard(
              order: order,
              totalCents: _totalCents,
              remaining: _remaining,
              expired: _expired,
              status: _status,
            ),
            if (_loadError != null)
              _ErrorBox(message: _loadError!, onRetry: _load)
            else if (_expired)
              _ClosedNotice(
                status: _status,
                refunding: _state?.isRefunding ?? false,
              )
            else ...[
              OrderSectionCard(
                title: 'Payment method',
                // Two square boxes per row; a lone last box is centred.
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const gap = 10.0;
                    final size = (constraints.maxWidth - gap) / 2;
                    return Wrap(
                      alignment: WrapAlignment.center,
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final method in PaymentMethodOption.values)
                          SizedBox.square(
                            dimension: size,
                            child: _PaymentMethodTile(
                              method: method,
                              selected: _method == method,
                              onTap: _paying || _loading
                                  ? null
                                  : () => setState(() {
                                      _method = method;
                                      _error = null;
                                    }),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              if (_waiting)
                const _WaitingNotice()
              else if (_link != null && _error == null)
                const _PaymentStartedNotice(),
              if (_error != null) _ErrorBox(message: _error!),
            ],
            OrderSectionCard(
              title: 'Order ${order.orderNumber}',
              child: OrderLinesSummary(
                lines: order.lines,
                totalCents: _totalCents,
                voucherCents: order.voucherCents,
                totalLabel: 'Amount to pay',
              ),
            ),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline, size: 16, color: What2EatTheme.subtleText),
                SizedBox(width: 6),
                Text(
                  'Payments are processed securely',
                  style: TextStyle(fontSize: 13, color: What2EatTheme.subtleText),
                ),
              ],
            ),
          ],
        ),
        ),
        bottomNavigationBar: _expired && !_loading && _loadError == null
            ? OrderBottomAction(
                label: 'Back to menu',
                onPressed: () => Navigator.of(context).pop(),
              )
            : OrderBottomAction(
                label: _method == null
                    ? 'Choose a payment method'
                    : _openLinkFor(_method!) != null
                    ? 'Open payment page'
                    : 'Pay now',
                trailing: _method == null ? null : formatRm(_totalCents),
                busy: _paying || _loading,
                onPressed: payable ? _pay : null,
              ),
      ),
    );
  }
}

String _countdown(Duration value) {
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class _AmountCard extends StatelessWidget {
  const _AmountCard({
    required this.order,
    required this.totalCents,
    required this.remaining,
    required this.expired,
    required this.status,
  });

  final PlacedOrder order;
  final int totalCents;
  final Duration remaining;
  final bool expired;
  final String status;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [What2EatTheme.forestGreen, What2EatTheme.sageGreen],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${order.vendorName} · ${order.window.session.name}',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 6),
        Text(
          formatRm(totalCents),
          key: const ValueKey('payment-amount'),
          style: const TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: expired ? Colors.white24 : What2EatTheme.goldenYellow,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                expired ? Icons.timer_off_outlined : Icons.timer_outlined,
                size: 16,
                color: expired ? Colors.white : What2EatTheme.darkGreenText,
              ),
              const SizedBox(width: 6),
              Text(
                switch (status) {
                  'confirmed' => 'Paid',
                  'cancelled' => 'Order cancelled',
                  _ when expired => 'Payment time expired',
                  _ => 'Pay within ${_countdown(remaining)}',
                },
                key: const ValueKey('payment-countdown'),
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: expired ? Colors.white : What2EatTheme.darkGreenText,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _PaymentMethodTile extends StatelessWidget {
  const _PaymentMethodTile({
    required this.method,
    required this.selected,
    required this.onTap,
  });

  final PaymentMethodOption method;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    button: true,
    child: SizedBox.expand(
      child: Material(
        color: selected
            ? What2EatTheme.softSurfaceAlt
            : What2EatTheme.creamBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? What2EatTheme.forestGreen : What2EatTheme.border,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('payment-method-${method.name}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: selected ? What2EatTheme.goldenYellow : Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    method.icon,
                    size: 30,
                    color: What2EatTheme.forestGreen,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  method.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: What2EatTheme.darkGreenText,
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

/// Shown instead of the payment methods once the order can't be paid.
class _ClosedNotice extends StatelessWidget {
  const _ClosedNotice({required this.status, this.refunding = false});

  /// `orders.status`.
  final String status;

  /// Paid too late (the order expired or the menu closed first).
  final bool refunding;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (status) {
      _ when refunding => (
        Icons.currency_exchange,
        'Your payment arrived after this order could no longer be accepted, '
            'so it was not sent to the vendor. You have been given a voucher '
            'for the same amount to use on your next order from this vendor.',
      ),
      'confirmed' => (
        Icons.check_circle_outline,
        'This order has already been paid and sent to the vendor.',
      ),
      'cancelled' => (
        Icons.cancel_outlined,
        'This order was cancelled, so it can no longer be paid.',
      ),
      _ => (
        Icons.hourglass_disabled_outlined,
        'This order was not paid in time, so it has expired and was not '
            'sent to the vendor. You have not been charged. Please go back '
            'to the menu to order again.',
      ),
    };
    return OrderSectionCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: What2EatTheme.mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(height: 1.4, color: What2EatTheme.mutedText),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown while waiting for Xendit to confirm the payment.
class _WaitingNotice extends StatelessWidget {
  const _WaitingNotice();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: What2EatTheme.softSurfaceAlt,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Row(
      children: [
        SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: What2EatTheme.forestGreen,
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: Text(
            'Checking your payment… This usually takes a few seconds.',
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Shown after Xendit's page has been opened, until the order is paid.
class _PaymentStartedNotice extends StatelessWidget {
  const _PaymentStartedNotice();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: What2EatTheme.softSurfaceAlt,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.open_in_new, size: 20, color: What2EatTheme.forestGreen),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'Complete your payment on the Xendit page, then come back here. '
            'Closed it by accident? Tap Open payment page. Choosing another '
            'method replaces the old payment link.',
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFFBE9E7),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: Color(0xFFB3261E)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(message, style: const TextStyle(color: Color(0xFF8C1D18))),
        ),
        if (onRetry != null)
          TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}
