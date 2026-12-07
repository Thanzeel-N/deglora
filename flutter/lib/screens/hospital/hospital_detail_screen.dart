import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../services/hospital_service.dart';
import '../../services/product_service.dart';
import '../../utils/helpers.dart';
import '../../widgets/app_page_content.dart';

class HospitalDetailScreen extends StatefulWidget {
  final int id;
  const HospitalDetailScreen({super.key, required this.id});

  @override
  State<HospitalDetailScreen> createState() => _HospitalDetailScreenState();
}

class _HospitalDetailScreenState extends State<HospitalDetailScreen> {
  final _service = HospitalService();
  final _productService = ProductService();
  Map<String, dynamic>? _data;
  List<dynamic> _products = [];
  bool _loading = true;
  String _tab = 'doctors'; // doctors | products

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res1 = await _service.get(widget.id);
      final res2 = await _service.getProducts(widget.id);
      setState(() {
        _data = res1;
        _products = res2;
        _loading = false;
      });
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Hospital'),
        content: const Text('Are you sure you want to delete this hospital?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirm == true) {
      try {
        await _service.delete(widget.id);
        if (!mounted) return;
        context.pop();
      } catch (_) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete.')),
        );
      }
    }
  }

  Future<void> _openAddProduct() async {
    List<dynamic> allProducts = [];
    bool loadingProducts = false;
    String search = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            if (allProducts.isEmpty && !loadingProducts) {
              loadingProducts = true;
              _productService.list(params: {'page_size': 200}).then((res) {
                final existingIds =
                    _products.map((p) => p['id']).toSet();
                final prods = res;
                final filtered =
                    prods.where((p) => !existingIds.contains(p['id'])).toList();
                setModalState(() {
                  allProducts = filtered;
                  loadingProducts = false;
                });
              }).catchError((_) {
                setModalState(() => loadingProducts = false);
              });
            }
            final searchFiltered = search.isEmpty
                ? allProducts
                : allProducts.where((p) =>
                    (p['name'] as String? ?? '')
                        .toLowerCase()
                        .contains(search.toLowerCase())).toList();
            return Container(
              height: MediaQuery.of(context).size.height * 0.7,
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Add Product',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Search product…',
                      prefixIcon: const Icon(Icons.search, size: 18, color: AppColors.grayMedium),
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.grayLight,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    ),
                    onChanged: (v) => setModalState(() => search = v),
                  ),
                  const SizedBox(height: 10),
                  loadingProducts
                      ? const Center(child: CircularProgressIndicator())
                      : allProducts.isEmpty
                          ? const Center(child: Text('All products already added'))
                          : searchFiltered.isEmpty
                              ? const Center(child: Text('No products match'))
                              : Expanded(
                                  child: ListView.builder(
                                    itemCount: searchFiltered.length,
                                    itemBuilder: (c, i) {
                                      final p = searchFiltered[i];
                                      return ListTile(
                                        leading: const CircleAvatar(
                                            child: Icon(Icons.medication,
                                                color: AppColors.primary)),
                                        title: Text(p['name'] ?? ''),
                                        subtitle: p['manufacturer'] != null
                                            ? Text(p['manufacturer'] as String,
                                                style: const TextStyle(fontSize: 12))
                                            : null,
                                        trailing: IconButton(
                                          icon: const Icon(Icons.add_circle,
                                              color: AppColors.primary),
                                          onPressed: () async {
                                            Navigator.pop(ctx);
                                            try {
                                              await _service.addProduct(
                                                  widget.id, p['id'] as int);
                                              await _load();
                                            } catch (_) {
                                              if (mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(const SnackBar(
                                                        content:
                                                            Text('Failed to add')));
                                              }
                                            }
                                          },
                                        ),
                                      );
                                    },
                                  ),
                                )
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _removeProduct(Map<String, dynamic> raw) async {
    // Extract product info - handle both HospitalProductSerializer (nested)
    // and flat product data formats
    final prodDetail = (raw['product_detail'] as Map<String, dynamic>?) ?? raw;
    final productName = prodDetail['name'] as String? ?? 'this product';
    // 'product' field from HospitalProductSerializer holds the actual product ID,
    // fall back to 'id' for flat product data
    final productId = raw['product'] as int? ?? prodDetail['id'] as int? ?? raw['id'] as int;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove Product'),
        content: Text('Remove "$productName" from this hospital?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('Remove')),
        ],
      ),
    );
    if (confirm == true) {
      try {
        await _service.removeProduct(widget.id, productId);
        await _load();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Failed to remove product')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_data?['name'] as String? ?? 'Hospital'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context
                .push('/hospital-form?id=${widget.id}')
                .then((_) => _load()),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: AppColors.danger),
            onPressed: _delete,
          ),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(children: [
                  if (_loading) const LinearProgressIndicator(),
                  // ── Info card header ───────────────────────────────────
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _InfoCard(
                          data: _data ?? {},
                          doctorsCount: (_data?['doctors'] as List?)?.length ?? 0,
                          productsCount: _products.length,
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                  // ── Pill tab row ───────────────────────────────────
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Row(children: [
                      _pillTab(
                          'doctors',
                          Icons.people_outline,
                          'Doctors',
                          badge: (_data?['doctors'] as List?)?.length ?? 0),
                      const SizedBox(width: 8),
                      _pillTab(
                          'products',
                          Icons.medication_outlined,
                          'Products',
                          badge: _products.length),
                    ]),
                  ),
                  Container(height: 1, color: AppColors.border),
                  // ── Tab content ──────────────────────────────────────────
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _load,
                      child: switch (_tab) {
                        'products' => _buildProducts(),
                        _ => _buildDoctors(),
                      },
                    ),
                  ),
                ]),
      ),
    );
  }

  Widget _pillTab(String key, IconData icon, String label,
      {int badge = 0}) {
    final active = _tab == key;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = key),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? AppColors.primary : AppColors.grayLight,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 13,
                color: active ? Colors.white : AppColors.gray),
            const SizedBox(width: 4),
            Flexible(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : AppColors.text)),
            ),
            if (badge > 0) ...[
              const SizedBox(width: 4),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                    color: active
                        ? Colors.white.withValues(alpha: 0.3)
                        : AppColors.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10)),
                child: Text('$badge',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: active ? Colors.white : AppColors.primary)),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _buildDoctors() {
    final doctors = (_data?['doctors'] as List? ?? []);
    if (doctors.isEmpty) {
      return const Center(
          child: Text('No doctors at this hospital.',
              style: TextStyle(color: AppColors.textSecondary)));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      itemCount: doctors.length,
      itemBuilder: (_, i) {
        final d = doctors[i] as Map<String, dynamic>;
        return GestureDetector(
          onTap: () => context.push('/doctor/${d['id']}'),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 4)
              ],
            ),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                    color: AppColors.primaryLight,
                    shape: BoxShape.circle),
                child: const Icon(Icons.person,
                    color: AppColors.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d['name'] as String? ?? '',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: AppColors.text)),
                      if (d['specialization'] != null)
                        Text(d['specialization'] as String,
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary)),
                    ]),
              ),
              const Icon(Icons.chevron_right,
                  color: AppColors.grayMedium, size: 18),
            ]),
          ),
        );
      },
    );
  }

  Widget _buildProducts() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      children: [
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Products',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                TextButton.icon(
                  icon: const Icon(Icons.add_circle, color: AppColors.primary, size: 18),
                  label: const Text('Add', style: TextStyle(color: AppColors.primary)),
                  onPressed: _openAddProduct,
                ),
              ],
            ),
          ),
        if (_products.isEmpty)
          const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('No products associated.',
                    style: TextStyle(color: AppColors.textSecondary)),
              )),
        ..._products.map((p) {
          final raw = p as Map<String, dynamic>;
          // API may return nested product_detail (from HospitalProductSerializer)
          // or flat product data (from HospitalDetailSerializer)
          final prod = (raw['product_detail'] as Map<String, dynamic>?) ?? raw;
          // Get thumbnail: prefer first entry in visual_aids (new), fall back to legacy visual_aid_url
          String? imageUrl = prod['visual_aid_url'] as String? ?? prod['image_url'] as String?;
          if (imageUrl == null || imageUrl.isEmpty) {
            final rawAids = prod['visual_aids'];
            if (rawAids is List) {
              for (final aid in rawAids) {
                if (aid is Map) {
                  final url = aid['image_url'] as String? ?? aid['url'] as String?;
                  if (url != null && url.isNotEmpty) { imageUrl = url; break; }
                }
              }
            }
          }
          final productName = prod['name'] as String? ?? '';
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 4)
              ],
            ),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: imageUrl != null && imageUrl.isNotEmpty
                      ? CachedNetworkImage(imageUrl: imageUrl,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) =>
                              const ColoredBox(color: AppColors.grayLight,
                                child: Icon(Icons.medication,
                                    color: AppColors.gray, size: 24)))
                      : const ColoredBox(color: AppColors.grayLight,
                          child: Icon(Icons.medication,
                              color: AppColors.gray, size: 24)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(productName,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: AppColors.text)),
                      if (prod['manufacturer'] != null)
                        Text(prod['manufacturer'] as String,
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary)),
                    ]),
              ),
              if (prod['mrp'] != null)
                Text('₹${prod['mrp']}',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary)),
              IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                  tooltip: 'Remove Product',
                  onPressed: () => _removeProduct(raw),
                ),
            ]),
          );
        }),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final int doctorsCount;
  final int productsCount;
  const _InfoCard(
      {required this.data,
      required this.doctorsCount,
      required this.productsCount});

  @override
  Widget build(BuildContext context) {
    final address = data['address'] as String?;
    final contact = data['contact'] as String?;
    final createdAt = data['created_at'] as String?;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2))
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.local_hospital, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(data['name'] as String? ?? '',
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text)),
            ),
          ]),
          const Divider(height: 20),
          if (address != null && address.isNotEmpty)
            _Row(
                icon: Icons.location_on_outlined,
                label: 'Address',
                value: address),
          if (contact != null && contact.isNotEmpty)
            _Row(
                icon: Icons.phone_outlined,
                label: 'Contact',
                value: contact),
          _Row(
              icon: Icons.people_outline,
              label: 'Doctors',
              value: '$doctorsCount registered'),
          _Row(
              icon: Icons.medication_outlined,
              label: 'Products',
              value: '$productsCount linked'),
          if (createdAt != null)
            _Row(
                icon: Icons.calendar_today_outlined,
                label: 'Added On',
                value: formatDate(createdAt)),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _Row({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Icon(icon, size: 18, color: AppColors.gray),
          const SizedBox(width: 10),
          Text('$label: ',
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary)),
          Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.text,
                      fontWeight: FontWeight.w500))),
        ]),
      );
}
