import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../services/hospital_service.dart';
import '../../services/product_service.dart';
import '../../utils/location_utils.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_page_content.dart';

class HospitalFormScreen extends ConsumerStatefulWidget {
  final int? id;
  const HospitalFormScreen({super.key, this.id});

  @override
  ConsumerState<HospitalFormScreen> createState() => _HospitalFormScreenState();
}

class _HospitalFormScreenState extends ConsumerState<HospitalFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _hospitalService = HospitalService();
  final _productService = ProductService();

  List<dynamic> _allProducts = [];
  List<dynamic> _filteredProducts = [];
  Set<int> _selectedProductIds = {};
  final _productSearchCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _fetchingLocation = false;

  bool get _isEdit => widget.id != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _init();
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _contactCtrl.dispose();
    _productSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await Future.wait([
      _loadProducts(),
      if (_isEdit) _loadHospital() else Future.value(),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadProducts() async {
    try {
      final data = await _productService.search(pageSize: 1000);
      final products = (data['results'] as List?) ?? [];
      if (mounted) setState(() {
        _allProducts = products;
        _filteredProducts = products;
      });
    } catch (_) {}
  }

  void _filterProducts(String query) {
    final q = query.trim().toLowerCase();
    setState(() {
      _filteredProducts = q.isEmpty
          ? _allProducts
          : _allProducts.where((p) =>
              (p['name'] as String? ?? '').toLowerCase().contains(q)).toList();
    });
  }

  Future<void> _loadHospital() async {
    try {
      final d = await _hospitalService.get(widget.id!);
      if (mounted) {
        _nameCtrl.text = d['name'] as String? ?? '';
        _addressCtrl.text = d['address'] as String? ?? '';
        _contactCtrl.text = d['contact'] as String? ?? '';
        // Products are returned from detail serializer as list of objects
        final prods = (d['products'] as List?) ?? [];
        _selectedProductIds = prods
            .map((p) => (p as Map<String, dynamic>)['id'] as int)
            .toSet();
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final payload = {
        'name': _nameCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'contact': _contactCtrl.text.trim(),
        'product_ids': _selectedProductIds.toList(),
      };
      if (_isEdit) {
        await _hospitalService.update(widget.id!, payload);
      } else {
        await _hospitalService.create(payload);
      }
      if (mounted) context.pop(true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_isEdit ? 'Failed to update hospital' : 'Failed to create hospital')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _fetchLocation() async {
    setState(() => _fetchingLocation = true);
    try {
      final pos = await LocationUtils.safeGetPosition();
      if (pos != null) {
        final address = await LocationUtils.reverseGeocode(
          pos['latitude'] as double,
          pos['longitude'] as double,
        );
        if (mounted) {
          _addressCtrl.text = address;
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not fetch location. Please ensure location services are enabled.')),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to fetch location')),
        );
      }
    } finally {
      if (mounted) setState(() => _fetchingLocation = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(_isEdit ? 'Edit Hospital' : 'Add Hospital')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _card([
                    _field(
                      controller: _nameCtrl,
                      label: 'Hospital Name',
                      icon: Icons.local_hospital_outlined,
                      validator: (v) => (v?.trim().isEmpty ?? true) ? 'Name is required' : null,
                    ),
                    const SizedBox(height: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _field(
                          controller: _addressCtrl,
                          label: 'Area / Address',
                          icon: Icons.location_on_outlined,
                          maxLines: 2,
                        ),
                        const SizedBox(height: 4),
                        TextButton.icon(
                          onPressed: _fetchingLocation ? null : _fetchLocation,
                          icon: _fetchingLocation
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.my_location, size: 16),
                          label: Text(_fetchingLocation ? 'Fetching...' : 'Fetch current location',
                              style: const TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _field(
                      controller: _contactCtrl,
                      label: 'Contact / Phone',
                      icon: Icons.phone_outlined,
                      inputType: TextInputType.phone,
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Products ──────────────────────────────────────
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('Products Stocked',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text)),
                  ),

                  // Selected chips
                  if (_selectedProductIds.isNotEmpty) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _selectedProductIds.map((pid) {
                        final p = _allProducts.firstWhere(
                          (p) => (p as Map)['id'] == pid,
                          orElse: () => {'id': pid, 'name': 'Product $pid'},
                        ) as Map<String, dynamic>;
                        return Chip(
                          label: Text(p['name'] as String? ?? '',
                              style: const TextStyle(fontSize: 12)),
                          deleteIcon: const Icon(Icons.close, size: 14),
                          onDeleted: () => setState(() => _selectedProductIds.remove(pid)),
                          backgroundColor: AppColors.primaryLight,
                          labelStyle: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600),
                          deleteIconColor: AppColors.primary,
                          side: BorderSide.none,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                  ],

                  // Search field
                  TextField(
                    controller: _productSearchCtrl,
                    onChanged: _filterProducts,
                    decoration: InputDecoration(
                      hintText: 'Search products…',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _productSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                _productSearchCtrl.clear();
                                _filterProducts('');
                              })
                          : null,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    ),
                  ),

                  if (_filteredProducts.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _filteredProducts.length,
                        separatorBuilder: (_, __) => const Divider(height: 1, indent: 48),
                        itemBuilder: (context, i) {
                          final p = _filteredProducts[i] as Map<String, dynamic>;
                          final pid = p['id'] as int;
                          final selected = _selectedProductIds.contains(pid);
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                            leading: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: selected ? AppColors.primary : AppColors.grayLight,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                selected ? Icons.check : Icons.medication_outlined,
                                size: 16,
                                color: selected ? Colors.white : AppColors.gray,
                              ),
                            ),
                            title: Text(p['name'] as String? ?? '',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
                                    color: selected ? AppColors.primary : AppColors.text)),
                            onTap: () => setState(() {
                              if (selected) {
                                _selectedProductIds.remove(pid);
                              } else {
                                _selectedProductIds.add(pid);
                              }
                            }),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 20),

                  AppButton(
                    label: _isEdit ? 'Save Changes' : 'Create Hospital',
                    onPressed: _save,
                    isLoading: _saving,
                  ),
                ],
              ),
            )),
    );
  }

  Widget _card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)],
    ),
    child: Column(children: children),
  );

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType inputType = TextInputType.text,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: inputType,
      maxLines: maxLines,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 18),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        filled: true,
        fillColor: AppColors.background,
      ),
    );
  }
}

