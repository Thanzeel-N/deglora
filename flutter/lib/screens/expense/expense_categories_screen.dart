import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../services/expense_service.dart';
import '../../widgets/app_page_content.dart';

const _calcTypes = [
  {'value': 'fixed',     'label': 'Fixed Amount', 'icon': Icons.attach_money,    'desc': 'e.g. Food ₹200/day'},
  {'value': 'per_km',    'label': 'Per KM',        'icon': Icons.speed,           'desc': 'e.g. Travel ₹3.5/km'},
  {'value': 'per_visit', 'label': 'Per Visit',     'icon': Icons.people_outline,  'desc': 'e.g. Doctor visit ₹50/visit'},
  {'value': 'receipt',   'label': 'Receipt Based', 'icon': Icons.receipt_outlined, 'desc': 'e.g. Bus fare, actual amount'},
];

class ExpenseCategoriesScreen extends ConsumerStatefulWidget {
  const ExpenseCategoriesScreen({super.key});

  @override
  ConsumerState<ExpenseCategoriesScreen> createState() =>
      _ExpenseCategoriesScreenState();
}

class _ExpenseCategoriesScreenState
    extends ConsumerState<ExpenseCategoriesScreen> {
  final _service = ExpenseService();
  List<dynamic> _categories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await _service.listCategories();
      setState(() {
        _categories = data;
        _loading = false;
      });
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: existing?['name'] as String? ?? '');
    final rateCtrl = TextEditingController(
        text: existing != null ? (existing['rate']?.toString() ?? '0') : '');
    final maxCtrl = TextEditingController(
        text: existing != null ? (existing['max_amount']?.toString() ?? '0') : '');
    String calcType = existing?['calculation_type'] as String? ?? 'fixed';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing != null ? 'Edit Category' : 'New Category'),
          contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: nameCtrl,
                autofocus: existing == null,
                decoration: const InputDecoration(
                    labelText: 'Category Name *',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Calculation Type',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ),
              const SizedBox(height: 6),
              ..._calcTypes.map((t) {
                final val = t['value'] as String;
                final isSelected = calcType == val;
                return GestureDetector(
                  onTap: () => setLocal(() => calcType = val),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppColors.primary.withValues(alpha: 0.08)
                          : Colors.transparent,
                      border: Border.all(
                          color: isSelected ? AppColors.primary : AppColors.border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(children: [
                      Icon(t['icon'] as IconData,
                          size: 18,
                          color: isSelected ? AppColors.primary : AppColors.gray),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t['label'] as String,
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: isSelected
                                          ? AppColors.primary
                                          : AppColors.text)),
                              Text(t['desc'] as String,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary)),
                            ]),
                      ),
                      if (isSelected)
                        const Icon(Icons.check_circle,
                            color: AppColors.primary, size: 18),
                    ]),
                  ),
                );
              }),
              const SizedBox(height: 12),
              if (calcType != 'receipt') ...[
                TextField(
                  controller: rateCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: calcType == 'fixed'
                        ? 'Amount (₹)'
                        : calcType == 'per_km'
                            ? 'Rate per KM (₹)'
                            : 'Rate per Visit (₹)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: maxCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Max Amount ₹ (0 = no limit)',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(existing != null ? 'Save' : 'Add')),
          ],
        ),
      ),
    );

    if (saved != true || nameCtrl.text.trim().isEmpty) return;
    final payload = {
      'name': nameCtrl.text.trim(),
      'calculation_type': calcType,
      'rate': double.tryParse(rateCtrl.text) ?? 0,
      'max_amount': double.tryParse(maxCtrl.text) ?? 0,
    };
    try {
      if (existing != null) {
        await _service.updateCategory(existing['id'] as int, payload);
      } else {
        await _service.createCategory(payload);
      }
      _load();
    } catch (_) {}
  }

  Future<void> _delete(int id) async {
    if (!await confirmRemoval(context, title: 'Delete expense category?',
        message: 'Delete this expense category? This cannot be undone.', actionLabel: 'Delete')) return;
    try {
      await _service.deleteCategory(id);
      _load();
    } catch (_) {}
  }

  String _calcLabel(String? type) {
    return (_calcTypes.firstWhere(
          (t) => t['value'] == type,
          orElse: () => _calcTypes.first,
        )['label'] as String);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Expense Categories')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openForm(),
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 880,
              child: _categories.isEmpty
                  ? const Center(
                      child: Text('No categories yet',
                          style: TextStyle(color: AppColors.textSecondary)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _categories.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final c = _categories[i] as Map<String, dynamic>;
                        final calcType =
                            c['calculation_type'] as String? ?? 'fixed';
                        final rate = c['rate'];
                        final maxAmt = c['max_amount'];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12)),
                          child: Row(children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: const BoxDecoration(
                                  color: AppColors.primaryLight,
                                  shape: BoxShape.circle),
                              child: const Icon(Icons.label_outline,
                                  color: AppColors.primary, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(c['name'] as String? ?? '',
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.text)),
                                    const SizedBox(height: 2),
                                    Text(
                                      _calcLabel(calcType) +
                                          (calcType != 'receipt' && rate != null
                                              ? '  •  ₹$rate${calcType == 'per_km' ? '/km' : calcType == 'per_visit' ? '/visit' : ''}'
                                              : '') +
                                          (maxAmt != null &&
                                                  maxAmt.toString() != '0' &&
                                                  maxAmt.toString() != '0.00'
                                              ? '  •  max ₹$maxAmt'
                                              : ''),
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textSecondary),
                                    ),
                                  ]),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined,
                                  color: AppColors.primary, size: 20),
                              onPressed: () => _openForm(existing: c),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  color: AppColors.danger, size: 20),
                              onPressed: () => _delete(c['id'] as int),
                            ),
                          ]),
                        );
                      },
                    ),
            ),
    );
  }
}
