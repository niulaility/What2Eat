import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../shared/widgets/sliding_tab_bar.dart';
import 'vendor_orders_repository.dart';
import 'vendor_ui.dart';

String vendorOrderMoney(num amount) => 'RM ${amount.toStringAsFixed(2)}';

/// How order slips are laid out for printing.
enum VendorSlipLayout {
  /// One small, long receipt per order on 80 mm thermal paper, like the
  /// order tickets food delivery apps print in the kitchen.
  receipt('Receipt', 'receipts'),

  /// One order per A4 sheet, for an ordinary printer.
  onePerPage('Full page', 'a4'),

  /// Several orders per A4 sheet with cut lines, to save paper.
  compact('Compact', 'a4-compact');

  const VendorSlipLayout(this.label, this.fileSuffix);
  final String label, fileSuffix;
}

/// Compact slips longer than this many lines may break across pages;
/// shorter ones always stay whole so each can be cut out.
const _maxUnbrokenSlipLines = 28;

/// Confirmed orders to print, grouped by delivery block so a runner can
/// deliver in order, then by order number.
List<VendorReceivedOrder> vendorSlipOrders(List<VendorReceivedOrder> orders) =>
    orders.where((order) => !order.cancelled).toList()..sort((a, b) {
      final block = a.block.toLowerCase().compareTo(b.block.toLowerCase());
      return block != 0 ? block : a.number.compareTo(b.number);
    });

/// e.g. `what2eat-order-slips-2026-12-21-lunch-receipts.pdf`.
String vendorSlipsFileName(
  VendorOrderMenu menu, {
  bool preview = false,
  VendorSlipLayout layout = VendorSlipLayout.receipt,
}) {
  final date = menu.date.toIso8601String().split('T').first;
  return 'what2eat-${preview ? 'sample-' : ''}order-slips-$date-'
      '${menu.session}-${layout.fileSuffix}.pdf';
}

String _menuLabel(VendorOrderMenu menu) =>
    vendorOrderMenuLabel(menu).replaceAll(' · ', ' / ');

int _itemCount(VendorReceivedOrder order) =>
    order.items.fold<int>(0, (sum, item) => sum + item.quantity);

/// Every confirmed order's slip in one PDF. Cancelled orders are left out.
Future<Uint8List> buildVendorOrderSlips(
  List<VendorReceivedOrder> orders, {
  bool preview = false,
  VendorSlipLayout layout = VendorSlipLayout.receipt,
}) {
  final slips = vendorSlipOrders(orders);
  final pdf = pw.Document(title: 'What2Eat order slips');
  if (slips.isEmpty) {
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (_) => pw.Text('This menu has no confirmed orders.'),
      ),
    );
    return pdf.save();
  }
  switch (layout) {
    case VendorSlipLayout.receipt:
      for (final (index, order) in slips.indexed) {
        pdf.addPage(
          pw.Page(
            // 80 mm wide; the height grows with the order.
            pageFormat: PdfPageFormat.roll80.copyWith(
              marginLeft: 4 * PdfPageFormat.mm,
              marginRight: 4 * PdfPageFormat.mm,
              marginTop: 4 * PdfPageFormat.mm,
              marginBottom: 8 * PdfPageFormat.mm,
            ),
            build: (_) => _receipt(
              order,
              number: index + 1,
              of: slips.length,
              preview: preview,
            ),
          ),
        );
      }
    case VendorSlipLayout.onePerPage:
      for (final (index, order) in slips.indexed) {
        pdf.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(40),
            maxPages: 20,
            header: (_) => _pageHeader(
              slips,
              preview: preview,
              right: 'Order ${index + 1} of ${slips.length}',
            ),
            build: (_) => _slipLines(order, preview: preview, large: true),
          ),
        );
      }
    case VendorSlipLayout.compact:
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          maxPages: 500,
          header: (context) => _pageHeader(
            slips,
            preview: preview,
            right: 'Page ${context.pageNumber} of ${context.pagesCount}',
          ),
          build: (_) => [
            for (final (index, order) in slips.indexed) ...[
              if (index > 0)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 6),
                  child: pw.Divider(
                    thickness: 0.6,
                    color: PdfColors.grey600,
                    borderStyle: pw.BorderStyle.dashed,
                  ),
                ),
              ..._compactSlip(order, preview: preview),
            ],
          ],
        ),
      );
  }
  return pdf.save();
}

pw.Widget _pageHeader(
  List<VendorReceivedOrder> slips, {
  required bool preview,
  required String right,
}) => pw.Container(
  margin: const pw.EdgeInsets.only(bottom: 10),
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.end,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              preview
                  ? 'What2Eat order slips (SAMPLE - not real orders)'
                  : 'What2Eat order slips',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              '${_menuLabel(slips.first.menu)} - ${slips.length} '
              '${slips.length == 1 ? 'order' : 'orders'}',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ),
      ),
      pw.Text(right, style: const pw.TextStyle(fontSize: 9)),
    ],
  ),
);

/// A thermal-printer receipt: what the kitchen and the runner need, largest
/// first, in one narrow column.
pw.Widget _receipt(
  VendorReceivedOrder order, {
  required int number,
  required int of,
  required bool preview,
}) {
  // A new divider each time: PDF widgets cannot be drawn twice.
  pw.Widget dashed() => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 4),
    child: pw.Divider(
      height: 1,
      thickness: 0.8,
      borderStyle: pw.BorderStyle.dashed,
    ),
  );
  const small = pw.TextStyle(fontSize: 8);
  final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold);
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Center(
        child: pw.Text(
          'WHAT2EAT',
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
      ),
      if (preview)
        pw.Center(child: pw.Text('SAMPLE - NOT A REAL ORDER', style: small)),
      pw.Center(child: pw.Text(_menuLabel(order.menu), style: small)),
      dashed(),
      pw.Center(
        child: pw.Text(
          order.number,
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
        ),
      ),
      pw.SizedBox(height: 4),
      // The runner reads this first.
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        color: PdfColors.black,
        child: pw.Center(
          child: pw.Text(
            'DELIVER TO ${order.block.toUpperCase()}',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
          ),
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Text('FOR: ${order.customerName}', style: bold),
      if (order.note?.trim().isNotEmpty == true) ...[
        pw.SizedBox(height: 4),
        pw.Text('NOTE: ${order.note!.trim()}', style: bold),
      ],
      dashed(),
      for (final item in order.items) ...[
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 20,
              child: pw.Text('${item.quantity}x', style: bold),
            ),
            pw.Expanded(child: pw.Text(item.name, style: bold)),
            pw.SizedBox(width: 4),
            pw.Text(item.total.toStringAsFixed(2)),
          ],
        ),
        for (final option in item.options)
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 20),
            child: pw.Text(
              '+ ${option.name}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        pw.SizedBox(height: 3),
      ],
      dashed(),
      pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              '${_itemCount(order)} ${_itemCount(order) == 1 ? 'item' : 'items'}',
            ),
          ),
          pw.Text(
            'TOTAL ${vendorOrderMoney(order.total)}',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
      pw.Text('PAID ONLINE', style: bold),
      dashed(),
      pw.Text('Placed ${vendorDateTime(order.placedAt)}', style: small),
      pw.Text('Slip $number of $of', style: small),
    ],
  );
}

/// Order details for the A4 layouts.
List<pw.Widget> _slipLines(
  VendorReceivedOrder order, {
  required bool preview,
  bool large = false,
}) => [
  pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              order.number,
              style: pw.TextStyle(
                fontSize: large ? 26 : 18,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              _menuLabel(order.menu),
              style: pw.TextStyle(fontSize: large ? 12 : 10),
            ),
            if (preview)
              pw.Text('SAMPLE', style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ),
      // The delivery block is what the runner reads first.
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(width: 1.2),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
        ),
        child: pw.Text(
          'Deliver to ${order.block}',
          style: pw.TextStyle(
            fontSize: large ? 16 : 13,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ),
    ],
  ),
  pw.Padding(
    padding: const pw.EdgeInsets.only(top: 4),
    child: pw.Text(
      'For ${order.customerName}',
      style: pw.TextStyle(
        fontSize: large ? 13 : 11,
        fontWeight: pw.FontWeight.bold,
      ),
    ),
  ),
  if (order.note?.trim().isNotEmpty == true)
    pw.Padding(
      padding: const pw.EdgeInsets.only(top: 4),
      child: pw.Text(
        'Note: ${order.note!.trim()}',
        style: pw.TextStyle(
          fontSize: large ? 12 : 10,
          fontStyle: pw.FontStyle.italic,
        ),
      ),
    ),
  pw.SizedBox(height: large ? 14 : 6),
  for (final item in order.items) ...[
    pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: large ? 34 : 28,
          child: pw.Text(
            '${item.quantity} x',
            style: pw.TextStyle(
              fontSize: large ? 13 : null,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        pw.Expanded(
          child: pw.Text(
            item.name,
            style: pw.TextStyle(
              fontSize: large ? 13 : null,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        pw.Text(vendorOrderMoney(item.total)),
      ],
    ),
    for (final option in item.options)
      pw.Padding(
        padding: pw.EdgeInsets.only(left: large ? 34 : 28),
        child: pw.Text(
          option.name,
          style: pw.TextStyle(fontSize: large ? 11 : 10),
        ),
      ),
    if (large) pw.SizedBox(height: 4),
  ],
  pw.SizedBox(height: 4),
  pw.Divider(thickness: 0.6),
  pw.Row(
    children: [
      pw.Expanded(
        child: pw.Text(
          '${_itemCount(order)} ${_itemCount(order) == 1 ? 'item' : 'items'} '
          '- paid online - placed ${vendorDateTime(order.placedAt)}',
          style: const pw.TextStyle(fontSize: 9),
        ),
      ),
      pw.Text(
        'Total ${vendorOrderMoney(order.total)}',
        style: pw.TextStyle(
          fontSize: large ? 14 : null,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    ],
  ),
];

List<pw.Widget> _compactSlip(
  VendorReceivedOrder order, {
  required bool preview,
}) {
  final lines = _slipLines(order, preview: preview);
  final lineCount =
      order.items.length +
      order.items.fold<int>(0, (sum, item) => sum + item.options.length);
  if (lineCount > _maxUnbrokenSlipLines) return lines;
  return [
    pw.Inseparable(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: lines,
      ),
    ),
  ];
}

/// Previews a menu's order slips in the chosen layout, with print and
/// download.
class VendorOrderSlipsPage extends StatefulWidget {
  const VendorOrderSlipsPage({
    super.key,
    required this.orders,
    required this.menu,
    this.preview = false,
  });

  final List<VendorReceivedOrder> orders;
  final VendorOrderMenu menu;

  /// Sample data: every slip is marked SAMPLE.
  final bool preview;

  @override
  State<VendorOrderSlipsPage> createState() => _VendorOrderSlipsPageState();
}

class _VendorOrderSlipsPageState extends State<VendorOrderSlipsPage> {
  /// The layout last chosen, so a vendor with an A4 printer does not have to
  /// switch every time. Kept while the app is open.
  static VendorSlipLayout _lastLayout = VendorSlipLayout.receipt;

  VendorSlipLayout _layout = _lastLayout;
  bool _saving = false;

  int get _count => vendorSlipOrders(widget.orders).length;

  /// One order's slip is named after the order, e.g.
  /// `what2eat-slip-W2E-000004-receipts.pdf`.
  String get _fileName {
    final slips = vendorSlipOrders(widget.orders);
    if (slips.length == 1) {
      return 'what2eat-${widget.preview ? 'sample-' : ''}slip-'
          '${slips.single.number}-${_layout.fileSuffix}.pdf';
    }
    return vendorSlipsFileName(
      widget.menu,
      preview: widget.preview,
      layout: _layout,
    );
  }

  Future<Uint8List> _build() => buildVendorOrderSlips(
    widget.orders,
    preview: widget.preview,
    layout: _layout,
  );

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final saved = await FilePicker.saveFile(
        fileName: _fileName,
        bytes: await _build(),
      );
      if (mounted && saved != null) _message('PDF saved.');
    } catch (_) {
      if (mounted) _message('Could not save the PDF. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => Theme(
    data: vendorThemeData(context),
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _count == 1
              ? 'Slip ${vendorSlipOrders(widget.orders).single.number}'
              : 'Order slips ($_count)',
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: SlidingSegmentedControl(
              key: const ValueKey('slip-layout'),
              selected: _layout.index,
              onSelected: (index) => setState(() {
                _layout = _lastLayout = VendorSlipLayout.values[index];
              }),
              segments: [
                for (final layout in VendorSlipLayout.values)
                  (
                    label: layout.label,
                    icon: switch (layout) {
                      VendorSlipLayout.receipt => Icons.receipt_long_outlined,
                      VendorSlipLayout.onePerPage => Icons.description_outlined,
                      VendorSlipLayout.compact => Icons.view_agenda_outlined,
                    },
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              switch ((_layout, _count == 1)) {
                (VendorSlipLayout.receipt, true) =>
                  'For an 80 mm receipt printer. Stick the slip on the bag.',
                (VendorSlipLayout.receipt, false) =>
                  'One slip per order for an 80 mm receipt printer. '
                      'Stick each slip on its bag.',
                (VendorSlipLayout.onePerPage, true) =>
                  'On one A4 sheet for a normal printer.',
                (VendorSlipLayout.onePerPage, false) =>
                  'One order per A4 sheet for a normal printer.',
                (VendorSlipLayout.compact, true) =>
                  'A small slip on A4 for a normal printer. Cut along the '
                      'dashed lines.',
                (VendorSlipLayout.compact, false) =>
                  'Several orders per A4 sheet. Cut along the dashed lines.',
              },
              key: const ValueKey('slip-layout-hint'),
              textAlign: TextAlign.center,
              style: vendorText(13, color: VendorColors.muted),
            ),
          ),
          Expanded(
            child: PdfPreview(
              // Rebuild the preview when the layout changes.
              key: ValueKey(_layout),
              build: (_) => _build(),
              pdfFileName: _fileName,
              initialPageFormat: _layout == VendorSlipLayout.receipt
                  ? PdfPageFormat.roll80
                  : PdfPageFormat.a4,
              canChangePageFormat: false,
              canChangeOrientation: false,
              canDebug: false,
              allowSharing: false,
              onError: (_, _) => const Center(
                child: Text(
                  'Preview is unavailable. You can still download the PDF.',
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton.icon(
          key: const ValueKey('download-slips'),
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.download_outlined),
          label: Text(_saving ? 'Saving PDF…' : 'Download PDF'),
        ),
      ),
    ),
  );
}
