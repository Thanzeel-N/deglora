import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_page_content.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../services/expense_service.dart';
import '../../utils/helpers.dart';

import 'package:flutter/foundation.dart';

class _ClaimItem {
  int? categoryId;
  String? categoryName;
  String description;
  double quantity;
  double amount;
  String? receiptPath;
  Uint8List? receiptBytes;
  String? receiptName;

  // Controllers to handle dynamic updates without losing focus
  late final TextEditingController amountCtrl = TextEditingController(
      text: amount > 0 ? amount.toStringAsFixed(2) : '');
  late final TextEditingController qtyCtrl = TextEditingController(
      text: quantity % 1 == 0 ? quantity.toInt().toString() : quantity.toString());
  late final TextEditingController descCtrl = TextEditingController(text: description);

  _ClaimItem({
    this.categoryId,
    this.categoryName,
    this.description = '',
    this.quantity = 1,
    this.amount = 0,
    this.receiptPath,
    this.receiptBytes,
    this.receiptName,
  });

  void dispose() {
    amountCtrl.dispose();
    qtyCtrl.dispose();
    descCtrl.dispose();
  }
}

class ExpenseClaimScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic>? existingClaim;
  const ExpenseClaimScreen({super.key, this.existingClaim});

  @override
  ConsumerState<ExpenseClaimScreen> createState() =>
      _ExpenseClaimScreenState();
}

class _ExpenseClaimScreenState extends ConsumerState<ExpenseClaimScreen> {
  final _service = ExpenseService();
  final _remarksCtrl = TextEditingController();
  final _picker = ImagePicker();
  List<dynamic> _categories = [];
  List<_ClaimItem> _items = [];
  DateTime _date = DateTime.now();
  bool _loading = true;
  bool _submitting = false;

  bool get _isEditing => widget.existingClaim != null;

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    try {
      final cats = await _service.listCategories();
      setState(() {
        _categories = cats;
        _loading = false;
      });
      _prefill();
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  void _prefill() {
    final existing = widget.existingClaim;
    if (existing == null) {
      _items = [_ClaimItem()];
      return;
    }
    _remarksCtrl.text = existing['remarks'] as String? ?? '';
    final dateStr = existing['date'] as String?;
    if (dateStr != null) {
      try {
        _date = DateTime.parse(dateStr);
      } catch (_) {}
    }
    final items = existing['items'] as List?;
    if (items != null && items.isNotEmpty) {
      _items = items.map((it) {
        final m = it as Map<String, dynamic>;
        return _ClaimItem(
          categoryId: m['category'] as int?,
          categoryName: m['category_name'] as String?,
          description: m['description'] as String? ?? '',
          quantity:
              double.tryParse(m['quantity']?.toString() ?? '1') ?? 1,
          amount: double.tryParse(
                  m['calculated_amount']?.toString() ?? '0') ??
              0,
          receiptPath: m['receipt_image'] as String?,
        );
      }).toList();
    } else {
      _items = [_ClaimItem()];
    }
    setState(() {});
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2023),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickReceipt(int index) async {
    final file = await _picker.pickImage(
        source: ImageSource.gallery, maxWidth: 1200);
    if (file != null) {
      final bytes = await file.readAsBytes();
      setState(() {
        _items[index].receiptPath = file.path;
        _items[index].receiptBytes = bytes;
        _items[index].receiptName = file.name;
      });
    }
  }

  void _addItem() => setState(() => _items.add(_ClaimItem()));

  Future<void> _removeItem(int i) async {
    final item = _items[i];
    if (!await confirmRemoval(context, title: 'Remove expense item?',
        message: 'Remove item ${i + 1} and its entered details from this claim?')) return;
    if (_items.length > 1) {
      item.dispose();
      setState(() => _items.remove(item));
    }
  }

  double get _total =>
      _items.fold(0.0, (s, it) => s + it.amount);

  Future<void> _submit() async {
    if (_items.isEmpty ||
        _items.any((it) => it.categoryId == null || it.amount <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please fill category and amount for all items')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final dateStr =
          '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
      final hasReceipts = _items.any((it) =>
          it.receiptBytes != null ||
          (it.receiptPath != null && it.receiptPath!.isNotEmpty));

      if (hasReceipts && !_isEditing) {
        await _service.createClaimMultipartMulti(
          date: dateStr,
          remarks: _remarksCtrl.text.trim(),
          items: _items,
        );
      } else {
        final data = {
          'date': dateStr,
          'remarks': _remarksCtrl.text.trim(),
          'items': _items
              .map((it) => {
                    'category_id': it.categoryId,
                    'quantity': it.quantity,
                    'amount': it.amount,
                    'description': it.description,
                  })
              .toList(),
        };
        if (_isEditing) {
          await _service.updateClaimMulti(
              widget.existingClaim!['id'] as int, data);
        } else {
          await _service.createClaimMulti(data);
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                _isEditing ? 'Claim updated' : 'Claim submitted')));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    for (var it in _items) {
      it.dispose();
    }
    _remarksCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Claim' : 'New Expense Claim'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Date ───────────────────────────────────────────
                  GestureDetector(
                    onTap: _pickDate,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(children: [
                        const Icon(Icons.calendar_today,
                            size: 18, color: AppColors.primary),
                        const SizedBox(width: 12),
                        Text(formatDate(_date.toIso8601String()),
                            style: const TextStyle(
                                fontSize: 14, color: AppColors.text)),
                        const Spacer(),
                        const Icon(Icons.arrow_drop_down,
                            color: AppColors.gray),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ── Items ──────────────────────────────────────────
                  ...List.generate(_items.length, (i) => _itemCard(i)),
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: _addItem,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.3)),
                      ),
                      child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_circle_outline,
                                size: 18, color: AppColors.primary),
                            SizedBox(width: 6),
                            Text('Add Item',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary)),
                          ]),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ── Remarks ────────────────────────────────────────
                  TextField(
                    controller: _remarksCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: 'Remarks (optional)',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Total ──────────────────────────────────────────
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: [AppColors.primary, AppColors.primaryDark]),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(children: [
                      const Text('Total',
                          style: TextStyle(
                              color: Colors.white70, fontSize: 14)),
                      const Spacer(),
                      Text('₹${_total.toStringAsFixed(2)}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w800)),
                    ]),
                  ),
                  const SizedBox(height: 20),

                  // ── Submit ─────────────────────────────────────────
                  AppButton(
                    label: _isEditing ? 'Update Claim' : 'Submit Claim',
                    onPressed: _submit,
                    isLoading: _submitting,
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            )),
    );
  }

  Widget _itemCard(int index) {
    final item = _items[index];
    final selectedCat = _categories.firstWhere(
      (c) => (c as Map)['id'] == item.categoryId,
      orElse: () => null,
    ) as Map<String, dynamic>?;

    final calcType = selectedCat?['calculation_type'] as String? ?? 'fixed';
    final rate = double.tryParse(selectedCat?['rate']?.toString() ?? '0') ?? 0;
    final templateNote = selectedCat?['template_note'] as String? ?? '';

    // Determine field behaviors
    bool amountReadOnly = calcType != 'receipt';
    bool qtyReadOnly = calcType == 'fixed';
    String qtyLabel = calcType == 'per_km'
        ? 'KMs'
        : calcType == 'per_visit'
            ? 'Visits'
            : 'Qty';

    // Update amount if read-only (based on rate and qty)
    if (amountReadOnly) {
      if (calcType == 'fixed') {
        item.amount = rate;
      } else {
        item.amount = rate * item.quantity;
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.04), blurRadius: 4)
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('Item ${index + 1}',
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            const Spacer(),
            if (_items.length > 1)
              GestureDetector(
                onTap: () => _removeItem(index),
                child: const Icon(Icons.remove_circle_outline,
                    size: 20, color: AppColors.danger),
              ),
          ]),
          const SizedBox(height: 10),
          // Category dropdown
          DropdownButtonFormField<int>(
            value: item.categoryId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Category *',
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10)),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 10),
            ),
            items: _categories.map((c) {
              final cat = c as Map<String, dynamic>;
              return DropdownMenuItem<int>(
                value: cat['id'] as int,
                child: Text(cat['name'] as String? ?? '',
                    style: const TextStyle(fontSize: 13)),
              );
            }).toList(),
            onChanged: (v) {
              setState(() {
                item.categoryId = v;
                final cat = _categories.firstWhere(
                  (c) => (c as Map)['id'] == v,
                ) as Map<String, dynamic>;
                final cType = cat['calculation_type'] as String? ?? 'fixed';
                final cRate = double.tryParse(cat['rate']?.toString() ?? '0') ?? 0;
                
                if (cType == 'fixed') {
                  item.quantity = 1;
                  item.amount = cRate;
                  item.qtyCtrl.text = '1';
                  item.amountCtrl.text = cRate.toStringAsFixed(2);
                } else if (cType == 'per_km' || cType == 'per_visit') {
                  item.amount = cRate * item.quantity;
                  item.amountCtrl.text = item.amount.toStringAsFixed(2);
                }
              });
            },
          ),

          // Template Note / Instructions
          if (templateNote.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline, size: 16, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      templateNote,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.text,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 10),
          // Amount & Quantity
          Row(children: [
            Expanded(
              flex: 3,
              child: TextFormField(
                controller: item.amountCtrl,
                readOnly: amountReadOnly,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: amountReadOnly ? 'Amount (Calculated) ₹' : 'Amount (₹) *',
                  filled: amountReadOnly,
                  fillColor: amountReadOnly ? AppColors.background : Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                onChanged: (v) {
                   item.amount = double.tryParse(v) ?? 0;
                   // Update total view
                   setState(() {});
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextFormField(
                controller: item.qtyCtrl,
                readOnly: qtyReadOnly,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: qtyLabel,
                  filled: qtyReadOnly,
                  fillColor: qtyReadOnly ? AppColors.background : Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                onChanged: (v) {
                  setState(() {
                    item.quantity = double.tryParse(v) ?? 1;
                    if (calcType == 'per_km' || calcType == 'per_visit') {
                      item.amount = rate * item.quantity;
                      item.amountCtrl.text = item.amount.toStringAsFixed(2);
                    }
                  });
                },
              ),
            ),
          ]),
          
          if (calcType == 'per_km' || calcType == 'per_visit')
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                'Rate: ₹$rate / ${calcType == 'per_km' ? 'km' : 'visit'}',
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
            ),

          const SizedBox(height: 10),
          // Description
          TextFormField(
            controller: item.descCtrl,
            decoration: InputDecoration(
              labelText: 'Description (optional)',
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10)),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 10),
            ),
            onChanged: (v) => item.description = v,
          ),
          const SizedBox(height: 10),
          // Receipt
          GestureDetector(
            onTap: () => _pickReceipt(index),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Icon(
                  (item.receiptBytes != null || item.receiptPath != null)
                      ? Icons.check_circle
                      : Icons.upload_file,
                  size: 18,
                  color: (item.receiptBytes != null || item.receiptPath != null)
                      ? AppColors.success
                      : AppColors.gray,
                ),
                const SizedBox(width: 8),
                Text(
                  (item.receiptBytes != null || item.receiptPath != null)
                      ? 'Receipt attached'
                      : 'Attach receipt (optional)',
                  style: TextStyle(
                    fontSize: 12,
                    color: (item.receiptBytes != null || item.receiptPath != null)
                        ? AppColors.success
                        : AppColors.textSecondary,
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
