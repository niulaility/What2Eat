import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'vendor_orders_repository.dart';
import 'vendor_ui.dart';

String vendorOrderMoney(num amount) => 'RM ${amount.toStringAsFixed(2)}';

Future<Uint8List> buildVendorOrderSlips(
  List<VendorReceivedOrder> orders, {
  bool preview = false,
}) {
  final pdf = pw.Document(title: 'What2Eat order slips');
  for (final order in orders.where((order) => !order.cancelled)) {
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        maxPages: 100,
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (preview) pw.Text('Sample order slip'),
            pw.Text(
              order.number,
              style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(vendorOrderMenuLabel(order.menu).replaceAll(' · ', ' / ')),
            pw.Divider(),
          ],
        ),
        build: (_) => [
          pw.Text('Delivery block: ${order.block}'),
          if (order.note?.trim().isNotEmpty == true)
            pw.Text('Delivery note: ${order.note}'),
          pw.SizedBox(height: 16),
          for (final item in order.items) ...[
            pw.Text(
              '${item.quantity} x ${item.name}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            for (final option in item.options)
              pw.Text('    ${option.group}: ${option.name}'),
            pw.SizedBox(height: 8),
          ],
          pw.Divider(),
          pw.Text('Total: ${vendorOrderMoney(order.total)}'),
        ],
      ),
    );
  }
  return pdf.save();
}

class VendorOrderSlipsPage extends StatefulWidget {
  const VendorOrderSlipsPage({
    super.key,
    required this.bytes,
    required this.fileName,
  });

  final Uint8List bytes;
  final String fileName;

  @override
  State<VendorOrderSlipsPage> createState() => _VendorOrderSlipsPageState();
}

class _VendorOrderSlipsPageState extends State<VendorOrderSlipsPage> {
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final saved = await FilePicker.saveFile(
        fileName: widget.fileName,
        bytes: widget.bytes,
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
      appBar: AppBar(title: const Text('Order slips')),
      body: PdfPreview(
        build: (_) => widget.bytes,
        pdfFileName: widget.fileName,
        initialPageFormat: PdfPageFormat.a4,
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
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.download_outlined),
          label: Text(_saving ? 'Saving PDF…' : 'Download PDF'),
        ),
      ),
    ),
  );
}
