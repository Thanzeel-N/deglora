import '../../widgets/page_filters.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/constants/app_colors.dart';
import '../../widgets/zoomable_visual_aid.dart';
import '../../providers/auth_provider.dart';
import '../../services/product_service.dart';
import '../../utils/product_priority_helper.dart';
import '../../utils/download_helper.dart';
import '../../utils/visual_aids.dart';
import '../../widgets/app_page_content.dart';

class ProductListScreen extends ConsumerStatefulWidget {
  const ProductListScreen({super.key});

  @override
  ConsumerState<ProductListScreen> createState() => _ProductListScreenState();
}

class _ProductListScreenState extends ConsumerState<ProductListScreen> {
  bool _showFilters = false;

  final _service = ProductService();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  List<dynamic> _items = [];
  bool _loading = false;
  bool _hasMore = true;
  int _page = 1;
  static const _pageSize = 30;
  Set<int> _pinnedProductIds = {};

  @override
  void initState() {
    super.initState();
    _loadPinned();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(reset: true);
    });
  }

  Future<void> _loadPinned() async {
    final userId = ref.read(authProvider).user?.id ?? 0;
    final pinned = await ProductPriorityHelper.getPinnedProducts(userId);
    if (mounted) {
      setState(() {
        _pinnedProductIds = pinned;
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    if (reset) {
      setState(() {
        _items = [];
        _page = 1;
        _hasMore = true;
      });
    }
    if (!_hasMore && !reset) return;

    // Cache-first: show cached results instantly on first reset load
    if (reset && _items.isEmpty) {
      final cached = await _service.getCachedSearchResults();
      if (cached != null && mounted) {
        final results = (cached['results'] as List?) ?? [];
        final userId = ref.read(authProvider).user?.id ?? 0;
        final pinned = await ProductPriorityHelper.getPinnedProducts(userId);
        setState(() {
          _pinnedProductIds = pinned;
          _items = ProductPriorityHelper.sortGlobalProducts(pinned, results);
          _hasMore = cached['next'] != null;
        });
      }
    }

    setState(() => _loading = true);
    try {
      final data = await _service.searchCached(
        q: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
        page: reset ? 1 : _page,
        pageSize: _pageSize,
      );
      final results = (data['results'] as List?) ?? [];

      final userId = ref.read(authProvider).user?.id ?? 0;
      final pinned = await ProductPriorityHelper.getPinnedProducts(userId);

      setState(() {
        _pinnedProductIds = pinned;
        if (reset) {
          _items = ProductPriorityHelper.sortGlobalProducts(pinned, results);
        } else {
          final combined = [..._items, ...results];
          _items = ProductPriorityHelper.sortGlobalProducts(pinned, combined);
        }
        _page = (reset ? 1 : _page) + 1;
        _hasMore = data['next'] != null;
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Products'),
        actions: [
          if (isOwner) ...[
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Add Product',
              onPressed: () async {
                await context.push('/product-form');
                _load(reset: true);
              },
            ),
          ],
          PageFilterButton(
              expanded: _showFilters,
              onPressed: () => setState(() => _showFilters = !_showFilters)),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(children: [
        PageFilterPanel(
            expanded: _showFilters,
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: TextField(
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search productsâ€¦',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _load(reset: true);
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppColors.background,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _load(reset: true),
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 400), () {
                    _load(reset: true);
                  });
                },
              ),
            )),
        const Divider(height: 1),
        Expanded(
          child: _loading && _items.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
                  ? const Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.medication_outlined,
                          size: 52, color: AppColors.grayMedium),
                      SizedBox(height: 12),
                      Text('No products found',
                          style: TextStyle(
                              fontSize: 16, color: AppColors.textSecondary)),
                    ]))
                  : NotificationListener<ScrollNotification>(
                      onNotification: (s) {
                        if (s.metrics.pixels >=
                                s.metrics.maxScrollExtent - 200 &&
                            _hasMore &&
                            !_loading) {
                          _load();
                        }
                        return false;
                      },
                      child: RefreshIndicator(
                        onRefresh: () => _load(reset: true),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: _items.length + (_hasMore ? 1 : 0),
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            if (i == _items.length) {
                              return const Center(
                                  child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(),
                              ));
                            }
                            final p = _items[i] as Map<String, dynamic>;
                            final pid = p['id'] as int? ?? 0;
                            return _ProductCard(
                              product: p,
                              isPinned: _pinnedProductIds.contains(pid),
                              onPinToggle: () async {
                                final userId =
                                    ref.read(authProvider).user?.id ?? 0;
                                final newStatus = await ProductPriorityHelper
                                    .togglePinProduct(userId, pid);
                                if (mounted) {
                                  setState(() {
                                    if (newStatus) {
                                      _pinnedProductIds.add(pid);
                                    } else {
                                      _pinnedProductIds.remove(pid);
                                    }
                                    _items = ProductPriorityHelper
                                        .sortGlobalProducts(
                                            _pinnedProductIds, _items);
                                  });
                                }
                              },
                              onTap: () async {
                                await context.push('/product/${p['id']}');
                                _load(reset: true);
                              },
                            );
                          },
                        ),
                      ),
                    ),
        ),
      ]),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  final Map<String, dynamic> product;
  final VoidCallback onTap;
  final bool isPinned;
  final VoidCallback? onPinToggle;

  const _ProductCard({
    required this.product,
    required this.onTap,
    this.isPinned = false,
    this.onPinToggle,
  });

  void _showVisualAid(BuildContext context) {
    final aids = productVisualAids(product);
    if (aids.isEmpty) return;

    final name = product['name'] as String? ?? 'Visual Aid';
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => _MultiAidDialog(aids: aids, title: name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawAids = productVisualAids(product);
    final aidCount = rawAids.length;
    final hasVisualAid = aidCount > 0;

    String? visualAidUrl;
    if (rawAids.isNotEmpty) {
      for (final aid in rawAids) {
        final url = aid['image_url'] as String? ?? aid['url'] as String?;
        if (url != null && url.isNotEmpty) {
          visualAidUrl = url;
          break;
        }
      }
    }
    visualAidUrl ??= (product['visual_aid_url'] as String? ??
        product['image_url'] as String?);
    if (visualAidUrl != null && visualAidUrl.isEmpty) {
      visualAidUrl = null;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
          ],
        ),
        child: Row(children: [
          GestureDetector(
            onTap: hasVisualAid ? () => _showVisualAid(context) : null,
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                  color: AppColors.primaryLight, shape: BoxShape.circle),
              clipBehavior: Clip.antiAlias,
              child: visualAidUrl != null
                  ? CachedNetworkImage(
                      imageUrl: visualAidUrl,
                      fit: BoxFit.cover,
                      placeholder: (ctx, url) => const Icon(
                        Icons.medication_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                      errorWidget: (ctx, url, err) => const Icon(
                        Icons.medication_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                    )
                  : const Icon(
                      Icons.medication_rounded,
                      color: AppColors.primary,
                      size: 22,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(product['name'] as String? ?? '',
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text)),
              if (product['mrp'] != null) ...[
                const SizedBox(height: 2),
                Text('MRP: â‚¹${product['mrp']}',
                    style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500)),
              ],
              if (hasVisualAid) ...[
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: () => _showVisualAid(context),
                  child: Row(children: [
                    const Icon(Icons.image_outlined,
                        size: 13, color: AppColors.primary),
                    const SizedBox(width: 3),
                    Text(
                        aidCount > 1
                            ? 'View $aidCount Visual Aids'
                            : 'View Visual Aid',
                        style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600)),
                  ]),
                ),
              ],
            ]),
          ),
          if (hasVisualAid)
            IconButton(
              icon: const Icon(Icons.download_rounded,
                  color: AppColors.primary, size: 22),
              tooltip: 'Download Visual Aid',
              onPressed: () {
                downloadVisualAids(
                    context,
                    productVisualAids(product)
                        .map((a) => a['image_url'] as String)
                        .toList(),
                    productName: product['name'] as String?);
              },
            ),
          if (onPinToggle != null)
            IconButton(
              icon: Icon(
                isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                color: isPinned ? AppColors.primary : AppColors.grayMedium,
                size: 20,
              ),
              onPressed: onPinToggle,
            ),
          const Icon(Icons.chevron_right, color: AppColors.grayMedium),
        ]),
      ),
    );
  }
}

// â”€â”€â”€ Multi-aid viewer dialog (used from list) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _MultiAidDialog extends StatefulWidget {
  final List<Map<String, dynamic>> aids;
  final String title;
  const _MultiAidDialog({required this.aids, required this.title});

  @override
  State<_MultiAidDialog> createState() => _MultiAidDialogState();
}

class _MultiAidDialogState extends State<_MultiAidDialog> {
  late int _current;
  late PageController _pageCtrl;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _current = 0;
    _pageCtrl = PageController();
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caption = (widget.aids[_current]['caption'] as String?) ?? '';
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: Stack(
        children: [
          PageView.builder(
            controller: _pageCtrl,
            physics: _isZoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: widget.aids.length,
            onPageChanged: (i) => setState(() {
              _current = i;
              _isZoomed = false;
            }),
            itemBuilder: (ctx, i) {
              final url = widget.aids[i]['image_url'] as String? ??
                  widget.aids[i]['url'] as String? ??
                  '';
              return ZoomableVisualAid(
                imageProvider: CachedNetworkImageProvider(url),
                active: i == _current,
                onZoomChanged: (zoomed) {
                  if (mounted && i == _current)
                    setState(() => _isZoomed = zoomed);
                },
              );
            },
          ),
          Positioned(
            top: 48,
            right: 16,
            child: GestureDetector(
              onTap: () => Navigator.pop(context),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                    color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close, color: Colors.white, size: 22),
              ),
            ),
          ),
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Column(children: [
              if (caption.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20)),
                  child: Text(caption,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13)),
                ),
              if (widget.aids.length > 1)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    widget.aids.length,
                    (i) => Container(
                      width: i == _current ? 18 : 6,
                      height: 6,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: i == _current ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          if (widget.aids.length > 1) ...[
            if (_current > 0)
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: () => _pageCtrl.previousPage(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                          color: Colors.black45, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_left,
                          color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),
            if (_current < widget.aids.length - 1)
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: () => _pageCtrl.nextPage(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                          color: Colors.black45, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_right,
                          color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
