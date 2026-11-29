import 'package:flutter/material.dart';

import 'vendor_application_repository.dart';

const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _cream = Color(0xFFFFFCF5);
const _line = Color(0xFFCBD2BE);

/// Vendor logo from its public URL, with a storefront icon when absent or
/// unreadable.
class ApplicationLogo extends StatelessWidget {
  const ApplicationLogo({super.key, required this.url, this.size = 48});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFEEF1E4),
        borderRadius: BorderRadius.circular(size * .28),
      ),
      child: Icon(Icons.storefront_outlined, color: _green, size: size * .55),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .28),
      child: Image.network(
        url!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class VendorApplicationDetailsPage extends StatefulWidget {
  const VendorApplicationDetailsPage({
    super.key,
    required this.application,
    required this.repository,
  });
  final VendorApplication application;
  final VendorApplicationRepository repository;

  @override
  State<VendorApplicationDetailsPage> createState() =>
      _VendorApplicationDetailsPageState();
}

class _VendorApplicationDetailsPageState
    extends State<VendorApplicationDetailsPage> {
  /// Updated in place as documents are verified or rejected.
  late VendorApplication application = widget.application;

  /// Opens the decision dialog. When the decision is saved, closes this page
  /// and returns the confirmation message to the dashboard.
  Future<void> _decide(BuildContext context, bool approve) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DecisionDialog(
        approve: approve,
        application: application,
        repository: widget.repository,
      ),
    );
    if (message != null && context.mounted) {
      Navigator.of(context).pop(message);
    }
  }

  Future<void> _document(BuildContext context, VendorDocumentType type) =>
      showDialog<void>(
        context: context,
        builder: (_) => _DocumentReviewDialog(
          title: type.title,
          files: application.documentsOf(type.type),
          repository: widget.repository,
          editable: application.status == ApplicationReviewStatus.pending,
          // The save can finish after the admin has already left this page.
          onChanged: (document) {
            if (!mounted) return;
            setState(() => application = application.withDocument(document));
          },
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _cream,
    appBar: AppBar(
      title: const Text(
        'Application details',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: _ink,
        ),
      ),
      backgroundColor: _cream,
      surfaceTintColor: Colors.transparent,
    ),
    body: SingleChildScrollView(
      key: const ValueKey('application-details-scroll'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 850),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Section(
                title: application.businessName,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ApplicationLogo(
                        url: application.logoUrl,
                        size: 88,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      application.reference,
                      style: const TextStyle(fontSize: 14, color: _green),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Submitted ${formatApplicationDate(application.submittedAt)}',
                      style: const TextStyle(fontSize: 14),
                    ),
                    if (application.reviewedAt != null &&
                        application.status !=
                            ApplicationReviewStatus.pending) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Reviewed ${formatApplicationDate(application.reviewedAt!)}',
                        style: const TextStyle(fontSize: 14),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Status · ${application.statusLabel}',
                      key: const ValueKey('application-status'),
                      style: const TextStyle(
                        fontSize: 14,
                        color: _green,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (application.displayStatus ==
                      ApplicationDisplayStatus.suspended &&
                  application.suspensionReason != null)
                _Section(
                  title: 'Reason for suspension',
                  child: Text(
                    application.suspensionReason!,
                    key: const ValueKey('suspension-reason'),
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      color: _ink,
                    ),
                  ),
                ),
              if (application.rejectionReason != null)
                _Section(
                  title: 'Reason for rejection',
                  child: Text(
                    application.rejectionReason!,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      color: _ink,
                    ),
                  ),
                ),
              _Section(
                title: 'Applicant information',
                child: Column(
                  children: [
                    _Field('Full name', application.owner),
                    _Field('Username', application.username),
                    _Field('Email address', application.email),
                    _Field('Phone number', application.phone),
                  ],
                ),
              ),
              _Section(
                title: 'Business details',
                child: Column(
                  children: [
                    _Field('Business name', application.businessName),
                    _Field('Description', application.description),
                    _Field(
                      'Business contact number',
                      application.businessPhone,
                    ),
                    _Field('Business address', application.address),
                  ],
                ),
              ),
              _Section(
                title: 'Universities served',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (application.universities.isEmpty)
                      const Text(
                        'No universities selected.',
                        style: TextStyle(fontSize: 16, color: _green),
                      ),
                    for (final campus in application.universities)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          campus,
                          style: const TextStyle(
                            fontSize: 16,
                            height: 1.4,
                            color: _ink,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _Section(
                title: 'Submitted documents',
                child: Column(
                  children: [
                    for (final type in vendorDocumentTypes)
                      _documentTile(context, type),
                  ],
                ),
              ),
              if (application.history.isNotEmpty)
                _Section(
                  title: 'Status history',
                  child: Column(
                    key: const ValueKey('status-history'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final event in application.history.reversed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                event.label,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: _ink,
                                ),
                              ),
                              Text(
                                formatApplicationDate(event.at),
                                style: const TextStyle(color: _green),
                              ),
                              if (event.note != null &&
                                  event.note!.trim().isNotEmpty)
                                Text(
                                  event.note!.trim(),
                                  style: const TextStyle(color: _ink),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              const Text(
                'The applicant accepted the vendor registration agreement.',
                style: TextStyle(fontSize: 14, height: 1.4, color: _green),
              ),
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: switch (application.displayStatus) {
      ApplicationDisplayStatus.rejected => null,
      ApplicationDisplayStatus.approved ||
      ApplicationDisplayStatus.suspended => _suspensionBar(context),
      ApplicationDisplayStatus.pending => _decisionBar(context),
    },
  );

  Widget _suspensionBar(BuildContext context) {
    final suspended =
        application.displayStatus == ApplicationDisplayStatus.suspended;
    return Material(
      color: _cream,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: suspended
              ? FilledButton.icon(
                  key: const ValueKey('reactivate-vendor'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: () => _changeSuspension(context, false),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text(
                    'Reactivate vendor',
                    style: TextStyle(fontSize: 16),
                  ),
                )
              : OutlinedButton.icon(
                  key: const ValueKey('suspend-vendor'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    foregroundColor: _red,
                    side: const BorderSide(color: _red),
                  ),
                  onPressed: () => _changeSuspension(context, true),
                  icon: const Icon(Icons.block),
                  label: const Text(
                    'Suspend vendor',
                    style: TextStyle(fontSize: 16),
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> _changeSuspension(BuildContext context, bool suspend) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SuspensionDialog(
        suspend: suspend,
        application: application,
        repository: widget.repository,
      ),
    );
    if (message != null && context.mounted) {
      Navigator.of(context).pop(message);
    }
  }

  Widget _decisionBar(BuildContext context) => Material(
    color: _cream,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('reject-application'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      foregroundColor: const Color(0xFFAC3530),
                      side: const BorderSide(color: Color(0xFFAC3530)),
                    ),
                    onPressed: () => _decide(context, false),
                    child: const Text('Reject', style: TextStyle(fontSize: 16)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('approve-application'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: const Color(0xFFFFD85C),
                      foregroundColor: _ink,
                    ),
                    onPressed: () => _decide(context, true),
                    child: const Text(
                      'Approve',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _documentTile(BuildContext context, VendorDocumentType type) {
    final files = application.documentsOf(type.type);
    final requirement = type.optional ? 'Optional' : 'Required';
    final status = combinedDocumentStatus(files);
    final (IconData icon, Color color) = switch (status) {
      null when type.optional => (Icons.remove_circle_outline, _grey),
      null => (Icons.error_outline, _red),
      DocumentReviewStatus.verified => (Icons.check_circle_outline, _green),
      DocumentReviewStatus.rejected => (Icons.cancel_outlined, _red),
      DocumentReviewStatus.pending => (Icons.description_outlined, _green),
    };
    return ListTile(
      key: ValueKey('document-${type.type}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(
        type.title,
        style: const TextStyle(fontSize: 16, height: 1.4),
      ),
      subtitle: Text(
        status == null
            ? 'Not provided · $requirement'
            : '${files.length} ${files.length == 1 ? 'file' : 'files'} · '
                  '$requirement · ${_statusLabel(status)}',
      ),
      trailing: files.isEmpty ? null : const Icon(Icons.chevron_right),
      onTap: files.isEmpty ? null : () => _document(context, type),
    );
  }
}

const _red = Color(0xFFAC3530);
const _grey = Color(0xFF92978B);

String _statusLabel(DocumentReviewStatus status) => switch (status) {
  // Non-breaking space: never split into "Not" / "checked".
  DocumentReviewStatus.pending => 'Not checked',
  DocumentReviewStatus.verified => 'Verified',
  DocumentReviewStatus.rejected => 'Rejected',
};

/// Shows every file of one document type, each with Verify / Reject (or
/// Undo once decided) while the application is pending.
class _DocumentReviewDialog extends StatefulWidget {
  const _DocumentReviewDialog({
    required this.title,
    required this.files,
    required this.repository,
    required this.editable,
    required this.onChanged,
  });
  final String title;
  final List<VendorApplicationDocument> files;
  final VendorApplicationRepository repository;
  final bool editable;
  final ValueChanged<VendorApplicationDocument> onChanged;
  @override
  State<_DocumentReviewDialog> createState() => _DocumentReviewDialogState();
}

class _DocumentReviewDialogState extends State<_DocumentReviewDialog> {
  late final _files = List.of(widget.files);
  String? _busyId, _error;

  Future<void> _set(int index, DocumentReviewStatus status) async {
    String? note;
    if (status == DocumentReviewStatus.rejected) {
      note = await showDialog<String>(
        context: context,
        builder: (_) => const _DocumentNoteDialog(),
      );
      if (note == null) return;
    }
    final file = _files[index];
    setState(() {
      _busyId = file.id;
      _error = null;
    });
    try {
      await widget.repository.setDocumentStatus(file.id, status, note: note);
      final updated = file.withReview(status, note?.trim());
      widget.onChanged(updated);
      if (mounted) setState(() => _files[index] = updated);
    } on VendorApplicationFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < _files.length; i++) ...[
          _DocumentImage(
            key: ValueKey('document-file-$i'),
            loadUrl: () => widget.repository.documentUrl(_files[i].path),
            label: _files.length == 1
                ? widget.title
                : '${widget.title} (${i + 1} of ${_files.length})',
          ),
          const SizedBox(height: 8),
          _fileStatus(i),
          const SizedBox(height: 20),
        ],
        if (_error != null)
          Text(
            _error!,
            key: const ValueKey('document-error'),
            style: const TextStyle(color: _red),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );

  Widget _fileStatus(int i) {
    final file = _files[i];
    final busy = _busyId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          file.status == DocumentReviewStatus.rejected &&
                  file.reviewNote != null
              ? 'Rejected · ${file.reviewNote}'
              : _statusLabel(file.status),
          key: ValueKey('document-file-$i-status'),
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: file.status == DocumentReviewStatus.rejected ? _red : _green,
          ),
        ),
        if (widget.editable) ...[
          const SizedBox(height: 8),
          if (_busyId == file.id)
            const Center(child: CircularProgressIndicator())
          else if (file.status == DocumentReviewStatus.pending)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: ValueKey('reject-file-$i'),
                  style: OutlinedButton.styleFrom(foregroundColor: _red),
                  onPressed: busy
                      ? null
                      : () => _set(i, DocumentReviewStatus.rejected),
                  child: const Text('Reject'),
                ),
                FilledButton(
                  key: ValueKey('verify-file-$i'),
                  onPressed: busy
                      ? null
                      : () => _set(i, DocumentReviewStatus.verified),
                  child: const Text('Verify'),
                ),
              ],
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: ValueKey('undo-file-$i'),
                onPressed: busy
                    ? null
                    : () => _set(i, DocumentReviewStatus.pending),
                child: const Text('Undo'),
              ),
            ),
        ],
      ],
    );
  }
}

/// Asks for the note sent to the applicant when a document is rejected.
class _DocumentNoteDialog extends StatefulWidget {
  const _DocumentNoteDialog();
  @override
  State<_DocumentNoteDialog> createState() => _DocumentNoteDialogState();
}

class _DocumentNoteDialogState extends State<_DocumentNoteDialog> {
  final _form = GlobalKey<FormState>();
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reject document?'),
    scrollable: true,
    content: Form(
      key: _form,
      child: TextFormField(
        key: const ValueKey('document-note'),
        controller: _note,
        autofocus: true,
        minLines: 2,
        maxLines: 4,
        maxLength: 300,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        decoration: const InputDecoration(
          labelText: 'What is wrong with it?',
          hintText: 'e.g. Photo is blurry',
          alignLabelWithHint: true,
          border: OutlineInputBorder(),
          errorMaxLines: 3,
        ),
        validator: (value) => (value ?? '').trim().isEmpty
            ? 'Enter a note for the applicant.'
            : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('confirm-document-reject'),
        style: FilledButton.styleFrom(backgroundColor: _red),
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _note.text.trim());
          }
        },
        child: const Text('Reject'),
      ),
    ],
  );
}

/// Requests a signed URL, then shows the image with loading and error states.
class _DocumentImage extends StatefulWidget {
  const _DocumentImage({super.key, required this.loadUrl, required this.label});
  final Future<String> Function() loadUrl;
  final String label;
  @override
  State<_DocumentImage> createState() => _DocumentImageState();
}

class _DocumentImageState extends State<_DocumentImage> {
  late Future<String> _url = widget.loadUrl();

  Widget _placeholder(Widget child) => Container(
    width: double.infinity,
    height: 220,
    alignment: Alignment.center,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFEEF1E4),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );

  Widget _failed() => _placeholder(
    Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.broken_image_outlined, size: 40, color: _green),
        const SizedBox(height: 8),
        const Text('Could not load this file.', textAlign: TextAlign.center),
        TextButton(
          onPressed: () => setState(() {
            // FutureBuilder subscribes on the next frame; avoid an
            // unhandled-error report if the request fails first.
            _url = widget.loadUrl()..ignore();
          }),
          child: const Text('Retry'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _url,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _failed();
      if (!snapshot.hasData) {
        return _placeholder(const CircularProgressIndicator());
      }
      // Full width comes from the SizedBox, not the Image: AlertDialog measures
      // its content's intrinsic width, and an Image with an infinite width
      // reports an infinite intrinsic width, which fails layout (blank dialog).
      return SizedBox(
        width: double.infinity,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.network(
              snapshot.data!,
              fit: BoxFit.contain,
              semanticLabel: widget.label,
              // Keep the spinner until the first frame is decoded; before that
              // the image has no size and the dialog would collapse, then jump.
              frameBuilder: (context, child, frame, synchronous) =>
                  synchronous || frame != null
                  ? child
                  : _placeholder(const CircularProgressIndicator()),
              errorBuilder: (_, _, _) => _failed(),
            ),
          ),
        ),
      );
    },
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _line),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 20,
              height: 1.35,
              color: _ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: _green)),
        const SizedBox(height: 6),
        SelectableText(
          value.isEmpty ? '—' : value,
          style: const TextStyle(fontSize: 16, height: 1.4, color: _ink),
        ),
      ],
    ),
  );
}

/// Confirms a decision, saves it, then emails the applicant. Pops with the
/// confirmation message once the decision is saved.
class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({
    required this.approve,
    required this.application,
    required this.repository,
  });
  final bool approve;
  final VendorApplication application;
  final VendorApplicationRepository repository;
  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final _form = GlobalKey<FormState>();
  // Starts with the notes from rejected documents, ready to edit.
  late final _reason = TextEditingController(
    text: {
      for (final type in vendorDocumentTypes)
        for (final file in widget.application.documentsOf(type.type))
          if (file.status == DocumentReviewStatus.rejected &&
              file.reviewNote != null)
            '${type.title}: ${file.reviewNote}',
    }.join('\n'),
  );

  /// Required documents that must be verified before approval.
  late final _blocking = widget.approve
      ? widget.application.unverifiedRequiredDocuments
      : const <String>[];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final application = widget.application;
    try {
      await widget.repository.reviewApplication(
        application.id,
        approve: widget.approve,
        rejectionReason: widget.approve ? null : _reason.text,
      );
    } on VendorApplicationFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
      return;
    }
    // The decision is saved; a failed email must not undo or hide it.
    final emailed = await widget.repository.sendReviewNotice(application.id);
    if (!mounted) return;
    final decision = widget.approve ? 'approved' : 'rejected';
    Navigator.of(context).pop(
      emailed
          ? '${application.businessName} was $decision. The applicant was emailed.'
          : '${application.businessName} was $decision, but the email could not '
                'be sent. Please let the applicant know at ${application.email}.',
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(
        widget.approve ? 'Approve application?' : 'Reject application?',
      ),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.application.businessName,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(
              widget.approve
                  ? 'The vendor account will be activated, the business will be visible to students, and the applicant will be emailed.'
                  : 'The applicant will be emailed this reason and can fix and resubmit the application.',
            ),
            if (_blocking.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Verify these required documents first: '
                '${_blocking.join(', ')}.',
                key: const ValueKey('unverified-documents-warning'),
                style: const TextStyle(color: Color(0xFFAC3530)),
              ),
            ],
            if (!widget.approve) ...[
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('rejection-reason'),
                controller: _reason,
                enabled: !_saving,
                minLines: 3,
                maxLines: 5,
                maxLength: 500,
                // Clears the error as soon as a reason is typed.
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: const InputDecoration(
                  labelText: 'Reason for rejection',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                  errorMaxLines: 3,
                ),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Enter a reason for the applicant.'
                    : null,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('decision-error'),
                style: const TextStyle(color: Color(0xFFAC3530)),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-decision'),
          onPressed: _saving || _blocking.isNotEmpty ? null : _submit,
          style: widget.approve
              ? null
              : FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFAC3530),
                ),
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.approve ? 'Approve' : 'Reject'),
        ),
      ],
    ),
  );
}

/// Suspends (with a reason) or reactivates an approved vendor. Pops with the
/// confirmation message once saved.
class _SuspensionDialog extends StatefulWidget {
  const _SuspensionDialog({
    required this.suspend,
    required this.application,
    required this.repository,
  });
  final bool suspend;
  final VendorApplication application;
  final VendorApplicationRepository repository;
  @override
  State<_SuspensionDialog> createState() => _SuspensionDialogState();
}

class _SuspensionDialogState extends State<_SuspensionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.setSuspended(
        widget.application.id,
        suspended: widget.suspend,
        reason: _reason.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        widget.suspend
            ? '${widget.application.businessName} was suspended.'
            : '${widget.application.businessName} was reactivated.',
      );
    } on VendorApplicationFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.suspend ? 'Suspend vendor?' : 'Reactivate vendor?'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.application.businessName,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(
              widget.suspend
                  ? 'The vendor will be hidden from students and cannot sign in. They see this reason when they try.'
                  : 'The vendor will be visible to students again and can sign in.',
            ),
            if (widget.suspend) ...[
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('suspension-reason-field'),
                controller: _reason,
                enabled: !_saving,
                minLines: 2,
                maxLines: 4,
                maxLength: 300,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: const InputDecoration(
                  labelText: 'Reason for suspension',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                  errorMaxLines: 3,
                ),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Enter a reason for the vendor.'
                    : null,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('suspension-error'),
                style: const TextStyle(color: _red),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-suspension'),
          onPressed: _saving ? null : _submit,
          style: widget.suspend
              ? FilledButton.styleFrom(backgroundColor: _red)
              : null,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.suspend ? 'Suspend' : 'Reactivate'),
        ),
      ],
    ),
  );
}
