import '../../widgets/confirm_removal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/constants/app_colors.dart';
import '../../widgets/zoomable_visual_aid.dart';
import '../../providers/auth_provider.dart';
import '../../services/product_service.dart';
import '../../utils/helpers.dart';
import '../../utils/download_helper.dart';
import '../../utils/visual_aids.dart';
import '../../widgets/app_page_content.dart';

// ─── Full-screen zoomable visual aid viewer ──────────────────────────────────────────

void _openVisualAidViewer(
    BuildContext context, List<Map<String, dynamic>> aids, int initialIndex) {
  showDialog(
    context: context,
    barrierColor: Colors.black,
    builder: (_) => _VisualAidViewerDialog(aids: aids, initialIndex: initialIndex),
  );
}

class _VisualAidViewerDialog extends StatefulWidget {
  final List<Map<String, dynamic>> aids;
  final int initialIndex;
  const _VisualAidViewerDialog({required this.aids, required this.initialIndex});

  @override
  State<_VisualAidViewerDialog> createState() => _VisualAidViewerDialogState();
}

class _VisualAidViewerDialogState extends State<_VisualAidViewerDialog> {
  late int _current;
  late PageController _pageCtrl;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _current = widget.initialIndex;
    _pageCtrl = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aid = widget.aids[_current];
    final caption = (aid['caption'] as String?) ?? '';
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: Stack(
        children: [
          // Paged zoomable images
          PageView.builder(
            controller: _pageCtrl,
            physics: _isZoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
            itemCount: widget.aids.length,
            onPageChanged: (i) => setState(() { _current = i; _isZoomed = false; }),
            itemBuilder: (ctx, i) {
              final url = widget.aids[i]['image_url'] as String? ??
                  widget.aids[i]['url'] as String? ?? '';
              return ZoomableVisualAid(
                imageProvider: CachedNetworkImageProvider(url),
                  active: i == _current,
                onZoomChanged: (zoomed) {
                  if (mounted && i == _current) setState(() => _isZoomed = zoomed);
                },
              );
            },
          ),
          // Close button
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
          // Page indicator + caption
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Column(
              children: [
                if (caption.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 6),
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(20)),
                    child: Text(caption,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13)),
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
                          color: i == _current
                              ? Colors.white
                              : Colors.white38,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Navigation arrows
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

class ProductDetailScreen extends ConsumerStatefulWidget {
  final int id;
  const ProductDetailScreen({super.key, required this.id});

  @override
  ConsumerState<ProductDetailScreen> createState() =>
      _ProductDetailScreenState();
}

class _ProductDetailScreenState extends ConsumerState<ProductDetailScreen> {
  final _service = ProductService();
  Map<String, dynamic>? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Cache-first: try cache to avoid spinner
    if (_data == null) {
      try {
        final cached = await _service.getCached(widget.id);
        if (mounted) setState(() { _data = cached; _loading = false; });
        return; // getCached already handles network-then-fallback
      } catch (_) {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }
    // Subsequent refreshes
    try {
      final d = await _service.getCached(widget.id);
      if (mounted) setState(() { _data = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmRemoval(
      context,
      title: 'Delete Product',
      message: 'Delete "${_data?['name'] ?? 'this product'}"? This cannot be undone.',
      actionLabel: 'Delete',
    );
    if (ok == true) {
      try {
        await _service.delete(widget.id);
        if (mounted) context.pop();
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not delete product. Please retry.')));
        }
      }
    }
  }

  List<Map<String, dynamic>> _getAids() {
    return productVisualAids(_data);
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(authProvider).isOwner;

    final name = _data?['name'] as String? ?? (_loading ? 'Loading...' : 'Unknown');
    final mrp = _data?['mrp'];
    final aids = _getAids();
    final thumbUrl = aids.isNotEmpty
        ? (aids.first['image_url'] as String? ?? aids.first['url'] as String?)
        : (_data?['visual_aid_url'] as String? ?? _data?['image_url'] as String?);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(name),
        actions: isOwner
            ? [
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    await context.push('/product-form?id=${widget.id}');
                    _load();
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  color: AppColors.danger,
                  onPressed: _delete,
                ),
              ]
            : null,
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
            // â”€â”€ Visual Aids section â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            if (aids.isNotEmpty) ...[
              Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Visual Aids (${aids.length})',
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text)),
                  TextButton.icon(
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Download album'),
                    onPressed: () => downloadVisualAids(context,
                      aids.map((a) => a['image_url'] as String).toList(),
                      productName: name),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 300, mainAxisExtent: 200,
                    mainAxisSpacing: 12, crossAxisSpacing: 12),
                  itemCount: aids.length,
                  itemBuilder: (ctx, i) {
                    final aid = aids[i];
                    final url = aid['image_url'] as String? ??
                        aid['url'] as String? ?? '';
                    final caption = (aid['caption'] as String?) ?? '';
                    return GestureDetector(
                      onTap: () =>
                          _openVisualAidViewer(context, aids, i),
                      child: Container(
                        width: 220,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black
                                    .withValues(alpha: 0.07),
                                blurRadius: 6)
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CachedNetworkImage(imageUrl: url,
                                  fit: BoxFit.contain,
                                  placeholder: (_, __) => const Center(child: CircularProgressIndicator()),
                                  errorWidget: (_, __, ___) =>
                                      Container(
                                          color: AppColors.grayLight,
                                          child: const Center(
                                              child: Icon(
                                            Icons
                                                .broken_image_outlined,
                                            color:
                                                AppColors.grayMedium,
                                            size: 36,
                                          )))),
                              // Bottom gradient with caption
                              Positioned(
                                bottom: 0,
                                left: 0,
                                right: 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 6),
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [
                                        Colors.black54,
                                        Colors.transparent
                                      ],
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      if (caption.isNotEmpty)
                                        Expanded(
                                          child: Text(caption,
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11),
                                              overflow:
                                                  TextOverflow.ellipsis),
                                        ),
                                      const Spacer(),
                                      const Icon(Icons.zoom_in,
                                          color: Colors.white,
                                          size: 16),
                                    ],
                                  ),
                                ),
                              ),
                              // Download button icon
                              Positioned(
                                top: 6,
                                left: 6,
                                child: IconButton.filled(
                                  tooltip: 'Download image ${i + 1}',
                                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                                  onPressed: () => downloadVisualAid(
                                    context,
                                    url,
                                    productName: _data?['name'] as String?,
                                    slideIndex: i,
                                    totalSlides: aids.length,
                                  ),
                                  icon: const Icon(Icons.download_rounded,
                                      color: Colors.white, size: 20),
                                ),
                              ),
                              // Index badge for multiple aids
                              if (aids.length > 1)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                    child: Text('${i + 1}/${aids.length}',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
              ),
              const SizedBox(height: 16),
            ],

            // â”€â”€ Info card â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 8)
                ],
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                            color: Color(0xFFEDE9FE),
                            shape: BoxShape.circle),
                        clipBehavior: Clip.antiAlias,
                        child: thumbUrl != null && thumbUrl.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: thumbUrl,
                                fit: BoxFit.cover,
                                placeholder: (_, __) => const Icon(
                                  Icons.medication_rounded,
                                  color: AppColors.secondary,
                                  size: 24,
                                ),
                                errorWidget: (_, __, ___) => const Icon(
                                  Icons.medication_rounded,
                                  color: AppColors.secondary,
                                  size: 24,
                                ),
                              )
                            : const Icon(Icons.medication_rounded,
                                color: AppColors.secondary, size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(name,
                              style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.text))),
                    ]),
                    const SizedBox(height: 12),
                    const Divider(height: 1),
                    const SizedBox(height: 10),                    if (mrp != null) ...[
                      Row(children: [
                        const Icon(Icons.currency_rupee,
                            size: 16, color: AppColors.textSecondary),
                        const SizedBox(width: 6),
                        Text(
                          'MRP: ₹${mrp.toString()}',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.text),
                        ),
                      ]),
                      const SizedBox(height: 8),
                    ],                    Row(children: [
                      Icon(
                        aids.isNotEmpty
                            ? Icons.image_outlined
                            : Icons.image_not_supported_outlined,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        aids.isNotEmpty
                            ? '${aids.length} visual aid${aids.length > 1 ? 's' : ''} attached'
                            : 'No visual aids',
                        style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    if (_data?['created_at'] != null)
                      Text(
                          'Added ${formatDate(_data!['created_at'] as String?)}',
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary)),
                  ]),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
