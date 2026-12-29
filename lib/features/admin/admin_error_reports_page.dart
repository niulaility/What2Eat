import 'package:flutter/material.dart';

import '../error_reports/error_report_pages.dart';
import '../student/theme/what2eat_theme.dart';

/// Every error report from customers and vendors, newest first. Admins
/// filter, search and open a report to handle it.
class AdminErrorReportsPage extends StatefulWidget {
  const AdminErrorReportsPage({
    super.key,
    required this.reports,
    this.onChanged,
  });

  final List<ErrorReport> reports;

  /// Called with the whole list after a report is updated.
  final ValueChanged<List<ErrorReport>>? onChanged;

  @override
  State<AdminErrorReportsPage> createState() => _AdminErrorReportsPageState();
}

class _AdminErrorReportsPageState extends State<AdminErrorReportsPage> {
  late final _reports = [...widget.reports];
  ErrorReportStatus? _status = ErrorReportStatus.open;

  /// 0 everyone, 1 customers, 2 vendors.
  int _from = 0;
  String _query = '';

  bool _matches(ErrorReport r) {
    if (_from == 1 && r.fromVendor || _from == 2 && !r.fromVendor) {
      return false;
    }
    final q = _query.trim().toLowerCase();
    return q.isEmpty ||
        r.id.toLowerCase().contains(q) ||
        r.reporterName.toLowerCase().contains(q) ||
        r.description.toLowerCase().contains(q);
  }

  Future<void> _open(ErrorReport report) async {
    final updated = await Navigator.of(context).push<ErrorReport>(
      MaterialPageRoute(builder: (_) => AdminErrorReportPage(report: report)),
    );
    if (updated == null || !mounted) return;
    setState(() => _reports[_reports.indexOf(report)] = updated);
    widget.onChanged?.call(List.unmodifiable(_reports));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${updated.id} is now ${updated.status.adminLabel.toLowerCase()}.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matching = _reports.where(_matches).toList();
    final shown = matching
        .where((r) => _status == null || r.status == _status)
        .toList();
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Error reports',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        key: const ValueKey('admin-error-reports'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TextField(
            key: const ValueKey('admin-reports-search'),
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search reports',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            key: const ValueKey('admin-reports-from'),
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (index, label) in const [
                (0, 'Everyone'),
                (1, 'Customers'),
                (2, 'Vendors'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _from == index,
                  showCheckmark: false,
                  selectedColor: What2EatTheme.goldenYellow,
                  onSelected: (_) => setState(() => _from = index),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final status in [...ErrorReportStatus.values, null])
                ChoiceChip(
                  key: ValueKey(
                    'admin-reports-filter-${status?.name ?? 'all'}',
                  ),
                  label: Text(
                    '${status?.adminLabel ?? 'All'} '
                    '(${matching.where((r) => status == null || r.status == status).length})',
                  ),
                  selected: _status == status,
                  selectedColor: What2EatTheme.goldenYellow,
                  onSelected: (_) => setState(() => _status = status),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Column(
                children: [
                  const Icon(
                    Icons.task_alt_rounded,
                    size: 44,
                    color: What2EatTheme.mutedText,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _status == ErrorReportStatus.open && _query.trim().isEmpty
                        ? 'No open reports. You are all caught up.'
                        : 'No reports match.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: What2EatTheme.mutedText,
                    ),
                  ),
                ],
              ),
            ),
          for (final report in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                key: ValueKey('admin-report-${report.id}'),
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: What2EatTheme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _open(report),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ErrorReportStatusBadge(
                                    report.status,
                                    admin: true,
                                  ),
                                  _RoleChip(vendor: report.fromVendor),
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
                              Text(
                                '${report.reporterName} · '
                                '${errorReportTime(report.createdAt)}'
                                '${report.hasScreenshot ? ' · Screenshot' : ''}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: What2EatTheme.mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.chevron_right,
                          color: What2EatTheme.forestGreen,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.vendor});
  final bool vendor;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      border: Border.all(color: What2EatTheme.border),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(
          vendor ? Icons.storefront_outlined : Icons.person_outline,
          size: 14,
          color: What2EatTheme.mutedText,
        ),
        Text(
          vendor ? 'Vendor' : 'Customer',
          style: const TextStyle(
            fontSize: 12.5,
            color: What2EatTheme.mutedText,
          ),
        ),
      ],
    ),
  );
}

/// One report for an admin: who sent it, what they reported, and the status
/// and reply the admin saves.
class AdminErrorReportPage extends StatefulWidget {
  const AdminErrorReportPage({super.key, required this.report});
  final ErrorReport report;

  @override
  State<AdminErrorReportPage> createState() => _AdminErrorReportPageState();
}

class _AdminErrorReportPageState extends State<AdminErrorReportPage> {
  late var _status = widget.report.status;
  late final _note = TextEditingController(text: widget.report.adminNote);

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  bool get _changed =>
      _status != widget.report.status ||
      _note.text.trim() != (widget.report.adminNote ?? '');

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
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
            title: 'From',
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: What2EatTheme.softSurfaceAlt,
                  foregroundColor: What2EatTheme.forestGreen,
                  child: Icon(
                    report.fromVendor
                        ? Icons.storefront_outlined
                        : Icons.person_outline,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        report.reporterName,
                        key: const ValueKey('admin-report-reporter'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: What2EatTheme.darkGreenText,
                        ),
                      ),
                      Text(
                        '${report.fromVendor ? 'Vendor' : 'Customer'} · sent '
                        '${errorReportTime(report.createdAt)}',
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
          ),
          ErrorReportSection(
            title: 'Problem',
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
            title: 'Status',
            child: Wrap(
              key: const ValueKey('admin-report-status'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (status, icon) in const [
                  (ErrorReportStatus.open, Icons.mark_email_unread_outlined),
                  (ErrorReportStatus.inReview, Icons.manage_search_rounded),
                  (ErrorReportStatus.resolved, Icons.task_alt_rounded),
                ])
                  ChoiceChip(
                    avatar: Icon(icon, size: 18, color: status.foreground),
                    label: Text(status.adminLabel),
                    selected: _status == status,
                    showCheckmark: false,
                    selectedColor: status.background,
                    onSelected: (_) => setState(() => _status = status),
                  ),
              ],
            ),
          ),
          ErrorReportSection(
            title: 'Reply to ${report.fromVendor ? 'vendor' : 'customer'}',
            child: TextField(
              key: const ValueKey('admin-report-note'),
              controller: _note,
              minLines: 3,
              maxLines: 8,
              maxLength: errorReportNoteMaxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'What you found or did. The reporter sees this.',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(
          key: const ValueKey('admin-report-save'),
          onPressed: _changed
              ? () => Navigator.of(context)
                    .pop(report.reviewed(_status, _note.text, DateTime.now()))
              : null,
          style: FilledButton.styleFrom(
            backgroundColor: What2EatTheme.forestGreen,
            minimumSize: const Size.fromHeight(52),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('Save'),
        ),
      ),
    );
  }
}
