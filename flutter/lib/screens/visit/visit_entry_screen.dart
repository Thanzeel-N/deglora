import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../widgets/confirm_removal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:dio/dio.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/visit_constants.dart';
import '../../services/doctor_service.dart';
import '../../services/visit_service.dart';
import '../../services/product_service.dart';
import '../../utils/location_utils.dart';
import '../../utils/image.dart';
import '../../widgets/offline_banner.dart';
import '../../services/supervisor_service.dart';
import '../../widgets/app_page_content.dart';

class VisitEntryScreen extends ConsumerStatefulWidget {
  final int? doctorId;
  const VisitEntryScreen({super.key, this.doctorId});

  @override
  ConsumerState<VisitEntryScreen> createState() => _VisitEntryScreenState();
}

class _VisitEntryScreenState extends ConsumerState<VisitEntryScreen> {
  final _doctorService = DoctorService();
  final _productService = ProductService();
  final _notesCtrl = TextEditingController();

  List<Map<String, dynamic>> _doctors = [];
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _myInventory = [];

  Map<String, dynamic>? _selectedDoctor;
  final List<Map<String, dynamic>> _selectedProducts = [];

  bool? _activatedAsked;
  bool? _sampleAsked;
  bool? _sampleGiven;
  final List<String> _meetingDoneWith = [];

  // Sample asked items: {product: Map, qty: int}
  final List<Map<String, dynamic>> _sampleItems = [];
  // Sample given items
  final List<Map<String, dynamic>> _givenItems = [];

  List<Map<String, dynamic>> _pendingRequests = [];
  final List<int> _selectedFulfillIds = [];
  bool _loadingPending = false;

  String? _imagePath;
  Uint8List? _imageBytes;
  bool _initializing = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadData();
    });
  }

  Future<void> _loadPendingRequests(int doctorId) async {
    setState(() => _loadingPending = true);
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
          _pendingRequests = List<Map<String, dynamic>>.from(list);
          _loadingPending = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingPending = false);
    }
  }

  Future<void> _loadData() async {
    try {
      final results = await Future.wait([
        _doctorService.listCached(),
        _productService.listCached(),
        SampleService().inventory().catchError((_) => <dynamic>[]),
      ]);
      _doctors = List<Map<String, dynamic>>.from(results[0]);
      _products = List<Map<String, dynamic>>.from(results[1]);
      _myInventory = List<Map<String, dynamic>>.from(results[2]);

      if (widget.doctorId != null) {
        _selectedDoctor = _doctors
            .where((d) => d['id'] == widget.doctorId)
            .firstOrNull;
        if (_selectedDoctor != null) {
          _loadPendingRequests(widget.doctorId!);
        }
      }
    } catch (_) {}
    setState(() => _initializing = false);
  }

  Future<void> _pickImage() async {
    final file = await pickImageFile();
    if (file != null) {
      final bytes = await file.readAsBytes();
      setState(() {
        _imagePath = file.path;
        _imageBytes = bytes;
      });
    }
  }

  void _toggleMeeting(String opt) {
    setState(() {
      if (_meetingDoneWith.contains(opt)) {
        _meetingDoneWith.remove(opt);
      } else {
        _meetingDoneWith.add(opt);
      }
    });
  }

  // ── Sample Items ───────────────────────────────────────────────
  void _addSampleItem(Map<String, dynamic> product, bool isGiven) {
    final list = isGiven ? _givenItems : _sampleItems;
    if (list.any((s) => s['product']['id'] == product['id'])) return;
    setState(() => list.add({'product': product, 'qty': 1}));
  }

  Future<void> _removeSampleItem(int productId, bool isGiven) async {
    if (!await confirmRemoval(
      context,
      title: 'Remove sample item?',
      message: 'Remove this product and quantity from the visit?',
    ))
      return;
    setState(() {
      if (isGiven) {
        _givenItems.removeWhere((s) => s['product']['id'] == productId);
      } else {
        _sampleItems.removeWhere((s) => s['product']['id'] == productId);
      }
    });
  }

  int _stockFor(int productId) {
    final inv = _myInventory.firstWhere(
      (i) => i['product'] == productId,
      orElse: () => <String, dynamic>{},
    );
    return inv['quantity'] as int? ?? 0;
  }

  void _updateQty(int productId, int delta, bool isGiven) {
    final list = isGiven ? _givenItems : _sampleItems;
    final stock = isGiven ? _stockFor(productId) : 999999;
    setState(() {
      for (int i = 0; i < list.length; i++) {
        if (list[i]['product']['id'] == productId) {
          final cur = list[i]['qty'] as int;
          final next = cur + delta;
          if (next >= 1) {
            if (isGiven && next > stock) {
              _snack('Insufficient stock — only $stock available');
            } else {
              list[i] = {...list[i], 'qty': next};
            }
          }
          break;
        }
      }
    });
  }

  // ── Submit ─────────────────────────────────────────────────────
  Future<void> _handleSubmit() async {
    if (_saving) return;
    if (_selectedDoctor == null) {
      _snack('Please select a doctor');
      return;
    }
    setState(() => _saving = true);

    try {
      final formData = FormData();
      formData.fields.add(MapEntry('doctor', '${_selectedDoctor!['id']}'));
      formData.fields.add(
        MapEntry('visit_time', DateTime.now().toUtc().toIso8601String()),
      );
      formData.fields.add(MapEntry('notes', _notesCtrl.text.trim()));

      // First selected product = main promoted product
      if (_selectedProducts.isNotEmpty) {
        formData.fields.add(
          MapEntry('product_promoted', '${_selectedProducts.first['id']}'),
        );
      }
      // All selected products sent as products_shown_ids
      for (final p in _selectedProducts) {
        formData.fields.add(MapEntry('products_shown_ids', '${p['id']}'));
      }
      if (_activatedAsked != null) {
        formData.fields.add(
          MapEntry('activated_asked', _activatedAsked! ? 'true' : 'false'),
        );
      }
      if (_sampleAsked != null) {
        formData.fields.add(
          MapEntry('sample_asked', _sampleAsked! ? 'true' : 'false'),
        );
      }
      if (_sampleGiven != null) {
        formData.fields.add(
          MapEntry('sample_given', _sampleGiven! ? 'true' : 'false'),
        );
      }
      if (_meetingDoneWith.isNotEmpty) {
        formData.fields.add(
          MapEntry('meeting_done_with', jsonEncode(_meetingDoneWith)),
        );
      }

      // GPS
      try {
        final pos = await LocationUtils.safeGetPosition();
        if (pos != null) {
          formData.fields.add(MapEntry('latitude', '${pos['latitude']}'));
          formData.fields.add(MapEntry('longitude', '${pos['longitude']}'));
        }
      } catch (_) {}

      // Image
      if (_imageBytes != null) {
        formData.files.add(
          MapEntry(
            'image_proof',
            MultipartFile.fromBytes(_imageBytes!, filename: 'visit_proof.jpg'),
          ),
        );
      } else if (_imagePath != null) {
        formData.files.add(
          MapEntry(
            'image_proof',
            await MultipartFile.fromFile(
              _imagePath!,
              filename: 'visit_proof.jpg',
            ),
          ),
        );
      }

      // Sample asked items
      if (_sampleAsked == true && _sampleItems.isNotEmpty) {
        formData.fields.add(
          MapEntry(
            'sample_asked_items',
            jsonEncode(
              _sampleItems
                  .map(
                    (s) => {
                      'product': s['product']['id'],
                      'quantity': s['qty'],
                    },
                  )
                  .toList(),
            ),
          ),
        );
      }
      // Sample given items
      if (_sampleGiven == true && _givenItems.isNotEmpty) {
        formData.fields.add(
          MapEntry(
            'sample_given_items',
            jsonEncode(
              _givenItems
                  .map(
                    (s) => {
                      'product': s['product']['id'],
                      'quantity': s['qty'],
                    },
                  )
                  .toList(),
            ),
          ),
        );
      }
      if (_sampleGiven == true && _selectedFulfillIds.isNotEmpty) {
        formData.fields.add(
          MapEntry('fulfill_request_ids', jsonEncode(_selectedFulfillIds)),
        );
      }

      final synced = await VisitService().create(formData);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            synced
                ? 'Visit logged successfully!'
                : 'Visit saved on this device. Upload pending.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
      context.pop();
    } catch (e) {
      String msg = e is StateError
          ? e.message.toString()
          : 'Failed to save visit.';
      if (e is DioException) {
        final d = e.response?.data;
        if (d is Map) {
          msg = d['detail'] as String? ?? d.values.first.toString();
        }
      }
      _snack(msg);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  // ── Build ──────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Log Visit')),
      body: OfflineBanner(
        child: _initializing
            ? const Center(child: CircularProgressIndicator())
            : AppPageContent(
                maxWidth: 840,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    // ── Section 1: Doctor & Product ──
                    _sectionCard(
                      color: AppColors.primary,
                      icon: Icons.person_outline,
                      title: 'Doctor & Product',
                      children: [
                        _label('Select Doctor'),
                        _dropdownTrigger(
                          text: _selectedDoctor != null
                              ? 'Dr. ${_selectedDoctor!['name']} — ${_selectedDoctor!['hospital_name'] ?? ''}'
                              : 'Select doctor...',
                          hasValue: _selectedDoctor != null,
                          onTap: () => _showSearchModal(
                            title: 'Select Doctor',
                            items: _doctors,
                            labelFn: (d) => 'Dr. ${d['name']}',
                            subFn: (d) => d['hospital_name'] as String? ?? '',
                            onSelect: (d) {
                              setState(() {
                                _selectedDoctor = d;
                                _selectedFulfillIds.clear();
                                _pendingRequests = [];
                              });
                              _loadPendingRequests(d['id'] as int);
                            },
                          ),
                        ),
                        _label('Products Promoted (select multiple)'),
                        if (_selectedProducts.isNotEmpty) ...[
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _selectedProducts.map((p) {
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primary,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      p['name'] as String,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: () => setState(
                                        () => _selectedProducts.removeWhere(
                                          (x) => x['id'] == p['id'],
                                        ),
                                      ),
                                      child: const Icon(
                                        Icons.cancel,
                                        size: 16,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 8),
                        ],
                        GestureDetector(
                          onTap: () => _showMultiProductPicker(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: AppColors.grayLight,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.medical_services_outlined,
                                  size: 18,
                                  color: AppColors.grayMedium,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _selectedProducts.isEmpty
                                        ? 'Tap to add products promoted...'
                                        : '${_selectedProducts.length} product(s) selected',
                                    style: TextStyle(
                                      color: _selectedProducts.isEmpty
                                          ? AppColors.grayMedium
                                          : AppColors.text,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.add_circle_outline,
                                  size: 18,
                                  color: AppColors.grayMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    // ── Section 2: Interaction ──
                    _sectionCard(
                      color: const Color(0xFF059669),
                      icon: Icons.favorite_border,
                      title: 'Interaction Details',
                      children: [
                        _label('Activity Asked?'),
                        _yesNoRow(
                          _activatedAsked,
                          (v) => setState(() => _activatedAsked = v),
                        ),
                        _label('Sample Asked?'),
                        _yesNoRow(
                          _sampleAsked,
                          (v) => setState(() => _sampleAsked = v),
                        ),
                        _label('Sample Given?'),
                        _yesNoRow(
                          _sampleGiven,
                          (v) => setState(() => _sampleGiven = v),
                        ),
                      ],
                    ),

                    // ── Sample Asked Products ──
                    if (_sampleAsked == true)
                      _sampleBox(
                        title: 'Sample Asked — Select Products',
                        color: AppColors.secondary,
                        bgColor: const Color(0xFFF5F3FF),
                        borderColor: const Color(0xFFDDD6FE),
                        items: _sampleItems,
                        isGiven: false,
                      ),

                    // ── Sample Given Products ──
                    if (_sampleGiven == true)
                      _sampleBox(
                        title: 'Sample Given — Select Products',
                        color: const Color(0xFF059669),
                        bgColor: const Color(0xFFF0FDF4),
                        borderColor: const Color(0xFFBBF7D0),
                        items: _givenItems,
                        isGiven: true,
                      ),

                    // ── Section 3: Notes & Proof ──
                    _sectionCard(
                      color: AppColors.secondary,
                      icon: Icons.edit_note,
                      title: 'Notes & Proof',
                      children: [
                        _label('Meeting Done With'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: meetingRoles.map((opt) {
                            final sel = _meetingDoneWith.contains(opt);
                            return GestureDetector(
                              onTap: () => _toggleMeeting(opt),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: sel
                                      ? AppColors.secondary
                                      : AppColors.grayLight,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: sel
                                        ? AppColors.secondary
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
                                      size: 16,
                                      color: sel
                                          ? Colors.white
                                          : AppColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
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
                        const SizedBox(height: 12),
                        _label('Notes'),
                        TextField(
                          controller: _notesCtrl,
                          maxLines: 3,
                          decoration: InputDecoration(
                            hintText: 'Any notes about this visit...',
                            hintStyle: const TextStyle(
                              color: AppColors.grayMedium,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: _pickImage,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: _imagePath != null
                                    ? AppColors.success
                                    : AppColors.border,
                                style: BorderStyle.solid,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  _imagePath != null
                                      ? Icons.check_circle
                                      : Icons.camera_alt_outlined,
                                  size: 28,
                                  color: _imagePath != null
                                      ? AppColors.success
                                      : AppColors.grayMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _imagePath != null
                                      ? 'Image attached'
                                      : 'Add Image Proof',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: _imagePath != null
                                        ? AppColors.success
                                        : AppColors.text,
                                  ),
                                ),
                                if (_imagePath == null)
                                  const Text(
                                    'Optional — tap to take/upload a photo',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // ── Submit ──
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _saving ? null : _handleSubmit,
                        icon: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.check_circle,
                                color: Colors.white,
                              ),
                        label: Text(
                          _saving ? 'Saving...' : 'Log Visit',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: MediaQuery.of(context).padding.bottom + 120,
                    ),
                  ],
                ),
                ),
              ),
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 6),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
        letterSpacing: 0.4,
      ),
    ),
  );

  Widget _sectionCard({
    required Color color,
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.07), blurRadius: 8),
      ],
    ),
    child: Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [color, Color.lerp(color, Colors.black, 0.15)!],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    ),
  );

  Widget _dropdownTrigger({
    required String text,
    required bool hasValue,
    required VoidCallback onTap,
  }) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.grayLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.person, size: 18, color: AppColors.grayMedium),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: hasValue ? AppColors.text : AppColors.grayMedium,
              ),
            ),
          ),
          const Icon(
            Icons.keyboard_arrow_down,
            size: 18,
            color: AppColors.grayMedium,
          ),
        ],
      ),
    ),
  );

  Widget _yesNoRow(bool? value, void Function(bool?) onChanged) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      children: [
        _yesNoBtn('Yes', true, value, onChanged, const Color(0xFF059669)),
        const SizedBox(width: 12),
        _yesNoBtn('No', false, value, onChanged, const Color(0xFFDC2626)),
      ],
    ),
  );

  Widget _yesNoBtn(
    String label,
    bool target,
    bool? value,
    void Function(bool?) onChanged,
    Color activeColor,
  ) => GestureDetector(
    onTap: () => onChanged(value == target ? null : target),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: value == target ? activeColor : AppColors.grayLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: value == target ? activeColor : AppColors.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            target ? Icons.check_circle : Icons.cancel,
            size: 18,
            color: value == target ? Colors.white : activeColor,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: value == target ? Colors.white : AppColors.text,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _sampleBox({
    required String title,
    required Color color,
    required Color bgColor,
    required Color borderColor,
    required List<Map<String, dynamic>> items,
    required bool isGiven,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 14),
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
              isGiven ? Icons.card_giftcard : Icons.help_outline,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(fontWeight: FontWeight.w700, color: color),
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
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
        // Items
        ...items.map((item) {
          final pid = item['product']['id'] as int;
          final name = item['product']['name'] as String;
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
                // - qty +
                GestureDetector(
                  onTap: () => _updateQty(pid, -1, isGiven),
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
                    style: TextStyle(fontWeight: FontWeight.w700, color: color),
                  ),
                ),
                GestureDetector(
                  onTap: () => _updateQty(pid, 1, isGiven),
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
                  onTap: () => _removeSampleItem(pid, isGiven),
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
        // Add product button
        GestureDetector(
          onTap: () => _showSampleProductPicker(isGiven, color),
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

  // ── Modals ─────────────────────────────────────────────────────

  void _showMultiProductPicker() {
    String search = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = _products.where((p) {
            if (search.isEmpty) return true;
            return (p['name'] as String).toLowerCase().contains(
              search.toLowerCase(),
            );
          }).toList();

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.75,
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Select Products Promoted',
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
                      hintText: 'Search products...',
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
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final p = filtered[i];
                        final selected = _selectedProducts.any(
                          (x) => x['id'] == p['id'],
                        );
                        return ListTile(
                          title: Text(p['name'] as String),
                          trailing: Icon(
                            selected
                                ? Icons.check_box
                                : Icons.check_box_outline_blank,
                            color: selected
                                ? AppColors.primary
                                : AppColors.grayMedium,
                          ),
                          onTap: () {
                            setState(() {
                              if (selected) {
                                _selectedProducts.removeWhere(
                                  (x) => x['id'] == p['id'],
                                );
                              } else {
                                _selectedProducts.add(p);
                              }
                            });
                            setBS(() {});
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        _selectedProducts.isEmpty
                            ? 'Done'
                            : 'Done (${_selectedProducts.length} selected)',
                        style: const TextStyle(color: Colors.white),
                      ),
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

  void _showSearchModal({
    required String title,
    required List<Map<String, dynamic>> items,
    required String Function(Map<String, dynamic>) labelFn,
    String Function(Map<String, dynamic>)? subFn,
    required void Function(Map<String, dynamic>) onSelect,
    bool allowNone = false,
    VoidCallback? onNone,
  }) {
    String search = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = items.where((i) {
            if (search.isEmpty) return true;
            final q = search.toLowerCase();
            return labelFn(i).toLowerCase().contains(q) ||
                (subFn != null && subFn(i).toLowerCase().contains(q));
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
                      Text(
                        title,
                        style: const TextStyle(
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
                      hintText: 'Search...',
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
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        if (allowNone)
                          ListTile(
                            title: const Text('None'),
                            onTap: () {
                              onNone?.call();
                              Navigator.pop(ctx);
                            },
                          ),
                        ...filtered.map(
                          (i) => ListTile(
                            title: Text(labelFn(i)),
                            subtitle: subFn != null
                                ? Text(
                                    subFn(i),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  )
                                : null,
                            onTap: () {
                              onSelect(i);
                              Navigator.pop(ctx);
                            },
                          ),
                        ),
                      ],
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

  void _showSampleProductPicker(bool isGiven, Color color) {
    String search = '';
    final existing = isGiven ? _givenItems : _sampleItems;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setBS) {
          final filtered = _products.where((p) {
            if (existing.any((s) => s['product']['id'] == p['id'])) {
              return false;
            }
            if (isGiven && _stockFor(p['id'] as int) <= 0) {
              return false;
            }
            if (search.isEmpty) return true;
            return (p['name'] as String).toLowerCase().contains(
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
                      Text(
                        isGiven
                            ? 'Add Sample Given Product'
                            : 'Add Sample Asked Product',
                        style: const TextStyle(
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
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.search,
                                  size: 32,
                                  color: AppColors.grayMedium,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  search.isNotEmpty
                                      ? 'No products match your search'
                                      : 'No products available',
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final p = filtered[i];
                              final stock = isGiven
                                  ? _stockFor(p['id'] as int)
                                  : null;
                              return ListTile(
                                title: Text(
                                  stock != null
                                      ? '${p['name']} (Stock: $stock)'
                                      : (p['name'] as String),
                                ),
                                trailing: Icon(Icons.add_circle, color: color),
                                onTap: () {
                                  _addSampleItem(p, isGiven);
                                  Navigator.pop(ctx);
                                },
                              );
                            },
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
}
