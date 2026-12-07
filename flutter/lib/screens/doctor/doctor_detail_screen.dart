import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../core/constants/app_colors.dart';
import '../../widgets/zoomable_visual_aid.dart';
import '../../widgets/confirm_removal.dart';
import '../../widgets/doctor_status_dialog.dart';
import '../../providers/auth_provider.dart';
import '../../services/doctor_service.dart';
import '../../services/visit_service.dart';
import '../../services/supervisor_service.dart';
import '../../services/product_service.dart';
import '../../utils/helpers.dart';
import '../../widgets/offline_banner.dart';
import '../../widgets/app_page_content.dart';
import '../../utils/product_priority_helper.dart';
import '../../utils/download_helper.dart';
import '../../utils/visual_aids.dart';
import '../../widgets/visit_log_modal.dart';
import 'prescribing_screen.dart';

class DoctorDetailScreen extends ConsumerStatefulWidget {
  final int id;
  final int? staffId;
  const DoctorDetailScreen({super.key, required this.id, this.staffId});

  @override
  ConsumerState<DoctorDetailScreen> createState() => _DoctorDetailScreenState();
}

class _DoctorDetailScreenState extends ConsumerState<DoctorDetailScreen> {
  final _service = DoctorService();
  final _visitService = VisitService();
  final _productService = ProductService();
  final _sampleService = SampleService();

  Map<String, dynamic>? _data;
  List<dynamic> _visits = [];
  List<dynamic> _samples = [];
  List<dynamic> _givenSamples = [];
  bool _loading = true;
  bool _updatingStatus = false;
  String _tab = 'products'; // products | visit_log | sample | prescribing
  List<int> _localProductOrder = [];
  bool _historyLoaded = false;
  bool _samplesLoaded = false;
  bool _visitProductsLoaded = false;
  bool _loadingProducts = false;
  bool _savingProducts = false;
  int _scopeVersion = 0;

  @override
  void didUpdateWidget(covariant DoctorDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.staffId != widget.staffId) {
      _scopeVersion++;
      _data = null;
      _visits = [];
      _samples = [];
      _givenSamples = [];
      _historyLoaded = false;
      _samplesLoaded = false;
      _tab = 'products';
      _load();
    }
  }

  // Visual Aid

  // Visit log Modal
  DateTime? _checkinTime;
  Map<String, dynamic>? _pendingProduct; // For promoted product
  List<Map<String, dynamic>> _productsShown = []; // Shown products
  
  // Doctor's products state
  List<dynamic> _visitProducts = [];
  bool _visualAidOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _load();
      }
    });
  }

  Future<void> _load() async {
    final version = _scopeVersion;
    setState(() => _loading = true);
    try {
      final d = await _service.get(widget.id, staffId: widget.staffId);
      final userId = widget.staffId ?? ref.read(authProvider).user?.id ?? 0;
      final order = await ProductPriorityHelper.getDoctorProductOrder(userId, widget.id);
      if (!mounted || version != _scopeVersion) return;
      setState(() {
        _data = d;
        _localProductOrder = order;
        _loading = false;
      });
    } catch (_) {
      if (mounted && version == _scopeVersion) setState(() => _loading = false);
    }
  }

  Future<void> _loadHistory() async {
    final version = _scopeVersion;
    try {
      final data =
          await _visitService.byDoctor(widget.id, extra: {'page_size': 50,
            if (widget.staffId != null) 'staff_id': widget.staffId});
      if (!mounted || version != _scopeVersion) return;
      setState(() {
        _visits = data is List ? data : (data['results'] ?? []);
        _historyLoaded = true;
      });
    } catch (_) {}
  }

  Future<void> _loadSamples() async {
    final version = _scopeVersion;
    try {
      final reqData = await _sampleService.list(
          params: {'doctor_id': widget.id, 'page_size': 50,
            if (widget.staffId != null) 'staff_id': widget.staffId});
      final givenData = await _sampleService.allGivenLogs(
          params: {'doctor_id': widget.id,
            if (widget.staffId != null) 'staff_id': widget.staffId});
      if (mounted && version == _scopeVersion) {
        setState(() {
          _samples = reqData.where((s) => s['status'] != 'fulfilled').toList();
          _givenSamples = givenData is List ? givenData : (givenData['results'] ?? []);
          _samplesLoaded = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadVisitProducts() async {
    final products = <dynamic>[];
    var page = 1;
    while (true) {
      final res = await _productService.search(page: page, pageSize: 200);
      products.addAll(res['results'] as List? ?? []);
      if (res['next'] == null) break;
      page++;
    }
    if (mounted) {
      setState(() {
        _visitProducts = products;
        _visitProductsLoaded = true;
      });
    }
  }

  /// Returns all image URLs for a product — checks visual_aids list first,
  /// then falls back to the legacy visual_aid_url field.
  List<String> _getProductImageUrls(Map<String, dynamic> p) {
    return productVisualAids(p).map((a) => a['image_url'] as String).toList();
  }

  String? _getProductThumbUrl(Map<String, dynamic> p) {
    final urls = _getProductImageUrls(p);
    return urls.isNotEmpty ? urls.first : null;
  }

  /// Opens a full-screen gallery for ALL preferred products, starting at [initialProductIndex].
  /// User can swipe left/right to move through each product's visual aid images,
  /// and product dots at the bottom allow jumping directly to any product.
  Future<void> _openVisualAidGallery(
      List<Map<String, dynamic>> products, int initialProductIndex) async {
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No preferred products')));
      return;
    }

    // Build a flat list of all images across all products
    final List<Map<String, dynamic>> flatImages = [];
    final List<int> productStartIndices = [];

    for (int pi = 0; pi < products.length; pi++) {
      productStartIndices.add(flatImages.length);
      final urls = _getProductImageUrls(products[pi]);
      if (urls.isEmpty) {
        // Placeholder so the product is still reachable via swipe
        flatImages.add({
          'productName': products[pi]['name'] ?? '',
          'url': null,
          'productIndex': pi,
        });
      } else {
        for (final url in urls) {
          flatImages.add({
            'productName': products[pi]['name'] ?? '',
            'url': url,
            'productIndex': pi,
          });
        }
      }
    }

    final clampedInit = initialProductIndex.clamp(0, products.length - 1);
    final startFlat = productStartIndices[clampedInit];

    // Check-in and mark initial product
    setState(() {
      _pendingProduct = products[clampedInit];
      if (!_productsShown.any((p) => p['id'] == products[clampedInit]['id'])) {
        _productsShown.add(products[clampedInit]);
      }
      _checkinTime ??= DateTime.now();
      _visualAidOpen = true;
    });

    try {
      await Navigator.of(context).push(
        PageRouteBuilder(
          opaque: true,
          barrierColor: Colors.black,
          pageBuilder: (c, animation, secondaryAnimation) {
            return _VisualAidGalleryPage(
              flatImages: flatImages,
              products: products,
              productStartIndices: productStartIndices,
              initialPage: startFlat,
              onProductChanged: (prod) {
                if (mounted) {
                  setState(() {
                    if (!_productsShown.any((pp) => pp['id'] == prod['id'])) {
                      _productsShown.add(prod);
                    }
                    _pendingProduct = prod;
                  });
                }
              },
            );
          },
          transitionsBuilder: (c, animation, secondaryAnimation, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
    } finally {
      if (mounted) setState(() => _visualAidOpen = false);
    }
  }

  void _showAddProductPicker() async {
    if (_loadingProducts || _savingProducts) return;
    if (!_visitProductsLoaded) {
      setState(() => _loadingProducts = true);
      try {
        await _loadVisitProducts();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Could not load products. Please try again.'),
              action: SnackBarAction(label: 'Retry', onPressed: _showAddProductPicker),
            ),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _loadingProducts = false);
      }
    }
    if (!mounted) return;
    String search = '';
    final Set<int> selected = {};
    final existing = ((_data!['preferred_products'] ?? []) as List)
        .map((p) => p['id'] as int).toSet();
    bool saving = false;
    bool changed = false;
    String? saveError;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = _visitProducts.where((p) {
            if (existing.contains(p['id'] as int)) return false;
            if (search.isEmpty) return true;
            return (p['name'] as String? ?? '')
                .toLowerCase()
                .contains(search.toLowerCase());
          }).toList();
          return PopScope(
            canPop: !saving,
            child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Expanded(child: Text('Add Preferred Products',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                  IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Close product picker',
                      onPressed: saving ? null : () => Navigator.pop(ctx)),
                ]),
                TextField(
                  autofocus: true,
                  enabled: !saving,
                  onChanged: (v) => setBS(() => search = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: 'Search products...',
                    labelText: 'Search products',
                    filled: true,
                    fillColor: AppColors.grayLight,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.border)),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: _visitProducts.isEmpty
                      ? const Padding(padding: EdgeInsets.all(24), child: Text('No products available'))
                      : ListView(
                          shrinkWrap: true,
                          children: filtered.isEmpty
                              ? [const ListTile(title: Text('No products found'))]
                              : filtered.map((p) {
                                  final id = p['id'] as int;
                                  return CheckboxListTile(
                                    value: selected.contains(id),
                                    onChanged: saving ? null : (v) => setBS(() {
                                      if (v == true) {
                                        selected.add(id);
                                      } else {
                                        selected.remove(id);
                                      }
                                    }),
                                    title: Text(p['name'] ?? ''),
                                    controlAffinity: ListTileControlAffinity.leading,
                                    activeColor: AppColors.primary,
                                  );
                                }).toList(),
                        ),
                ),
                const SizedBox(height: 8),
                if (saveError != null)
                  Text(saveError!, style: const TextStyle(color: AppColors.danger)),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: selected.isEmpty || saving
                        ? null
                        : () async {
                            setBS(() { saving = true; saveError = null; });
                            for (final id in selected.toList()) {
                              try {
                                await _service.addPreferredProduct(widget.id, id, staffId: widget.staffId);
                                selected.remove(id);
                                existing.add(id);
                                changed = true;
                              } catch (_) {}
                            }
                            if (!ctx.mounted) return;
                            setBS(() {
                              saving = false;
                              if (selected.isNotEmpty) {
                                saveError = '${selected.length} product(s) could not be added. Please retry.';
                              }
                            });
                            if (selected.isEmpty) {
                              Navigator.pop(ctx);
                            }
                          },
                    child: Text(saving ? 'Adding products...' : selected.isEmpty
                        ? 'Select products above'
                        : 'Add ${selected.length} product${selected.length > 1 ? 's' : ''}'),
                  ),
                ),
                const SizedBox(height: 16),
              ]),
            ),
          ));
        },
      ),
    );
    if (mounted && changed) await _load();
  }

  Future<void> _removePreferredProduct(int productId, String name) async {
    if (_savingProducts) return;
    final confirm = await confirmRemoval(
      context,
      title: 'Remove Product',
      message: 'Remove "$name" from preferred products?',
      actionLabel: 'Remove',
    );
    if (confirm != true || !mounted) return;
    setState(() => _savingProducts = true);
    try {
      await _service.removePreferredProduct(widget.id, productId, staffId: widget.staffId);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to remove product')));
      }
    } finally {
      if (mounted) setState(() => _savingProducts = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_data == null) {
      return const Scaffold(body: Center(child: Text('Not found')));
    }

    return PopScope(
      canPop: _checkinTime == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_visualAidOpen) return; // visual aid handles its own back
        showVisitLogModal(
          context,
          doctorId: widget.id,
          preloadedDoctorData: _data,
          productsShownInit: _productsShown,
          pendingProductInit: _pendingProduct,
        ).then((success) {
          if (mounted) {
            setState(() { _checkinTime = null; });
            context.pop();
          }
        });
      },
      child: Scaffold(
        backgroundColor: AppColors.grayLight,
        appBar: AppBar(
          title: const Text('Doctor detail'),
          actions: [
            IconButton(
              tooltip: 'Schedule Visit',
              icon: const Icon(Icons.calendar_month_outlined),
              onPressed: () =>
                  context.push('/schedule-visit?doctorId=${widget.id}'),
            ),
            if (_data?['can_edit'] != false)
              IconButton(
                tooltip: 'Edit Doctor',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => context
                    .push('/doctor-form?id=${widget.id}')
                    .then((_) => _load()),
              ),
            if (_data?['can_edit'] != false)
              IconButton(
                tooltip: 'Delete Doctor',
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                onPressed: () async {
                  if (!await confirmRemoval(
                    context,
                    title: 'Delete doctor?',
                    message:
                        'Delete "${_data?['name'] ?? 'this doctor'}" and its associated records? This cannot be undone.',
                    actionLabel: 'Delete',
                  )) return;
                  try {
                    await _service.delete(widget.id);
                    if (context.mounted) context.pop();
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Could not delete doctor. Please retry.'),
                        ),
                      );
                    }
                  }
                },
              ),
          ],
        ),
        body: OfflineBanner(
          child: AppPageContent(
            maxWidth: 960,
            child: Column(
              children: [
                _buildHeroHeaderCard(),
                Expanded(
                  child: _tab == 'prescribing'
                      ? PrescribingScreen(
                          key: ValueKey('${widget.id}:${widget.staffId}'),
                          doctorId: widget.id,
                          staffId: widget.staffId,
                          embedded: true,
                          allowCreate: widget.staffId == null ||
                              widget.staffId == ref.read(authProvider).user?.id,
                        )
                      : RefreshIndicator(
                          onRefresh: () async {
                            await _load();
                            await _loadHistory();
                            await _loadSamples();
                          },
                          child: switch (_tab) {
                            'visit_log' => _buildVisitLog(),
                            'sample' => _buildSamples(),
                            // Older APIs already allow product edits for accessible doctors.
                            _ => _buildProducts(
                                _data?['can_edit_products'] != false),
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Widget _buildHeroHeaderCard() {
    final name = (_data!['name'] as String? ?? '').trim();
    final initials = _initials(name);
    final isActive = (_data!['is_active'] as bool?) != false;
    final spec = (_data!['specialization'] as String?)?.trim() ?? '';
    final hospital = (_data!['hospital_name'] as String?)?.trim() ?? '';
    final subtitleParts = <String>[
      if (spec.isNotEmpty) spec,
      if (hospital.isNotEmpty) hospital,
    ];
    final prodCount = ((_data!['preferred_products'] ?? []) as List).length;
    final sampleCount = _samples.length + _givenSamples.length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        final headerCard = Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: wide ? BorderRadius.circular(16) : null,
            border: wide
                ? Border.all(color: AppColors.border)
                : const Border(bottom: BorderSide(color: AppColors.border)),
            boxShadow: wide
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          clipBehavior: wide ? Clip.antiAlias : Clip.none,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                    wide ? 20 : 16, wide ? 18 : 14, wide ? 14 : 10, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: wide ? 54 : 46,
                      height: wide ? 54 : 46,
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Center(
                        child: initials.isNotEmpty
                            ? Text(
                                initials,
                                style: TextStyle(
                                  fontSize: wide ? 18 : 16,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primary,
                                ),
                              )
                            : const Icon(Icons.person,
                                size: 24, color: AppColors.primary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Dr. $name',
                                style: TextStyle(
                                  fontSize: wide ? 18 : 16,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.text,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? AppColors.success.withValues(alpha: 0.12)
                                      : Colors.orange.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  isActive ? 'Active' : 'Deactivated',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: isActive
                                        ? const Color(0xFF059669)
                                        : Colors.orange[900],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (subtitleParts.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              subtitleParts.join(' • '),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                          if (_data!['can_edit'] == false) ...[
                            const SizedBox(height: 3),
                            const Text(
                              'Shared doctor · previous records are read-only',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.blueGrey,
                              ),
                            ),
                          ],
                          if (_checkinTime != null) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.blue.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.timer,
                                      size: 12, color: Colors.blue),
                                  SizedBox(width: 4),
                                  Text(
                                    'Checked in',
                                    style: TextStyle(
                                      color: Colors.blue,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if ((_data?['activation_options'] as List? ?? []).isNotEmpty)
                      IconButton(
                        icon: Icon(
                          !isActive
                              ? Icons.play_circle_outline
                              : Icons.pause_circle_outline,
                          color: !isActive
                              ? Colors.green[700]
                              : Colors.orange[800],
                        ),
                        tooltip: !isActive
                            ? 'Reactivate Doctor'
                            : 'Deactivate Doctor',
                        onPressed: _updatingStatus
                            ? null
                            : () async {
                                setState(() => _updatingStatus = true);
                                try {
                                  final selection = await selectDoctorStatus(
                                    context,
                                    doctorName:
                                        _data!['name'] as String? ?? '',
                                    options: (_data!['activation_options']
                                            as List)
                                        .cast<Map<String, dynamic>>(),
                                    activate: _data!['is_active'] == false,
                                  );
                                  if (selection == null || !context.mounted) return;
                                  await _service.setActiveForStaff(
                                    widget.id,
                                    selection.staffIds,
                                    selection.isActive,
                                  );
                                  await _load();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Doctor status updated for selected staff.'),
                                      ),
                                    );
                                  }
                                } catch (_) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Failed to update doctor status.'),
                                      ),
                                    );
                                  }
                                } finally {
                                  if (mounted) {
                                    setState(() => _updatingStatus = false);
                                  }
                                }
                              },
                      ),
                  ],
                ),
              ),
              // Single-row underline tab bar
              Container(
                decoration: BoxDecoration(
                  color: wide ? const Color(0xFFFAF7F8) : Colors.white,
                  border:
                      const Border(top: BorderSide(color: AppColors.border)),
                ),
                child: LayoutBuilder(
                  builder: (ctx, tabConstraints) {
                    final compactTab = tabConstraints.maxWidth < 520;
                    return Row(
                      children: [
                        _underlineTab(
                          'products',
                          Icons.medication_outlined,
                          'Products',
                          badge: prodCount,
                          compact: compactTab,
                        ),
                        _underlineTab(
                          'visit_log',
                          Icons.summarize_outlined,
                          'Visit Log',
                          badge: _visits.length,
                          compact: compactTab,
                        ),
                        _underlineTab(
                          'sample',
                          Icons.card_giftcard_outlined,
                          'Sample',
                          badge: sampleCount,
                          compact: compactTab,
                        ),
                        _underlineTab(
                          'prescribing',
                          Icons.assignment_outlined,
                          'Prescribing',
                          compact: compactTab,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );

        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: headerCard,
          );
        }
        return headerCard;
      },
    );
  }

  // ── Stat bubble helper ─────────────────────────────────────────────────────
  Widget _statBubble(
      IconData icon, String value, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.grayLight,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w800, color: color)),
        ),
        const SizedBox(height: 2),
        Text(label.replaceAll('\n', ' '),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
      ]),
    );
  }

  Widget _underlineTab(
    String key,
    IconData icon,
    String label, {
    int badge = 0,
    required bool compact,
  }) {
    final active = _tab == key;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _tab = key);
          if (key == 'visit_log' && !_historyLoaded) {
            _loadHistory();
          } else if (key == 'sample' && !_samplesLoaded) {
            _loadSamples();
          }
        },
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 4 : 10, vertical: compact ? 8 : 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? AppColors.primary : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: compact
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          icon,
                          size: 16,
                          color: active
                              ? AppColors.primary
                              : AppColors.textSecondary,
                        ),
                        if (badge > 0)
                          Positioned(
                            right: -12,
                            top: -5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: active
                                    ? AppColors.primary
                                    : AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$badge',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: active
                                      ? Colors.white
                                      : AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                          color: active
                              ? AppColors.primary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 15,
                      color: active
                          ? AppColors.primary
                          : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w600,
                          color: active
                              ? AppColors.primary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    if (badge > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: active
                              ? AppColors.primary
                              : AppColors.primaryLight,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$badge',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: active ? Colors.white : AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Tab: Products
  // ───────────────────────────────────────────────────────────────────────────
  Widget _buildProducts(bool canEditProducts) {
    final rawProds = ((_data!['preferred_products'] ?? []) as List);
    final prods = ProductPriorityHelper.sortDoctorProducts(_localProductOrder, rawProds);

    // ── Compute visit stats ────────────────────────────────────────────────
    final shownProductIds = <int>{};
    int samplesAskedVisits = 0;
    int samplesGivenVisits = 0;
    for (final v in _visits) {
      final vm = v as Map<String, dynamic>;
      final shown = (vm['products_shown_detail'] as List?) ?? [];
      for (final p in shown) {
        final id = (p as Map)['id'];
        if (id != null) shownProductIds.add(id as int);
      }
      if (vm['sample_asked'] == true) samplesAskedVisits++;
      if (vm['sample_given'] == true) samplesGivenVisits++;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        // ── Stats card ────────────────────────────────────────────────────
        if (_visits.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: LayoutBuilder(builder: (context, constraints) {
              final stacked = constraints.maxWidth < 280 || MediaQuery.textScalerOf(context).scale(12) > 18;
              final cards = [
                _statBubble(Icons.visibility_outlined, '${shownProductIds.length}', 'Products shown', AppColors.primary),
                _statBubble(Icons.help_outline, '$samplesAskedVisits', 'Samples asked', const Color(0xFF7C3AED)),
                _statBubble(Icons.card_giftcard_outlined, '$samplesGivenVisits', 'Samples given', const Color(0xFF059669)),
              ];
              return Wrap(spacing: 8, runSpacing: 8, children: [
                for (final card in cards) SizedBox(
                  width: stacked ? constraints.maxWidth : (constraints.maxWidth - 16) / 3,
                  child: card),
              ]);
            }),
          ),

        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Preferred Products',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (prods.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => _showReorderBottomSheet(prods),
                      icon: const Icon(Icons.sort_rounded, size: 16),
                      label: const Text('Arrange'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: const BorderSide(color: AppColors.border),
                        backgroundColor: Colors.white,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  if (prods.isNotEmpty && canEditProducts)
                    const SizedBox(width: 8),
                  if (canEditProducts)
                    ElevatedButton.icon(
                      onPressed: _loadingProducts || _savingProducts ? null : _showAddProductPicker,
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(_loadingProducts ? 'Loading...' : 'Add'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (prods.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text('No preferred products added',
                style: TextStyle(color: AppColors.textSecondary)),
          )
        else
          ...prods.map((p) {
            final addedAt = p['added_at'] as String?;
            String addedLabel = '';
            if (addedAt != null) {
              try {
                final dt = DateTime.parse(addedAt).toLocal();
                addedLabel = 'Added ${dt.day} ${['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'][dt.month-1]} ${dt.year}';
              } catch (_) {}
            }
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 6,
                      offset: const Offset(0, 2))
                ],
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  final allProds = prods
                      .map((e) => e as Map<String, dynamic>)
                      .toList();
                  final idx = allProds.indexWhere((e) => e['id'] == p['id']);
                  _openVisualAidGallery(allProds, idx >= 0 ? idx : 0);
                },
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    // Leading image / icon
                    _getProductThumbUrl(p) != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: CachedNetworkImage(
                                imageUrl: _getProductThumbUrl(p)!,
                                width: 52, height: 52, fit: BoxFit.cover,
                                errorWidget: (ctx, url, error) => Container(
                                    width: 52, height: 52,
                                    decoration: BoxDecoration(
                                        color: AppColors.primaryLight,
                                        borderRadius: BorderRadius.circular(10)),
                                    child: const Icon(Icons.broken_image,
                                        color: AppColors.primary, size: 24))))
                        : Container(
                            width: 52, height: 52,
                            decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(10)),
                            child: const Icon(Icons.medical_services,
                                color: AppColors.primary)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p['name'] ?? '',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.text)),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (p['visual_aid_url'] != null || (p['visual_aids'] as List?)?.isNotEmpty == true)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.visibility, size: 11, color: AppColors.primary),
                                    SizedBox(width: 4),
                                    Text('Visual Aid',
                                        style: TextStyle(color: AppColors.primary, fontSize: 10, fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                            if (p['mrp'] != null)
                              Text('MRP ₹${p['mrp']}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        if (addedLabel.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(children: [
                            const Icon(Icons.calendar_today, size: 11, color: AppColors.grayMedium),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(addedLabel,
                                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                            ),
                          ]),
                        ],
                      ]),
                    ),
                    if (p['visual_aid_url'] != null || (p['visual_aids'] as List?)?.isNotEmpty == true)
                      IconButton(
                        icon: const Icon(Icons.download_rounded, color: AppColors.primary, size: 20),
                        tooltip: 'Download Visual Aid',
                        onPressed: () {
                          downloadVisualAids(context,
                              productVisualAids(p).map((a) => a['image_url'] as String).toList(),
                              productName: p['name'] as String?);
                        },
                      ),
                    if (canEditProducts) IconButton(
                      icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 20),
                      tooltip: 'Remove product',
                      onPressed: _savingProducts ? null : () => _removePreferredProduct(p['id'] as int, p['name'] as String? ?? ''),
                    ),
                  ]),
                ),
              ),
            );
          }),
      ],
    );
  }

  void _showReorderBottomSheet(List<dynamic> currentProducts) {
    final reorderList = List<dynamic>.from(currentProducts);
    
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateBottomSheet) {
            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Arrange Priority',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const Text(
                    'Drag and drop products to prioritize. The most needed products should be at the top.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ReorderableListView.builder(
                      itemCount: reorderList.length,
                      onReorder: (oldIndex, newIndex) {
                        setStateBottomSheet(() {
                          if (newIndex > oldIndex) {
                            newIndex -= 1;
                          }
                          final item = reorderList.removeAt(oldIndex);
                          reorderList.insert(newIndex, item);
                        });
                      },
                      itemBuilder: (ctx, i) {
                        final p = reorderList[i];
                        final name = p['name'] ?? '';
                        return ListTile(
                          key: ValueKey(p['id']),
                          leading: const Icon(Icons.drag_handle, color: AppColors.gray),
                          title: Text(
                            name,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.text,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primaryLight,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Priority ${i + 1}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () async {
                        final orderedIds = reorderList
                            .map((p) => p['id'] as int)
                            .toList();
                        final userId = widget.staffId ?? ref.read(authProvider).user?.id ?? 0;
                        await ProductPriorityHelper.saveDoctorProductOrder(
                          userId,
                          widget.id,
                          orderedIds,
                        );
                        if (mounted) {
                          setState(() {
                            _localProductOrder = orderedIds;
                          });
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Product priority updated.'),
                              backgroundColor: AppColors.success,
                            ),
                          );
                        }
                      },
                      child: const Text(
                        'Save Priority',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  // Tab: Visit Log
  // â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildVisitLog() {
    if (_visits.isEmpty) {
      return const Center(
          child: Text('No visits recorded',
              style: TextStyle(color: AppColors.textSecondary)));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: _visits.length,
      itemBuilder: (_, i) {
        final v = _visits[i] as Map<String, dynamic>;
        return GestureDetector(
          onTap: () => context.push('/visit/${v['id']}'),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(11)),
                child: const Icon(Icons.medical_services_outlined,
                    color: AppColors.primary, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(formatDateTime(v['visit_time'] ?? ''),
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  if (v['staff_name'] != null)
                    Text('by ${v['staff_name']}',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey)),
                  if (v['product_name'] != null)
                    Text('Promoted: ${v['product_name']}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary)),
                  if (v['notes'] != null &&
                      v['notes'].toString().isNotEmpty)
                    Text(v['notes'] as String,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey)),
                ]),
              ),
              const Icon(Icons.chevron_right,
                  color: AppColors.grayMedium, size: 16),
            ]),
          ),
        );
      },
    );
  }

  // â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  // Tab: Sample
  // â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildSamples() {
    if (_samples.isEmpty && _givenSamples.isEmpty) {
      return const Center(
          child: Text('No samples given or requested for this doctor.',
              style: TextStyle(color: AppColors.textSecondary)));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        if (_givenSamples.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8, top: 4),
            child: Text('SAMPLES GIVEN (${_givenSamples.length})',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0891B2),
                    letterSpacing: 0.5)),
          ),
          ..._givenSamples.map((item) {
            final g = item as Map<String, dynamic>;
            final dtStr = g['created_at'] as String? ?? '';
            final formattedDt = dtStr.isNotEmpty ? formatDate(dtStr) : '';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                      color: const Color(0xFFE0F2FE),
                      borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.check_circle_outline,
                      color: Color(0xFF0284C7), size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(g['product_name'] as String? ?? '—',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    Text('Qty given: ${g['quantity']} · By ${g['staff_name'] ?? 'Staff'}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary)),
                    if (formattedDt.isNotEmpty)
                      Text(formattedDt,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                  ]),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: const Color(0xFF059669).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8)),
                  child: const Text('GIVEN',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF059669))),
                ),
              ]),
            );
          }),
          const SizedBox(height: 12),
        ],
        if (_samples.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8, top: 4),
            child: Text('SAMPLES ASKED / REQUESTED (${_samples.length})',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                    letterSpacing: 0.5)),
          ),
          ..._samples.map((item) {
            final s = item as Map<String, dynamic>;
            final status = s['status'] as String? ?? '';
            Color statusColor = switch (status) {
              'approved' => AppColors.success,
              'rejected' => AppColors.danger,
              _ => const Color(0xFFD97706),
            };
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                      color: const Color(0xFFCFFAFE),
                      borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.card_giftcard,
                      color: Color(0xFF0891B2), size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(s['product_name'] as String? ?? '—',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    Text('Qty: ${s['quantity_requested'] ?? '—'}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary)),
                    Text('Asked by: ${s['staff_name'] ?? 'Staff #${s['staff']}'}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary)),
                    if (s['visit_date'] != null)
                      Text(formatDate(s['visit_date'] as String),
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                  ]),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8)),
                  child: Text(status.toUpperCase(),
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: statusColor)),
                ),
              ]),
            );
          }),
        ],
      ],
    );
  }
}

// ── Full-screen Visual Aid Gallery ──────────────────────────────────────────
// Each page gets its own TransformationController via a dedicated StatefulWidget,
// which ensures zoom is fully independent per page and has no lag.

class _VisualAidGalleryPage extends StatefulWidget {
  final List<Map<String, dynamic>> flatImages;
  final List<Map<String, dynamic>> products;
  final List<int> productStartIndices;
  final int initialPage;
  final void Function(Map<String, dynamic> prod) onProductChanged;

  const _VisualAidGalleryPage({
    required this.flatImages,
    required this.products,
    required this.productStartIndices,
    required this.initialPage,
    required this.onProductChanged,
  });

  @override
  State<_VisualAidGalleryPage> createState() => _VisualAidGalleryPageState();
}

class _VisualAidGalleryPageState extends State<_VisualAidGalleryPage> {
  late final PageController _pageCtrl;
  int _current = 0;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _current = widget.initialPage;
    _pageCtrl = PageController(initialPage: widget.initialPage);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.flatImages[_current];
    final pIdx = item['productIndex'] as int;
    final urls = widget.products[pIdx]['visual_aids'] is List
        ? (widget.products[pIdx]['visual_aids'] as List)
            .map((a) => (a is Map ? (a['image_url'] as String? ?? a['url'] as String?) : null))
            .whereType<String>()
            .toList()
        : <String>[];
    final legacyUrl = widget.products[pIdx]['visual_aid_url'] as String?;
    if (urls.isEmpty && legacyUrl != null && legacyUrl.isNotEmpty) urls.add(legacyUrl);
    final productTotal = urls.isEmpty ? 1 : urls.length;
    final imageInProduct = _current - widget.productStartIndices[pIdx] + 1;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // ── Main swipeable pages – each page owns its own zoom controller
            PageView.builder(
              controller: _pageCtrl,
              physics: _isZoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
              itemCount: widget.flatImages.length,
              onPageChanged: (i) {
                setState(() { _current = i; _isZoomed = false; });
                final newPIdx = widget.flatImages[i]['productIndex'] as int;
                widget.onProductChanged(widget.products[newPIdx]);
              },
              itemBuilder: (ctx, i) {
                final url = widget.flatImages[i]['url'] as String?;
                if (url == null) {
                  return Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.image_not_supported, color: Colors.white38, size: 64),
                      const SizedBox(height: 12),
                      Text(widget.flatImages[i]['productName'] as String,
                          style: const TextStyle(color: Colors.white54, fontSize: 16)),
                      const SizedBox(height: 6),
                      const Text('No visual aid for this product',
                          style: TextStyle(color: Colors.white38, fontSize: 13)),
                    ]),
                  );
                }
                // Independent zoom per page
                return ZoomableVisualAid(
                  imageProvider: CachedNetworkImageProvider(url),
                  active: i == _current,
                  onZoomChanged: (zoomed) {
                    if (mounted && i == _current) setState(() => _isZoomed = zoomed);
                  },
                );
              },
            ),
            // ── Close button
            Positioned(
              top: 12,
              right: 12,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 28),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),

            // ── Counter badge
            Positioned(
              top: 18,
              left: 0,
              right: 60,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Product ${pIdx + 1}/${widget.products.length}  •  Image $imageInProduct/$productTotal',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            ),

            // ── Left arrow
            if (_current > 0)
              Positioned(
                left: 8, top: 0, bottom: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: () => _pageCtrl.previousPage(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeInOut),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_left, color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),

            // ── Right arrow
            if (_current < widget.flatImages.length - 1)
              Positioned(
                right: 8, top: 0, bottom: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: () => _pageCtrl.nextPage(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeInOut),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_right, color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),

            // ── Bottom dots only (no text labels)
            if (widget.products.length > 1)
              Positioned(
                bottom: 20,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(widget.products.length, (pi) {
                    final active = pi == pIdx;
                    return GestureDetector(
                      onTap: () {
                        final target = widget.productStartIndices[pi];
                        _pageCtrl.animateToPage(target,
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeInOut);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: active ? 20 : 7,
                        height: 7,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: active ? Colors.white : Colors.white38,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
