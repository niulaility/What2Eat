import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../profile/profile_validation.dart';
import '../profile/user_profile.dart';
import 'vendor_orders_page.dart';
import 'vendor_ui.dart';

enum _DeliveryPhase { planning, delivering, complete }

class _DeliveryStop {
  _DeliveryStop(this.location);

  final String location;
  int orderCount = 0;
  ({Uint8List photo, String note})? proof;
}

class VendorDeliveryPreview {
  VendorDeliveryPreview(Iterable<String> orderLocations) {
    final byLocation = <String, _DeliveryStop>{};
    for (final location in orderLocations) {
      final label = location
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ')
          .toUpperCase();
      if (label.isEmpty) continue;
      final stop = byLocation.putIfAbsent(label, () => _DeliveryStop(label));
      stop.orderCount++;
    }
    _stops.addAll(byLocation.values);
  }

  VendorDeliveryPreview.sample()
    : this(const ['N24', 'N28', 'n24', 'M24', 'M26']);

  final _stops = <_DeliveryStop>[];
  _DeliveryPhase _phase = _DeliveryPhase.planning;
  bool _sharing = false;

  int get _completedCount => _stops.where((stop) => stop.proof != null).length;
}

class VendorDeliveryPage extends StatefulWidget {
  const VendorDeliveryPage({
    super.key,
    required this.menuLabel,
    required this.preview,
    this.pickPhoto,
  });

  final String menuLabel;
  final VendorDeliveryPreview preview;
  final Future<XFile?> Function(ImageSource source)? pickPhoto;

  @override
  State<VendorDeliveryPage> createState() => _VendorDeliveryPageState();
}

class _VendorDeliveryPageState extends State<VendorDeliveryPage> {
  VendorDeliveryPreview get _delivery => widget.preview;

  Future<void> _completeStop(_DeliveryStop stop) async {
    final proof = await showModalBottomSheet<({Uint8List photo, String note})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          _ProofSheet(stop: stop.location, pickPhoto: widget.pickPhoto),
    );
    if (!mounted || proof == null) return;
    setState(() {
      stop.proof = proof;
      if (_delivery._completedCount == _delivery._stops.length) {
        _delivery._phase = _DeliveryPhase.complete;
        _delivery._sharing = false;
      }
    });
  }

  void _move(int index, int offset) {
    setState(() {
      final stop = _delivery._stops.removeAt(index);
      _delivery._stops.insert(index + offset, stop);
    });
  }

  @override
  Widget build(BuildContext context) {
    final delivery = _delivery;
    final planning = delivery._phase == _DeliveryPhase.planning;
    return VendorOrderScaffold(
      title: 'Manage delivery',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const VendorOrderPreviewBanner(
                  message:
                      'Delivery preview · Sample orders and simulated sharing',
                ),
                VendorSectionTitle(widget.menuLabel),
                Text(switch (delivery._phase) {
                  _DeliveryPhase.planning => 'Plan your route',
                  _DeliveryPhase.delivering => 'Delivery in progress',
                  _DeliveryPhase.complete => 'Delivery complete',
                }, style: vendorText(17, weight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  planning
                      ? 'Arrange checkpoints for customers to follow.'
                      : '${delivery._completedCount} of ${delivery._stops.length} checkpoints completed',
                  style: vendorText(14, color: VendorColors.muted),
                ),
                const SizedBox(height: 12),
                if (delivery._stops.isEmpty)
                  const VendorPanel(
                    child: Text('No confirmed orders to deliver'),
                  ),
                for (final (index, stop) in delivery._stops.indexed)
                  Padding(
                    key: ValueKey('delivery-stop-${stop.location}'),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: VendorPanel(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              SizedBox(
                                width: 32,
                                child: Text(
                                  '${index + 1}',
                                  style: vendorText(
                                    16,
                                    color: VendorColors.muted,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        stop.location,
                                        style: vendorText(
                                          17,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        stop.orderCount == 1
                                            ? '1 order'
                                            : '${stop.orderCount} orders',
                                        style: vendorText(
                                          14,
                                          color: VendorColors.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (planning) ...[
                                IconButton(
                                  tooltip: 'Move ${stop.location} up',
                                  onPressed: index > 0
                                      ? () => _move(index, -1)
                                      : null,
                                  icon: const Icon(Icons.arrow_upward),
                                ),
                                IconButton(
                                  tooltip: 'Move ${stop.location} down',
                                  onPressed: index < delivery._stops.length - 1
                                      ? () => _move(index, 1)
                                      : null,
                                  icon: const Icon(Icons.arrow_downward),
                                ),
                              ] else if (stop.proof case final proof?) ...[
                                const SizedBox(width: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    proof.photo,
                                    width: 40,
                                    height: 40,
                                    fit: BoxFit.cover,
                                    cacheWidth: 120,
                                    semanticLabel: 'Delivery proof photo',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(
                                  Icons.check_circle,
                                  semanticLabel: 'Completed',
                                  color: VendorColors.green,
                                ),
                              ],
                            ],
                          ),
                          if (!planning && stop.proof == null) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: () => _completeStop(stop),
                              icon: const Icon(Icons.add_a_photo_outlined),
                              label: const Text('Add delivery proof'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (planning && delivery._stops.isNotEmpty)
            Material(
              color: VendorColors.cream,
              elevation: 2,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Share driver location'),
                      subtitle: const Text('Simulated in this preview'),
                      value: delivery._sharing,
                      onChanged: (value) =>
                          setState(() => delivery._sharing = value),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: delivery._sharing
                          ? () => setState(
                              () => delivery._phase = _DeliveryPhase.delivering,
                            )
                          : null,
                      icon: const Icon(Icons.local_shipping_outlined),
                      label: const Text('Start Delivery'),
                    ),
                  ],
                ),
              ),
            )
          else if (delivery._phase == _DeliveryPhase.delivering)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: VendorPanel(
                child: Text('Location sharing active in preview'),
              ),
            ),
        ],
      ),
    );
  }
}

class _ProofSheet extends StatefulWidget {
  const _ProofSheet({required this.stop, this.pickPhoto});
  final String stop;
  final Future<XFile?> Function(ImageSource source)? pickPhoto;

  @override
  State<_ProofSheet> createState() => _ProofSheetState();
}

class _ProofSheetState extends State<_ProofSheet> {
  final _note = TextEditingController();
  Uint8List? _photo;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _choosePhoto(ImageSource source) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picker = widget.pickPhoto;
      final file = picker == null
          ? await ImagePicker().pickImage(
              source: source,
              maxWidth: 1600,
              imageQuality: 85,
            )
          : await picker(source);
      if (file == null) return;
      final photo = await ProfileValidation.readImage(file);
      if (mounted) setState(() => _photo = photo.bytes);
    } on ProfileFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the photo picker.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VendorSectionTitle('Delivery proof · ${widget.stop}'),
        if (_photo case final photo?) ...[
          Image.memory(
            photo,
            height: 88,
            fit: BoxFit.contain,
            cacheWidth: 640,
            semanticLabel: 'Selected photo',
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _choosePhoto(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Take photo', textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _choosePhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Choose photo', textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          Text(error, style: vendorText(14, color: VendorColors.danger)),
        const SizedBox(height: 12),
        TextField(
          controller: _note,
          maxLength: 300,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Description (optional)',
          ),
        ),
        FilledButton(
          onPressed: _busy || _photo == null
              ? null
              : () => Navigator.pop(context, (
                  photo: _photo!,
                  note: _note.text.trim(),
                )),
          child: const Text('Complete checkpoint'),
        ),
      ],
    ),
  );
}
