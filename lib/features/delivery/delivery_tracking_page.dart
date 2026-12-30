import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../messaging/messaging_pages.dart';
import '../orders/models/cart_models.dart';
import '../orders/models/order_history_models.dart';
import '../orders/widgets/order_widgets.dart';
import '../reviews/write_review_page.dart';
import '../student/theme/what2eat_theme.dart';
import 'delivery_tracking_models.dart';

export 'delivery_tracking_models.dart';

/// Where the customer follows a confirmed order's delivery.
///
/// Preview only: it shows sample delivery data built around the order's own
/// delivery location, and a drawn map (the map provider isn't chosen yet).
/// The preview bar switches between the three stages.
class DeliveryTrackingPage extends StatefulWidget {
  const DeliveryTrackingPage({
    super.key,
    required this.order,
    this.initialStage = DeliveryStage.onTheWay,
  });

  final OrderHistoryEntry order;
  final DeliveryStage initialStage;

  @override
  State<DeliveryTrackingPage> createState() => _DeliveryTrackingPageState();
}

class _DeliveryTrackingPageState extends State<DeliveryTrackingPage> {
  late DeliveryStage _stage = widget.initialStage;

  OrderHistoryEntry get order => widget.order;

  @override
  Widget build(BuildContext context) {
    final tracking = DeliveryTracking.preview(
      stage: _stage,
      yourLocation: order.blockNumber,
    );
    final started = tracking.stage != DeliveryStage.notStarted;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Track delivery',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: What2EatTheme.darkGreenText,
              ),
            ),
            Text(
              'Order ${order.orderNumber} · ${order.vendorName}',
              style: const TextStyle(
                fontSize: 13,
                color: What2EatTheme.mutedText,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        key: const ValueKey('delivery-tracking'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _PreviewBar(
            stage: _stage,
            onChanged: (stage) => setState(() => _stage = stage),
          ),
          ...switch (tracking.stage) {
            // Before the start: only the estimated delivery time.
            DeliveryStage.notStarted => [
              _StatusCard(order: order, tracking: tracking),
            ],
            // On the way: the live location first, then the route.
            DeliveryStage.onTheWay => [
              OrderSectionCard(child: _RouteMap(tracking: tracking)),
              OrderSectionCard(
                title: 'Delivery route',
                child: _CheckpointList(tracking: tracking),
              ),
            ],
            // Delivered: one card with the customer's own stop and its
            // evidence.
            DeliveryStage.delivered => [
              _StatusCard(order: order, tracking: tracking),
            ],
          },
        ],
      ),
      // While the delivery is running: review the vendor or contact them.
      bottomNavigationBar: started
          ? Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: What2EatTheme.border)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('leave-review'),
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => WriteReviewPage(
                            vendorId: order.vendorId,
                            vendorName: order.vendorName,
                          ),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: What2EatTheme.forestGreen,
                        side: const BorderSide(
                          color: What2EatTheme.forestGreen,
                          width: 1.5,
                        ),
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.star_outline_rounded),
                      label: const Text('Leave a rating & review'),
                    ),
                    const SizedBox(height: 10),
                    MessageVendorButton(
                      vendorId: order.vendorId,
                      vendorName: order.vendorName,
                      label: 'Contact vendor',
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

/// Marks the page as a preview and switches between its stages.
class _PreviewBar extends StatelessWidget {
  const _PreviewBar({required this.stage, required this.onChanged});
  final DeliveryStage stage;
  final ValueChanged<DeliveryStage> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Preview · Sample delivery, not linked yet',
          style: TextStyle(fontSize: 12, color: What2EatTheme.subtleText),
        ),
        const SizedBox(height: 6),
        SegmentedButton<DeliveryStage>(
          key: const ValueKey('delivery-preview-stage'),
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: What2EatTheme.goldenYellow,
            selectedForegroundColor: What2EatTheme.darkGreenText,
            foregroundColor: What2EatTheme.mutedText,
            visualDensity: VisualDensity.compact,
          ),
          segments: [
            for (final value in DeliveryStage.values)
              ButtonSegment(value: value, label: Text(value.label)),
          ],
          selected: {stage},
          onSelectionChanged: (selected) => onChanged(selected.first),
        ),
      ],
    ),
  );
}

/// Before the delivery starts: when it is expected and where it goes.
/// Once delivered: the customer's stop with its evidence photo.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.order, required this.tracking});
  final OrderHistoryEntry order;
  final DeliveryTracking tracking;

  @override
  Widget build(BuildContext context) {
    final delivered = tracking.stage == DeliveryStage.delivered;
    final yours = _yourCheckpoint(tracking);
    final (icon, title) = delivered
        ? (Icons.check_circle_rounded, 'Your order has been delivered')
        : (Icons.schedule_rounded, 'Delivery not started yet');
    return OrderSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: tracking.stage == DeliveryStage.notStarted
                      ? What2EatTheme.softYellowBadge
                      : What2EatTheme.softSurfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: What2EatTheme.forestGreen, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  key: const ValueKey('delivery-status-title'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
              ),
            ],
          ),
          if (delivered) ...[
            if (yours != null) ...[
              const SizedBox(height: 14),
              _Evidence(checkpoint: yours),
            ],
          ] else ...[
            const SizedBox(height: 10),
            const Text(
              'The vendor hasn\'t started delivering. You\'ll get a '
              'notification when your order is on the way.',
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: What2EatTheme.mutedText,
              ),
            ),
            const Divider(height: 24, color: What2EatTheme.divider),
            _InfoRow(
              icon: Icons.access_time_rounded,
              label: 'Estimated delivery',
              value:
                  '${order.deliveryTimeRange} · '
                  '${formatMenuDate(order.menuDate)}',
            ),
            const SizedBox(height: 10),
            _InfoRow(
              icon: Icons.place_outlined,
              label: 'Deliver to',
              value: order.blockNumber,
            ),
          ],
        ],
      ),
    );
  }
}

DeliveryCheckpoint? _yourCheckpoint(DeliveryTracking tracking) {
  for (final checkpoint in tracking.checkpoints) {
    if (checkpoint.isYourStop) return checkpoint;
  }
  return null;
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label, value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: What2EatTheme.oliveAccent),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: What2EatTheme.mutedText,
              ),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: What2EatTheme.darkGreenText,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

// -----------------------------------------------------------------------------
// Map (drawn placeholder until the map provider is chosen)
// -----------------------------------------------------------------------------

class _RouteMap extends StatefulWidget {
  const _RouteMap({required this.tracking});
  final DeliveryTracking tracking;

  @override
  State<_RouteMap> createState() => _RouteMapState();
}

class _RouteMapState extends State<_RouteMap>
    with SingleTickerProviderStateMixin {
  // Moves the driver between their last stop and the next one.
  late final AnimationController _driver = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _driver.dispose();
    super.dispose();
  }

  /// Stop positions on the map, from 0 to 1 across and down.
  static List<Offset> _points(int count) => [
    for (var i = 0; i < count; i++)
      Offset(
        count == 1 ? 0.5 : 0.12 + 0.76 * i / (count - 1),
        i.isEven ? 0.68 : 0.32,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final tracking = widget.tracking;
    final checkpoints = tracking.checkpoints;
    final points = _points(checkpoints.length);
    final done = tracking.completedCount;
    final running = tracking.stage == DeliveryStage.onTheWay;
    final updated = tracking.locationUpdatedAt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 210,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                Offset at(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _MapPainter(points: points, completed: done),
                      ),
                    ),
                    for (var i = 0; i < checkpoints.length; i++)
                      _MapStop(
                        center: at(points[i]),
                        checkpoint: checkpoints[i],
                      ),
                    if (running && done < checkpoints.length)
                      AnimatedBuilder(
                        animation: _driver,
                        builder: (context, _) {
                          final from = done == 0
                              ? Offset(points.first.dx - 0.1, points.first.dy)
                              : points[done - 1];
                          final to = points[done];
                          final t = 0.25 + 0.5 * _driver.value;
                          final spot = at(Offset.lerp(from, to, t)!);
                          return Positioned(
                            left: spot.dx - 18,
                            top: spot.dy - 18,
                            child: const _DriverMarker(),
                          );
                        },
                      ),
                    const Positioned(
                      left: 10,
                      top: 10,
                      child: _MapChip(text: 'Map preview'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(
              running ? Icons.my_location_rounded : Icons.location_off_outlined,
              size: 18,
              color: running
                  ? What2EatTheme.forestGreen
                  : What2EatTheme.mutedText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                running
                    ? 'Live driver location · updated '
                          '${updated == null ? 'just now' : _ago(updated)}'
                    : 'Delivery completed · Location is no longer shared',
                style: const TextStyle(
                  fontSize: 13,
                  color: What2EatTheme.mutedText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _ago(DateTime time) {
  final seconds = DateTime.now().difference(time).inSeconds;
  if (seconds < 60) return '${math.max(seconds, 1)}s ago';
  return '${seconds ~/ 60} min ago';
}

/// Streets, then the route: done legs solid, the rest dashed.
class _MapPainter extends CustomPainter {
  _MapPainter({required this.points, required this.completed});
  final List<Offset> points;
  final int completed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF1F3E8));

    final block = Paint()..color = const Color(0xFFE4E8D8);
    final random = math.Random(7);
    for (var x = 0.0; x < size.width; x += 70) {
      for (var y = 0.0; y < size.height; y += 60) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              x + 8 + random.nextDouble() * 6,
              y + 8 + random.nextDouble() * 6,
              46 + random.nextDouble() * 6,
              36 + random.nextDouble() * 6,
            ),
            const Radius.circular(6),
          ),
          block,
        );
      }
    }
    final park = Paint()..color = const Color(0xFFD6E3C3);
    canvas.drawCircle(Offset(size.width * 0.5, size.height * 0.5), 26, park);

    final route = [for (final p in points) Offset(p.dx * size.width, p.dy * size.height)];
    final doneLine = Paint()
      ..color = What2EatTheme.forestGreen
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final nextLine = Paint()
      ..color = What2EatTheme.hintText
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i + 1 < route.length; i++) {
      if (i + 1 < completed) {
        canvas.drawLine(route[i], route[i + 1], doneLine);
      } else {
        _dashed(canvas, route[i], route[i + 1], nextLine);
      }
    }
  }

  void _dashed(Canvas canvas, Offset from, Offset to, Paint paint) {
    final length = (to - from).distance;
    if (length == 0) return;
    final step = (to - from) / length;
    for (var d = 0.0; d < length; d += 12) {
      canvas.drawLine(from + step * d, from + step * math.min(d + 6, length), paint);
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.completed != completed || old.points.length != points.length;
}

class _MapStop extends StatelessWidget {
  const _MapStop({required this.center, required this.checkpoint});
  final Offset center;
  final DeliveryCheckpoint checkpoint;

  @override
  Widget build(BuildContext context) {
    final done = checkpoint.isCompleted;
    return Positioned(
      left: center.dx - 40,
      top: center.dy - 13,
      width: 80,
      child: Column(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? What2EatTheme.forestGreen : Colors.white,
              border: Border.all(
                color: checkpoint.isYourStop
                    ? What2EatTheme.goldenYellow
                    : What2EatTheme.forestGreen,
                width: checkpoint.isYourStop ? 3.5 : 2,
              ),
            ),
            child: done
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : null,
          ),
          const SizedBox(height: 3),
          _MapChip(text: checkpoint.location, bold: checkpoint.isYourStop),
        ],
      ),
    );
  }
}

class _DriverMarker extends StatelessWidget {
  const _DriverMarker();

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: What2EatTheme.goldenYellow,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [
        BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2)),
      ],
    ),
    child: const Icon(
      Icons.delivery_dining_rounded,
      size: 20,
      color: What2EatTheme.darkGreenText,
    ),
  );
}

class _MapChip extends StatelessWidget {
  const _MapChip({required this.text, this.bold = false});
  final String text;
  final bool bold;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
        color: What2EatTheme.darkGreenText,
      ),
    ),
  );
}

// -----------------------------------------------------------------------------
// Checkpoints
// -----------------------------------------------------------------------------

class _CheckpointList extends StatelessWidget {
  const _CheckpointList({required this.tracking});
  final DeliveryTracking tracking;

  @override
  Widget build(BuildContext context) {
    final checkpoints = tracking.checkpoints;
    final next = checkpoints.indexWhere((c) => !c.isCompleted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'The route is a guide: the vendor may deliver in a different order.',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: What2EatTheme.mutedText,
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < checkpoints.length; i++)
          _CheckpointRow(
            checkpoint: checkpoints[i],
            number: i + 1,
            isNext: i == next && tracking.stage == DeliveryStage.onTheWay,
            isLast: i == checkpoints.length - 1,
          ),
      ],
    );
  }
}

class _CheckpointRow extends StatelessWidget {
  const _CheckpointRow({
    required this.checkpoint,
    required this.number,
    required this.isNext,
    required this.isLast,
  });
  final DeliveryCheckpoint checkpoint;
  final int number;
  final bool isNext, isLast;

  @override
  Widget build(BuildContext context) {
    final done = checkpoint.isCompleted;
    final subtitle = done
        ? 'Delivered at ${formatClock(checkpoint.completedAt!)} · '
              'Tap to view photo'
        : isNext
        ? 'Next stop'
        : 'Not reached yet';
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Step marker with the line to the next stop.
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: done
                        ? What2EatTheme.forestGreen
                        : isNext
                        ? What2EatTheme.goldenYellow
                        : Colors.white,
                    border: Border.all(
                      color: done || isNext
                          ? What2EatTheme.forestGreen
                          : What2EatTheme.border,
                      width: 2,
                    ),
                  ),
                  child: done
                      ? const Icon(Icons.check, size: 16, color: Colors.white)
                      : Text(
                          '$number',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isNext
                                ? What2EatTheme.darkGreenText
                                : What2EatTheme.hintText,
                          ),
                        ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: done
                          ? What2EatTheme.forestGreen
                          : What2EatTheme.border,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('checkpoint-${checkpoint.location}'),
                  borderRadius: BorderRadius.circular(10),
                  // Only completed stops can be opened.
                  onTap: done ? () => _showEvidence(context, checkpoint) : null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 3, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    checkpoint.location,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: done || isNext
                                          ? What2EatTheme.darkGreenText
                                          : What2EatTheme.subtleText,
                                    ),
                                  ),
                                  if (checkpoint.isYourStop)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: What2EatTheme.softYellowBadge,
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: const Text(
                                        'Your stop',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF765D12),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: What2EatTheme.mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (done)
                          const Icon(
                            Icons.chevron_right,
                            color: What2EatTheme.forestGreen,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The vendor's evidence photo and note for a completed stop, in a sheet.
void _showEvidence(BuildContext context, DeliveryCheckpoint checkpoint) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: What2EatTheme.creamBackground,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              checkpoint.location,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: What2EatTheme.darkGreenText,
              ),
            ),
            const SizedBox(height: 2),
            _Evidence(checkpoint: checkpoint),
          ],
        ),
      ),
    ),
  );
}

/// When a stop was completed, its evidence photo and the vendor's note.
class _Evidence extends StatelessWidget {
  const _Evidence({required this.checkpoint});
  final DeliveryCheckpoint checkpoint;

  @override
  Widget build(BuildContext context) {
    final completedAt = checkpoint.completedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (completedAt != null)
          Text(
            'Delivered to ${checkpoint.location} · '
            '${formatMenuDate(completedAt)}, ${formatClock(completedAt)}',
            style: const TextStyle(
              fontSize: 13,
              color: What2EatTheme.mutedText,
            ),
          ),
        const SizedBox(height: 12),
        // Sample photo until checkpoints are linked to the database.
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Container(
            key: const ValueKey('checkpoint-photo'),
            decoration: BoxDecoration(
              color: What2EatTheme.softSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: What2EatTheme.border),
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.photo_camera_outlined,
                  size: 40,
                  color: What2EatTheme.oliveAccent,
                ),
                SizedBox(height: 6),
                Text(
                  'Delivery photo',
                  style: TextStyle(color: What2EatTheme.mutedText),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          checkpoint.description ?? 'No description added.',
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: checkpoint.description == null
                ? What2EatTheme.mutedText
                : What2EatTheme.darkGreenText,
          ),
        ),
      ],
    );
  }
}
