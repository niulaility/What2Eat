import 'package:flutter/material.dart';

import '../orders/data/order_repository.dart';
import '../student/theme/what2eat_theme.dart';
import 'review_models.dart';
import 'review_widgets.dart';
import 'write_review_page.dart';

/// Every review of a vendor, newest first, with the rating summary on top.
/// Customers can show only their own reviews and delete them. Customers who
/// have ordered from the vendor can add a review from the bottom bar.
///
/// [forVendor]: the vendor reading their own reviews. Read only: no filter,
/// no deleting and no adding.
///
/// Preview: the reviews are sample data kept in memory.
class VendorReviewsPage extends StatefulWidget {
  const VendorReviewsPage({
    super.key,
    required this.vendorId,
    required this.vendorName,
    this.canReview,
    this.forVendor = false,
  });

  final String vendorId, vendorName;
  final bool forVendor;

  /// Whether the customer may add a review. `null` checks for a confirmed
  /// order from the vendor.
  final bool? canReview;

  @override
  State<VendorReviewsPage> createState() => _VendorReviewsPageState();
}

class _VendorReviewsPageState extends State<VendorReviewsPage> {
  late bool _canReview = widget.canReview ?? false;
  bool _onlyMine = false;

  @override
  void initState() {
    super.initState();
    if (widget.canReview == null && !widget.forVendor) _checkCanReview();
  }

  Future<void> _checkCanReview() async {
    final ordered = await OrderRepository().hasConfirmedOrderFrom(
      widget.vendorId,
    );
    if (mounted) setState(() => _canReview = ordered);
  }

  void _addReview() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => WriteReviewPage(
        vendorId: widget.vendorId,
        vendorName: widget.vendorName,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = PreviewReviewStore.instance;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.forVendor ? 'Your ratings & reviews' : 'Ratings & reviews',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: What2EatTheme.darkGreenText,
              ),
            ),
            // Customers see which vendor; the vendor only sees their own.
            if (!widget.forVendor)
              Text(
                widget.vendorName,
                style: const TextStyle(
                  fontSize: 13,
                  color: What2EatTheme.mutedText,
                ),
              ),
          ],
        ),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final reviews = store.reviewsFor(widget.vendorId);
          final mine = reviews.where((review) => review.isMine).toList();
          final shown = _onlyMine ? mine : reviews;
          return ListView(
            key: const ValueKey('vendor-reviews'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Preview · Sample reviews, not linked yet',
                  style: TextStyle(fontSize: 12, color: What2EatTheme.subtleText),
                ),
              ),
              // The vendor's overall rating, whichever filter is chosen.
              RatingSummaryCard(summary: VendorRatingSummary.of(reviews)),
              const SizedBox(height: 14),
              if (!widget.forVendor) ...[
              Row(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('reviews-filter-all'),
                    label: Text('All reviews (${reviews.length})'),
                    selected: !_onlyMine,
                    selectedColor: What2EatTheme.goldenYellow,
                    onSelected: (_) => setState(() => _onlyMine = false),
                  ),
                  ChoiceChip(
                    key: const ValueKey('reviews-filter-mine'),
                    label: Text('My reviews (${mine.length})'),
                    selected: _onlyMine,
                    selectedColor: What2EatTheme.goldenYellow,
                    onSelected: (_) => setState(() => _onlyMine = true),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ],
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Text(
                    _onlyMine
                        ? 'You haven\'t reviewed ${widget.vendorName} yet.'
                        : 'No reviews yet.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: What2EatTheme.mutedText,
                    ),
                  ),
                ),
              for (final review in shown)
                ReviewCard(
                  key: ValueKey('review-${review.id}'),
                  review: review,
                  markMine: !widget.forVendor,
                  onDelete: review.isMine && !widget.forVendor
                      ? () => deleteMyReview(context, widget.vendorId, review)
                      : null,
                ),
            ],
          );
        },
      ),
      // Always visible to customers who have ordered from the vendor.
      bottomNavigationBar: _canReview && !widget.forVendor
          ? Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: What2EatTheme.border)),
              ),
              child: SafeArea(
                top: false,
                child: FilledButton.icon(
                  key: const ValueKey('add-review'),
                  onPressed: _addReview,
                  style: FilledButton.styleFrom(
                    backgroundColor: What2EatTheme.forestGreen,
                    foregroundColor: What2EatTheme.creamBackground,
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.rate_review_outlined),
                  label: const Text('Add a review'),
                ),
              ),
            )
          : null,
    );
  }
}

/// Confirms, then deletes the customer's own review.
Future<void> deleteMyReview(
  BuildContext context,
  String vendorId,
  VendorReview review,
) async {
  if (!await confirmDeleteReview(context)) return;
  PreviewReviewStore.instance.delete(vendorId, review.id);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Review deleted.'),
      ),
    );
}
