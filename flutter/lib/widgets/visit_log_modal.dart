import 'dart:convert';
import 'package:flutter/material.dart';
import 'confirm_removal.dart';
import 'visit_products_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../core/constants/app_colors.dart';
import '../core/constants/visit_constants.dart';
import '../services/doctor_service.dart';
import '../services/visit_service.dart';
import '../services/product_service.dart';
import '../services/offline_cache_service.dart';
import '../services/fieldwork_store.dart';
import '../utils/location_utils.dart';

Future<bool?> showVisitLogModal(BuildContext context,
    {int? doctorId,
    Map<String, dynamic>? preloadedDoctorData,
    List<Map<String, dynamic>>? productsShownInit,
    Map<String, dynamic>? pendingProductInit}) async {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    isDismissible: false,
    enableDrag: false,
    builder: (ctx) {
      return _VisitLogModalWidget(
        initialDoctorId: doctorId,
        preloadedDoctorData: preloadedDoctorData,
        productsShownInit: productsShownInit ?? [],
        pendingProductInit: pendingProductInit,
      );
    },
  );
}

class _VisitLogModalWidget extends ConsumerStatefulWidget {
  final int? initialDoctorId;
  final Map<String, dynamic>? preloadedDoctorData;
  final List<Map<String, dynamic>> productsShownInit;
  final Map<String, dynamic>? pendingProductInit;

  const _VisitLogModalWidget({
    this.initialDoctorId,
    this.preloadedDoctorData,
    required this.productsShownInit,
    this.pendingProductInit,
  });

  @override
  ConsumerState<_VisitLogModalWidget> createState() =>
      _VisitLogModalWidgetState();
}

class _VisitLogModalWidgetState extends ConsumerState<_VisitLogModalWidget> {
  final _doctorService = DoctorService();
  final _visitService = VisitService();
  final _productService = ProductService();

  Map<String, dynamic>? _selectedDoctor;
  List<Map<String, dynamic>> _doctors = [];
  List<dynamic> _allProducts = [];

  bool _loading = true;
  bool _savingVisit = false;
  bool _loadingCatalog = false;
  bool _loadingDoctorProducts = false;
  String? _catalogError;
  String? _doctorError;
  String? _preferredError;

  Map<String, dynamic>? _pendingProduct;
  List<Map<String, dynamic>> _productsShown = [];
  String _visitNotes = '';
  bool? _sampleAsked;
  bool? _sampleGiven;
  final List<Map<String, dynamic>> _askedItems = [];
  final List<Map<String, dynamic>> _givenItems = [];
  bool? _activatedAsked;
  final List<String> _meetingDoneWith = [];

  @override
  void initState() {
    super.initState();
    _pendingProduct = widget.pendingProductInit;
    _productsShown = List.from(widget.productsShownInit);
    if (_pendingProduct != null &&
        !_productsShown.any((p) => p['id'] == _pendingProduct!['id'])) {
      _productsShown.add(_pendingProduct!);
    }
    if (widget.preloadedDoctorData != null) {
      _selectedDoctor = widget.preloadedDoctorData;
    }
    _loadData();
  }

  Future<void> _loadData() async {
    await Future.wait([_loadDoctors(), _loadCatalog()]);
  }

  Future<void> _loadDoctors() async {
    try {
      if (widget.initialDoctorId != null) {
        final doctor = widget.preloadedDoctorData ??
            await _doctorService.get(widget.initialDoctorId!);
        if (!mounted) return;
        setState(() {
          _selectedDoctor = doctor;
          _doctorError = null;
          _loading = false;
        });
        if (doctor['preferred_products'] == null)
          await _loadDoctorProducts(widget.initialDoctorId!);
        return;
      }
      final doctors =
          await _doctorService.listCached(params: {'is_active': 'true'});
      if (mounted) {
        setState(() {
          _doctors = List<Map<String, dynamic>>.from(doctors);
          _doctorError = null;
          _loading = false;
        });
        if (_selectedDoctor != null)
          await _loadDoctorProducts(_selectedDoctor!['id'] as int);
      }
    } catch (_) {
      if (mounted)
        setState(() {
          _loading = false;
          _doctorError = 'Could not load doctors. Please retry.';
        });
    }
  }

  Future<void> _loadCatalog() async {
    if (_loadingCatalog) return;
    setState(() {
      _loadingCatalog = true;
      _catalogError = null;
    });
    try {
      final owner = await FieldworkStore.requireOwner();
      final products = <int, Map<String, dynamic>>{};
      var page = 1;
      while (true) {
        final data = await _productService.search(page: page, pageSize: 100);
        final before = products.length;
        for (final raw in data['results'] as List? ?? []) {
          final product = Map<String, dynamic>.from(raw as Map);
          products[product['id'] as int] = product;
        }
        if (data['next'] == null) break;
        if (products.length == before)
          throw StateError('Product page did not advance');
        page++;
        if (!mounted) return;
      }
      if (!mounted || await FieldworkStore.ownerId() != owner) return;
      final catalog = products.values.toList();
      setState(() => _allProducts = catalog);
      try {
        await OfflineCacheService.instance.put(CacheKeys.productsAll, catalog);
      } catch (_) {
        // A storage failure must not discard the successfully loaded catalogue.
      }
    } catch (_) {
      List? cached;
      try {
        cached = await _productService.getCachedProductList();
      } catch (_) {}
      if (mounted)
        setState(() {
          if (cached != null) _allProducts = cached!;
          _catalogError = cached == null
              ? 'Could not load the product catalogue. Please retry.'
              : 'Using saved products. Retry to refresh the catalogue.';
        });
    } finally {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  Future<void> _loadDoctorProducts(int id) async {
    setState(() {
      _loadingDoctorProducts = true;
      _preferredError = null;
    });
    try {
      final doctor = await _doctorService.get(id);
      if (mounted && _selectedDoctor?['id'] == id)
        setState(() => _selectedDoctor = doctor);
    } catch (_) {
      if (mounted && _selectedDoctor?['id'] == id)
        setState(() {
          _preferredError =
              "Doctor's products are unavailable. You can use the full catalogue.";
        });
    } finally {
      if (mounted && _selectedDoctor?['id'] == id)
        setState(() => _loadingDoctorProducts = false);
    }
  }

  Future<void> _selectDoctor(Map<String, dynamic> doctor) async {
    if (_selectedDoctor?['id'] == doctor['id']) return;
    if (_productsShown.isNotEmpty ||
        _askedItems.isNotEmpty ||
        _givenItems.isNotEmpty) {
      if (!await confirmRemoval(context,
          title: 'Change doctor?',
          message:
              'Changing doctor clears the products and sample items selected for this visit.',
          actionLabel: 'Change doctor')) return;
    }
    if (!mounted) return;
    setState(() {
      _selectedDoctor = doctor;
      _productsShown.clear();
      _pendingProduct = null;
      _askedItems.clear();
      _givenItems.clear();
      _sampleAsked = null;
      _sampleGiven = null;
    });
    await _loadDoctorProducts(doctor['id'] as int);
  }

  Future<void> _chooseVisitProducts() async {
    final selected = await pickVisitProducts(context,
        catalog: _allProducts.cast<Map<String, dynamic>>(),
        preferred: (_selectedDoctor?['preferred_products'] as List? ?? [])
            .cast<Map<String, dynamic>>(),
        selected: _productsShown);
    if (selected == null || !mounted) return;
    if (_productsShown
        .any((p) => !selected.any((item) => item['id'] == p['id']))) {
      if (!await confirmRemoval(context,
          title: 'Remove shown products?',
          message: 'Remove the unchecked products from this visit?')) return;
    }
    if (!mounted) return;
    setState(() {
      _productsShown = selected;
      if (!_productsShown.any((p) => p['id'] == _pendingProduct?['id']))
        _pendingProduct = null;
    });
  }

  Widget _visitProductsSection() {
    final preferred = _selectedDoctor?['preferred_products'] as List? ?? [];
    return _visitSectionCard(
      color: AppColors.primary,
      icon: Icons.medication_outlined,
      title: 'Products shown during visit',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_selectedDoctor == null)
          const Text('Select a doctor to choose products.')
        else ...[
          if (_loadingCatalog || _loadingDoctorProducts)
            const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: LinearProgressIndicator()),
          if (_preferredError != null) ...[
            Text(_preferredError!),
            TextButton(
                onPressed: _loadingDoctorProducts
                    ? null
                    : () => _loadDoctorProducts(_selectedDoctor!['id'] as int),
                child: const Text("Retry doctor's products")),
          ],
          if (_catalogError != null) ...[
            Text(_catalogError!),
            TextButton(
                onPressed: _loadingCatalog ? null : _loadCatalog,
                child: const Text('Retry product catalogue')),
          ],
          OutlinedButton.icon(
            onPressed: _savingVisit ||
                    ((_loadingCatalog || _loadingDoctorProducts) &&
                        _allProducts.isEmpty &&
                        preferred.isEmpty)
                ? null
                : _chooseVisitProducts,
            icon: const Icon(Icons.add),
            label: Text(_productsShown.isEmpty
                ? 'Select products'
                : 'Edit selected products (${_productsShown.length})'),
          ),
          if (_productsShown.isEmpty)
            const Text(
                'Choose the products discussed or shown. Samples are recorded separately.',
                style: TextStyle(color: AppColors.textSecondary))
          else ...[
            Wrap(
                spacing: 6,
                runSpacing: 4,
                children: _productsShown
                    .map((product) => InputChip(
                          label: Text(product['name'] as String? ?? 'Product'),
                          onDeleted: _savingVisit
                              ? null
                              : () async {
                                  if (!await confirmRemoval(context,
                                      title: 'Remove shown product?',
                                      message:
                                          'Remove "${product['name']}" from this visit?'))
                                    return;
                                  if (!mounted) return;
                                  setState(() {
                                    _productsShown.removeWhere(
                                        (p) => p['id'] == product['id']);
                                    if (_pendingProduct?['id'] == product['id'])
                                      _pendingProduct = null;
                                  });
                                },
                        ))
                    .toList()),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: ValueKey(_pendingProduct?['id'] ?? 0),
              initialValue: _pendingProduct?['id'] as int? ?? 0,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Main product promoted (optional)'),
              items: [
                const DropdownMenuItem(
                    value: 0, child: Text('No main product')),
                ..._productsShown.map((p) => DropdownMenuItem(
                    value: p['id'] as int,
                    child: Text(p['name'] as String? ?? 'Product',
                        overflow: TextOverflow.ellipsis))),
              ],
              onChanged: _savingVisit
                  ? null
                  : (id) => setState(() {
                        _pendingProduct = id == null || id == 0
                            ? null
                            : _productsShown.firstWhere((p) => p['id'] == id);
                      }),
            ),
          ],
        ],
      ]),
    );
  }

  Future<void> _handleLogVisit() async {
    if (_savingVisit) return;
    if (_selectedDoctor == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please select a doctor first.'),
          backgroundColor: Colors.red));
      return;
    }
    setState(() => _savingVisit = true);

    try {
      final loc = await LocationUtils.safeGetPosition();
      final formData = FormData.fromMap({
        'doctor': _selectedDoctor!['id'].toString(),
        'visit_time': DateTime.now().toUtc().toIso8601String(),
        'notes': _visitNotes.trim(),
        if (_pendingProduct != null)
          'product_promoted': _pendingProduct!['id'].toString(),
        if (_sampleAsked != null)
          'sample_asked': _sampleAsked! ? 'true' : 'false',
        if (_sampleGiven != null)
          'sample_given': _sampleGiven! ? 'true' : 'false',
        if (_sampleAsked == true && _askedItems.isNotEmpty)
          'sample_asked_items': jsonEncode(_askedItems
              .map((s) => {'product': s['product']['id'], 'quantity': s['qty']})
              .toList()),
        if (_sampleGiven == true && _givenItems.isNotEmpty)
          'sample_given_items': jsonEncode(_givenItems
              .map((s) => {'product': s['product']['id'], 'quantity': s['qty']})
              .toList()),
        if (_activatedAsked != null)
          'activated_asked': _activatedAsked! ? 'true' : 'false',
        if (_meetingDoneWith.isNotEmpty)
          'meeting_done_with': jsonEncode(_meetingDoneWith),
      });
      for (final p in _productsShown) {
        formData.fields.add(MapEntry('products_shown_ids', p['id'].toString()));
      }
      if (loc != null) {
        formData.fields.add(MapEntry('latitude', loc['latitude'].toString()));
        formData.fields.add(MapEntry('longitude', loc['longitude'].toString()));
      }

      final synced = await _visitService.create(formData);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(synced
                ? 'Visit logged successfully.'
                : 'Visit saved on this device. Upload pending.')));
        Navigator.pop(context, true); // Close modal and return true (success)
      }
    } catch (e) {
      if (mounted) {
        setState(() => _savingVisit = false);
        String msg =
            e is StateError ? e.message.toString() : 'Failed to save visit.';
        if (e is DioException) {
          final d = e.response?.data;
          if (d is Map) msg = d['detail'] ?? d.values.first.toString();
        }
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: Colors.red));
      }
    }
  }

  void _showDoctorSearchModal() {
    String search = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = _doctors.where((d) {
            if (search.isEmpty) return true;
            return (d['name'] as String? ?? '')
                .toLowerCase()
                .contains(search.toLowerCase());
          }).toList();
          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.7),
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Select Doctor',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w700)),
                      IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx)),
                    ]),
                TextField(
                  autofocus: true,
                  onChanged: (v) => setBS(() => search = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: 'Search...',
                    filled: true,
                    fillColor: AppColors.grayLight,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border)),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: filtered.isEmpty
                        ? [const ListTile(title: Text('No doctors found'))]
                        : filtered
                            .map((d) => ListTile(
                                  title: Text('Dr. ${d['name']}'),
                                  subtitle: Text(d['hospital_name'] ?? ''),
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    _selectDoctor(d);
                                  },
                                ))
                            .toList(),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  void _visitShowProductPicker(List<Map<String, dynamic>> items, Color color) {
    String search = '';
    bool showAll = false; // toggle for showing all products vs preferred

    // Fallback to all products if no preferred products exist
    final preferredProds =
        ((_selectedDoctor?['preferred_products'] ?? []) as List)
            .map((p) => p as Map<String, dynamic>)
            .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final sourceList = (showAll || preferredProds.isEmpty)
              ? _allProducts.cast<Map<String, dynamic>>()
              : preferredProds;

          final filtered = sourceList.where((p) {
            if (items.any((s) => s['product']['id'] == p['id'])) return false;
            if (search.isEmpty) return true;
            return (p['name'] as String? ?? '')
                .toLowerCase()
                .contains(search.toLowerCase());
          }).toList();

          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.75),
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Select Product',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w700)),
                      IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx)),
                    ]),
                TextField(
                  autofocus: true,
                  onChanged: (v) => setBS(() => search = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: 'Search products...',
                    filled: true,
                    fillColor: AppColors.grayLight,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border)),
                  ),
                ),
                const SizedBox(height: 12),
                if (preferredProds.isNotEmpty)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('Show All Products',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      Switch(
                        value: showAll,
                        onChanged: (v) => setBS(() => showAll = v),
                        activeThumbImage: null, // fixed activeColor warning
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: filtered.isEmpty
                        ? [const ListTile(title: Text('No products found'))]
                        : filtered
                            .map((p) => ListTile(
                                  title: Text(p['name'] ?? ''),
                                  trailing: Icon(Icons.add_circle_outline,
                                      color: color),
                                  onTap: () {
                                    setState(() {
                                      if (!items.any((s) =>
                                          s['product']['id'] == p['id'])) {
                                        items.add({'product': p, 'qty': 1});
                                      }
                                    });
                                    Navigator.pop(ctx);
                                  },
                                ))
                            .toList(),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _visitSectionCard(
      {required Color color,
      required IconData icon,
      required String title,
      required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6)
        ], // updated withValues
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: [color, Color.lerp(color, Colors.black, 0.15)!]),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Row(children: [
            Container(
              width: 28, height: 28,
              decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle), // updated withValues
              child: Icon(icon, color: Colors.white, size: 16),
            ),
            const SizedBox(width: 10),
            Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13)),
          ]),
        ),
        Padding(padding: const EdgeInsets.all(14), child: child),
      ]),
    );
  }

  Widget _visitLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
                letterSpacing: 0.3)),
      );

  Widget _visitYesNo(bool? value, void Function(bool?) onChanged) =>
      Row(children: [
        _visitChip(
            'Yes', value == true, () => onChanged(value == true ? null : true)),
        const SizedBox(width: 8),
        _visitChip('No', value == false,
            () => onChanged(value == false ? null : false)),
      ]);

  Widget _visitChip(String label, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.primary : AppColors.grayLight,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
                color: active ? AppColors.primary : AppColors.border),
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: active ? Colors.white : AppColors.text)),
        ),
      );

  Widget _visitSampleSection(
      {required String title,
      required Color color,
      required Color bgColor,
      required Color borderColor,
      required List<Map<String, dynamic>> items}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(
              title.contains('Asked')
                  ? Icons.help_outline
                  : Icons.card_giftcard,
              size: 18,
              color: color),
          const SizedBox(width: 8),
          Expanded(
              child: Text(title,
                  style: TextStyle(fontWeight: FontWeight.w700, color: color))),
        ]),
        const SizedBox(height: 8),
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
            child: Row(children: [
              Expanded(
                  child: Text(name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13))),
              GestureDetector(
                onTap: () => setState(() {
                  if (qty > 1) item['qty'] = qty - 1;
                }),
                child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(14)),
                    child: Icon(Icons.remove, size: 16, color: color)),
              ),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text('$qty',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: color))),
              GestureDetector(
                onTap: () => setState(() => item['qty'] = qty + 1),
                child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(14)),
                    child: Icon(Icons.add, size: 16, color: color)),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                  onTap: () async {
                    if (!await confirmRemoval(context,
                        title: 'Remove sample item?',
                        message:
                            'Remove this product and quantity from the visit?'))
                      return;
                    setState(() =>
                        items.removeWhere((a) => a['product']['id'] == pid));
                  },
                  child: const Icon(Icons.cancel,
                      size: 22, color: Color(0xFFDC2626))),
            ]),
          );
        }),
        GestureDetector(
          onTap: () => _visitShowProductPicker(items, color),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
                color: borderColor.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10)), // updated withValues
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_circle, size: 20, color: color),
              const SizedBox(width: 8),
              Text('Add Product',
                  style: TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13, color: color)),
            ]),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Container(
        height: MediaQuery.of(context).size.height * 0.9,
        decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(children: [
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 14),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                    color: AppColors.primaryLight, shape: BoxShape.circle),
                child: const Icon(Icons.local_hospital_outlined,
                    size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Log Doctor Visit',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppColors.text)),
                      if (_selectedDoctor != null)
                        Text('Dr. ${_selectedDoctor!['name'] ?? 'Unknown'}',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textSecondary))
                      else
                        const Text('Select a doctor below',
                            style: TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                    ]),
              ),
              IconButton(
                  icon: const Icon(Icons.close, color: AppColors.grayMedium),
                  onPressed: () => Navigator.pop(context)),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (_doctorError != null) ...[
                Text(_doctorError!),
                TextButton(
                    onPressed: _loadDoctors,
                    child: const Text('Retry doctors')),
              ],
              if (widget.initialDoctorId == null)
                GestureDetector(
                  onTap: _savingVisit ? null : _showDoctorSearchModal,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(children: [
                      const Icon(Icons.person_search, color: AppColors.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                            _selectedDoctor != null
                                ? 'Dr. ${_selectedDoctor!['name']}'
                                : 'Tap to select Doctor...',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _selectedDoctor != null
                                    ? AppColors.text
                                    : AppColors.grayMedium)),
                      ),
                      const Icon(Icons.keyboard_arrow_down,
                          color: AppColors.grayMedium),
                    ]),
                  ),
                ),
              _visitProductsSection(),
              _visitSectionCard(
                color: const Color(0xFF059669),
                icon: Icons.favorite_border,
                title: 'Interaction Details',
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _visitLabel('Meeting Done With'),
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
                                  horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: sel
                                    ? const Color(0xFF059669)
                                    : AppColors.grayLight,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: sel
                                        ? const Color(0xFF059669)
                                        : AppColors.border),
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
                                            : AppColors.textSecondary),
                                    const SizedBox(width: 5),
                                    Text(opt,
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: sel
                                                ? Colors.white
                                                : AppColors.text)),
                                  ]),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      _visitLabel('Activity Asked?'),
                      _visitYesNo(_activatedAsked,
                          (v) => setState(() => _activatedAsked = v)),
                      const SizedBox(height: 12),
                      _visitLabel('Sample Asked?'),
                      _visitYesNo(_sampleAsked,
                          (v) => setState(() => _sampleAsked = v)),
                      const SizedBox(height: 12),
                      _visitLabel('Sample Given?'),
                      _visitYesNo(_sampleGiven,
                          (v) => setState(() => _sampleGiven = v)),
                    ]),
              ),
              if (_sampleAsked == true)
                _visitSampleSection(
                  title: 'Sample Asked — Select Products',
                  color: const Color(0xFF7C3AED),
                  bgColor: const Color(0xFFF5F3FF),
                  borderColor: const Color(0xFFDDD6FE),
                  items: _askedItems,
                ),
              if (_sampleGiven == true)
                _visitSampleSection(
                  title: 'Sample Given — Select Products',
                  color: const Color(0xFF059669),
                  bgColor: const Color(0xFFF0FDF4),
                  borderColor: const Color(0xFFBBF7D0),
                  items: _givenItems,
                ),
              _visitSectionCard(
                color: const Color(0xFF7C3AED),
                icon: Icons.edit_note,
                title: 'Notes',
                child: TextField(
                  maxLines: 3,
                  onChanged: (v) => _visitNotes = v,
                  decoration: InputDecoration(
                    hintText: 'Samples, feedback, follow-up...',
                    hintStyle: const TextStyle(color: AppColors.grayMedium),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border)),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
              ),
              Row(children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    onPressed: _savingVisit ? null : _handleLogVisit,
                    icon: _savingVisit
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.check_circle,
                            color: Colors.white, size: 18),
                    label: Text(_savingVisit ? 'Saving…' : 'Log Visit',
                        style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        vertical: 14, horizontal: 18),
                    side: const BorderSide(color: AppColors.danger),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _savingVisit ? null : () => Navigator.pop(context),
                  child: const Text('Discard',
                      style: TextStyle(
                          color: AppColors.danger,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}
