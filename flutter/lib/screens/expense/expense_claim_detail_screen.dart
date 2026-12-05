import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';
import '../../core/constants/app_colors.dart';
import '../../core/network/api_client.dart';
import '../../utils/helpers.dart';

class ExpenseClaimDetailScreen extends StatelessWidget {
  final Map<String, dynamic> claim;
  const ExpenseClaimDetailScreen({super.key, required this.claim});

  @override
  Widget build(BuildContext context) {
    final items = (claim['items'] as List? ?? []).whereType<Map>().toList();
    final notes = claim['remarks']?.toString().trim() ?? '';
    return Scaffold(
      backgroundColor: AppColors.grayLight,
      appBar: AppBar(title: Text('Claim #${claim['id']}')),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: ListView(padding: const EdgeInsets.all(20), children: [
          _summary(context),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, constraints) {
            final breakdown = _section(
                Icons.receipt_long_outlined,
                'Expense breakdown (${items.length})',
                items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('No expense items were included.'))
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var index = 0; index < items.length; index++) ...[
                          if (index > 0) const Divider(height: 1),
                          _item(context, items[index]),
                        ]
                      ]));
            final noteCard = _section(
                Icons.notes_rounded,
                'Claim notes',
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: SelectableText(notes,
                        style: const TextStyle(
                            fontSize: 14,
                            height: 1.6,
                            color: AppColors.textSecondary))));
            if (constraints.maxWidth >= 720 && notes.isNotEmpty) {
              return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: breakdown),
                    const SizedBox(width: 20),
                    Expanded(child: noteCard)
                  ]);
            }
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  breakdown,
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    noteCard
                  ]
                ]);
          }),
        ]),
      ))),
    );
  }

  Widget _summary(BuildContext context) {
    final status = claim['status']?.toString() ?? 'pending';
    final (color, background, icon) = switch (status) {
      'approved' => (
          const Color(0xFF176B4A),
          const Color(0xFFEAF7F0),
          Icons.check_circle_outline
        ),
      'rejected' => (
          const Color(0xFFB42335),
          const Color(0xFFFFEEF0),
          Icons.cancel_outlined
        ),
      _ => (
          const Color(0xFF8A5700),
          const Color(0xFFFFF4DE),
          Icons.schedule_rounded
        ),
    };
    return Container(
      decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
            color: AppColors.primaryLight,
            padding: const EdgeInsets.all(24),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                  width: double.infinity,
                  child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 20,
                      runSpacing: 12,
                      children: [
                        const Padding(
                            padding: EdgeInsets.symmetric(vertical: 6),
                            child: Text('TOTAL CLAIMED',
                                style: TextStyle(
                                    color: AppColors.primary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.4))),
                        Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                                color: background,
                                borderRadius: BorderRadius.circular(20)),
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(icon, size: 16, color: color),
                              const SizedBox(width: 6),
                              Flexible(
                                  child: Text(capitalize(status),
                                      style: TextStyle(
                                          color: color,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600))),
                            ])),
                      ])),
              const SizedBox(height: 14),
              Text(formatCurrency(parseDouble(claim['total_amount'])),
                  style: const TextStyle(
                      fontSize: 36,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
            ])),
        Padding(
            padding: const EdgeInsets.all(20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: AppColors.grayLight,
                      borderRadius: BorderRadius.circular(12)),
                  child: const Icon(Icons.person_outline_rounded,
                      color: AppColors.primary, size: 22)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(claim['staff_name']?.toString() ?? 'Expense claim',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text)),
                    const SizedBox(height: 5),
                    Text('Claim date: ${formatDate(claim['date'] as String?)}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary)),
                  ])),
            ])),
      ]),
    );
  }

  Widget _section(IconData icon, String title, Widget child) => Container(
      decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.all(20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700))),
            ])),
        child,
      ]));

  Widget _item(BuildContext context, Map item) {
    final description = item['description']?.toString().trim() ?? '';
    final rawQuantity = item['quantity']?.toString() ?? '1';
    final quantity = double.tryParse(rawQuantity);
    final quantityLabel = quantity != null &&
            quantity.isFinite &&
            quantity == quantity.truncateToDouble()
        ? quantity.toInt().toString()
        : rawQuantity;
    return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, constraints) {
            final title = Text(item['category_name']?.toString() ?? 'Expense',
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600));
            final amount = Text(
                formatCurrency(parseDouble(item['calculated_amount'])),
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary));
            if (constraints.maxWidth < 340 ||
                MediaQuery.textScalerOf(context).scale(15) > 20) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 8), amount]);
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: title),
              const SizedBox(width: 16),
              Flexible(child: amount)
            ]);
          }),
          const SizedBox(height: 10),
          Text('Quantity: $quantityLabel',
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(description,
                style: const TextStyle(
                    fontSize: 14, height: 1.5, color: AppColors.textSecondary))
          ],
          if ((item['receipt_image']?.toString() ?? '').isNotEmpty) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text('View receipt'),
                onPressed: () =>
                    _openReceipt(context, item['receipt_image'].toString())),
          ],
        ]));
  }

  Future<void> _openReceipt(BuildContext context, String path) async {
    final url =
        Uri.parse(ApiClient.instance.options.baseUrl).resolve(path).toString();
    try {
      if (!await launchUrlString(url, mode: LaunchMode.externalApplication))
        throw Exception('Cannot open receipt');
    } catch (_) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Unable to open receipt. Please try again.')));
    }
  }
}
