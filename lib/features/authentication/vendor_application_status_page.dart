import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../admin/vendor_application_repository.dart';
import '../profile/user_profile.dart';
import '../vendor/vendor_dashboard_page.dart';
import 'auth_page.dart';
import 'vendor_application_status_repository.dart';

const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _muted = Color(0xFF596451);
const _cream = Color(0xFFFFFCF5);
const _line = Color(0xFFCBD2BE);
const _red = Color(0xFFAC3530);

/// Picks photos from the gallery: one, or up to 6 when [multiple]. Returns
/// an empty list when cancelled.
typedef PhotoPicker = Future<List<Uint8List>> Function({
  required bool multiple,
});

/// Same limits as vendor registration: 2000 px, 90% quality, under 10 MB.
Future<List<Uint8List>> _pickFromGallery({required bool multiple}) async {
  final picker = ImagePicker();
  final images = multiple
      ? await picker.pickMultiImage(
          maxWidth: 2000,
          maxHeight: 2000,
          imageQuality: 90,
          limit: 6,
        )
      : [
          if (await picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 2000,
                maxHeight: 2000,
                imageQuality: 90,
              )
              case final XFile file)
            file,
        ];
  final bytes = <Uint8List>[];
  for (final image in images.take(6)) {
    if (await image.length() > 10 * 1024 * 1024) {
      throw const VendorApplicationFailure('Select images smaller than 10 MB.');
    }
    bytes.add(await image.readAsBytes());
  }
  return bytes;
}

/// Shown to a signed-in vendor whose application is pending or rejected.
class VendorApplicationStatusPage extends StatefulWidget {
  const VendorApplicationStatusPage({
    super.key,
    this.repository,
    this.pickPhoto,
  });
  final VendorSelfRepository? repository;
  final PhotoPicker? pickPhoto;

  @override
  State<VendorApplicationStatusPage> createState() =>
      _VendorApplicationStatusPageState();
}

class _VendorApplicationStatusPageState
    extends State<VendorApplicationStatusPage> {
  late final VendorSelfRepository _repository =
      widget.repository ?? SupabaseVendorSelfRepository();
  late Future<VendorApplication?> _application = _repository
      .loadOwnApplication();

  void _reload() => setState(() {
    _application = _repository.loadOwnApplication();
  });

  Future<void> _signOut() async {
    try {
      await _repository.signOut();
    } catch (error) {
      debugPrint('Sign-out failed: $error');
    }
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AuthPage()),
      (_) => false,
    );
  }

  Future<void> _resubmit(VendorApplication application) async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => VendorResubmitPage(
          application: application,
          repository: _repository,
          pickPhoto: widget.pickPhoto ?? _pickFromGallery,
        ),
      ),
    );
    if (!mounted || sent == null) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent
              ? 'Application resubmitted. We emailed you a receipt.'
              : 'Application resubmitted for review.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _cream,
    appBar: AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: _cream,
      surfaceTintColor: Colors.transparent,
      title: const Text(
        'Vendor application',
        style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          key: const ValueKey('status-sign-out'),
          tooltip: 'Sign out',
          onPressed: _signOut,
          icon: const Icon(Icons.logout),
        ),
      ],
    ),
    body: FutureBuilder<VendorApplication?>(
      future: _application,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _Message(
            icon: Icons.cloud_off_outlined,
            text: snapshot.error is VendorApplicationFailure
                ? snapshot.error.toString()
                : 'Could not load your application.',
            action: TextButton.icon(
              onPressed: _reload,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          );
        }
        final application = snapshot.data;
        if (application == null) {
          return _Message(
            icon: Icons.storefront_outlined,
            text:
                'No vendor application was found for this account. '
                'Sign out and register as a vendor to apply.',
            action: TextButton(
              onPressed: _signOut,
              child: const Text('Sign out'),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _application.catchError((_) => null);
          },
          child: ListView(
            key: const ValueKey('status-list'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _StatusCard(
                application: application,
                onResubmit: () => _resubmit(application),
                onOpenDashboard: () => Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        VendorDashboardPage(name: application.owner),
                  ),
                  (_) => false,
                ),
              ),
              if (application.history.isNotEmpty)
                _HistoryCard(history: application.history),
            ],
          ),
        );
      },
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: _green),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, color: _muted),
          ),
          if (action != null) ...[const SizedBox(height: 8), action!],
        ],
      ),
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
    ),
    child: child,
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.application,
    required this.onResubmit,
    required this.onOpenDashboard,
  });
  final VendorApplication application;
  final VoidCallback onResubmit, onOpenDashboard;

  @override
  Widget build(BuildContext context) {
    final submitted = formatApplicationDate(application.submittedAt);
    final (
      IconData icon,
      Color color,
      String title,
      String body,
    ) = switch (application.displayStatus) {
      ApplicationDisplayStatus.pending => (
        Icons.hourglass_top_rounded,
        _green,
        application.isResubmission
            ? 'Resubmitted, waiting for review'
            : 'Waiting for review',
        'Submitted $submitted. An administrator is checking your '
            'details and documents. You will get an email when a '
            'decision is made.',
      ),
      ApplicationDisplayStatus.rejected => (
        Icons.error_outline,
        _red,
        'Application not approved',
        'Fix the problems below and resubmit your application for '
            'another review.',
      ),
      ApplicationDisplayStatus.suspended => (
        Icons.block,
        _red,
        'Vendor account suspended',
        'Please contact What2Eat for assistance.',
      ),
      ApplicationDisplayStatus.approved => (
        Icons.check_circle_outline,
        _green,
        'Application approved',
        'Your vendor account is active.',
      ),
    };
    final rejected = application.rejectedDocuments;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  key: const ValueKey('application-status-title'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            application.businessName,
            style: const TextStyle(fontWeight: FontWeight.w600, color: _ink),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(fontSize: 15, height: 1.4, color: _muted),
          ),
          if (application.displayStatus == ApplicationDisplayStatus.rejected &&
              application.rejectionReason != null) ...[
            const SizedBox(height: 16),
            const Text(
              'Reason from the administrator',
              style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
            ),
            const SizedBox(height: 4),
            Text(
              application.rejectionReason!,
              key: const ValueKey('rejection-reason-text'),
              style: const TextStyle(fontSize: 15, height: 1.4, color: _ink),
            ),
          ],
          if (application.displayStatus == ApplicationDisplayStatus.suspended &&
              application.suspensionReason != null) ...[
            const SizedBox(height: 12),
            Text(
              application.suspensionReason!,
              style: const TextStyle(fontSize: 15, color: _ink),
            ),
          ],
          if (application.displayStatus == ApplicationDisplayStatus.rejected &&
              rejected.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              'Documents to replace',
              style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
            ),
            for (final file in rejected)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '• ${_titleOf(file.type)}: ${file.reviewNote ?? 'Rejected'}',
                  style: const TextStyle(fontSize: 15, color: _red),
                ),
              ),
          ],
          if (application.displayStatus ==
              ApplicationDisplayStatus.rejected) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('fix-and-resubmit'),
              onPressed: onResubmit,
              icon: const Icon(Icons.edit_note),
              label: const Text('Fix and resubmit'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
            ),
          ],
          if (application.displayStatus ==
              ApplicationDisplayStatus.approved) ...[
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onOpenDashboard,
              child: const Text('Open vendor dashboard'),
            ),
          ],
        ],
      ),
    );
  }
}

String _titleOf(String type) =>
    vendorDocumentTypes.firstWhere((t) => t.type == type).title;

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.history});
  final List<VendorStatusEvent> history;
  @override
  Widget build(BuildContext context) => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'History',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 8),
        for (final event in history.reversed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.circle, size: 10, color: _green),
            minLeadingWidth: 12,
            title: Text(event.label, style: const TextStyle(color: _ink)),
            subtitle: Text(
              [
                formatApplicationDate(event.at),
                if (event.note != null && event.note!.trim().isNotEmpty)
                  event.note!.trim(),
              ].join('\n'),
            ),
          ),
      ],
    ),
  );
}

/// Lets a rejected vendor change everything submitted at registration —
/// any document, the logo, business details and universities — then send
/// the application back for review. Rejected and missing required documents
/// must be replaced. Pops with whether the receipt email was sent.
class VendorResubmitPage extends StatefulWidget {
  const VendorResubmitPage({
    super.key,
    required this.application,
    required this.repository,
    required this.pickPhoto,
  });
  final VendorApplication application;
  final VendorSelfRepository repository;
  final PhotoPicker pickPhoto;
  @override
  State<VendorResubmitPage> createState() => _VendorResubmitPageState();
}

class _VendorResubmitPageState extends State<VendorResubmitPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.application.businessName,
  );
  late final _description = TextEditingController(
    text: widget.application.description,
  );
  late final _contact = TextEditingController(
    text: widget.application.businessPhone,
  );
  late final _address = TextEditingController(text: widget.application.address);

  /// New photos by document type.
  final _photos = <String, List<Uint8List>>{};

  /// Document types already saved on the server (kept if a later step
  /// fails, so retrying does not upload them again).
  final _saved = <String>{};
  Uint8List? _logo;
  String? _logoUrl;

  late Set<String> _universities = widget.application.universityIds.toSet();
  late final Future<List<UniversityChoice>> _universityChoices = widget
      .repository
      .loadUniversities();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _description, _contact, _address]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Rejected or missing required documents: a new photo is required.
  bool _mustReplace(VendorDocumentType type) {
    final status = combinedDocumentStatus(
      widget.application.documentsOf(type.type),
    );
    return status == DocumentReviewStatus.rejected ||
        (status == null && !type.optional);
  }

  /// Runs the photo picker, showing its failure (too large, no access)
  /// instead of throwing.
  Future<List<Uint8List>> _pick({required bool multiple}) async {
    try {
      final files = await widget.pickPhoto(multiple: multiple);
      if (mounted && files.isNotEmpty) setState(() => _error = null);
      return files;
    } on VendorApplicationFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Exception {
      if (mounted) {
        setState(() => _error = 'Could not open your photos. Try again.');
      }
    }
    return const [];
  }

  Future<void> _choose(VendorDocumentType type) async {
    final files = await _pick(multiple: type.type == 'kitchen');
    if (files.isNotEmpty && mounted) {
      setState(() {
        _photos[type.type] = files.take(6).toList();
        _saved.remove(type.type);
      });
    }
  }

  Future<void> _chooseLogo() async {
    final files = await _pick(multiple: false);
    if (files.isNotEmpty && mounted) {
      setState(() {
        _logo = files.first;
        _logoUrl = null;
      });
    }
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    final missing = [
      for (final type in vendorDocumentTypes)
        if (_mustReplace(type) && !_photos.containsKey(type.type)) type.title,
    ];
    if (missing.isNotEmpty) {
      setState(() => _error = 'Choose new photos for: ${missing.join(', ')}.');
      return;
    }
    if (_universities.isEmpty) {
      setState(() => _error = 'Select at least one university.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      for (final entry in _photos.entries) {
        if (_saved.contains(entry.key)) continue;
        await widget.repository.replaceDocuments(entry.key, entry.value);
        _saved.add(entry.key);
      }
      if (_logo != null && _logoUrl == null) {
        _logoUrl = await widget.repository.uploadLogo(_logo!);
      }
      final original = widget.application.universityIds.toSet();
      final changedUniversities =
          _universities.length != original.length ||
          !_universities.containsAll(original);
      await widget.repository.resubmit(
        businessName: _name.text,
        description: _description.text,
        contactNumber: _contact.text,
        address: _address.text,
        logoUrl: _logoUrl,
        universityIds: changedUniversities ? _universities.toList() : null,
      );
      final emailed = await widget.repository.sendReceipt();
      if (mounted) Navigator.of(context).pop(emailed);
    } on VendorApplicationFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    }
  }

  String? _minLength(String? value, int min, String label) =>
      (value ?? '').trim().length < min
      ? '$label needs at least $min characters.'
      : null;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Fix and resubmit',
          style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
        ),
      ),
      body: Form(
        key: _form,
        // Not a lazy ListView: every field must stay built so the form
        // validates fields that are scrolled out of view.
        child: SingleChildScrollView(
          key: const ValueKey('resubmit-list'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.application.rejectionReason != null)
                _Card(
                  child: Text(
                    widget.application.rejectionReason!,
                    style: const TextStyle(fontSize: 15, color: _ink),
                  ),
                ),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Documents',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Replace any document you want to update. Documents '
                      'marked in red must be replaced.',
                      style: TextStyle(color: _muted),
                    ),
                    for (final type in vendorDocumentTypes) _documentSlot(type),
                  ],
                ),
              ),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Business details',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _logoSlot(),
                    const SizedBox(height: 16),
                    _field(
                      'business-name',
                      _name,
                      'Business name',
                      (v) => _minLength(v, 2, 'Business name'),
                    ),
                    _field(
                      'business-description',
                      _description,
                      'Business description',
                      (v) => _minLength(v, 20, 'Description'),
                      lines: 3,
                    ),
                    _field(
                      'business-contact',
                      _contact,
                      'Business contact number',
                      (v) => (v ?? '').trim().isEmpty
                          ? 'Enter a contact number.'
                          : null,
                      keyboard: TextInputType.phone,
                    ),
                    _field(
                      'business-address',
                      _address,
                      'Business address',
                      (v) => _minLength(v, 10, 'Address'),
                      lines: 2,
                    ),
                  ],
                ),
              ),
              _Card(child: _universityPicker()),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    key: const ValueKey('resubmit-error'),
                    style: const TextStyle(color: _red),
                  ),
                ),
              FilledButton(
                key: const ValueKey('resubmit-application'),
                onPressed: _saving ? null : _submit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                child: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Resubmit application'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _documentSlot(VendorDocumentType type) {
    final current = widget.application.documentsOf(type.type);
    final status = combinedDocumentStatus(current);
    final photos = _photos[type.type];
    final must = _mustReplace(type);
    final note = [
      for (final f in current)
        if (f.status == DocumentReviewStatus.rejected && f.reviewNote != null)
          f.reviewNote!,
    ].join(' ');
    final currentLabel = switch (status) {
      null => type.optional ? 'Not provided · Optional' : 'Missing · Required',
      DocumentReviewStatus.rejected =>
        'Rejected${note.isEmpty ? '' : ': $note'}',
      DocumentReviewStatus.verified => 'Verified',
      DocumentReviewStatus.pending => 'Submitted',
    };
    return Padding(
      key: ValueKey('document-slot-${type.type}'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            type.title,
            style: const TextStyle(fontWeight: FontWeight.w600, color: _ink),
          ),
          Text(
            photos != null
                ? '${photos.length} new ${photos.length == 1 ? 'photo' : 'photos'} chosen'
                : currentLabel,
            style: TextStyle(color: must && photos == null ? _red : _muted),
          ),
          if (photos != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final photo in photos)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          photo,
                          width: 96,
                          height: 96,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => const SizedBox(
                            width: 96,
                            child: Icon(Icons.image_outlined, color: _green),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: ValueKey('choose-photo-${type.type}'),
              onPressed: _saving ? null : () => _choose(type),
              style: must && photos == null
                  ? OutlinedButton.styleFrom(foregroundColor: _red)
                  : null,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(
                photos != null
                    ? 'Choose again'
                    : status == null
                    ? (type.type == 'kitchen' ? 'Add photos' : 'Add photo')
                    : (type.type == 'kitchen'
                          ? 'Replace photos'
                          : 'Replace photo'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _logoSlot() {
    final current = widget.application.logoUrl;
    final Widget preview = _logo != null
        ? Image.memory(
            _logo!,
            width: 72,
            height: 72,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.storefront_outlined, color: _green),
          )
        : current != null
        ? Image.network(
            current,
            width: 72,
            height: 72,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.storefront_outlined, color: _green),
          )
        : const Icon(Icons.storefront_outlined, color: _green, size: 36);
    return Row(
      children: [
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFEEF1E4),
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: preview,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('choose-logo'),
            onPressed: _saving ? null : _chooseLogo,
            icon: const Icon(Icons.image_outlined),
            label: Text(
              _logo != null || current != null ? 'Change logo' : 'Add logo',
            ),
          ),
        ),
      ],
    );
  }

  Widget _universityPicker() => FutureBuilder<List<UniversityChoice>>(
    future: _universityChoices,
    builder: (context, snapshot) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Universities served',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 8),
        if (snapshot.hasError)
          Text(
            '${snapshot.error} Your current universities will be kept.',
            style: const TextStyle(color: _muted),
          )
        else if (!snapshot.hasData)
          const Center(child: CircularProgressIndicator())
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final uni in snapshot.data!)
                FilterChip(
                  key: ValueKey('university-${uni.id}'),
                  label: Text(uni.name),
                  selected: _universities.contains(uni.id),
                  onSelected: _saving
                      ? null
                      : (selected) => setState(() {
                          _universities = {..._universities};
                          selected
                              ? _universities.add(uni.id)
                              : _universities.remove(uni.id);
                        }),
                ),
            ],
          ),
      ],
    ),
  );

  Widget _field(
    String key,
    TextEditingController controller,
    String label,
    FormFieldValidator<String> validator, {
    int lines = 1,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      enabled: !_saving,
      minLines: lines,
      maxLines: lines + 2,
      keyboardType: keyboard,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        errorMaxLines: 3,
      ),
      validator: validator,
    ),
  );
}
