import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../services/product_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_page_content.dart';

class ProductFormScreen extends ConsumerStatefulWidget {
  final int? id;
  const ProductFormScreen({super.key, this.id});

  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _mrpCtrl = TextEditingController();
  final _service = ProductService();

  // Existing aids from server: list of {id, image_url, caption}
  List<Map<String, dynamic>> _existingAids = [];
  // Newly picked images (not yet uploaded)
  final List<_PendingAid> _pendingAids = [];

  bool _loading = false;
  bool _saving = false;

  bool get _isEdit => widget.id != null;

  @override
  void initState() {
    super.initState();
    if (_isEdit) _loadProduct();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _mrpCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProduct() async {
    setState(() => _loading = true);
    try {
      final d = await _service.get(widget.id!);
      if (mounted) {
        _nameCtrl.text = d['name'] as String? ?? '';
        final mrp = d['mrp'];
        _mrpCtrl.text = mrp != null ? mrp.toString() : '';
        // Load visual_aids list
        final aids = d['visual_aids'];
        if (aids is List) {
          _existingAids = aids.whereType<Map<String, dynamic>>().toList();
        } else {
          // Fallback: old single visual_aid_url
          final url = d['visual_aid_url'] as String?;
          if (url != null && url.isNotEmpty) {
            _existingAids = [{'id': null, 'image_url': url, 'caption': ''}];
          }
        }
        setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickImages() async {
    final picker = ImagePicker();
    final List<XFile> imgs = await picker.pickMultiImage(imageQuality: 85);
    if (imgs.isNotEmpty) {
      setState(() {
        for (final img in imgs) {
          _pendingAids.add(_PendingAid(file: img));
        }
      });
    }
  }

  Future<void> _removeExisting(int index) async {
    final aid = _existingAids[index];
    if (!await confirmRemoval(context, title: 'Delete visual aid?',
        message: 'Delete this visual aid from the product album? This cannot be undone.',
        actionLabel: 'Delete')) return;
    final aidId = aid['id'];
    if (aidId != null) {
      try {
        await _service.deleteVisualAid(aidId as int);
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not delete visual aid. Please retry.')));
        return;
      }
    }
    if (mounted) setState(() => _existingAids.remove(aid));
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      // 1. Save product name + mrp
      final fields = <String, dynamic>{
        'name': _nameCtrl.text.trim(),
        if (_mrpCtrl.text.trim().isNotEmpty)
          'mrp': _mrpCtrl.text.trim(),
      };
      final formData = FormData.fromMap(fields);
      late final int productId;
      if (_isEdit) {
        await _service.update(widget.id!, formData);
        productId = widget.id!;
      } else {
        final res = await _service.create(formData);
        productId = res['id'] as int;
      }

      // 2. Upload pending visual aids one by one
      for (final pending in _pendingAids) {
        final bytes = await pending.file.readAsBytes();
        final filename = pending.file.name.isNotEmpty
            ? pending.file.name
            : 'visual_aid.jpg';
        final aidForm = FormData.fromMap({
          'product': productId.toString(),
          'image': MultipartFile.fromBytes(bytes, filename: filename),
          if (pending.captionCtrl.text.trim().isNotEmpty)
            'caption': pending.captionCtrl.text.trim(),
        });
        await _service.addVisualAid(productId, aidForm);
      }

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        final msg = e is DioException
            ? (e.response?.data?.toString() ?? e.message ?? 'Unknown error')
            : e.toString();
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: AppColors.danger));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(_isEdit ? 'Edit Product' : 'Add Product')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : AppPageContent(child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // ── Product name ─────────────────────────────────
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 6)
                      ],
                    ),
                    child: Column(
                      children: [
                        TextFormField(
                          controller: _nameCtrl,
                          validator: (v) =>
                              (v?.trim().isEmpty ?? true) ? 'Name is required' : null,
                          decoration: InputDecoration(
                            labelText: 'Product Name',
                            prefixIcon: const Icon(Icons.medication_outlined, size: 18),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                            filled: true,
                            fillColor: AppColors.background,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _mrpCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) return null;
                            if (double.tryParse(v.trim()) == null) return 'Enter a valid price';
                            return null;
                          },
                          decoration: InputDecoration(
                            labelText: 'MRP (₹)',
                            prefixIcon: const Icon(Icons.currency_rupee, size: 18),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                            filled: true,
                            fillColor: AppColors.background,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Visual Aids ──────────────────────────────────
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      const Text('Visual Aids',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text)),
                      TextButton.icon(
                        onPressed: _pickImages,
                        icon: const Icon(Icons.add_photo_alternate_outlined,
                            size: 18),
                        label: const Text('Add Images'),
                        style: TextButton.styleFrom(
                            foregroundColor: AppColors.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Existing aids
                  ..._existingAids.asMap().entries.map((e) {
                    final i = e.key;
                    final aid = e.value;
                    final url = aid['image_url'] as String? ?? '';
                    final caption = aid['caption'] as String? ?? '';
                    return _AidTile(
                      key: ValueKey('existing_$i'),
                      imageWidget: CachedNetworkImage(imageUrl: url,
                        height: 80,
                        width: 80,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Container(
                            color: AppColors.grayLight,
                            width: 80,
                            height: 80,
                            child: const Icon(Icons.broken_image_outlined,
                                color: AppColors.grayMedium))),
                      captionHint: caption.isNotEmpty ? caption : 'Caption (optional)',
                      onRemove: () => _removeExisting(i),
                    );
                  }),

                  // Pending (new) aids
                  ..._pendingAids.asMap().entries.map((e) {
                    final i = e.key;
                    final pending = e.value;
                    return _AidTile(
                      key: ValueKey('pending_$i'),
                      imageWidget: FutureBuilder<Uint8List>(
                        future: pending.file.readAsBytes(),
                        builder: (context, snapshot) {
                          if (snapshot.hasData) {
                            return Image.memory(
                              snapshot.data!,
                              height: 80,
                              width: 80,
                              fit: BoxFit.cover,
                            );
                          }
                          return Container(
                            color: AppColors.grayLight,
                            width: 80,
                            height: 80,
                            child: const Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: AppColors.primary),
                              ),
                            ),
                          );
                        },
                      ),
                      captionHint: 'Caption (optional)',
                      captionCtrl: pending.captionCtrl,
                      onRemove: () async {
                        if (!await confirmRemoval(context, title: 'Remove selected visual aid?',
                            message: 'Remove this image from the upload list?')) return;
                        setState(() => _pendingAids.remove(pending));
                      },
                    );
                  }),

                  if (_existingAids.isEmpty && _pendingAids.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: AppColors.grayLight, width: 1.5),
                      ),
                      child: const Center(
                        child: Text('No visual aids yet. Tap "Add Images" above.',
                            style: TextStyle(
                                color: AppColors.textSecondary, fontSize: 13)),
                      ),
                    ),

                  const SizedBox(height: 24),
                  AppButton(
                    label: _isEdit ? 'Save Changes' : 'Create Product',
                    onPressed: _save,
                    isLoading: _saving,
                  ),
                ],
              ),
            )),
    );
  }
}

// ─── Helper classes ─────────────────────────────────────────────────────────

class _PendingAid {
  final XFile file;
  final TextEditingController captionCtrl = TextEditingController();
  _PendingAid({required this.file});
}

class _AidTile extends StatelessWidget {
  final Widget imageWidget;
  final String captionHint;
  final TextEditingController? captionCtrl;
  final VoidCallback onRemove;

  const _AidTile({
    super.key,
    required this.imageWidget,
    required this.captionHint,
    this.captionCtrl,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
        ],
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: imageWidget,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: captionCtrl != null
                ? TextField(
                    controller: captionCtrl,
                    decoration: InputDecoration(
                      hintText: captionHint,
                      hintStyle: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13),
                  )
                : Text(captionHint,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onRemove,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: const BoxDecoration(
                  color: Color(0xFFFFEBEB), shape: BoxShape.circle),
              child: const Icon(Icons.close,
                  color: AppColors.danger, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}
