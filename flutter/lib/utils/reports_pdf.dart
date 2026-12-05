import 'package:fieldwork_app/core/config/app_config.dart';
import 'expense_notes.dart';
import 'visit_report_location.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

Future<Map<String, pw.Font>> _loadReportFonts() async {
  try {
    final font = await PdfGoogleFonts.robotoRegular();
    final boldFont = await PdfGoogleFonts.robotoBold();
    return {'font': font, 'boldFont': boldFont};
  } catch (_) {
    return {
      'font': pw.Font.helvetica(),
      'boldFont': pw.Font.helveticaBold(),
    };
  }
}

Future<Uint8List> buildPrescribingReport({
  required List<Map<String, dynamic>> rows,
  required String doctorLabel,
  required String productLabel,
  pw.Font? font,
  pw.Font? boldFont,
}) async {
  final fonts = font == null ? await _loadReportFonts() : null;
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    maxPages: 1000,
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(24),
    theme: pw.ThemeData.withFont(base: font ?? fonts!['font']!,
        bold: boldFont ?? fonts?['boldFont'] ?? font!),
    footer: (context) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text('${AppConfig.appName} - Prescribing report', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      pw.Text('Page ${context.pageNumber} of ${context.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
    ]),
    build: (_) => [
      pw.Text('${AppConfig.appName} - Doctor prescribing report',
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 8),
      pw.Text('Doctor: $doctorLabel'),
      pw.Text('Product: $productLabel'),
      pw.Text('Records: ${rows.length} | Generated: ${_formatPdfDate(DateTime.now().toIso8601String())}'),
      pw.SizedBox(height: 12),
      if (rows.isEmpty) pw.Text('No prescribing records match these filters.')
      else pw.TableHelper.fromTextArray(
        headers: ['#', 'Doctor', 'Hospital / Clinic', 'Product', 'Reported on', 'Status', 'Recorded by'],
        headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.blue900),
        cellStyle: const pw.TextStyle(fontSize: 8),
        cellAlignment: pw.Alignment.centerLeft,
        cellPadding: const pw.EdgeInsets.all(6),
        columnWidths: {0: const pw.FixedColumnWidth(26), 4: const pw.FixedColumnWidth(70), 5: const pw.FixedColumnWidth(60)},
        data: rows.asMap().entries.map((e) => [
          '${e.key + 1}', e.value['doctor_name'] ?? '', e.value['hospital_name'] ?? '',
          e.value['product_name'] ?? '', _formatPdfDate(e.value['reported_on']),
          e.value['is_active'] == true ? 'Current' : 'Stopped', e.value['staff_name'] ?? '',
        ]).toList(),
      ),
    ],
  ));
  return pdf.save();
}

Future<void> printPrescribingReport({required List<Map<String, dynamic>> rows,
    required String doctorLabel, required String productLabel}) async {
  final bytes = await buildPrescribingReport(rows: rows, doctorLabel: doctorLabel, productLabel: productLabel);
  final filename = 'Doctor_Prescribing_${DateTime.now().toIso8601String().substring(0, 10)}.pdf';
  try {
    await Printing.layoutPdf(onLayout: (_) async => bytes, name: filename);
  } catch (_) {
    await Printing.sharePdf(bytes: bytes, filename: filename);
  }
}

String _formatPdfDate(dynamic input) {
  if (input == null) return '-';
  final str = input.toString().trim();
  if (str.isEmpty || str == '-') return '-';

  if (RegExp(r'^\d{1,2}\s+[A-Za-z]{3}\s+\d{4}$').hasMatch(str)) {
    return str;
  }

  DateTime? dt = DateTime.tryParse(str);
  if (dt == null && str.length >= 10) {
    dt = DateTime.tryParse(str.substring(0, 10));
  }
  if (dt != null) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = dt.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = months[local.month - 1];
    return '$day $month ${local.year}';
  }
  return str;
}

// ─── Shared Formal Report Components ──────────────────────────────────────────

pw.Widget _reportHeader(String title, String staffLabel, String periodLabel) {
  final now = DateTime.now();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final genDate = '${now.day.toString().padLeft(2, '0')} ${months[now.month - 1]} ${now.year}';

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      // Top Branding Header
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                children: [
                  pw.Container(
                    width: 10,
                    height: 14,
                    decoration: const pw.BoxDecoration(color: PdfColors.blue900),
                  ),
                  pw.SizedBox(width: 6),
                  pw.Text(
                    AppConfig.companyName,
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue900,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'Official Corporate & Field Operations Management System',
                style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: pw.BoxDecoration(
                  color: PdfColors.blue900,
                  borderRadius: pw.BorderRadius.circular(3),
                ),
                child: pw.Text(
                  'CONFIDENTIAL REPORT',
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                'Generated: $genDate',
                style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
              ),
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 8),
      pw.Container(height: 1.5, color: PdfColors.blue900),
      pw.SizedBox(height: 10),

      // Formal Document Title & Metadata Block
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: pw.BoxDecoration(
          color: PdfColors.blue50,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: PdfColors.blue200, width: 0.8),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  _safe(title).toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Row(children: [
                  pw.Text('Staff: ', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
                  pw.Text(_safe(staffLabel), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
                ]),
              ],
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Row(children: [
                  pw.Text('Report Period / Filter: ', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
                  pw.Text(_safe(periodLabel), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
                ]),
              ],
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 12),
    ],
  );
}

pw.Widget _buildPageFooter(pw.Context context) {
  return pw.Container(
    margin: const pw.EdgeInsets.only(top: 10),
    padding: const pw.EdgeInsets.only(top: 6),
    decoration: const pw.BoxDecoration(
      border: pw.Border(top: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
    ),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          '${AppConfig.appName} Operations Management Portal • Internal Confidential Document',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
        pw.Text(
          'Page ${context.pageNumber} of ${context.pagesCount}',
          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700),
        ),
      ],
    ),
  );
}

pw.Widget _summaryBox(String label, String value, PdfColor color) =>
    pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: pw.BoxDecoration(
          color: PdfColors.grey50,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: color, width: 0.8)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(_safe(value),
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: color)),
          pw.SizedBox(height: 2),
          pw.Text(_safe(label).toUpperCase(), style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
        ],
      ),
    );

pw.Widget _statusPill(String statusText) {
  final st = statusText.toUpperCase().trim();
  PdfColor bg = PdfColors.blue100;
  PdfColor textColor = PdfColors.blue900;

  if (st.contains('GIVEN') || st.contains('FULFILLED') || st.contains('APPROVED')) {
    bg = PdfColors.green100;
    textColor = PdfColors.green900;
  } else if (st.contains('PENDING')) {
    bg = PdfColors.amber100;
    textColor = PdfColors.amber900;
  } else if (st.contains('REJECTED')) {
    bg = PdfColors.red100;
    textColor = PdfColors.red900;
  }

  return pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: pw.BoxDecoration(
      color: bg,
      borderRadius: pw.BorderRadius.circular(3),
    ),
    child: pw.Text(
      st,
      style: pw.TextStyle(
        fontSize: 7,
        fontWeight: pw.FontWeight.bold,
        color: textColor,
      ),
      textAlign: pw.TextAlign.center,
    ),
  );
}

pw.Widget _buildTable({
  required List<String> headers,
  required List<double> widths,
  required PdfColor color,
  required List<List<dynamic>> rows,
}) {
  final colWidths = {for (var i = 0; i < widths.length; i++) i: pw.FixedColumnWidth(widths[i])};
  return pw.Table(
    columnWidths: colWidths,
    border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: color),
        children: headers.map<pw.Widget>((h) => _headerCell(h)).toList(),
      ),
      ...rows.asMap().entries.map((entry) {
        final bg = entry.key.isEven ? PdfColors.white : PdfColors.grey50;
        return pw.TableRow(
          decoration: pw.BoxDecoration(color: bg),
          children: entry.value.asMap().entries.map<pw.Widget>((cellEntry) {
            final colIdx = cellEntry.key;
            final headerText = headers[colIdx];
            final val = cellEntry.value;

            if (headerText.toUpperCase() == 'STATUS' && val is String) {
              return pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: pw.Center(child: _statusPill(val)),
              );
            }

            final cellText = val.toString();
            final isCenter = colIdx == 0 || headerText.contains('Date');
            final isRight = headerText.contains('Qty') || headerText.contains('Amount');
            return _cell(
              cellText,
              align: isRight ? pw.TextAlign.right : (isCenter ? pw.TextAlign.center : pw.TextAlign.left),
            );
          }).toList(),
        );
      }),
    ],
  );
}

pw.Widget _headerCell(String text) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 7),
    child: pw.Text(
      _safe(text).toUpperCase(),
      style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
      textAlign: pw.TextAlign.center,
    ));

pw.Widget _cell(String text, {pw.TextAlign align = pw.TextAlign.left}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    child: pw.Text(_safe(text), style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey900), textAlign: align));

pw.Widget _emptyText() => pw.Container(
      padding: const pw.EdgeInsets.all(20),
      alignment: pw.Alignment.center,
      child: pw.Text('No data found for the selected filters.',
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.grey600)),
    );

String _safe(String? input) {
  if (input == null) return '';
  return input;
}

// ─── 1. Doctor Visits Report ──────────────────────────────────────────────────

Future<Uint8List> buildDoctorVisitsReport({
  required String staffLabel,
  required String periodLabel,
  required int totalVisits,
  required List<dynamic> rows,
}) async {
  final locations = <String>[];
  for (final row in rows) {
    locations.add(await visitReportLocation(row as Map, resolveAddress: false));
  }
  // Local assets avoid a fresh network dependency when exporting a report.
  final regularData = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
  final mediumData = await rootBundle.load('assets/fonts/Roboto-Medium.ttf');
  final font = pw.Font.ttf(regularData);
  final boldFont = pw.Font.ttf(mediumData);
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    maxPages: rows.length + 2,
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => pw.Column(children: [
      _buildPageFooter(context),
      pw.UrlLink(destination: 'https://www.openstreetmap.org/copyright',
        child: pw.Text('Place-name data includes OpenStreetMap contributors (ODbL).',
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600))),
    ]),
    build: (_) => [
      _reportHeader('Doctor Visit Audit Report', staffLabel, periodLabel),
      pw.Row(children: [
        _summaryBox('Total Visits Logged', '$totalVisits Visits', PdfColors.blue900),
      ]),
      pw.SizedBox(height: 12),
      if (rows.isEmpty)
        _emptyText()
      else
        for (var offset = 0; offset < rows.length; offset += 60)
        _buildTable(
          headers: ['#', 'Date / Time', 'Doctor Name', 'Hospital / Clinic', 'Staff Name', 'Visit location', 'Samples Details'],
          widths:  [25, 85, 110, 110, 85, 110, 130],
          color:    PdfColors.blue900,
          rows: rows.asMap().entries.skip(offset).take(60).map((e) {
            final r = e.value as Map<String, dynamic>;
            final rawDate = r['visit_time'] ?? r['created_at'] ?? r['date'];
            return [
              '${e.key + 1}',
              _formatPdfDate(rawDate),
              'Dr. ${r['doctor_name'] ?? ''}',
              r['hospital_name'] ?? '-',
              r['staff_name'] ?? '-',
              locations[e.key],
              r['sample_details'] ?? 'None',
            ];
          }).toList(),
        ),
    ],
  ));
  return pdf.save();
}

Future<void> printDoctorVisitsReport({
  required String staffLabel,
  required String periodLabel,
  required int totalVisits,
  required List<dynamic> rows,
}) async {
  final pdfBytes = await buildDoctorVisitsReport(staffLabel: staffLabel,
      periodLabel: periodLabel, totalVisits: totalVisits, rows: rows);
  final filename = 'Doctor_Visits_${staffLabel.replaceAll(' ', '_')}_${periodLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}

// ─── 2. Doctor List Report ────────────────────────────────────────────────────

Future<void> printDoctorListReport({
  required String staffLabel,
  required List<dynamic> rows,
}) async {
  final fonts = await _loadReportFonts();
  final font = fonts['font']!;
  final boldFont = fonts['boldFont']!;
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => _buildPageFooter(context),
    build: (_) => [
      _reportHeader('Doctor Master Directory Report', staffLabel, 'All Time'),
      _summaryBox('Total Registered Doctors', '${rows.length} Doctors', PdfColors.purple900),
      pw.SizedBox(height: 12),
      if (rows.isEmpty)
        _emptyText()
      else
        _buildTable(
          headers: ['#', 'Doctor Name', 'Hospital / Clinic', 'Specialization', 'Added By Staff'],
          widths:  [25, 130, 130, 110, 110],
          color:    PdfColors.purple900,
          rows: rows.asMap().entries.map((e) {
            final r = e.value as Map<String, dynamic>;
            return [
              '${e.key + 1}',
              'Dr. ${r['name'] ?? ''}',
              r['hospital_name'] ?? '-',
              r['specialization'] ?? '-',
              r['staff_name'] ?? '-',
            ];
          }).toList(),
        ),
    ],
  ));
  final pdfBytes = await pdf.save();
  final filename = 'Doctor_List_${staffLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}

// ─── 3. Expense Report ────────────────────────────────────────────────────────

Future<void> printExpenseReport({
  required String staffLabel,
  required String periodLabel,
  required int totalClaims,
  required double totalAmount,
  required List<dynamic> rows,
}) async {
  final fonts = await _loadReportFonts();
  final font = fonts['font']!;
  final boldFont = fonts['boldFont']!;
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => _buildPageFooter(context),
    build: (_) => [
      _reportHeader('Expense Claims Audit Report', staffLabel, periodLabel),
      pw.Row(children: [
        _summaryBox('Total Claims', '$totalClaims Claims', PdfColors.orange900),
        pw.SizedBox(width: 12),
        _summaryBox('Total Claim Amount', 'Rs. ${totalAmount.toStringAsFixed(2)}', PdfColors.orange900),
      ]),
      pw.SizedBox(height: 12),
      if (rows.isEmpty)
        _emptyText()
      else
        _buildTable(
          headers: ['#', 'Date', 'Staff', 'Expense / notes', 'Amount', 'Status', 'Reviewed by'],
          widths:  [20, 55, 65, 175, 60, 50, 65],
          color:    PdfColors.orange900,
          rows: rows.asMap().entries.map((e) {
            final r = e.value as Map<String, dynamic>;
            final rawDate = r['date'] ?? r['created_at'];
            final amt = (r['calculated_amount'] ?? r['amount'] ?? 0);
            return [
              '${e.key + 1}',
              _formatPdfDate(rawDate),
              r['staff_name'] ?? '-',
              [r['category_name'] ?? r['category'] ?? '-', expenseNotes(r['description'], r['remarks'])].where((v) => v.toString().isNotEmpty).join('\n'),
              'Rs. ${amt.toString()}',
              (r['status'] as String? ?? 'Pending'),
              r['approved_by_name'] ?? '-',
            ];
          }).toList(),
        ),
    ],
  ));
  final pdfBytes = await pdf.save();
  final filename = 'Expense_Report_${staffLabel.replaceAll(' ', '_')}_${periodLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}

// ─── 4. Salary Report ─────────────────────────────────────────────────────────

Future<void> printSalaryReport({
  required String staffLabel,
  required String periodLabel,
  required double totalNetSalary,
  required List<dynamic> rows,
}) async {
  final fonts = await _loadReportFonts();
  final font = fonts['font']!;
  final boldFont = fonts['boldFont']!;
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => _buildPageFooter(context),
    build: (_) => [
      _reportHeader('Staff Payroll & Salary Summary Report', staffLabel, periodLabel),
      _summaryBox('Total Net Disbursed Salary', 'Rs. ${totalNetSalary.toStringAsFixed(2)}', PdfColors.green900),
      pw.SizedBox(height: 14),
      if (rows.isEmpty)
        _emptyText()
      else
        ...rows.map((e) => _buildSalaryCard(e as Map<String, dynamic>)),
    ],
  ));
  final pdfBytes = await pdf.save();
  final filename = 'Salary_Report_${staffLabel.replaceAll(' ', '_')}_${periodLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}

pw.Widget _buildSalaryCard(Map<String, dynamic> r) {
  final status = r['status']?.toString().toUpperCase() ?? 'DRAFT';
  final isFinalized = status == 'FINALIZED';

  final staffName = r['staff_name'] ?? '';
  final month = r['month'] as int? ?? 0;
  final year = r['year'] as int? ?? 0;
  const months = ['', 'January','February','March','April','May','June','July','August','September','October','November','December'];
  final period = (month > 0 && month <= 12) ? '${months[month]} $year' : '$year';

  final baseSalary = (r['base_salary'] as num?)?.toStringAsFixed(2) ?? '0.00';
  final calculatedSalary = (r['calculated_salary'] as num?)?.toStringAsFixed(2) ?? '0.00';
  final deductions = (r['deductions'] as num?)?.toStringAsFixed(2) ?? '0.00';
  final netSalary = (r['net_salary'] as num?)?.toStringAsFixed(2) ?? '0.00';
  final presentDays = r['present_days'] ?? 0;
  final workingDays = r['working_days'] ?? 0;
  final totalHours = r['total_hours'] ?? 0;

  return pw.Container(
    margin: const pw.EdgeInsets.only(bottom: 12),
    padding: const pw.EdgeInsets.all(14),
    decoration: pw.BoxDecoration(
      color: PdfColors.white,
      borderRadius: pw.BorderRadius.circular(6),
      border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        // Header
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(_safe(staffName as String?), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColors.grey900)),
                pw.SizedBox(height: 2),
                pw.Text(_safe(period), style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
              ]
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: pw.BoxDecoration(
                color: isFinalized ? PdfColors.green100 : PdfColors.orange100,
                borderRadius: pw.BorderRadius.circular(3),
                border: pw.Border.all(color: isFinalized ? PdfColors.green700 : PdfColors.orange700, width: 0.5),
              ),
              child: pw.Text(status, style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: isFinalized ? PdfColors.green900 : PdfColors.orange900)),
            ),
          ]
        ),
        pw.SizedBox(height: 8),
        pw.Divider(color: PdfColors.grey300, thickness: 0.5),
        pw.SizedBox(height: 8),

        // Detail rows
        _detailPdfRow('Base Salary', 'Rs. $baseSalary'),
        _detailPdfRow('Working Days (Attendance)', '$presentDays / $workingDays days'),
        _detailPdfRow('Total Logged Hours', '$totalHours hrs'),
        _detailPdfRow('Calculated Salary', 'Rs. $calculatedSalary'),
        _detailPdfRow('Deductions', '- Rs. $deductions'),

        pw.SizedBox(height: 6),
        pw.Divider(color: PdfColors.grey300, thickness: 0.5),
        pw.SizedBox(height: 6),

        // Net Salary
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('Net Payable Salary', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.grey900)),
            pw.Text('Rs. $netSalary', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: PdfColors.green900)),
          ]
        )
      ]
    )
  );
}

pw.Widget _detailPdfRow(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 5),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(label, style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
        pw.Text(_safe(value), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.grey900)),
      ]
    )
  );
}

// ─── 5. Samples Given & Requisition Report ───────────────────────────────────

Future<void> printSamplesGivenReport({
  required String staffLabel,
  required String periodLabel,
  required int totalQuantity,
  required List<dynamic> rows,
}) async {
  final fonts = await _loadReportFonts();
  final font = fonts['font']!;
  final boldFont = fonts['boldFont']!;
  final pdf = pw.Document();

  pdf.addPage(pw.MultiPage(
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => _buildPageFooter(context),
    build: (_) => [
      _reportHeader('Sample Distribution & Requisition Report', staffLabel, periodLabel),
      pw.Row(children: [
        _summaryBox('Total Records', '${rows.length} Items', PdfColors.blue900),
        pw.SizedBox(width: 12),
        _summaryBox('Total Quantity Logged', '$totalQuantity Units', PdfColors.blue900),
      ]),
      pw.SizedBox(height: 12),
      if (rows.isEmpty)
        _emptyText()
      else
        _buildTable(
          headers: ['#', 'Date Created', 'Staff Name', 'Product Name', 'Doctor Name', 'Hospital / Clinic', 'Qty', 'Status'],
          widths:  [25, 80, 95, 120, 115, 115, 35, 60],
          color:    PdfColors.blue900,
          rows: rows.asMap().entries.map((e) {
            final r = e.value as Map<String, dynamic>;
            final docName = r['doctor_name'] as String? ?? '';
            final rawDate = r['created_at'] ?? r['date'] ?? r['requested_at'] ?? r['visit_time'];
            final formattedDate = _formatPdfDate(rawDate);
            final statusStr = (r['status'] as String? ?? 'Given');
            final qtyVal = r['qty'] ?? r['total_qty'] ?? r['quantity_requested'] ?? 0;

            return [
              '${e.key + 1}',
              formattedDate,
              r['staff_name'] ?? '-',
              r['product_name'] ?? '-',
              docName.isNotEmpty ? 'Dr. $docName' : '-',
              (r['hospital_name'] as String? ?? '').isNotEmpty ? r['hospital_name'] : '-',
              '$qtyVal',
              statusStr,
            ];
          }).toList(),
        ),
    ],
  ));

  final pdfBytes = await pdf.save();
  final filename = 'Samples_Report_${staffLabel.replaceAll(' ', '_')}_${periodLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}

// ─── 6. Attendance Report ─────────────────────────────────────────────────────

Future<void> printAttendanceReport({
  required String staffLabel,
  required String periodLabel,
  required Map<String, dynamic> summary,
  required List<dynamic> rows,
}) async {
  final fonts = await _loadReportFonts();
  final font = fonts['font']!;
  final boldFont = fonts['boldFont']!;

  final presentDays = summary['present_days'] ?? summary['present'] ?? 0;
  final absentDays = summary['absent_days'] ?? summary['absent'] ?? 0;
  final leaveDays = summary['leave_days'] ?? summary['leaves'] ?? summary['leave'] ?? 0;
  final totalHours = summary['total_hours'] ?? 0;

  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  String _fmtTimeStr(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '--';
    try {
      if (raw.contains('T')) {
        final dt = DateTime.parse(raw).toLocal();
        final h = dt.hour;
        final m = dt.minute;
        final suf = h < 12 ? 'AM' : 'PM';
        final h12 = h == 0 ? 12 : h > 12 ? h - 12 : h;
        return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suf';
      }
    } catch (_) {}
    final parts = raw.split(':');
    if (parts.length >= 2) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final suf = h < 12 ? 'AM' : 'PM';
      final h12 = h == 0 ? 12 : h > 12 ? h - 12 : h;
      return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $suf';
    }
    return raw;
  }

  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    theme: pw.ThemeData.withFont(base: font, bold: boldFont),
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(24),
    footer: (context) => _buildPageFooter(context),
    build: (_) => [
      _reportHeader('Salary Cycle Attendance Report', staffLabel, periodLabel),
      pw.Row(children: [
        _summaryBox('Present', '$presentDays Days', PdfColors.green900),
        pw.SizedBox(width: 10),
        _summaryBox('Absent', '$absentDays Days', PdfColors.red900),
        pw.SizedBox(width: 10),
        _summaryBox('Leave', '$leaveDays Days', PdfColors.orange900),
        pw.SizedBox(width: 10),
        _summaryBox('Total Hours', '$totalHours hrs', PdfColors.blue900),
      ]),
      pw.SizedBox(height: 12),
      if (rows.isEmpty)
        _emptyText()
      else
        _buildTable(
          headers: ['#', 'Date', 'Day', 'Punch In', 'Punch Out', 'Hours', 'Type', 'Status'],
          widths: [22, 72, 35, 60, 60, 42, 62, 58],
          color: PdfColors.teal800,
          rows: rows.asMap().entries.map((e) {
            final r = e.value as Map<String, dynamic>;
            final rawDate = r['date'] as String? ?? '';
            String dayName = '-';
            try {
              final d = DateTime.parse(rawDate);
              dayName = weekdays[d.weekday - 1];
            } catch (_) {}
            final attType = (r['attendance_type'] as String? ?? 'present')
                .replaceAll('_', ' ')
                .split(' ')
                .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
                .join(' ');
            final status = (r['status'] as String? ?? 'pending')
                .split(' ')
                .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
                .join(' ');
            final hours = r['total_hours'] ?? '-';
            return [
              '${e.key + 1}',
              _formatPdfDate(rawDate),
              dayName,
              _fmtTimeStr(r['punch_in_time'] as String?),
              _fmtTimeStr(r['punch_out_time'] as String?),
              '$hours',
              attType,
              status,
            ];
          }).toList(),
        ),
    ],
  ));

  final pdfBytes = await pdf.save();
  final filename = 'Attendance_${staffLabel.replaceAll(' ', '_')}_${periodLabel.replaceAll(' ', '_')}.pdf';
  try {
    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: filename,
    );
  } catch (_) {
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: filename,
    );
  }
}
