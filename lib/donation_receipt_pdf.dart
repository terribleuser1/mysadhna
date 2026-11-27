import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

Future<void> printMySadhnaDonationReceipt({
  required BuildContext context,
  required String donorName,
  required String receiptNumber,
  required num amount,
  required String currency,
  required String purpose,
  required String paymentMethod,
  required DateTime? donationDate,
  required String status,
}) async {
  final document = pw.Document();
  final dateText = donationDate == null
      ? '—'
      : DateFormat('dd MMMM yyyy').format(donationDate);
  final money = '$currency ${amount.toStringAsFixed(2)}';
  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a5,
      margin: const pw.EdgeInsets.all(28),
      build: (pageContext) => pw.Container(
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.brown400, width: 1.2),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        padding: const pw.EdgeInsets.all(22),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(
                'MY SADHNA',
                style: pw.TextStyle(
                  fontSize: 21,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.brown800,
                ),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Center(
              child: pw.Text(
                'Donation Receipt',
                style: const pw.TextStyle(fontSize: 13),
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Divider(color: PdfColors.brown300),
            _receiptLine(
              'Receipt No.',
              receiptNumber.trim().isEmpty ? 'Pending' : receiptNumber,
            ),
            _receiptLine('Date', dateText),
            _receiptLine('Received from', donorName),
            _receiptLine('Amount', money),
            _receiptLine('Purpose', purpose),
            _receiptLine(
              'Payment method',
              paymentMethod.replaceAll('_', ' ').toUpperCase(),
            ),
            _receiptLine('Status', status.toUpperCase()),
            pw.Spacer(),
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: const pw.BoxDecoration(color: PdfColors.brown50),
              child: pw.Text(
                'Thank you for your contribution. Please retain this receipt for your records.',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 9),
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'System generated receipt',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey700,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  try {
    await Printing.layoutPdf(onLayout: (_) async => document.save());
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not open receipt: $error')));
    }
  }
}

pw.Widget _receiptLine(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 8),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: 88,
          child: pw.Text(
            label,
            style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
        ),
        pw.Expanded(
          child: pw.Text(
            value,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ],
    ),
  );
}
