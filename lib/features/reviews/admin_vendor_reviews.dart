import 'package:flutter/material.dart';

import '../student/theme/what2eat_theme.dart';
import 'review_models.dart';
import 'review_widgets.dart';

/// A vendor's ratings and reviews for administrators, filterable by the
/// number of stars. Read only: admins can't change or delete reviews.
///
/// Preview: sample reviews, keyed by [vendorKey].
class AdminVendorReviews extends StatefulWidget {
  const AdminVendorReviews({super.key, required this.vendorKey});
  final String vendorKey;

  @override
  State<AdminVendorReviews> createState() => _AdminVendorReviewsState();
}

class _AdminVendorReviewsState extends State<AdminVendorReviews> {
  /// Only reviews with this many stars; null shows all.
  int? _stars;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PreviewReviewStore.instance,
    builder: (context, _) {
      final reviews = PreviewReviewStore.instance.reviewsFor(widget.vendorKey);
      final summary = VendorRatingSummary.of(reviews);
      final shown = _stars == null
          ? reviews
          : reviews.where((review) => review.rating == _stars).toList();
      return Column(
        key: const ValueKey('admin-vendor-reviews'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Preview · Sample reviews, not linked yet',
            style: TextStyle(fontSize: 12, color: What2EatTheme.subtleText),
          ),
          const SizedBox(height: 8),
          RatingSummaryCard(summary: summary),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('admin-reviews-filter-all'),
                label: Text('All (${reviews.length})'),
                showCheckmark: false,
                selected: _stars == null,
                selectedColor: What2EatTheme.goldenYellow,
                onSelected: (_) => setState(() => _stars = null),
              ),
              for (var star = 5; star >= 1; star--)
                ChoiceChip(
                  key: ValueKey('admin-reviews-filter-$star'),
                  avatar: const Icon(
                    Icons.star_rounded,
                    size: 16,
                    color: Color(0xFFF2B705),
                  ),
                  label: Text('$star (${summary.starCounts[star] ?? 0})'),
                  // The tick would replace the star icon.
                  showCheckmark: false,
                  selected: _stars == star,
                  selectedColor: What2EatTheme.goldenYellow,
                  onSelected: (_) => setState(() => _stars = star),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                _stars == null
                    ? 'No reviews yet.'
                    : 'No $_stars-star reviews.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  color: What2EatTheme.mutedText,
                ),
              ),
            ),
          for (final review in shown)
            ReviewCard(
              key: ValueKey('admin-review-${review.id}'),
              review: review,
              markMine: false,
            ),
        ],
      );
    },
  );
}
