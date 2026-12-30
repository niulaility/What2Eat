/// Where a delivery is, as the customer sees it.
enum DeliveryStage {
  notStarted('Preparing'),
  onTheWay('On the way'),
  delivered('Delivered');

  const DeliveryStage(this.label);
  final String label;
}

/// One stop on the vendor's delivery route.
class DeliveryCheckpoint {
  const DeliveryCheckpoint({
    required this.location,
    this.completedAt,
    this.description,
    this.isYourStop = false,
  });

  /// The delivery location, e.g. "M24" (letter case is ignored).
  final String location;

  /// When the vendor completed this stop; null while not reached yet.
  final DateTime? completedAt;

  /// Optional note the vendor left with the evidence photo.
  final String? description;

  /// The customer's own delivery location.
  final bool isYourStop;

  bool get isCompleted => completedAt != null;
}

/// A delivery's route and progress, for the tracking page.
class DeliveryTracking {
  const DeliveryTracking({
    required this.stage,
    required this.checkpoints,
    this.startedAt,
    this.locationUpdatedAt,
  });

  final DeliveryStage stage;

  /// The vendor's arranged route, in order. Empty before the delivery
  /// starts: customers only see the estimated delivery time until then.
  final List<DeliveryCheckpoint> checkpoints;

  final DateTime? startedAt;

  /// When the driver's live location was last shared.
  final DateTime? locationUpdatedAt;

  int get completedCount => checkpoints.where((c) => c.isCompleted).length;

  /// Sample data for the preview, built around the customer's own stop.
  factory DeliveryTracking.preview({
    required DeliveryStage stage,
    required String yourLocation,
    DateTime? now,
  }) {
    final time = now ?? DateTime.now();
    final yours = yourLocation.replaceAll(RegExp(r'\s'), '').toUpperCase();
    final route = <String>[
      for (final stop in ['M24', 'M26', yours, 'N28'])
        if (stop.isNotEmpty) stop,
    ];
    // The customer's stop is third on the route (or wherever it already is).
    final stops = <String>[];
    for (final stop in route) {
      if (!stops.contains(stop)) stops.add(stop);
    }
    const notes = {
      'M24': 'Left at the guardhouse with the security guard.',
      'N28': 'Placed on the table at the lobby.',
    };

    if (stage == DeliveryStage.notStarted) {
      return const DeliveryTracking(
        stage: DeliveryStage.notStarted,
        checkpoints: [],
      );
    }
    final yourIndex = stops.indexOf(yours);
    // On the way: every stop before the customer's is done.
    final done = stage == DeliveryStage.delivered
        ? stops.length
        : (yourIndex < 0 ? 1 : yourIndex);
    return DeliveryTracking(
      stage: stage,
      startedAt: time.subtract(const Duration(minutes: 25)),
      locationUpdatedAt: stage == DeliveryStage.onTheWay
          ? time.subtract(const Duration(seconds: 8))
          : null,
      checkpoints: [
        for (var i = 0; i < stops.length; i++)
          DeliveryCheckpoint(
            location: stops[i],
            isYourStop: stops[i] == yours,
            completedAt: i < done
                ? time.subtract(Duration(minutes: 20 - i * 6))
                : null,
            description:
                notes[stops[i]] ??
                (stops[i] == yours ? 'Placed at the lobby counter.' : null),
          ),
      ],
    );
  }
}
