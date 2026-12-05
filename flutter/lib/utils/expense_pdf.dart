import 'package:fieldwork_app/core/config/app_config.dart';
import 'expense_notes.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'helpers.dart';

Future<void> printExpenseReport({
  required List claims,
  required String staffName,
  required String monthLabel,
  Map<String, dynamic>? summary,
}) async {
  final doc = pw.Document();
  final totalAmount = summary != null ? parseDouble(summary['total_amount']) : null;

  // Load fonts for Rupee symbol (₹) and special characters
  final font = await PdfGoogleFonts.robotoRegular();
  final boldFont = await PdfGoogleFonts.robotoBold();

  doc.addPage(
    pw.MultiPage(
      theme: pw.ThemeData.withFont(base: font, bold: boldFont),
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        pw.Header(
          level: 0,
          child: pw.Text(
            'Expense Report — $staffName',
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 18,
            ),
          ),
        ),
        pw.Text('Period: $monthLabel',
            style: const pw.TextStyle(fontSize: 12)),
        pw.SizedBox(height: 8),
        if (totalAmount != null && totalAmount > 0)
          pw.Text('Total: ${formatCurrency(totalAmount)}',
              style: pw.TextStyle(
                  fontSize: 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: ['Date', 'Category', 'Description / claim notes', 'Amount', 'Status'],
          columnWidths: {0: const pw.FlexColumnWidth(1.1), 1: const pw.FlexColumnWidth(1.2), 2: const pw.FlexColumnWidth(3), 3: const pw.FlexColumnWidth(1.2), 4: const pw.FlexColumnWidth(1)},
          cellPadding: const pw.EdgeInsets.all(7),
          data: claims.expand((c) {
            final items = c['items'] as List? ?? [];
            final dateStr = formatDate(c['date'] as String?);
            final status = (c['status'] as String? ?? '').toUpperCase();
            final remarks = c['remarks'] as String? ?? '';

            if (items.isEmpty) {
              return [
                [dateStr, 'No items', remarks, formatCurrency(parseDouble(c['total_amount'])), status]
              ];
            }

            return items.map((i) => [
              dateStr,
              i['category_name'] ?? '',
              expenseNotes(i['description'], remarks),
              formatCurrency(parseDouble(i['calculated_amount'])),
              status,
            ]);
          }).toList(),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold, fontSize: 9),
          headerDecoration:
              const pw.BoxDecoration(color: PdfColors.grey300),
          cellHeight: 20,
        ),
      ],
    ),
  );

  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => doc.save(),
    name: 'Expense_Report_${staffName}_${monthLabel.replaceAll(' ', '_')}.pdf',
  );
}

Future<void> printReimbursementSlip({
  required String staffName,
  required String staffId,
  required String monthLabel,
  required String status,
  required String reviewedBy,
  required List claims,
}) async {
  final doc = pw.Document();
  final font = await PdfGoogleFonts.robotoRegular();
  final boldFont = await PdfGoogleFonts.robotoBold();

  final List<List<String>> tableData = [];
  int sno = 1;
  double totalApproved = 0;

  for (var c in claims) {
    final claimMap = c as Map<String, dynamic>;
    final claimId = '#${claimMap['id'] ?? ''}';
    final dateStr = formatDate(claimMap['date'] as String?);
    final statusStr = (claimMap['status'] as String? ?? '').toUpperCase();
    final remarksStr = claimMap['remarks'] as String? ?? '';
    final items = claimMap['items'] as List? ?? [];

    if (items.isEmpty) {
      final amt = parseDouble(claimMap['total_amount']);
      totalApproved += amt;
      tableData.add([
        '$sno',
        claimId,
        'GENERAL EXPENSE',
        dateStr,
        formatCurrency(amt),
        statusStr,
        remarksStr,
      ]);
      sno++;
    } else {
      for (var item in items) {
        final itemMap = item as Map<String, dynamic>;
        final amt = parseDouble(itemMap['calculated_amount']);
        totalApproved += amt;
        tableData.add([
          '$sno',
          claimId,
          (itemMap['category_name'] as String? ?? 'EXPENSE').toUpperCase(),
          dateStr,
          formatCurrency(amt),
          statusStr,
          expenseNotes(itemMap['description'], remarksStr),
        ]);
        sno++;
      }
    }
  }

  doc.addPage(
    pw.MultiPage(
      theme: pw.ThemeData.withFont(base: font, bold: boldFont),
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (context) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(AppConfig.companyName,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Center(
          child: pw.Text(
            'Reimbursement Slip ($monthLabel)',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13),
          ),
        ),
        pw.SizedBox(height: 12),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          children: [
            pw.TableRow(children: [
              pw.Padding(
                padding: const pw.EdgeInsets.all(6),
                child: pw.Text('Staff ID: $staffId', style: const pw.TextStyle(fontSize: 9)),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.all(6),
                child: pw.Text('Status: $status', style: const pw.TextStyle(fontSize: 9)),
              ),
            ]),
            pw.TableRow(children: [
              pw.Padding(
                padding: const pw.EdgeInsets.all(6),
                child: pw.Text('Staff Name: $staffName', style: const pw.TextStyle(fontSize: 9)),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.all(6),
                child: pw.Text('Reviewed By: $reviewedBy', style: const pw.TextStyle(fontSize: 9)),
              ),
            ]),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.TableHelper.fromTextArray(
          headers: ['No.', 'Claim', 'Type', 'Date', 'Amount', 'Status', 'Description / notes'],
          columnWidths: {0: const pw.FlexColumnWidth(.4), 1: const pw.FlexColumnWidth(.6), 2: const pw.FlexColumnWidth(1), 3: const pw.FlexColumnWidth(1), 4: const pw.FlexColumnWidth(1), 5: const pw.FlexColumnWidth(.8), 6: const pw.FlexColumnWidth(2.5)},
          cellPadding: const pw.EdgeInsets.all(6),
          data: tableData,
          cellStyle: const pw.TextStyle(fontSize: 8),
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          cellHeight: 18,
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total Approved Amount: ${formatCurrency(totalApproved)}',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
          ),
        ),
      ],
    ),
  );

  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => doc.save(),
    name: 'Reimbursement_Slip_${staffName}_${monthLabel.replaceAll(' ', '_')}.pdf',
  );
}

