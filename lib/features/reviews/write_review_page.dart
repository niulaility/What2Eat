import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../student/theme/what2eat_theme.dart';
import 'review_models.dart';

const _starColor = Color(0xFFF2B705);
const _maxPhotos = 3;
const _maxComment = 1000;

/// Where a customer rates and reviews a vendor: a star rating (required), an
/// optional comment and up to 3 optional photos. A posted review can't
/// be edited, only deleted.
///
/// Preview only: the review is kept in memory, not saved.
class WriteReviewPage extends StatefulWidget {
  const WriteReviewPage({
    super.key,
    required this.vendorId,
    required this.vendorName,
  });

  final String vendorId, vendorName;

  @override
  State<WriteReviewPage> createState() => _WriteReviewPageState();
}

class _WriteReviewPageState extends State<WriteReviewPage> {
  final _comment = TextEditingController();
  final List<Uint8List> _photos = [];
  int? _rating;
  bool _picking = false;

  /// A star rating is required; the comment and photos are optional.
  bool get _canPost => _rating != null;

  @override
  void initState() {
    super.initState();
    _comment.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    if (_picking || _photos.length >= _maxPhotos) return;
    setState(() => _picking = true);
    try {
      final picker = ImagePicker();
      final left = _maxPhotos - _photos.length;
      // pickMultiImage needs a limit of at least 2.
      final picked = left == 1
          ? [
              ?await picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 1600,
                maxHeight: 1600,
                imageQuality: 85,
              ),
            ]
          : await picker.pickMultiImage(
              maxWidth: 1600,
              maxHeight: 1600,
              imageQuality: 85,
              limit: left,
            );
      final bytes = [
        for (final image in picked.take(left))
          await image.readAsBytes(),
      ];
      if (mounted) setState(() => _photos.addAll(bytes));
    } catch (_) {
      if (mounted) _showMessage('Could not open this photo. Please try another image.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// Reviews can't be edited, so the customer confirms before posting.
  Future<void> _post() async {
    if (!_canPost) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Post this review?'),
        content: const Text(
          'Reviews can\'t be edited after posting. You can delete it later '
          'from the vendor\'s reviews.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            key: const ValueKey('post-review-back'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Go back'),
          ),
          FilledButton(
            key: const ValueKey('post-review-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: What2EatTheme.forestGreen,
            ),
            child: const Text('Post'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;

    final comment = _comment.text.trim();
    PreviewReviewStore.instance.add(
      widget.vendorId,
      VendorReview(
        id: 'mine-${DateTime.now().microsecondsSinceEpoch}',
        customerName: 'You',
        createdAt: DateTime.now(),
        rating: _rating,
        comment: comment.isEmpty ? null : comment,
        photos: List.of(_photos),
        isMine: true,
      ),
    );
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Thanks! Your review of ${widget.vendorName} was posted.'),
        ),
      );
  }

  void _showMessage(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(message)),
    );

  static const _ratingWords = ['Poor', 'Fair', 'Good', 'Very good', 'Excellent'];

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: What2EatTheme.creamBackground,
    appBar: AppBar(
      backgroundColor: What2EatTheme.creamBackground,
      surfaceTintColor: Colors.transparent,
      title: const Text(
        'Rate & review',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: What2EatTheme.darkGreenText,
        ),
      ),
    ),
    body: ListView(
      key: const ValueKey('write-review'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const Text(
          'Preview · Reviews are not saved yet',
          style: TextStyle(fontSize: 12, color: What2EatTheme.subtleText),
        ),
        const SizedBox(height: 10),
        _Section(
          child: Column(
            children: [
              Text(
                'How was your experience with ${widget.vendorName}?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: What2EatTheme.darkGreenText,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var star = 1; star <= 5; star++)
                    IconButton(
                      key: ValueKey('review-star-$star'),
                      tooltip: '$star star${star == 1 ? '' : 's'}',
                      onPressed: () => setState(() => _rating = star),
                      iconSize: 40,
                      icon: Icon(
                        (_rating ?? 0) >= star
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        color: _starColor,
                      ),
                    ),
                ],
              ),
              if (_rating != null)
                Text(
                  _ratingWords[_rating! - 1],
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
            ],
          ),
        ),
        _Section(
          title: 'Your review',
          optional: true,
          child: TextField(
            key: const ValueKey('review-comment'),
            controller: _comment,
            minLines: 4,
            maxLines: 8,
            maxLength: _maxComment,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Tell others about the food, portion and delivery.',
              filled: true,
              fillColor: What2EatTheme.creamBackground,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: What2EatTheme.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: What2EatTheme.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: What2EatTheme.forestGreen,
                  width: 1.5,
                ),
              ),
            ),
          ),
        ),
        _Section(
          title: 'Photos',
          optional: true,
          trailing: '${_photos.length}/$_maxPhotos',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < _photos.length; i++)
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _photos[i],
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      right: -8,
                      top: -8,
                      child: IconButton.filled(
                        key: ValueKey('remove-review-photo-$i'),
                        tooltip: 'Remove photo',
                        iconSize: 16,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          backgroundColor: What2EatTheme.darkGreenText,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => setState(() => _photos.removeAt(i)),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ],
                ),
              if (_photos.length < _maxPhotos)
                InkWell(
                  key: const ValueKey('add-review-photo'),
                  onTap: _picking ? null : _addPhotos,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      color: What2EatTheme.softSurfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: What2EatTheme.border),
                    ),
                    child: _picking
                        ? const Center(
                            child: SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: What2EatTheme.forestGreen,
                              ),
                            ),
                          )
                        : const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_a_photo_outlined,
                                color: What2EatTheme.forestGreen,
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Add photo',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: What2EatTheme.forestGreen,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Reviews can\'t be edited after posting, but you can delete '
            'yours at any time.',
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
        ),
      ],
    ),
    bottomNavigationBar: Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: What2EatTheme.border)),
      ),
      child: SafeArea(
        top: false,
        child: FilledButton.icon(
          key: const ValueKey('post-review'),
          onPressed: _canPost ? _post : null,
          style: FilledButton.styleFrom(
            backgroundColor: What2EatTheme.forestGreen,
            foregroundColor: What2EatTheme.creamBackground,
            minimumSize: const Size(0, 48),
          ),
          icon: const Icon(Icons.send_rounded),
          label: const Text('Post review'),
        ),
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.child,
    this.title,
    this.optional = false,
    this.trailing,
  });
  final Widget child;
  final String? title, trailing;
  final bool optional;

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
          Row(
            children: [
              Text(
                title!,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: What2EatTheme.darkGreenText,
                ),
              ),
              if (optional)
                const Text(
                  '  (optional)',
                  style: TextStyle(fontSize: 13, color: What2EatTheme.mutedText),
                ),
              const Spacer(),
              if (trailing != null)
                Text(
                  trailing!,
                  style: const TextStyle(
                    fontSize: 13,
                    color: What2EatTheme.mutedText,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        child,
      ],
    ),
  );
}
