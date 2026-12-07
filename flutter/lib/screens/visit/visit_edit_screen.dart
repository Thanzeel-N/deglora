import 'dart:convert';
import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import 'package:dio/dio.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/visit_constants.dart';
import '../../services/visit_service.dart';
import '../../services/doctor_service.dart';
import '../../services/supervisor_service.dart';
import '../../services/product_service.dart';
import '../../widgets/app_page_content.dart';

class VisitEditScreen extends StatefulWidget {
  final Map<String, dynamic> visit;
  const VisitEditScreen({super.key, required this.visit});

  @override
  State<VisitEditScreen> createState() => _VisitEditScreenState();
}

class _VisitEditScreenState extends State<VisitEditScreen> {
  final _visitService = VisitService();
  final _doctorService = DoctorService();
  final _supervisorService = SupervisorService();
  final _productService = ProductService();
  final _sampleService = SampleService();

  bool _loading = true;
  bool _saving = false;
  Map<String, dynamic>? _doctorData;
  List<Map<String, dynamic>> _allProducts = [];
  List<Map<String, dynamic>> _myInventory = [];

  late String _visitNotes;
  late bool? _sampleAsked;
  late bool? _sampleGiven;
  late bool? _activatedAsked;
  final List<String> _meetingDoneWith = [];
  final List<Map<String, dynamic>> _productsShown = [];
  final List<Map<String, dynamic>> _askedItems = [];
  final List<Map<String, dynamic>> _givenItems = [];
  List<Map<String, dynamic>> _pendingRequests = [];
  final List<int> _selectedFulfillIds = [];

  @override
  void initState() {
    super.initState();
    _initData();
  }

  void _initData() {
    final v = widget.visit;
    _visitNotes = v['notes'] as String? ?? '';
    _sampleAsked = v['sample_asked'] as bool?;
    _sampleGiven = v['sample_given'] as bool?;
    _activatedAsked = v['activated_asked'] as bool?;

    _meetingDoneWith.addAll(selectedMeetingRoles(v['meeting_done_with']));

    final shown = (v['products_shown_detail'] as List?) ?? [];
    for (var p in shown) {
      _productsShown.add(p as Map<String, dynamic>);
    }

    final asked = (v['sample_requests_detail'] as List?) ?? [];
    for (var s in asked) {
      if (s['status'] == 'fulfilled') {
        _selectedFulfillIds.add(s['id'] as int);
        _pendingRequests.add({
          'id': s['id'],
          'product_name': s['product_name'],
          'quantity_requested': s['quantity_requested'],
          'status': 'fulfilled',
        });
      } else {
        _askedItems.add({
          'product': {
            'id': s['product'] ?? s['product_id'],
            'name': s['product_name'],
          },
          'qty': s['quantity_requested'] ?? 1,
        });
      }
    }

    final given = (v['samples_given_detail'] as List?) ?? [];
    for (var s in given) {
      _givenItems.add({
        'product': {
          'id': s['product'] ?? s['product_id'],
          'name': s['product_name'],
        },
        'qty': s['quantity'] ?? s['quantity_given'] ?? 1,
      });
    }

    _loadDoctor();
  }

  Future<void> _loadPendingRequests(int doctorId) async {
    try {
      final list = await SampleService().list(
        params: {
          'request_type': 'doctor_asked',
          'status': 'pending',
          'doctor_id': doctorId,
        },
      );
      if (mounted) {
        setState(() {
          final existingIds = _selectedFulfillIds.toSet();
          final otherPending = List<Map<String, dynamic>>.from(
            list,
          ).where((req) => !existingIds.contains(req['id'])).toList();
          _pendingRequests = [..._pendingRequests, ...otherPending];
        });
      }
    } catch (_) {}
  }

  Future<void> _loadDoctor() async {
    try {
      final doctorId = widget.visit['doctor'];
      final int docId = doctorId is Map
          ? doctorId['id'] as int
          : doctorId as int;
      final results = await Future.wait([
        _doctorService.get(docId),
        _productService.list(),
        SampleService().inventory(),
      ]);
      final data = results[0];
      if (mounted) {
        setState(() {
          _doctorData = data as Map<String, dynamic>;
          _allProducts = List<Map<String, dynamic>>.from(results[1] as List);
          _myInventory = List<Map<String, dynamic>>.from(results[2] as List);
          _loading = false;
        });
        _loadPendingRequests(docId);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _handleSave() async {
    setState(() => _saving = true);
    try {
      final formData = FormData.fromMap({
        'notes': _visitNotes.trim(),
        if (_sampleAsked != null)
          'sample_asked': _sampleAsked! ? 'true' : 'false',
        if (_sampleGiven != null)
          'sample_given': _sampleGiven! ? 'true' : 'false',
        if (_sampleAsked == true && _askedItems.isNotEmpty)
          'sample_asked_items': jsonEncode(
            _askedItems
                .map(
                  (s) => {'product': s['product']['id'], 'quantity': s['qty']},
                )
                .toList(),
          ),
        if (_sampleGiven == true && _givenItems.isNotEmpty)
          'sample_given_items': jsonEncode(
            _givenItems
                .map(
                  (s) => {'product': s['product']['id'], 'quantity': s['qty']},
                )
                .toList(),
          ),
        if (_sampleGiven == true)
          'fulfill_request_ids': jsonEncode(_selectedFulfillIds),
        if (_activatedAsked != null)
          'activated_asked': _activatedAsked! ? 'true' : 'false',
        'meeting_done_with': jsonEncode(_meetingDoneWith),
      });

      // Products shown
      for (final p in _productsShown) {
        formData.fields.add(MapEntry('products_shown_ids', p['id'].toString()));
      }

      // If none shown, DRF multipart form parsing needs an empty list or it won't update
      if (_productsShown.isEmpty) {
        // an empty field to clear it
        formData.fields.add(const MapEntry('products_shown_ids', ''));
      }

      await _visitService.update(widget.visit['id'] as int, formData);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Visit updated successfully.')),
        );
        Navigator.pop(context, true); // Return true to indicate refresh needed
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        String msg = 'Update failed';
        if (e is DioException && e.response?.data is Map) {
          msg = (e.response?.data as Map).values.first.toString();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.red),
        );
      }
    }
  }

  // ─── HELPER WIDGETS ───

  Widget _sectionCard({
    required Color color,
    required IconData icon,
    required String title,
    required Widget child,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [color, Color.lerp(color, Colors.black, 0.15)!],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: Colors.white, size: 16),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.all(14), child: child),
      ],
    ),
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
        letterSpacing: 0.3,
      ),
    ),
  );

  Widget _yesNo(bool? value, void Function(bool?) onChanged) => Row(
    children: [
      _chip('Yes', value == true, () => onChanged(value == true ? null : true)),
      const SizedBox(width: 8),
      _chip(
        'No',
        value == false,
        () => onChanged(value == false ? null : false),
      ),
    ],
  );

  Widget _chip(String label, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.primary : AppColors.grayLight,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: active ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : AppColors.text,
            ),
          ),
        ),
      );

  Widget _sampleSection({
    required String title,
    required Color color,
    required Color bgColor,
    required Color borderColor,
    required List<Map<String, dynamic>> items,
  }) {
    final isGiven = title.contains('Given');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                title.contains('Asked')
                    ? Icons.help_outline
                    : Icons.card_giftcard,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontWeight: FontWeight.w700, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (isGiven && _pendingRequests.isNotEmpty) ...[
            Text(
              'Fulfill Pending Requests:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color.withValues(alpha: 0.85),
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 6),
            ..._pendingRequests.map((req) {
              final reqId = req['id'] as int;
              final prodName = req['product_name'] as String? ?? '';
              final qty = req['quantity_requested'] as int? ?? 1;
              final isChecked = _selectedFulfillIds.contains(reqId);
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isChecked ? color : borderColor),
                ),
                child: Row(
                  children: [
                    Checkbox(
                      value: isChecked,
                      activeColor: color,
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedFulfillIds.add(reqId);
                          } else {
                            _selectedFulfillIds.remove(reqId);
                          }
                        });
                      },
                    ),

                    Expanded(
                      child: Text(
                        '$prodName (Qty: $qty)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 10),
            Divider(color: borderColor),
            const SizedBox(height: 10),
            Text(
              'Other Samples Given:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color.withValues(alpha: 0.85),
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 6),
          ],
          ...items.map((item) {
            final pid = item['product']['id'] as int;
            final name = item['product']['name'] as String? ?? '';
            final qty = item['qty'] as int;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() {
                      if (qty > 1) item['qty'] = qty - 1;
                    }),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.remove, size: 16, color: color),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '$qty',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => item['qty'] = qty + 1),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.add, size: 16, color: color),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () async {
                      if (!await confirmRemoval(
                        context,
                        title: 'Remove sample item?',
                        message:
                            'Remove this product and quantity from the visit?',
                      ))
                        return;
                      setState(
                        () =>
                            items.removeWhere((a) => a['product']['id'] == pid),
                      );
                    },
                    child: const Icon(
                      Icons.cancel,
                      size: 22,
                      color: Color(0xFFDC2626),
                    ),
                  ),
                ],
              ),
            );
          }),
          GestureDetector(
            onTap: () => _showProductPicker(items),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: borderColor.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_circle, size: 20, color: color),
                  const SizedBox(width: 8),
                  Text(
                    'Add Product',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _stockFor(int productId) {
    for (final inv in _myInventory) {
      final pid = inv['product'] is Map ? inv['product']['id'] : inv['product'];
      if (pid == productId) return (inv['quantity'] as int?) ?? 0;
    }
    return 0;
  }

  void _showProductPicker(List<Map<String, dynamic>> targetList) {
    String search = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final isGiven = targetList == _givenItems;
          final filtered = _allProducts.where((p) {
            if (targetList.any(
              (s) => s['product']?['id'] == p['id'] || s['id'] == p['id'],
            ))
              return false;
            if (isGiven && _stockFor(p['id'] as int) <= 0) return false;
            if (search.isEmpty) return true;
            return (p['name'] as String? ?? '').toLowerCase().contains(
              search.toLowerCase(),
            );
          }).toList();
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.7,
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Select Product',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  TextField(
                    autofocus: true,
                    onChanged: (v) => setBS(() => search = v),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 18),
                      hintText: 'Search product...',
                      filled: true,
                      fillColor: AppColors.grayLight,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text('No products available'),
                            ),
                          )
                        : ListView(
                            shrinkWrap: true,
                            children: filtered
                                .map(
                                  (p) => ListTile(
                                    title: Text(
                                      p['name'] as String? ?? '',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: isGiven
                                        ? Text(
                                            'In stock: ${_stockFor(p['id'] as int)}',
                                          )
                                        : null,
                                    trailing: const Icon(
                                      Icons.add_circle_outline,
                                      color: AppColors.primary,
                                    ),
                                    onTap: () {
                                      setState(() {
                                        if (targetList == _productsShown) {
                                          targetList.add(p);
                                        } else {
                                          targetList.add({
                                            'product': {
                                              'id': p['id'],
                                              'name': p['name'],
                                            },
                                            'qty': 1,
                                          });
                                        }
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Edit Visit'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.text,
        elevation: 0,
        actions: [
          IconButton(
            icon: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check, color: AppColors.primary),
            onPressed: _saving ? null : _handleSave,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(
              maxWidth: 840,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── PRODUCTS SHOWN ──
                  _sectionCard(
                    color: AppColors.primary,
                    icon: Icons.medication_outlined,
                    title: 'Products Shown',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ..._productsShown.map(
                              (p) => InputChip(
                                label: Text(p['name'] ?? ''),
                                onDeleted: () async {
                                  if (!await confirmRemoval(
                                    context,
                                    title: 'Remove shown product?',
                                    message:
                                        'Remove this product from the products shown during this visit?',
                                  ))
                                    return;
                                  setState(() => _productsShown.remove(p));
                                },
                                deleteIconColor: AppColors.danger,
                                backgroundColor: AppColors.primaryLight,
                              ),
                            ),
                            ActionChip(
                              label: const Text('Add Product'),
                              avatar: const Icon(Icons.add, size: 16),
                              onPressed: () =>
                                  _showProductPicker(_productsShown),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // ── INTERACTION ──
                  _sectionCard(
                    color: const Color(0xFF059669),
                    icon: Icons.favorite_border,
                    title: 'Interaction Details',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('Meeting Done With'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: meetingRoles.map((opt) {
                            final sel = _meetingDoneWith.contains(opt);
                            return GestureDetector(
                              onTap: () => setState(() {
                                if (sel) {
                                  _meetingDoneWith.remove(opt);
                                } else {
                                  _meetingDoneWith.add(opt);
                                }
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: sel
                                      ? const Color(0xFF059669)
                                      : AppColors.grayLight,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: sel
                                        ? const Color(0xFF059669)
                                        : AppColors.border,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      sel
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      size: 14,
                                      color: sel
                                          ? Colors.white
                                          : AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      opt,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: sel
                                            ? Colors.white
                                            : AppColors.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        _label('Activity Asked?'),
                        _yesNo(
                          _activatedAsked,
                          (v) => setState(() => _activatedAsked = v),
                        ),
                        const SizedBox(height: 12),
                        _label('Sample Asked?'),
                        _yesNo(
                          _sampleAsked,
                          (v) => setState(() => _sampleAsked = v),
                        ),
                        const SizedBox(height: 12),
                        _label('Sample Given?'),
                        _yesNo(
                          _sampleGiven,
                          (v) => setState(() => _sampleGiven = v),
                        ),
                      ],
                    ),
                  ),

                  if (_sampleAsked == true)
                    _sampleSection(
                      title: 'Sample Asked — Select Products',
                      color: AppColors.secondary,
                      bgColor: const Color(0xFFF5F3FF),
                      borderColor: const Color(0xFFDDD6FE),
                      items: _askedItems,
                    ),

                  if (_sampleGiven == true)
                    _sampleSection(
                      title: 'Sample Given — Select Products',
                      color: const Color(0xFF059669),
                      bgColor: const Color(0xFFF0FDF4),
                      borderColor: const Color(0xFFBBF7D0),
                      items: _givenItems,
                    ),

                  // ── NOTES ──
                  _sectionCard(
                    color: AppColors.secondary,
                    icon: Icons.edit_note,
                    title: 'Notes',
                    child: TextFormField(
                      initialValue: _visitNotes,
                      maxLines: 3,
                      onChanged: (v) => _visitNotes = v,
                      decoration: InputDecoration(
                        hintText: 'Samples, feedback, follow-up...',
                        hintStyle: const TextStyle(color: AppColors.grayMedium),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                  ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom + 120),
                ],
              ),
              ),
            ),
    );
  }
}
