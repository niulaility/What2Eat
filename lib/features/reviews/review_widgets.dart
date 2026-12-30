import 'package:flutter/material.dart';

import '../orders/models/cart_models.dart';
import '../student/theme/what2eat_theme.dart';
import 'review_models.dart';

const _starColor = Color(0xFFF2B705);
const _deleteRed = Color(0xFFA3342D);

/// Stars filled up to [rating] (halves are rounded to the nearest half).
class StarRating extends StatelessWidget {
  const StarRating({super.key, required this.rating, this.size = 16});
  final double rating;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var star = 1; star <= 5; star++)
        Icon(
          rating >= star
              ? Icons.star_rounded
              : rating >= star - 0.5
              ? Icons.star_half_rounded
              : Icons.star_outline_rounded,
          size: size,
          color: _starColor,
        ),
    ],
  );
}

/// "★ 4.6 · 12 reviews", or "No reviews yet".
class RatingLabel extends StatelessWidget {
  const RatingLabel({super.key, required this.summary});
  final VendorRatingSummary summary;

  @override
  Widget build(BuildContext context) {
    final count = summary.reviewCount;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.star_rounded, size: 18, color: _starColor),
        const SizedBox(width: 4),
        Text(
          count == 0
              ? 'No reviews yet'
              : '${summary.averageLabel} · $count '
                    '${count == 1 ? 'review' : 'reviews'}',
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ],
    );
  }
}

/// Big average, stars and a bar for each number of stars.
class RatingSummaryCard extends StatelessWidget {
  const RatingSummaryCard({super.key, required this.summary});
  final VendorRatingSummary summary;

  @override
  Widget build(BuildContext context) {
    final most = summary.starCounts.values.fold(0, (a, b) => a > b ? a : b);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: What2EatTheme.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            child: Column(
              children: [
                Text(
                  summary.averageLabel,
                  style: const TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w900,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
                StarRating(rating: summary.averageRating ?? 0, size: 16),
                const SizedBox(height: 4),
                Text(
                  '${summary.reviewCount} '
                  '${summary.reviewCount == 1 ? 'review' : 'reviews'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: What2EatTheme.mutedText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              children: [
                for (final entry in summary.starCounts.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 14,
                          child: Text(
                            '${entry.key}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: What2EatTheme.mutedText,
                            ),
                          ),
                        ),
                        const Icon(Icons.star_rounded, size: 12, color: _starColor),
                        const SizedBox(width: 6),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: most == 0 ? 0 : entry.value / most,
                              minHeight: 7,
                              color: _starColor,
                              backgroundColor: What2EatTheme.softSurface,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 24,
                          child: Text(
                            '${entry.value}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12,
                              color: What2EatTheme.mutedText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One review. [onDelete] is given only for the customer's own reviews.
/// [markMine] highlights them as "Your review" (off for the vendor).
class ReviewCard extends StatelessWidget {
  const ReviewCard({
    super.key,
    required this.review,
    this.onDelete,
    this.markMine = true,
  });
  final VendorReview review;
  final VoidCallback? onDelete;
  final bool markMine;

  bool get _mine => markMine && review.isMine;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: _mine ? What2EatTheme.goldenYellow : What2EatTheme.border,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: What2EatTheme.softSurfaceAlt,
              child: Text(
                review.customerName.characters.first.toUpperCase(),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: What2EatTheme.forestGreen,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _mine ? 'Your review' : review.customerName,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: What2EatTheme.darkGreenText,
                    ),
                  ),
                  Text(
                    _reviewDate(review.createdAt),
                    style: const TextStyle(
                      fontSize: 12,
                      color: What2EatTheme.mutedText,
                    ),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                key: ValueKey('delete-review-${review.id}'),
                tooltip: 'Delete review',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, color: _deleteRed),
              )
            else
              const SizedBox(height: 40),
          ],
        ),
        if (review.rating != null) ...[
          const SizedBox(height: 8),
          StarRating(rating: review.rating!.toDouble(), size: 18),
        ],
        if (review.comment != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              review.comment!,
              style: const TextStyle(
                fontSize: 14,
                height: 1.45,
                color: What2EatTheme.darkGreenText,
              ),
            ),
          ),
        ],
        if (review.photoCount > 0) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < review.photoCount; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ReviewPhotoTile(
                    review: review,
                    index: i,
                    onTap: () => showReviewPhoto(context, review, i),
                  ),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

String _reviewDate(DateTime time) {
  final now = DateTime.now();
  if (time.year == now.year && time.month == now.month && time.day == now.day) {
    return 'Today, ${formatClock(time)}';
  }
  return formatMenuDate(time);
}

/// A square photo thumbnail: the picked photo, or a sample placeholder.
class ReviewPhotoTile extends StatelessWidget {
  const ReviewPhotoTile({
    super.key,
    required this.review,
    required this.index,
    this.size = 76,
    this.onTap,
  });
  final VendorReview review;
  final int index;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: What2EatTheme.softSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: What2EatTheme.border),
      ),
      child: index < review.photos.length
          ? Image.memory(review.photos[index], fit: BoxFit.cover)
          : const Icon(
              Icons.image_outlined,
              color: What2EatTheme.oliveAccent,
            ),
    ),
  );
}

/// A review photo shown large.
void showReviewPhoto(BuildContext context, VendorReview review, int index) {
  showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Stack(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: index < review.photos.length
                ? InteractiveViewer(
                    child: Image.memory(review.photos[index], fit: BoxFit.contain),
                  )
                : const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.image_outlined, size: 48, color: Colors.white70),
                        SizedBox(height: 6),
                        Text(
                          'Review photo',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
          ),
          Positioned(
            right: 4,
            top: 4,
            child: IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close, color: Colors.white),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Asks before deleting; true when the customer confirmed.
Future<bool> confirmDeleteReview(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this review?'),
        content: const Text(
          'Your review and its photos will be removed permanently. '
          'This can\'t be undone.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            key: const ValueKey('delete-review-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            key: const ValueKey('delete-review-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: _deleteRed),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ==
    true;
