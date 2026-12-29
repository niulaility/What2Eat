import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../orders/models/cart_models.dart' show formatClock, formatMenuDate;
import '../student/theme/what2eat_theme.dart';

/// Matches `error_report_status` in the database. Reporters see "Sent" for
/// an open report; admins see "Open".
enum ErrorReportStatus {
  open('Sent', 'Open', Color(0xFFFFEDAA), Color(0xFF765D12)),
  inReview('In review', 'In review', Color(0xFFE3ECF7), Color(0xFF2F5B8A)),
  resolved('Resolved', 'Resolved', Color(0xFFE2EEDB), Color(0xFF2F6B35));

  const ErrorReportStatus(
    this.label,
    this.adminLabel,
    this.background,
    this.foreground,
  );
  final String label, adminLabel;
  final Color background, foreground;
}

/// One problem a customer or vendor reported to the admins.
class ErrorReport {
  const ErrorReport({
    required this.id,
    required this.description,
    required this.createdAt,
    this.status = ErrorReportStatus.open,
    this.hasScreenshot = false,
    this.screenshot,
    this.reviewedAt,
    this.resolvedAt,
    this.adminNote,
    this.reporterName = '',
    this.fromVendor = false,
  });

  final String id, description;
  final DateTime createdAt;
  final ErrorReportStatus status;

  /// Sample reports have a screenshot but no image bytes.
  final bool hasScreenshot;
  final Uint8List? screenshot;
  final DateTime? reviewedAt, resolvedAt;
  final String? adminNote;

  /// Shown to admins only.
  final String reporterName;
  final bool fromVendor;

  /// The report after an admin sets its [status] and [adminNote], with the
  /// times filled in like `update_error_report`.
  ErrorReport reviewed(ErrorReportStatus status, String? note, DateTime now) =>
      ErrorReport(
        id: id,
        description: description,
        createdAt: createdAt,
        status: status,
        hasScreenshot: hasScreenshot,
        screenshot: screenshot,
        reviewedAt: status == ErrorReportStatus.open ? null : reviewedAt ?? now,
        resolvedAt: status == ErrorReportStatus.resolved
            ? resolvedAt ?? now
            : null,
        adminNote: note == null || note.trim().isEmpty ? null : note.trim(),
        reporterName: reporterName,
        fromVendor: fromVendor,
      );
}

/// The same limits as `submit_error_report`, `update_error_report` and the
/// screenshot bucket.
const errorReportMinLength = 10, errorReportMaxLength = 2000;
const errorReportNoteMaxLength = 1000;
const errorScreenshotMaxBytes = 5 * 1024 * 1024;

// ponytail: sample data until the pages are connected to error_reports.
List<ErrorReport> sampleErrorReports({required bool vendor}) {
  final now = DateTime.now();
  DateTime ago(int days, int hours) =>
      now.subtract(Duration(days: days, hours: hours, minutes: 12));
  return vendor
      ? [
          ErrorReport(
            id: 'ER-1042',
            reporterName: 'Mama Siti Kitchen',
            fromVendor: vendor,
            description:
                'The Order slips button stays grey after the menu closes, so '
                'I cannot print the slips for tonight\'s dinner orders.',
            createdAt: ago(0, 9),
            hasScreenshot: true,
          ),
          ErrorReport(
            id: 'ER-1031',
            reporterName: 'Warung Pak Abu',
            fromVendor: vendor,
            description:
                'Uploading a food photo fails with "Something went wrong" '
                'when the picture is taken with the camera.',
            createdAt: ago(2, 15),
            status: ErrorReportStatus.inReview,
            reviewedAt: ago(1, 10),
          ),
          ErrorReport(
            id: 'ER-1007',
            reporterName: 'Kopi Corner',
            fromVendor: vendor,
            description:
                'My payout bank details page kept loading and never showed '
                'the saved account.',
            createdAt: ago(6, 11),
            status: ErrorReportStatus.resolved,
            hasScreenshot: true,
            reviewedAt: ago(5, 9),
            resolvedAt: ago(4, 16),
            adminNote:
                'Thanks for reporting this. A slow connection made the page '
                'wait forever. It now shows a Try again button, and your '
                'saved account loads normally.',
          ),
        ]
      : [
          ErrorReport(
            id: 'ER-1045',
            reporterName: 'Ali Bin Ahmad',
            fromVendor: vendor,
            description:
                'I paid for my order but it still says Awaiting payment in '
                'My orders.',
            createdAt: ago(0, 13),
            hasScreenshot: true,
          ),
          ErrorReport(
            id: 'ER-1036',
            reporterName: 'Nur Aisyah',
            fromVendor: vendor,
            description:
                'The vendor list is empty after I change my university, even '
                'though vendors are open today.',
            createdAt: ago(1, 18),
            status: ErrorReportStatus.inReview,
            reviewedAt: ago(0, 9),
          ),
          ErrorReport(
            id: 'ER-1012',
            reporterName: 'Tan Wei Ming',
            fromVendor: vendor,
            description:
                'The app closed by itself when I tapped Checkout with three '
                'items in my cart.',
            createdAt: ago(5, 12),
            status: ErrorReportStatus.resolved,
            reviewedAt: ago(4, 10),
            resolvedAt: ago(3, 17),
            adminNote:
                'We found the problem with carts that have add-ons and fixed '
                'it. Please update the app and try again.',
          ),
        ];
}

/// Every customer's and vendor's reports, newest first, as admins see them.
List<ErrorReport> sampleAdminErrorReports() =>
    [...sampleErrorReports(vendor: false), ...sampleErrorReports(vendor: true)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

String errorReportTime(DateTime value) =>
    '${formatMenuDate(value)}, ${formatClock(value)}';

/// A customer's or vendor's error reports, newest first, with a button to
/// send a new one.
class ErrorReportsPage extends StatefulWidget {
  const ErrorReportsPage({super.key, required this.reports});

  final List<ErrorReport> reports;

  @override
  State<ErrorReportsPage> createState() => _ErrorReportsPageState();
}

class _ErrorReportsPageState extends State<ErrorReportsPage> {
  late final _reports = [...widget.reports];
  ErrorReportStatus? _status;
  int _sent = 0;

  Future<void> _report() async {
    final report = await Navigator.of(context).push<ErrorReport>(
      MaterialPageRoute(
        builder: (_) => ReportProblemPage(id: 'ER-${1046 + _sent++}'),
      ),
    );
    if (report == null || !mounted) return;
    setState(() {
      _reports.insert(0, report);
      _status = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Report sent. We will let you know when the admin team replies.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = _reports
        .where((r) => _status == null || r.status == _status)
        .toList();
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Report a problem',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        key: const ValueKey('error-reports'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: What2EatTheme.softSurfaceAlt,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.support_agent_rounded,
                  size: 32,
                  color: What2EatTheme.forestGreen,
                ),
                const SizedBox(height: 10),
                const Text(
                  'Something not working?',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Tell us what happened. The admin team reviews every '
                  'report and replies here.',
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.4,
                    color: What2EatTheme.mutedText,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const ValueKey('new-error-report'),
                  onPressed: _report,
                  style: FilledButton.styleFrom(
                    backgroundColor: What2EatTheme.goldenYellow,
                    foregroundColor: What2EatTheme.darkGreenText,
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Report a problem'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'My reports',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: What2EatTheme.darkGreenText,
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                for (final status in [null, ...ErrorReportStatus.values])
                  ChoiceChip(
                    key: ValueKey('reports-filter-${status?.name ?? 'all'}'),
                    label: Text(
                      '${status?.label ?? 'All'} '
                      '(${_reports.where((r) => status == null || r.status == status).length})',
                    ),
                    selected: _status == status,
                    selectedColor: What2EatTheme.goldenYellow,
                    onSelected: (_) => setState(() => _status = status),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Column(
                children: [
                  const Icon(
                    Icons.inbox_outlined,
                    size: 44,
                    color: What2EatTheme.mutedText,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _reports.isEmpty
                        ? 'No reports yet. Problems you report appear here.'
                        : 'No ${_status!.label.toLowerCase()} reports.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: What2EatTheme.mutedText,
                    ),
                  ),
                ],
              ),
            ),
          for (final report in shown) _ReportCard(report: report),
        ],
      ),
    );
  }
}

class ErrorReportStatusBadge extends StatelessWidget {
  const ErrorReportStatusBadge(this.status, {super.key, this.admin = false});
  final ErrorReportStatus status;
  final bool admin;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: status.background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      admin ? status.adminLabel : status.label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: status.foreground,
      ),
    ),
  );
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});
  final ErrorReport report;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      key: ValueKey('report-${report.id}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: What2EatTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ErrorReportDetailsPage(report: report),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ErrorReportStatusBadge(report.status),
                        Text(
                          report.id,
                          style: const TextStyle(
                            fontSize: 13,
                            color: What2EatTheme.subtleText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      report.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Sent ${errorReportTime(report.createdAt)}',
                          ),
                          if (report.hasScreenshot)
                            const TextSpan(text: ' · Screenshot'),
                          if (report.adminNote != null)
                            const TextSpan(text: ' · Admin replied'),
                        ],
                      ),
                      style: const TextStyle(
                        fontSize: 13,
                        color: What2EatTheme.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: What2EatTheme.forestGreen),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The form to describe a problem, with an optional screenshot.
class ReportProblemPage extends StatefulWidget {
  const ReportProblemPage({super.key, required this.id, this.picker});

  final String id;

  /// Replaced in tests.
  final Future<XFile?> Function()? picker;

  @override
  State<ReportProblemPage> createState() => _ReportProblemPageState();
}

class _ReportProblemPageState extends State<ReportProblemPage> {
  final _description = TextEditingController();
  Uint8List? _screenshot;

  @override
  void initState() {
    super.initState();
    _description.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  int get _length => _description.text.trim().length;

  Future<void> _pickScreenshot() async {
    final file =
        await (widget.picker?.call() ??
            ImagePicker().pickImage(source: ImageSource.gallery));
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.length > errorScreenshotMaxBytes) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('That screenshot is over 5 MB. Choose a smaller one.'),
        ),
      );
      return;
    }
    setState(() => _screenshot = bytes);
  }

  void _send() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(
      ErrorReport(
        id: widget.id,
        description: _description.text.trim(),
        createdAt: DateTime.now(),
        hasScreenshot: _screenshot != null,
        screenshot: _screenshot,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tooShort = _length < errorReportMinLength;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'New report',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const Text(
            'What happened?',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: What2EatTheme.darkGreenText,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Say what you were doing, what you expected and what happened '
            'instead.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('report-description'),
            controller: _description,
            minLines: 5,
            maxLines: 10,
            maxLength: errorReportMaxLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'e.g. The app froze after I tapped Pay on checkout.',
              filled: true,
              fillColor: Colors.white,
              helperText: tooShort
                  ? 'At least $errorReportMinLength characters '
                        '(${errorReportMinLength - _length} more)'
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Screenshot (optional)',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: What2EatTheme.darkGreenText,
            ),
          ),
          const SizedBox(height: 8),
          if (_screenshot case final bytes?)
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.memory(
                    bytes,
                    height: 220,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton.filled(
                    key: const ValueKey('remove-screenshot'),
                    tooltip: 'Remove screenshot',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                    ),
                    onPressed: () => setState(() => _screenshot = null),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ),
              ],
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('add-screenshot'),
              onPressed: _pickScreenshot,
              style: OutlinedButton.styleFrom(
                foregroundColor: What2EatTheme.forestGreen,
                backgroundColor: Colors.white,
                minimumSize: const Size.fromHeight(96),
                side: const BorderSide(color: What2EatTheme.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Add a screenshot (up to 5 MB)'),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(
          key: const ValueKey('send-error-report'),
          onPressed: tooShort ? null : _send,
          style: FilledButton.styleFrom(
            backgroundColor: What2EatTheme.forestGreen,
            minimumSize: const Size.fromHeight(52),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('Send report'),
        ),
      ),
    );
  }
}

/// One report: its progress, what was reported and the admin's reply.
class ErrorReportDetailsPage extends StatelessWidget {
  const ErrorReportDetailsPage({super.key, required this.report});
  final ErrorReport report;

  @override
  Widget build(BuildContext context) {
    final steps = [
      (label: 'Sent', at: report.createdAt as DateTime?),
      (label: 'In review', at: report.reviewedAt),
      (label: 'Resolved', at: report.resolvedAt),
    ];
    final reached = report.status.index;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: Text(
          'Report ${report.id}',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ErrorReportSection(
            title: 'Progress',
            child: Column(
              children: [
                for (final (i, step) in steps.indexed)
                  Row(
                    key: ValueKey('report-step-$i'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        children: [
                          Icon(
                            i <= reached
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 24,
                            color: i <= reached
                                ? What2EatTheme.forestGreen
                                : What2EatTheme.hintText,
                          ),
                          if (i < steps.length - 1)
                            Container(
                              width: 2,
                              height: 28,
                              color: i < reached
                                  ? What2EatTheme.forestGreen
                                  : What2EatTheme.border,
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              step.label,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: i <= reached
                                    ? What2EatTheme.darkGreenText
                                    : What2EatTheme.hintText,
                              ),
                            ),
                            if (i <= reached && step.at != null)
                              Text(
                                errorReportTime(step.at!),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: What2EatTheme.mutedText,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          ErrorReportSection(
            title: 'What you reported',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  report.description,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
                if (report.hasScreenshot) ...[
                  const SizedBox(height: 12),
                  ErrorReportScreenshot(report),
                ],
              ],
            ),
          ),
          ErrorReportSection(
            title: 'Reply from admin',
            child: Text(
              report.adminNote ??
                  (report.status == ErrorReportStatus.resolved
                      ? 'This report was resolved.'
                      : 'No reply yet. You will get a notification when the '
                            'admin team replies.'),
              key: const ValueKey('report-admin-reply'),
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: report.adminNote == null
                    ? What2EatTheme.mutedText
                    : What2EatTheme.darkGreenText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ErrorReportSection extends StatelessWidget {
  const ErrorReportSection({
    super.key,
    required this.title,
    required this.child,
  });
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: What2EatTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: What2EatTheme.subtleText,
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

/// The report's screenshot, or a placeholder for sample reports.
class ErrorReportScreenshot extends StatelessWidget {
  const ErrorReportScreenshot(this.report, {super.key});
  final ErrorReport report;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: report.screenshot == null
        ? Container(
            key: const ValueKey('report-screenshot'),
            constraints: const BoxConstraints(minHeight: 160),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: What2EatTheme.softSurface,
            alignment: Alignment.center,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.image_outlined,
                  size: 36,
                  color: What2EatTheme.mutedText,
                ),
                SizedBox(height: 6),
                Text(
                  'Screenshot attached',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: What2EatTheme.mutedText),
                ),
              ],
            ),
          )
        : Image.memory(
            report.screenshot!,
            key: const ValueKey('report-screenshot'),
            height: 220,
            width: double.infinity,
            fit: BoxFit.cover,
          ),
  );
}
