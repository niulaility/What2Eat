import 'package:flutter/foundation.dart';

/// A customer's review of a vendor. Reviews can't be edited; the customer
/// who wrote one can only delete it.
class VendorReview {
  const VendorReview({
    required this.id,
    required this.customerName,
    required this.createdAt,
    this.rating,
    this.comment,
    this.photos = const [],
    this.samplePhotoCount = 0,
    this.isMine = false,
  });

  final String id;
  final String customerName;
  final DateTime createdAt;

  /// 1 to 5 stars, or null when the customer only wrote a comment or added
  /// photos.
  final int? rating;
  final String? comment;

  /// Photos the customer picked (up to 3).
  final List<Uint8List> photos;

  /// Placeholder photos on sample reviews (preview only).
  final int samplePhotoCount;

  /// Written by the signed-in customer, who can delete it.
  final bool isMine;

  int get photoCount => photos.isNotEmpty ? photos.length : samplePhotoCount;
}

/// Average rating and number of reviews for a vendor.
class VendorRatingSummary {
  const VendorRatingSummary({
    required this.reviewCount,
    required this.ratingCount,
    required this.averageRating,
    required this.starCounts,
  });

  factory VendorRatingSummary.of(List<VendorReview> reviews) {
    final ratings = [
      for (final review in reviews)
        if (review.rating != null) review.rating!,
    ];
    return VendorRatingSummary(
      reviewCount: reviews.length,
      ratingCount: ratings.length,
      averageRating: ratings.isEmpty
          ? null
          : ratings.reduce((a, b) => a + b) / ratings.length,
      starCounts: {
        for (var star = 5; star >= 1; star--)
          star: ratings.where((r) => r == star).length,
      },
    );
  }

  final int reviewCount;

  /// Reviews with a star rating; the average ignores the others.
  final int ratingCount;
  final double? averageRating;

  /// How many reviews gave each number of stars (5 down to 1).
  final Map<int, int> starCounts;

  String get averageLabel =>
      averageRating == null ? '–' : averageRating!.toStringAsFixed(1);
}

/// Reviews kept in memory for the preview, so a review posted or deleted
/// shows up straight away on the vendor's profile. Not saved anywhere.
class PreviewReviewStore extends ChangeNotifier {
  PreviewReviewStore._();
  static final instance = PreviewReviewStore._();

  /// The signed-in vendor's own reviews in the preview (the dashboard
  /// doesn't look up its vendor id until reviews are linked).
  static const myVendorKey = 'my-vendor';

  final Map<String, List<VendorReview>> _byVendor = {};

  /// The vendor's reviews, newest first.
  List<VendorReview> reviewsFor(String vendorId) =>
      List.unmodifiable(_byVendor.putIfAbsent(vendorId, _sampleReviews));

  void add(String vendorId, VendorReview review) {
    _byVendor.putIfAbsent(vendorId, _sampleReviews).insert(0, review);
    notifyListeners();
  }

  void delete(String vendorId, String reviewId) {
    _byVendor[vendorId]?.removeWhere((review) => review.id == reviewId);
    notifyListeners();
  }

  static List<VendorReview> _sampleReviews() {
    final now = DateTime.now();
    return [
      VendorReview(
        id: 'sample-1',
        customerName: 'Aisyah Rahman',
        createdAt: now.subtract(const Duration(hours: 5)),
        rating: 5,
        comment:
            'Nasi lemak was still warm when it arrived and the sambal was '
            'perfect. Delivered right to my block on time!',
        samplePhotoCount: 2,
      ),
      VendorReview(
        id: 'sample-2',
        customerName: 'Daniel Lim',
        createdAt: now.subtract(const Duration(days: 1, hours: 3)),
        rating: 4,
        comment: 'Good portion for the price. Delivery was about 10 minutes late.',
      ),
      VendorReview(
        id: 'sample-3',
        customerName: 'Nur Farhana',
        createdAt: now.subtract(const Duration(days: 3)),
        rating: 5,
      ),
      VendorReview(
        id: 'sample-4',
        customerName: 'Kumar Selvam',
        createdAt: now.subtract(const Duration(days: 6)),
        rating: 3,
        comment: 'Taste was okay but the drink was missing from my order.',
        samplePhotoCount: 1,
      ),
      VendorReview(
        id: 'sample-5',
        customerName: 'Chen Wei',
        createdAt: now.subtract(const Duration(days: 9)),
        rating: 4,
        comment: 'Loved the mee goreng. Will order again next week.',
        isMine: true,
      ),
    ];
  }
}
