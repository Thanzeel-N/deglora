import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/product_service.dart';
import '../../services/supervisor_service.dart';
import '../../utils/helpers.dart';
import '../../utils/notification_service.dart';
import '../../utils/reports_pdf.dart';
import '../../utils/request_ordering.dart';
import '../../widgets/collapsible_filters.dart';
import '../../widgets/confirm_removal.dart';
import '../../widgets/quantity_input.dart';

const _statusCfg = {
  'pending': {
    'color': Color(0xFF9A5700),
    'bg': Color(0xFFFFF4DE),
    'label': 'Pending Owner',
  },
  'pending_supervisor': {
    'color': Color(0xFFC2410C),
    'bg': Color(0xFFFFEDD5),
    'label': 'Pending Sup',
  },
  'supervisor_approved': {
    'color': Color(0xFF0F766E),
    'bg': Color(0xFFCCFBF1),
    'label': 'Sup Approved',
  },
  'approved': {
    'color': Color(0xFF176B4A),
    'bg': Color(0xFFEAF7F0),
    'label': 'Approved',
  },
  'rejected': {
    'color': Color(0xFFB42335),
    'bg': Color(0xFFFFEEF0),
    'label': 'Rejected',
  },
  'fulfilled': {
    'color': Color(0xFF1D4ED8),
    'bg': Color(0xFFDBEAFE),
    'label': 'Given',
  },
};

class SampleRequestsScreen extends ConsumerStatefulWidget {
  const SampleRequestsScreen({super.key});

  @override
  ConsumerState<SampleRequestsScreen> createState() =>
      _SampleRequestsScreenState();
}

class _SampleRequestsScreenState extends ConsumerState<SampleRequestsScreen> {
  final _service = SampleService();

  // Owner state
  String _ownerTab =
      'requests'; // requests | doctor_asked | summary | inventory | given_log
  List<dynamic> _requests = [];
  List<dynamic> _summary = [];
  String _summarySearch = '';
  List<dynamic> _invSummary = [];
  List<dynamic> _ownerDoctorAsked = [];
  String _filter = 'all';
  bool _showFilters = false;
  String? _selectedStaffFilter;
  int? _expandedProductId;
  DateTime? _selectedReportDate;

  // Staff state
  String _staffTab =
      'inventory'; // inventory | summary | given_log | doctor_asked | asked_owner
  List<dynamic> _doctorAsked = [];
  List<dynamic> _ownerRequests = [];
  List<dynamic> _myInventory = [];
  List<dynamic> _weeklyDraftItems = [];
  String _sampleRequestDay = 'Monday';
  String? _lastSampleRequestDate;
  bool _notificationSent = false;
  String? _weeklyPeriod;
  bool? _submittedThisPeriod;

  bool _loading = true;

  // Given log modal
  Map<String, dynamic>? _givenLogProduct;
  List<dynamic> _givenLogItems = [];
  bool _givenLogLoading = false;
  bool _givenLogShowAll = false;

  // Given log tab
  List<dynamic> _allGivenLogs = [];
  bool _loadingGivenLogs = false;
  bool _givenLogsFetched = false;

  // Give modal (staff)
  Map<String, dynamic>? _giveModal;
  final _giveQtyCtrl = TextEditingController();
  bool _giving = false;

  // Approve/Reject modal (owner)
  final _actionQtyCtrl = TextEditingController();
  final _actionRemarksCtrl = TextEditingController();
  bool _actioning = false;

  // Bulk selection (owner requests tab)
  bool _selectMode = false;
  final Set<int> _selectedIds = {};
  bool _bulkActioning = false;

  // Assign stock modal (owner)
  List<dynamic> _staffList = [];
  List<dynamic> _allProducts = [];
  Map<String, dynamic>? _assignStaff;
  final List<Map<String, dynamic>> _assignItems = [];
  final _assignProductSearchCtrl = TextEditingController();
  bool _assigning = false;

  // Request from owner form (staff)
  List<dynamic> _products = [];
  final List<Map<String, dynamic>> _formItems = [];
  final _formNotesCtrl = TextEditingController();
  final _formSearchCtrl = TextEditingController();
  bool _formLoading = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _giveQtyCtrl.dispose();
    _actionQtyCtrl.dispose();
    _actionRemarksCtrl.dispose();
    _assignProductSearchCtrl.dispose();
    _formNotesCtrl.dispose();
    _formSearchCtrl.dispose();
    super.dispose();
  }

  bool get _isOwnerOrSup {
    final auth = ref.read(authProvider);
    return auth.isOwner || auth.isSupervisor;
  }

  bool get _hasActiveFilters =>
      _filter != 'all' ||
      _selectedStaffFilter != null ||
      _selectedReportDate != null ||
      _summarySearch.trim().isNotEmpty;

  String _getDateString(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  List<dynamic> get _filteredDoctorAsked {
    var list = _ownerDoctorAsked;
    if (_selectedReportDate != null) {
      list = list.where((e) {
        final dtStr =
            (e as Map<String, dynamic>)['created_at'] as String? ?? '';
        if (dtStr.isEmpty) return false;
        final dt = DateTime.tryParse(dtStr)?.toLocal();
        if (dt == null) return false;
        return dt.year == _selectedReportDate!.year &&
            dt.month == _selectedReportDate!.month &&
            dt.day == _selectedReportDate!.day;
      }).toList();
    }
    if (_selectedStaffFilter != null) {
      list = list
          .where(
            (e) =>
                ((e as Map<String, dynamic>)['staff_name'] as String?)
                    ?.trim() ==
                _selectedStaffFilter,
          )
          .toList();
    }
    return list;
  }

  void _clearFilters({bool reload = false}) {
    setState(() {
      _filter = 'all';
      _selectedStaffFilter = null;
      _selectedReportDate = null;
      _summarySearch = '';
    });
    if (reload) _load();
  }

  // ── Load ──────────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      if (_isOwnerOrSup) {
        final params = <String, dynamic>{'request_type': 'owner_request'};
        if (_filter != 'all' && _filter != 'pending') {
          params['status'] = _filter;
        }

        final daParams = <String, dynamic>{'request_type': 'doctor_asked'};
        if (_filter != 'all') daParams['status'] = _filter;

        final results = await Future.wait([
          _service.list(params: params),
          _service.summary(),
          _service.inventorySummary(),
          _service.list(params: daParams),
        ]);
        void sortReqs(List<dynamic> list) {
          list.sort((a, b) => compareRequests(a as Map, b as Map));
        }

        if (_filter == 'pending') {
          results[0].removeWhere(
            (r) => !{
              'pending',
              'pending_supervisor',
              'supervisor_approved',
            }.contains(r['status']),
          );
        }
        sortReqs(results[0]);
        sortReqs(results[3]);
        results[2].sort(
          (a, b) => (a['staff_name'] as String? ?? '').toLowerCase().compareTo(
                (b['staff_name'] as String? ?? '').toLowerCase(),
              ),
        );
        for (final s in results[2]) {
          if (s['products'] is List) {
            (s['products'] as List).sort(
              (a, b) =>
                  (a['product_name'] as String? ?? '').toLowerCase().compareTo(
                        (b['product_name'] as String? ?? '').toLowerCase(),
                      ),
            );
          }
        }
        setState(() {
          _requests = results[0];
          _summary = results[1];
          _invSummary = results[2];
          _ownerDoctorAsked = results[3];
          if (_selectedStaffFilter != null) {
            final hasStaff = _ownerDoctorAsked.any(
              (e) =>
                  (e['staff_name'] as String?)?.trim() == _selectedStaffFilter,
            );
            if (!hasStaff) _selectedStaffFilter = null;
          }
        });
      } else {
        final results = await Future.wait([
          _service.list(
            params: {'request_type': 'doctor_asked', 'status': 'pending'},
          ),
          _service.list(params: {'request_type': 'owner_request'}),
          _service.inventory(),
          _service.weeklyDraft(),
          _service.summary(),
        ]);
        void sortReqs(List<dynamic> list) {
          list.sort((a, b) => compareRequests(a as Map, b as Map));
        }

        sortReqs(results[0]);
        sortReqs(results[1]);
        results[2].sort(
          (a, b) => (a['product_name'] as String? ?? '')
              .toLowerCase()
              .compareTo((b['product_name'] as String? ?? '').toLowerCase()),
        );
        setState(() {
          _doctorAsked = results[0];
          _ownerRequests = results[1];
          _myInventory = results[2];
          _summary = results[4];
          if (results.length > 3 && results[3] is Map) {
            final draftData = results[3] as Map;
            final period = draftData['period_start']?.toString();
            if (period != _weeklyPeriod) {
              _weeklyPeriod = period;
              _notificationSent = false;
            }
            _weeklyDraftItems = (draftData['items'] as List?) ?? [];
            _sampleRequestDay =
                (draftData['sample_request_day'] as String?) ?? 'Monday';
            _lastSampleRequestDate =
                draftData['last_sample_request_date'] as String?;
            _submittedThisPeriod = draftData['submitted_this_period'] as bool?;
          }
        });
        _checkAndTriggerWeeklyNotification();
      }
    } catch (_) {
      // Keep existing data if reload fails.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _weeklyRequestDue {
    if (_submittedThisPeriod != null) return !_submittedThisPeriod!;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final day = days.indexWhere(
      (d) => d.toLowerCase() == _sampleRequestDay.toLowerCase(),
    );
    final start = today.subtract(
      Duration(days: (today.weekday - 1 - (day < 0 ? 0 : day)) % 7),
    );
    final last = DateTime.tryParse(_lastSampleRequestDate ?? '');
    return last == null || last.isBefore(start);
  }

  void _checkAndTriggerWeeklyNotification() {
    if (_notificationSent || _weeklyDraftItems.isEmpty || !_weeklyRequestDue) {
      return;
    }
    _notificationSent = true;
    NotificationService.showWeeklySampleRequisitionNotification(
      'Your weekly sample request is ready. Review and submit it for approval.',
    );
  }

  Widget _buildWeeklyRequisitionBanner() {
    if (!_weeklyRequestDue) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Weekly requisition · $_sampleRequestDay',
                      style: const TextStyle(
                        color: AppColors.text,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _weeklyDraftItems.isEmpty
                          ? 'No additional samples needed after current stock and pending requests.'
                          : '${_weeklyDraftItems.length} product sample request${_weeklyDraftItems.length == 1 ? '' : 's'} ready to review.',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _showWeeklyReviewModal,
            icon: const Icon(Icons.rate_review_outlined, size: 18),
            label: const Text('Review & Submit to Owner'),
          ),
        ],
      ),
    );
  }

  void _showWeeklyReviewModal() {
    final List<Map<String, dynamic>> items = _weeklyDraftItems
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final invalidItems = <Map<String, dynamic>>{};

    bool submitting = false;
    String? submissionError;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return PopScope(
            canPop: !submitting,
            child: AbsorbPointer(
              absorbing: submitting,
              child: Container(
                margin: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(ctx).bottom,
                ),
                height: (MediaQuery.sizeOf(ctx).height -
                        MediaQuery.viewInsetsOf(ctx).bottom) *
                    0.85,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: AppColors.border),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.inventory_2_outlined,
                            color: AppColors.primary,
                            size: 26,
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Review Weekly Requisition',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.text,
                                  ),
                                ),
                                Text(
                                  'Adjust quantities or add buffer stock before sending to owner',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(
                              Icons.close,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? const Center(
                              child: Text(
                                'No sample items added yet.',
                                style: TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(16),
                              itemCount: items.length,
                              itemBuilder: (ctx, idx) {
                                final item = items[idx];
                                final qty = (item['quantity_requested'] ??
                                    item['total_requested'] ??
                                    1) as int;
                                final stock = item['current_stock'] ?? 0;
                                final pending = item['pending_quantity'] ?? 0;
                                final breakdown =
                                    item['doctor_breakdown'] as String? ?? '';

                                return Container(
                                  key: ObjectKey(item),
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: AppColors.grayLight,
                                    border: Border.all(
                                      color: AppColors.border,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item['product_name'] ??
                                                  'Product #${item['product_id']}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 15,
                                                color: AppColors.text,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: AppColors.danger,
                                              size: 20,
                                            ),
                                            onPressed: () async {
                                              if (!await confirmRemoval(
                                                ctx,
                                                title: 'Remove sample request?',
                                                message:
                                                    'Remove ${item['product_name'] ?? 'this product'} from the weekly requisition?',
                                              )) {
                                                return;
                                              }
                                              setModalState(() {
                                                invalidItems.remove(item);
                                                items.remove(item);
                                              });
                                            },
                                          ),
                                        ],
                                      ),
                                      if (breakdown.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 4,
                                            bottom: 8,
                                          ),
                                          child: Text(
                                            'Doctor Requests: $breakdown',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.textSecondary,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 12,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.white,
                                              border: Border.all(
                                                color: AppColors.border,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'Current On-hand: $stock',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                          QuantityInput(
                                            key: ObjectKey(item),
                                            value: qty,
                                            onChanged: (value) =>
                                                setModalState(() {
                                              if (value == null) {
                                                invalidItems.add(item);
                                              } else {
                                                invalidItems.remove(item);
                                                item['quantity_requested'] =
                                                    value;
                                              }
                                            }),
                                          ),
                                        ],
                                      ),
                                      if (pending > 0)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 6),
                                          child: Text(
                                            'Already requested: $pending',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          top: BorderSide(color: AppColors.border),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              if (_products.isEmpty) {
                                try {
                                  final prodData =
                                      await ProductService().list();
                                  _products = prodData;
                                } catch (_) {}
                              }
                              if (!mounted) return;
                              showDialog(
                                context: context,
                                builder: (dCtx) => AlertDialog(
                                  title: const Text(
                                    'Add Extra Product',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  content: SizedBox(
                                    width: double.maxFinite,
                                    child: ListView.builder(
                                      shrinkWrap: true,
                                      itemCount: _products.length,
                                      itemBuilder: (_, pIdx) {
                                        final p = _products[pIdx]
                                            as Map<String, dynamic>;
                                        return ListTile(
                                          title: Text(
                                            p['name'] as String? ?? '',
                                          ),
                                          enabled: !items.any(
                                            (item) =>
                                                item['product_id'] == p['id'],
                                          ),
                                          onTap: () {
                                            Navigator.pop(dCtx);
                                            setModalState(() {
                                              items.add({
                                                'product_id': p['id'],
                                                'product_name': p['name'],
                                                'quantity_requested': 5,
                                                'current_stock': _stockFor(
                                                  p['id'] as int? ?? 0,
                                                ),
                                                'doctor_breakdown':
                                                    'Added manually for buffer stock',
                                              });
                                            });
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(dCtx),
                                      child: const Text('Cancel'),
                                    ),
                                  ],
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.add_shopping_cart,
                              size: 18,
                            ),
                            label: const Text(
                              'Add Another Product / Buffer Stock',
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (submissionError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                submissionError!,
                                style: const TextStyle(color: AppColors.danger),
                              ),
                            ),
                          FilledButton.icon(
                            onPressed: submitting ||
                                    items.isEmpty ||
                                    invalidItems.isNotEmpty
                                ? null
                                : () async {
                                    setModalState(() {
                                      submitting = true;
                                      submissionError = null;
                                    });
                                    try {
                                      for (final it in items) {
                                        if (it['quantity_requested'] == null) {
                                          it['quantity_requested'] =
                                              it['total_requested'] ?? 1;
                                        }
                                      }
                                      final result = await _service
                                          .submitBatchOwnerRequest(items);
                                      if ((result['created_count'] as int? ??
                                              0) ==
                                          0) {
                                        throw Exception(
                                          'No requests were created',
                                        );
                                      }
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      if (mounted) {
                                        setState(() {
                                          _staffTab = 'asked_owner';
                                          _submittedThisPeriod = true;
                                        });
                                      }
                                      NotificationService
                                          .clearWeeklySampleRequisitionNotification();
                                      if (mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Weekly requisition submitted to owner successfully!',
                                            ),
                                            backgroundColor: AppColors.success,
                                          ),
                                        );
                                      }
                                      _load();
                                    } catch (e) {
                                      if (e is DioException &&
                                          e.response?.statusCode == 409) {
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (!mounted) return;
                                        setState(() {
                                          _submittedThisPeriod = true;
                                          _staffTab = 'asked_owner';
                                        });
                                        NotificationService
                                            .clearWeeklySampleRequisitionNotification();
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'This week’s request was already submitted.',
                                            ),
                                          ),
                                        );
                                        _load();
                                        return;
                                      }
                                      if (mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Failed to submit requisition: $e',
                                            ),
                                          ),
                                        );
                                        if (ctx.mounted) {
                                          setModalState(() {
                                            submitting = false;
                                            submissionError =
                                                'Submission failed. Your edits are saved here; please retry.';
                                          });
                                        }
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: Text(
                              submitting
                                  ? 'Sending…'
                                  : 'Confirm & Send Request',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  int _stockFor(int productId) {
    for (final inv in _myInventory) {
      if (inv is Map && inv['product'] == productId) {
        return inv['quantity'] as int? ?? 0;
      }
    }
    return 0;
  }

  // ── Given Log ─────────────────────────────────────────────────────────────

  Future<void> _openGivenLog(Map<String, dynamic> inv, {int? staffId}) async {
    setState(() {
      _givenLogProduct = inv;
      _givenLogItems = [];
      _givenLogLoading = true;
      _givenLogShowAll = true;
    });
    _showGivenLogDialog();
    try {
      final productId =
          (inv['product'] as int?) ?? (inv['product_id'] as int?) ?? 0;
      final data = await _service.productGivenLog(productId, staffId: staffId);
      if (mounted) {
        setState(() {
          _givenLogItems = data;
          _givenLogLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _givenLogLoading = false);
    }
  }

  Future<void> _openStaffGivenLog(Map<String, dynamic> staffSummary) async {
    final staffId = staffSummary['staff_id'] as int? ?? 0;
    setState(() {
      _givenLogProduct = {
        'product_name':
            '${staffSummary['staff_name'] ?? 'Staff'} — Samples Given Log',
        'quantity': staffSummary['total_remaining'] ?? 0,
        'total_given': staffSummary['total_given'] ?? 0,
      };
      _givenLogItems = [];
      _givenLogLoading = true;
      _givenLogShowAll = true;
    });
    _showGivenLogDialog();
    try {
      final data = await _service.allGivenLogs(params: {'staff_id': staffId});
      if (mounted) {
        setState(() {
          _givenLogItems = data;
          _givenLogLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _givenLogLoading = false);
    }
  }

  // ── Give modal (staff) ────────────────────────────────────────────────────

  void _openGiveModal(Map<String, dynamic> item) {
    setState(() {
      _giveModal = item;
      _giveQtyCtrl.text = '${item['quantity_requested'] ?? 1}';
    });
    _showGiveDialog();
  }

  Future<void> _submitGive(BuildContext ctx) async {
    if (_giveModal == null) return;
    final qty = int.tryParse(_giveQtyCtrl.text) ?? 0;
    final stock = _stockFor(_giveModal!['product'] as int);
    if (qty <= 0) {
      ScaffoldMessenger.of(
        ctx,
      ).showSnackBar(const SnackBar(content: Text('Enter a valid quantity')));
      return;
    }
    if (stock < qty) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: Text('Insufficient stock — only $stock available'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    setState(() => _giving = true);
    try {
      await _service.action(_giveModal!['id'] as int, {
        'action': 'fulfill',
        'quantity_given': qty,
      });
      setState(() {
        _giveModal = null;
        _giving = false;
      });
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sample given!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (_) {
      setState(() => _giving = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Failed to give sample')));
      }
    }
  }

  // ── Action modal (owner) ──────────────────────────────────────────────────

  void _openActionModal(Map<String, dynamic> req, String type) {
    setState(() {
      _actionQtyCtrl.text = '${req['quantity_requested'] ?? 1}';
      _actionRemarksCtrl.clear();
    });
    _showActionDialog(req, type);
  }

  // ── Assign stock modal (owner) ────────────────────────────────────────────

  Future<void> _openAssignModal() async {
    setState(() {
      _assignItems.clear();
      _assignStaff = null;
      _assignProductSearchCtrl.clear();
    });
    _showAssignDialog();
    try {
      final results = await Future.wait([
        SupervisorService().staffList(),
        ProductService().list(),
      ]);
      if (mounted) {
        setState(() {
          _staffList = ((results[0] as List)
              .where((s) => s['role'] == 'staff')
              .toList());
          _allProducts = results[1] as List;
        });
      }
    } catch (_) {}
  }

  Future<void> _submitAssign(BuildContext ctx) async {
    if (_assignStaff == null || _assignItems.isEmpty) return;
    setState(() => _assigning = true);
    try {
      for (final item in _assignItems) {
        final qty = int.tryParse(item['qty'] as String? ?? '1') ?? 0;
        if (qty > 0) {
          await _service.assignStock({
            'staff': _assignStaff!['id'],
            'product': (item['product'] as Map)['id'],
            'quantity': qty,
          });
        }
      }
      setState(() => _assigning = false);
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Stock assigned!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (_) {
      setState(() => _assigning = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Failed to assign stock')));
      }
    }
  }

  // ── Request from owner form (staff) ───────────────────────────────────────

  Future<void> _openRequestForm({
    int? preselectedProductId,
    String? preselectedProductName,
    int preselectedQty = 1,
  }) async {
    setState(() {
      _formItems.clear();
      if (preselectedProductId != null && preselectedProductName != null) {
        _formItems.add({
          'id': preselectedProductId,
          'name': preselectedProductName,
          'quantity': preselectedQty > 0 ? preselectedQty : 1,
        });
      }
      _formNotesCtrl.clear();
      _formSearchCtrl.clear();
      _formLoading = _products.isEmpty;
    });
    _showRequestFormDialog();
    if (_products.isNotEmpty) return;
    try {
      final data = await ProductService().list();
      if (mounted) {
        setState(() {
          _products = data;
          _formLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _formLoading = false);
    }
  }

  Future<void> _submitRequest(BuildContext ctx) async {
    if (_formItems.isEmpty) return;
    setState(() => _submitting = true);
    try {
      for (final item in _formItems) {
        await _service.create({
          'product': item['id'],
          'quantity_requested': item['quantity'],
          'notes': _formNotesCtrl.text.trim(),
          'request_type': 'owner_request',
        });
      }
      setState(() => _submitting = false);
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Request sent!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (_) {
      setState(() => _submitting = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Failed to send request')));
      }
    }
  }

  // ── Bulk action (owner) ───────────────────────────────────────────────────

  Future<void> _bulkAction(String action) async {
    if (_selectedIds.isEmpty) return;
    setState(() => _bulkActioning = true);
    try {
      await Future.wait(
        _selectedIds.map((id) => _service.action(id, {'action': action})),
      );
      setState(() {
        _selectMode = false;
        _selectedIds.clear();
      });
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${action == 'approve' ? 'Approved' : 'Rejected'} successfully',
            ),
            backgroundColor:
                action == 'approve' ? AppColors.success : AppColors.danger,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to $action requests')));
      }
    } finally {
      if (mounted) setState(() => _bulkActioning = false);
    }
  }

  // ─────────────────────────── BUILD ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;
    return isOwnerOrSup ? _buildOwnerView() : _buildStaffView();
  }

  // ══════════════════════════ OWNER VIEW ═════════════════════════════════════

  Widget _buildOwnerView() {
    final pendingCount =
        _requests.where((r) => r['status'] == 'pending').length;
    final pendingIds = _requests
        .where((r) => r['status'] == 'pending')
        .map((r) => r['id'] as int)
        .toSet();
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final supportsFilters =
        ['requests', 'doctor_asked', 'summary'].contains(_ownerTab);

    return Scaffold(
      backgroundColor: AppColors.grayLight,
      appBar: AppBar(
        title: _selectMode
            ? Text('${_selectedIds.length} selected')
            : const Text('Samples'),
        actions: [
          if (!_selectMode && isWide)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                onPressed: _assigning ? null : _openAssignModal,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Assign stock'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(44, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
              ),
            ),
          if (_ownerTab == 'doctor_asked')
            IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Generate Report',
              onPressed: _printDoctorAskedReport,
            ),
          if (supportsFilters) _buildFilterActionButton(),
          if (_ownerTab == 'requests')
            ..._selectMode
                ? [
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selectedIds.length == pendingIds.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(pendingIds);
                        }
                      }),
                      child: Text(
                        _selectedIds.length == pendingIds.length
                            ? 'Deselect All'
                            : 'All',
                        style: const TextStyle(color: AppColors.primary),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        _selectMode = false;
                        _selectedIds.clear();
                      }),
                    ),
                  ]
                : [
                    if (pendingCount > 0)
                      IconButton(
                        icon: const Icon(Icons.checklist_outlined),
                        tooltip: 'Select multiple',
                        onPressed: () => setState(() => _selectMode = true),
                      ),
                  ],
        ],
      ),
      floatingActionButton: _selectMode || isWide
          ? null
          : FloatingActionButton.extended(
              onPressed: _assigning ? null : _openAssignModal,
              icon: const Icon(Icons.add),
              label: const Text('Assign Stock'),
            ),
      body: Stack(
        children: [
          Column(
            children: [
              _buildSampleNavigation(
                owner: true,
                requestsBadge: pendingCount,
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : switch (_ownerTab) {
                        'inventory' => _buildOwnerInventory(),
                        'given_log' => _buildGivenLogsList(),
                        'doctor_asked' => _buildOwnerDoctorAsked(),
                        'summary' => _buildSummary(),
                        _ => _buildOwnerRequests(),
                      },
              ),
            ],
          ),
          if (_selectMode && _selectedIds.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: const Border(
                    top: BorderSide(color: AppColors.border),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 12,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: _bulkActioning
                      ? const Center(child: CircularProgressIndicator())
                      : Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                label: Text('Reject (${_selectedIds.length})'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFB42335),
                                  backgroundColor: const Color(0xFFFFF8F8),
                                  side: const BorderSide(
                                    color: Color(0xFFF3C4CA),
                                  ),
                                ),
                                onPressed: () => _bulkAction('reject'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                icon: const Icon(Icons.check_rounded, size: 18),
                                label: Text('Approve (${_selectedIds.length})'),
                                onPressed: () => _bulkAction('approve'),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterActionButton() {
    return IconButton(
      tooltip: _showFilters ? 'Hide filters' : 'Filters',
      onPressed: () => setState(() => _showFilters = !_showFilters),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            Icons.tune_rounded,
            color: _showFilters || _hasActiveFilters ? AppColors.primary : null,
          ),
          if (_hasActiveFilters)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _selectSampleView(String view, {required bool owner}) {
    setState(() {
      if (owner) {
        _ownerTab = view;
        _selectMode = false;
        _selectedIds.clear();
      } else {
        _staffTab = view;
      }
    });
    if (view == 'given_log') _fetchGivenLogs();
  }

  Widget _buildSampleNavigation({
    required bool owner,
    int requestsBadge = 0,
  }) {
    final view = owner ? _ownerTab : _staffTab;
    final requestView = owner ? 'requests' : 'asked_owner';
    final group = ['inventory', 'summary'].contains(view)
        ? 'stock'
        : view == 'given_log'
            ? 'distribution'
            : 'requests';
    final subOptions = group == 'stock'
        ? [
            ('inventory', owner ? 'By Staff' : 'My Stock'),
            ('summary', 'By Product'),
          ]
        : [
            (requestView, owner ? 'Staff Requests' : 'My Requests'),
            ('doctor_asked', 'Doctor Demand'),
          ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final item in [
                  ('requests', 'Requests', Icons.inbox_outlined, requestsBadge),
                  ('stock', 'Stock', Icons.inventory_2_outlined, 0),
                  (
                    'distribution',
                    'Distribution',
                    Icons.local_shipping_outlined,
                    0,
                  ),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _topNavPill(
                      key: ValueKey('samples-${item.$1}'),
                      label: item.$2,
                      icon: item.$3,
                      badge: item.$4,
                      active: group == item.$1,
                      onTap: () => _selectSampleView(
                        item.$1 == 'stock'
                            ? 'inventory'
                            : item.$1 == 'distribution'
                                ? 'given_log'
                                : requestView,
                        owner: owner,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (group != 'distribution') ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.grayLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    for (final opt in subOptions)
                      Expanded(
                        child: _subViewSegment(
                          key: ValueKey('sample-view-${opt.$1}'),
                          label: opt.$2,
                          active: view == opt.$1,
                          onTap: () => _selectSampleView(opt.$1, owner: owner),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _topNavPill({
    required Key key,
    required String label,
    required IconData icon,
    required int badge,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? AppColors.primaryLight : Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: active
                  ? AppColors.primary.withValues(alpha: 0.25)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: active ? AppColors.primary : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  color: active ? AppColors.primary : AppColors.textSecondary,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.white,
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

  Widget _subViewSegment({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? AppColors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      elevation: active ? 0.5 : 0,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: active ? Border.all(color: AppColors.border) : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
              color: active ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterPanel({
    required String summary,
    required Widget child,
  }) {
    if (!_showFilters && !_hasActiveFilters) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CollapsibleFilters(
          showToggle: false,
          expanded: _showFilters,
          onToggle: () => setState(() => _showFilters = !_showFilters),
          summary: summary,
          child: child,
        ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _buildStaffDropdown(List<String> uniqueStaffNames) {
    if (uniqueStaffNames.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: DropdownButtonFormField<String?>(
        initialValue: _selectedStaffFilter,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Staff member',
          prefixIcon: Icon(Icons.person_outline, size: 18),
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
        items: [
          const DropdownMenuItem<String?>(
            value: null,
            child: Text('All Staff'),
          ),
          ...uniqueStaffNames.map(
            (staff) => DropdownMenuItem<String?>(
              value: staff,
              child: Text(staff, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        onChanged: (val) => setState(() => _selectedStaffFilter = val),
      ),
    );
  }

  // ── Owner: Requests tab ───────────────────────────────────────────────────

  Widget _buildOwnerRequests() {
    final uniqueStaffNames = _requests
        .map((e) => (e['staff_name'] as String?)?.trim() ?? 'Unknown')
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final displayList = _selectedStaffFilter == null
        ? _requests
        : _requests
            .where(
              (e) =>
                  (e['staff_name'] as String?)?.trim() == _selectedStaffFilter,
            )
            .toList();

    return Column(
      children: [
        _buildFilterPanel(
          summary:
              '${capitalize(_filter)} / ${_selectedStaffFilter ?? 'All staff'}',
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['all', 'pending', 'approved', 'rejected'].map((
                      f,
                    ) {
                      final active = _filter == f;
                      final label = f == 'all'
                          ? 'All'
                          : (_statusCfg[f]?['label'] as String?) ??
                              capitalize(f);
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : AppColors.text,
                            ),
                          ),
                          selected: active,
                          selectedColor: AppColors.primary,
                          backgroundColor: AppColors.grayLight,
                          onSelected: (_) {
                            setState(() => _filter = f);
                            _load();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                _buildStaffDropdown(uniqueStaffNames),
                if (_hasActiveFilters)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => _clearFilters(reload: true),
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Reset filters'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: displayList.isEmpty
              ? RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      _emptyStateCard(
                        icon: Icons.inbox_outlined,
                        title: _filter == 'all'
                            ? 'No requests to review'
                            : 'No matching requests',
                        subtitle: _filter == 'all'
                            ? 'Staff sample requests will appear here for approval.\nUse Stock to view balances or Distribution to track deliveries.'
                            : 'Try another status or staff filter to see more requests.',
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      _selectMode && _selectedIds.isNotEmpty ? 96 : 96,
                    ),
                    itemCount: displayList.length,
                    itemBuilder: (_, i) => _ownerRequestCard(
                      displayList[i] as Map<String, dynamic>,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _ownerRequestCard(Map<String, dynamic> r) {
    final isOwner = ref.watch(authProvider).isOwner;
    final status = r['status'] as String? ?? 'pending';
    final cfg = _statusCfg[status] ?? _statusCfg['pending']!;
    final id = r['id'] as int;
    final pending = [
      'pending',
      'pending_supervisor',
      'supervisor_approved',
    ].contains(status);
    final canReview = pending && (isOwner || status == 'pending_supervisor');
    final isSelected = _selectedIds.contains(id);

    return Container(
      key: ValueKey('sample-request-$id'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isSelected
            ? AppColors.primaryLight.withValues(alpha: 0.45)
            : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? AppColors.primary : AppColors.border,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_selectMode && pending)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Checkbox(
                    value: isSelected,
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _selectedIds.add(id);
                      } else {
                        _selectedIds.remove(id);
                      }
                    }),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r['staff_name'] as String? ?? 'Staff',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    if (r['created_at'] != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        formatDate(r['created_at'] as String),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusBadge(cfg),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Text(
            '${r['product_name'] ?? 'Product'} · ${r['quantity_requested'] ?? 1} requested',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
          if (status == 'approved') ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  size: 15,
                  color: AppColors.success,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${r['quantity_given'] ?? 0} units issued',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF176B4A),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if ((r['owner_remarks'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              r['owner_remarks'] as String,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (canReview && !_selectMode) ...[
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final rejectBtn = OutlinedButton.icon(
                  onPressed:
                      _actioning ? null : () => _openActionModal(r, 'reject'),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('Reject'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB42335),
                    backgroundColor: const Color(0xFFFFF8F8),
                    side: const BorderSide(color: Color(0xFFF3C4CA)),
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                );
                final approveBtn = FilledButton.icon(
                  onPressed: _actioning
                      ? null
                      : () => _openActionModal(
                            r,
                            isOwner ? 'approve' : 'supervisor_approve',
                          ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Approve'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                );
                if (constraints.maxWidth < 250 ||
                    MediaQuery.textScalerOf(context).scale(14) > 21) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      approveBtn,
                      const SizedBox(height: 8),
                      rejectBtn,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: rejectBtn),
                    const SizedBox(width: 10),
                    Expanded(child: approveBtn),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusBadge(Map<String, Object> cfg) {
    final color = cfg['color'] as Color;
    final bg = cfg['bg'] as Color;
    final label = cfg['label'] as String;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Future<void> _printDoctorAskedReport() async {
    final reportItems = _filteredDoctorAsked;
    if (reportItems.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No data to print for report')),
        );
      }
      return;
    }

    int totalQty = 0;
    final rowsForPdf = reportItems.map((e) {
      final r = e as Map<String, dynamic>;
      final qty = r['quantity_requested'] as int? ?? 0;
      totalQty += qty;
      return {...r, 'total_qty': qty};
    }).toList();

    final period = _filter == 'all' ? 'All' : capitalize(_filter);
    final periodLabelText = _selectedReportDate != null
        ? 'Date: ${_getDateString(_selectedReportDate!)} (Status: $period)'
        : 'Status: $period';
    final staffLabelText = _selectedStaffFilter != null
        ? '$_selectedStaffFilter (${reportItems.length} records)'
        : 'All Staff (${reportItems.length} records)';

    await printSamplesGivenReport(
      staffLabel: staffLabelText,
      periodLabel: periodLabelText,
      totalQuantity: totalQty,
      rows: rowsForPdf,
    );
  }

  Future<void> _selectWeek(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedReportDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      builder: (ctx, child) {
        return Theme(
          data: Theme.of(ctx).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: Colors.white,
              onSurface: AppColors.text,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _selectedReportDate = picked);
    }
  }

  // ── Owner: Doctor Requests tab ────────────────────────────────────────────

  Widget _buildOwnerDoctorAsked() {
    final uniqueStaffNames = _ownerDoctorAsked
        .map((e) => (e['staff_name'] as String?)?.trim() ?? 'Unknown')
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final displayList = _filteredDoctorAsked;

    return Column(
      children: [
        _buildFilterPanel(
          summary:
              '${capitalize(_filter)} / ${_selectedStaffFilter ?? 'All staff'} / ${_selectedReportDate == null ? 'All dates' : _getDateString(_selectedReportDate!)}',
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['all', 'pending', 'fulfilled'].map((f) {
                      final active = _filter == f;
                      final label = f == 'all'
                          ? 'All'
                          : (_statusCfg[f]?['label'] as String?) ??
                              capitalize(f);
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : AppColors.text,
                            ),
                          ),
                          selected: active,
                          selectedColor: AppColors.primary,
                          backgroundColor: AppColors.grayLight,
                          onSelected: (_) {
                            setState(() => _filter = f);
                            _load();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => _selectWeek(context),
                  icon: const Icon(Icons.date_range_outlined, size: 18),
                  label: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _selectedReportDate != null
                              ? 'Date: ${_getDateString(_selectedReportDate!)}'
                              : 'All dates (tap to filter)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_selectedReportDate != null)
                        GestureDetector(
                          onTap: () =>
                              setState(() => _selectedReportDate = null),
                          child: const Icon(
                            Icons.clear,
                            size: 16,
                            color: AppColors.danger,
                          ),
                        ),
                    ],
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _selectedReportDate != null
                        ? AppColors.text
                        : AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
                if (uniqueStaffNames.isNotEmpty)
                  _buildStaffDropdown(uniqueStaffNames),
              ],
            ),
          ),
        ),
        Expanded(
          child: displayList.isEmpty
              ? RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      _emptyStateCard(
                        icon: Icons.pan_tool_outlined,
                        title: 'No doctor requests found',
                        subtitle:
                            'Doctor sample requests logged during field visits will appear here.',
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _buildGroupedDoctorAsked(displayList),
                ),
        ),
      ],
    );
  }

  Widget _buildGroupedDoctorAsked(List<dynamic> itemsList) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final item in itemsList) {
      final staffName = item['staff_name'] as String? ?? 'Unknown Staff';
      grouped
          .putIfAbsent(staffName, () => [])
          .add(item as Map<String, dynamic>);
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: grouped.length,
      itemBuilder: (ctx, i) {
        final staffName = grouped.keys.elementAt(i);
        final items = grouped[staffName]!;

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: const BoxDecoration(
                  color: AppColors.primaryLight,
                  border: Border(bottom: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person_outline,
                      color: AppColors.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        staffName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        '${items.length} Req',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ...items.map(_ownerDoctorAskedRow),
            ],
          ),
        );
      },
    );
  }

  Widget _ownerDoctorAskedRow(Map<String, dynamic> r) {
    final status = r['status'] as String?;
    final cfg = _statusCfg[status] ?? _statusCfg['pending']!;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
              color: AppColors.primaryLight,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.pan_tool_outlined,
              color: AppColors.primary,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r['product_name'] as String? ?? '',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
                if (r['doctor_name'] != null)
                  Text(
                    'Dr. ${r['doctor_name']}'
                    '${r['hospital_name'] != null ? ' · ${r['hospital_name']}' : ''}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                if (r['created_at'] != null)
                  Text(
                    formatDate(r['created_at'] as String),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '× ${r['quantity_requested'] ?? 1}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 4),
              _statusBadge(cfg),
            ],
          ),
        ],
      ),
    );
  }

  // ── Shared summary tab ────────────────────────────────────────────────────

  Widget _buildSummary() {
    final uniqueStaffNames = <String>{};
    for (final item in _summary) {
      final breakdown = (item['doctor_breakdown'] as List?) ?? [];
      for (final doc in breakdown) {
        final staffNames =
            (doc['staff_names'] as List?)?.map((s) => s.toString()) ?? [];
        uniqueStaffNames.addAll(staffNames);
      }
    }
    final sortedStaffNames = uniqueStaffNames.toList()..sort();

    List<Map<String, dynamic>> displaySummary = [];
    if (_selectedStaffFilter == null) {
      displaySummary = _summary.map((e) => e as Map<String, dynamic>).toList();
    } else {
      for (final item in _summary) {
        final breakdown = (item['doctor_breakdown'] as List?)
                ?.map((e) => e as Map<String, dynamic>)
                .toList() ??
            [];
        final filteredBreakdown = breakdown.where((doc) {
          final staffNames = (doc['staff_names'] as List?)
                  ?.map((s) => s.toString())
                  .toList() ??
              [];
          return staffNames.contains(_selectedStaffFilter);
        }).toList();

        if (filteredBreakdown.isNotEmpty) {
          displaySummary.add({
            ...item as Map<String, dynamic>,
            'doctor_breakdown': filteredBreakdown,
          });
        }
      }
    }

    final query = _summarySearch.trim().toLowerCase();
    if (query.isNotEmpty) {
      displaySummary = displaySummary.where((item) {
        if ('${item['product_name']}'.toLowerCase().contains(query)) {
          return true;
        }
        return ((item['doctor_breakdown'] as List?) ?? []).any(
          (doc) =>
              '${doc['doctor_name']}'.toLowerCase().contains(query) ||
              '${doc['hospital_name']}'.toLowerCase().contains(query),
        );
      }).toList();
    }

    return Column(
      children: [
        _buildFilterPanel(
          summary:
              '${_selectedStaffFilter ?? 'All staff'}${_summarySearch.isEmpty ? '' : ' / $_summarySearch'}',
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: _summarySearch,
                  onChanged: (value) => setState(() => _summarySearch = value),
                  decoration: const InputDecoration(
                    hintText: 'Search products, doctors or hospitals',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                ),
                if (_isOwnerOrSup && sortedStaffNames.isNotEmpty)
                  _buildStaffDropdown(sortedStaffNames),
              ],
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: displaySummary.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      _emptyStateCard(
                        icon: Icons.bar_chart,
                        title: 'No summary data',
                        subtitle:
                            'Product-level sample request and delivery totals will appear here.',
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: displaySummary.length,
                    itemBuilder: (_, i) => _summaryCard(displaySummary[i]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _summaryCard(Map<String, dynamic> item) {
    final productId = item['product_id'] as int?;
    final isExpanded =
        _expandedProductId == productId || _summarySearch.trim().isNotEmpty;
    final breakdown = (item['doctor_breakdown'] as List?) ?? [];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(
              () => _expandedProductId = isExpanded ? null : productId,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: AppColors.primaryLight,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.medical_services_outlined,
                      color: AppColors.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item['product_name'] as String? ?? '',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          '${breakdown.length} doctor${breakdown.length != 1 ? 's' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      alignment: WrapAlignment.end,
                      children: [
                        _statPill(
                          'Req.',
                          '${item['total_requested'] ?? 0}',
                          AppColors.primary,
                          AppColors.primaryLight,
                        ),
                        _statPill(
                          'Given',
                          '${item['total_given'] ?? 0}',
                          const Color(0xFF176B4A),
                          const Color(0xFFEAF7F0),
                        ),
                        if ((item['pending_count'] as int? ?? 0) > 0)
                          _statPill(
                            'Pend.',
                            '${item['pending_count']}',
                            const Color(0xFF9A5700),
                            const Color(0xFFFFF4DE),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            const Divider(height: 1),
            ...breakdown.map(
              (doc) => _doctorBreakdownRow(doc as Map<String, dynamic>),
            ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Widget _doctorBreakdownRow(Map<String, dynamic> doc) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(
              Icons.person_outline,
              size: 16,
              color: AppColors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Dr. ${doc['doctor_name'] ?? ''}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                  if (doc['hospital_name'] != null)
                    Text(
                      doc['hospital_name'] as String,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  if ((doc['staff_names'] as List?)?.isNotEmpty == true)
                    Text(
                      'By: ${(doc['staff_names'] as List).join(', ')}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${doc['quantity_requested']} req.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  '${doc['quantity_given']} given',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF176B4A),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  // ── Owner: Inventory tab ──────────────────────────────────────────────────

  Widget _buildOwnerInventory() {
    return RefreshIndicator(
      onRefresh: _load,
      child: _invSummary.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                _emptyStateCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'No inventory yet',
                  subtitle:
                      'Assign sample stock to staff or approve requests to track balances.',
                ),
              ],
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              itemCount: _invSummary.length,
              itemBuilder: (_, i) =>
                  _staffInvCard(_invSummary[i] as Map<String, dynamic>),
            ),
    );
  }

  Widget _staffInvCard(Map<String, dynamic> s) {
    final products = (s['products'] as List?) ?? [];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openStaffGivenLog(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: AppColors.primaryLight,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.person_outline,
                      color: AppColors.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s['staff_name'] as String? ?? '',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          '${products.length} product${products.length != 1 ? 's' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      _statPill(
                        'Left',
                        '${s['total_remaining'] ?? 0}',
                        AppColors.primary,
                        AppColors.primaryLight,
                      ),
                      _statPill(
                        'Given',
                        '${s['total_given'] ?? 0}',
                        const Color(0xFF176B4A),
                        const Color(0xFFEAF7F0),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (products.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 4),
            ...products.map((p) {
              final pm = p as Map<String, dynamic>;
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openGivenLog(pm, staffId: s['staff_id'] as int?),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 7,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.medical_services_outlined,
                        size: 15,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          pm['product_name'] as String? ?? '',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.text,
                          ),
                        ),
                      ),
                      Text(
                        '${pm['quantity']} left',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${pm['total_given']} given',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF176B4A),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  // ══════════════════════════ STAFF VIEW ═════════════════════════════════════

  Widget _buildStaffView() {
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final showRequestFab = !isWide &&
        (_staffTab == 'asked_owner' || _staffTab == 'inventory');

    return Scaffold(
      backgroundColor: AppColors.grayLight,
      appBar: AppBar(
        title: const Text('Samples'),
        actions: [
          if (isWide)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                onPressed: _submitting ? null : () => _openRequestForm(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Request samples'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(44, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
              ),
            ),
          if (_staffTab == 'summary') _buildFilterActionButton(),
        ],
      ),
      floatingActionButton: showRequestFab
          ? FloatingActionButton.extended(
              onPressed: _submitting ? null : () => _openRequestForm(),
              icon: const Icon(Icons.add),
              label: const Text('Request Samples'),
            )
          : null,
      body: Column(
        children: [
          _buildSampleNavigation(owner: false),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: switch (_staffTab) {
                      'doctor_asked' => _buildDoctorAskedList(),
                      'asked_owner' => _buildMyRequestsList(),
                      'given_log' => _buildGivenLogsList(),
                      'summary' => _buildSummary(),
                      _ => _buildInventoryList(),
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildInventoryList() {
    final hasBanner = !_isOwnerOrSup && _weeklyRequestDue;
    if (_myInventory.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          if (hasBanner) _buildWeeklyRequisitionBanner(),
          _emptyStateCard(
            icon: Icons.inventory_2_outlined,
            title: 'No inventory yet',
            subtitle: 'Request product samples from the owner to get started.',
            action: FilledButton.icon(
              onPressed: () => _openRequestForm(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Request Samples'),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: _myInventory.length + (hasBanner ? 1 : 0),
      itemBuilder: (_, i) {
        if (hasBanner && i == 0) return _buildWeeklyRequisitionBanner();
        final idx = hasBanner ? i - 1 : i;
        return _inventoryRow(_myInventory[idx] as Map<String, dynamic>);
      },
    );
  }

  Widget _buildDoctorAskedList() {
    final hasBanner = !_isOwnerOrSup && _weeklyRequestDue;
    if (_doctorAsked.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          if (hasBanner) _buildWeeklyRequisitionBanner(),
          _emptyStateCard(
            icon: Icons.pan_tool_outlined,
            title: 'No pending doctor requests',
            subtitle:
                'Requests recorded during doctor visits will appear here so you can hand out samples.',
          ),
        ],
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: _doctorAsked.length + (hasBanner ? 1 : 0),
      itemBuilder: (_, i) {
        if (hasBanner && i == 0) return _buildWeeklyRequisitionBanner();
        final idx = hasBanner ? i - 1 : i;
        return _doctorAskedCard(_doctorAsked[idx] as Map<String, dynamic>);
      },
    );
  }

  Widget _buildMyRequestsList() {
    final hasBanner = !_isOwnerOrSup && _weeklyRequestDue;
    if (_ownerRequests.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          if (hasBanner) _buildWeeklyRequisitionBanner(),
          _emptyStateCard(
            icon: Icons.arrow_circle_up_outlined,
            title: 'No requests sent yet',
            subtitle:
                'Submit a new sample request whenever you need stock replenished.',
            action: FilledButton.icon(
              onPressed: () => _openRequestForm(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Request from Owner'),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: _ownerRequests.length + (hasBanner ? 1 : 0),
      itemBuilder: (_, i) {
        if (hasBanner && i == 0) return _buildWeeklyRequisitionBanner();
        final idx = hasBanner ? i - 1 : i;
        return _ownerRequestRowCard(_ownerRequests[idx] as Map<String, dynamic>);
      },
    );
  }

  Widget _inventoryRow(Map<String, dynamic> inv) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openGivenLog(inv),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: AppColors.primaryLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.medical_services_outlined,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      inv['product_name'] as String? ?? '',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    if ((inv['total_given'] as int? ?? 0) > 0)
                      Text(
                        '${inv['total_given']} given total',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF176B4A),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${inv['quantity'] ?? 0}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primary,
                    ),
                  ),
                  const Text(
                    'in stock',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right,
                color: AppColors.textSecondary,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _doctorAskedCard(Map<String, dynamic> item) {
    final productId = item['product'] as int? ?? 0;
    final productName = item['product_name'] as String? ?? '';
    final stockQty = _stockFor(productId);
    final requested = item['quantity_requested'] as int? ?? 1;
    final hasStock = stockQty >= requested;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      productName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    if (item['doctor_name'] != null)
                      Text(
                        'Dr. ${item['doctor_name']}'
                        '${item['hospital_name'] != null ? ' · ${item['hospital_name']}' : ''}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    if (item['created_at'] != null)
                      Text(
                        formatDate(item['created_at'] as String),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '× $requested',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: hasStock
                          ? const Color(0xFFEAF7F0)
                          : const Color(0xFFFFEEF0),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '$stockQty in stock',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: hasStock
                            ? const Color(0xFF176B4A)
                            : const Color(0xFFB42335),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: hasStock
                ? FilledButton.icon(
                    onPressed: () => _openGiveModal(item),
                    icon: const Icon(Icons.card_giftcard_outlined, size: 18),
                    label: const Text('Give Sample'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  )
                : OutlinedButton.icon(
                    onPressed: () => _openRequestForm(
                      preselectedProductId: productId > 0 ? productId : null,
                      preselectedProductName:
                          productName.isNotEmpty ? productName : null,
                      preselectedQty: (requested - stockQty).clamp(1, 9999),
                    ),
                    icon: const Icon(
                      Icons.add_shopping_cart_outlined,
                      size: 18,
                    ),
                    label: const Text('Request Stock First'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      minimumSize: const Size(0, 46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _ownerRequestRowCard(Map<String, dynamic> item) {
    final status = item['status'] as String?;
    final cfg = _statusCfg[status] ?? _statusCfg['pending']!;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item['product_name'] as String? ?? '',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text,
                  ),
                ),
                if (item['created_at'] != null)
                  Text(
                    formatDate(item['created_at'] as String),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                if (status == 'approved') ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        size: 14,
                        color: AppColors.success,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '${item['quantity_given']} unit(s) added to inventory',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF176B4A),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if ((item['owner_remarks'] as String? ?? '').isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    item['owner_remarks'] as String,
                    style: const TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '× ${item['quantity_requested'] ?? 1}',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
              const SizedBox(height: 4),
              _statusBadge(cfg),
            ],
          ),
        ],
      ),
    );
  }

  // ══════════════════════════ HELPERS ════════════════════════════════════════

  Widget _emptyStateCard({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(
                color: AppColors.primaryLight,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 26, color: AppColors.primary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                height: 1.5,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 18),
              action,
            ],
          ],
        ),
      );

  Widget _statPill(String label, String value, Color color, Color bg) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 9.5, color: color)),
            Text(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      );

  // ══════════════════════════ DIALOGS ════════════════════════════════════════

  void _showGivenLogDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, ss) {
          final todayStr = DateTime.now().toIso8601String().substring(0, 10);
          final displayItems = _givenLogShowAll
              ? _givenLogItems
              : _givenLogItems.where((i) {
                  final dt = (i['created_at'] as String? ?? '');
                  return dt.startsWith(todayStr);
                }).toList();

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            maxChildSize: 0.9,
            builder: (_, ctrl) => Column(
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.grayMedium,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _givenLogProduct?['product_name'] as String? ??
                                  '',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: AppColors.text,
                              ),
                            ),
                            Text(
                              '${_givenLogProduct?['quantity'] ?? 0} left'
                              ' · ${_givenLogProduct?['total_given'] ?? 0} total given',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _givenLogShowAll = !_givenLogShowAll);
                          ss(() {});
                        },
                        child: Text(
                          _givenLogShowAll ? 'Today only' : 'Show all',
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() => _givenLogProduct = null);
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _givenLogLoading
                      ? const Center(child: CircularProgressIndicator())
                      : displayItems.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.people_outline,
                                    size: 36,
                                    color: AppColors.grayMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _givenLogShowAll
                                        ? 'No samples given for this product yet.'
                                        : 'No samples given today. Tap "Show all".',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              controller: ctrl,
                              padding: const EdgeInsets.all(16),
                              itemCount: displayItems.length,
                              itemBuilder: (_, i) {
                                final row =
                                    displayItems[i] as Map<String, dynamic>;
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.grayLight,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.person_outline,
                                        size: 18,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              row['doctor_name'] != null
                                                  ? 'Dr. ${row['doctor_name']}'
                                                  : 'Unknown Doctor',
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.text,
                                              ),
                                            ),
                                            if (row['product_name'] != null)
                                              Text(
                                                row['product_name'] as String,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.primary,
                                                ),
                                              ),
                                            if (row['staff_name'] != null)
                                              Text(
                                                'Staff: ${row['staff_name']}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w500,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                            if (row['created_at'] != null)
                                              Text(
                                                formatDate(
                                                  row['created_at'] as String,
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            '${row['quantity']}',
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.primary,
                                            ),
                                          ),
                                          const Text(
                                            'units',
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() => setState(() => _givenLogProduct = null));
  }

  void _showGiveDialog() {
    if (_giveModal == null) return;
    final item = _giveModal!;
    final stock = _stockFor(item['product'] as int? ?? 0);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          20,
          24,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Give Sample',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      Navigator.pop(ctx);
                      setState(() => _giveModal = null);
                    },
                  ),
                ],
              ),
              Text(
                '${item['product_name']} → Dr. ${item['doctor_name'] ?? 'Unknown'}',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'You have $stock units in stock',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color:
                      stock > 0 ? const Color(0xFF176B4A) : AppColors.danger,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _giveQtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Quantity to Give',
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        setState(() => _giveModal = null);
                      },
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _giving
                          ? null
                          : () async {
                              Navigator.pop(ctx);
                              await _submitGive(context);
                            },
                      child: _giving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Give Sample'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() => setState(() => _giveModal = null));
  }

  Future<void> _showActionDialog(Map<String, dynamic> req, String action) async {
    final approving = action != 'reject';
    String? error;
    bool saving = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: Text(
              approving ? 'Approve sample request' : 'Reject sample request',
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req['staff_name'] as String? ?? 'Staff',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(req['product_name'] as String? ?? 'Product'),
                    Text('${req['quantity_requested'] ?? 1} units requested'),
                    if ((req['notes'] as String? ?? '').isNotEmpty)
                      Text(req['notes'] as String),
                    const SizedBox(height: 20),
                    if (approving)
                      TextField(
                        key: const ValueKey('approval-quantity'),
                        controller: _actionQtyCtrl,
                        enabled: !saving,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Quantity to approve',
                          helperText: 'Edit the count before confirming.',
                        ),
                      ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _actionRemarksCtrl,
                      enabled: !saving,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Remarks (optional)',
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          error!,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: approving
                    ? null
                    : FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFB42335),
                      ),
                onPressed: saving
                    ? null
                    : () async {
                        final quantity = int.tryParse(
                          _actionQtyCtrl.text.trim(),
                        );
                        if (approving && (quantity == null || quantity <= 0)) {
                          update(
                            () => error =
                                'Enter a whole number greater than zero.',
                          );
                          return;
                        }
                        update(() {
                          saving = true;
                          error = null;
                        });
                        setState(() => _actioning = true);
                        try {
                          await _service.action(req['id'] as int, {
                            'action': action,
                            if (approving) 'quantity_given': quantity,
                            'owner_remarks': _actionRemarksCtrl.text.trim(),
                          });
                          if (!mounted) return;
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                          await _load();
                        } catch (_) {
                          if (dialogContext.mounted) {
                            update(() {
                              saving = false;
                              error =
                                  'Could not save this request. Please try again.';
                            });
                          }
                        } finally {
                          if (mounted) setState(() => _actioning = false);
                        }
                      },
                child: Text(
                  saving
                      ? 'Saving...'
                      : approving
                          ? 'Confirm approval'
                          : 'Confirm rejection',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAssignDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, ss) {
          final searchText = _assignProductSearchCtrl.text.toLowerCase();
          final filteredProducts = _allProducts.where((p) {
            if (_assignItems.any(
              (i) => (i['product'] as Map)['id'] == p['id'],
            )) {
              return false;
            }
            if (searchText.isEmpty) return true;
            return ((p['name'] as String?) ?? '').toLowerCase().contains(
                  searchText,
                );
          }).toList();

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              maxChildSize: 0.95,
              builder: (_, ctrl) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                child: Column(
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.grayMedium,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Assign Sample Stock',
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
                    const SizedBox(height: 10),
                    _staffList.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : DropdownButtonFormField<Map<String, dynamic>>(
                            initialValue: _assignStaff,
                            decoration: const InputDecoration(
                              labelText: 'Select Staff',
                            ),
                            hint: const Text('Choose staff member'),
                            items: _staffList
                                .map(
                                  (s) => DropdownMenuItem(
                                    value: s as Map<String, dynamic>,
                                    child: Text(
                                      '${s['first_name']} ${s['last_name']}'
                                          .trim(),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => ss(() => _assignStaff = v),
                          ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _assignProductSearchCtrl,
                      onChanged: (_) => ss(() {}),
                      decoration: const InputDecoration(
                        hintText: 'Search product to add...',
                        prefixIcon: Icon(Icons.search, size: 20),
                      ),
                    ),
                    if (filteredProducts.isNotEmpty)
                      Container(
                        constraints: const BoxConstraints(maxHeight: 110),
                        margin: const EdgeInsets.only(top: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: AppColors.border),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: filteredProducts.length,
                          itemBuilder: (_, i) {
                            final p = filteredProducts[i];
                            return ListTile(
                              dense: true,
                              title: Text(
                                p['name'] as String? ?? '',
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: const Icon(
                                Icons.add_circle,
                                color: AppColors.primary,
                              ),
                              onTap: () => ss(() {
                                _assignItems.add({'product': p, 'qty': '1'});
                                _assignProductSearchCtrl.clear();
                              }),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: _assignItems.isEmpty
                          ? const Center(
                              child: Text(
                                'Add products above',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: ctrl,
                              itemCount: _assignItems.length,
                              itemBuilder: (_, i) {
                                final item = _assignItems[i];
                                final product = item['product'] as Map;
                                return Container(
                                  key: ValueKey('assign-${product['id']}'),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.grayLight,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          product['name'] as String? ?? '',
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 64,
                                        child: TextFormField(
                                          initialValue:
                                              item['qty'] as String? ?? '1',
                                          keyboardType: TextInputType.number,
                                          textAlign: TextAlign.center,
                                          onChanged: (v) => ss(
                                            () => item['qty'] = v.replaceAll(
                                              RegExp(r'[^0-9]'),
                                              '',
                                            ),
                                          ),
                                          decoration: const InputDecoration(
                                            isDense: true,
                                            contentPadding:
                                                EdgeInsets.symmetric(
                                              vertical: 8,
                                              horizontal: 6,
                                            ),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 20,
                                          color: AppColors.danger,
                                        ),
                                        onPressed: () async {
                                          if (!await confirmRemoval(
                                            ctx,
                                            title: 'Remove sample item?',
                                            message:
                                                'Remove this product from the stock assignment?',
                                          )) {
                                            return;
                                          }
                                          ss(() => _assignItems.remove(item));
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _assigning ||
                                _assignStaff == null ||
                                _assignItems.isEmpty
                            ? null
                            : () async {
                                Navigator.pop(ctx);
                                await _submitAssign(context);
                              },
                        child: _assigning
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text('Assign (${_assignItems.length})'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showRequestFormDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, ss) {
          final searchText = _formSearchCtrl.text.toLowerCase();
          final filtered = searchText.isEmpty
              ? <dynamic>[]
              : _products.where((p) {
                  if (_formItems.any((s) => s['id'] == p['id'])) return false;
                  return ((p['name'] as String?) ?? '').toLowerCase().contains(
                        searchText,
                      );
                }).toList();

          return Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              20,
              24,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Request from Owner',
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
                  const SizedBox(height: 12),
                  TextField(
                    controller: _formSearchCtrl,
                    onChanged: (_) => ss(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Search product...',
                      prefixIcon: Icon(Icons.search, size: 20),
                    ),
                  ),
                  if (_formLoading)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(),
                    )
                  else if (filtered.isNotEmpty)
                    Container(
                      constraints: const BoxConstraints(maxHeight: 120),
                      margin: const EdgeInsets.only(top: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        itemBuilder: (_, i) {
                          final p = filtered[i];
                          return ListTile(
                            dense: true,
                            title: Text(
                              p['name'] as String? ?? '',
                              style: const TextStyle(fontSize: 13),
                            ),
                            trailing: const Icon(
                              Icons.add_circle,
                              color: AppColors.primary,
                            ),
                            onTap: () => ss(() {
                              _formItems.add({
                                'id': p['id'],
                                'name': p['name'],
                                'quantity': 1,
                              });
                              _formSearchCtrl.clear();
                            }),
                          );
                        },
                      ),
                    ),
                  if (_formItems.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Selected Products',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _formItems.length,
                        itemBuilder: (_, idx) {
                          final item = _formItems[idx];
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.grayLight,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item['name'] as String,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.remove_circle_outline,
                                    size: 20,
                                    color: AppColors.primary,
                                  ),
                                  onPressed: () {
                                    if ((item['quantity'] as int) > 1) {
                                      ss(
                                        () => item['quantity'] =
                                            (item['quantity'] as int) - 1,
                                      );
                                    }
                                  },
                                ),
                                Text(
                                  '${item['quantity']}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.add_circle_outline,
                                    size: 20,
                                    color: AppColors.primary,
                                  ),
                                  onPressed: () => ss(
                                    () => item['quantity'] =
                                        (item['quantity'] as int) + 1,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                    color: AppColors.danger,
                                  ),
                                  onPressed: () async {
                                    if (!await confirmRemoval(
                                      ctx,
                                      title: 'Remove sample item?',
                                      message:
                                          'Remove ${item['name']} from this request?',
                                    )) {
                                      return;
                                    }
                                    ss(() => _formItems.remove(item));
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _formNotesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      hintText: 'Add a note (optional)...',
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _submitting || _formItems.isEmpty
                          ? null
                          : () async {
                              Navigator.pop(ctx);
                              await _submitRequest(context);
                            },
                      child: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text('Request (${_formItems.length})'),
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

  // ══════════════════════════ GIVEN LOGS AGGREGATION ═════════════════════════

  Future<void> _fetchGivenLogs() async {
    if (_givenLogsFetched) return;
    setState(() => _loadingGivenLogs = true);
    try {
      final logs = <Map<String, dynamic>>[];
      final allLogs = await _service.allGivenLogs();
      for (final l in allLogs) {
        logs.add(l as Map<String, dynamic>);
      }
      logs.sort(
        (a, b) => (b['created_at'] as String? ?? '').compareTo(
          a['created_at'] as String? ?? '',
        ),
      );
      if (mounted) {
        setState(() {
          _allGivenLogs = logs;
          _givenLogsFetched = true;
          _loadingGivenLogs = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingGivenLogs = false);
    }
  }

  Widget _buildGivenLogsList() {
    if (_loadingGivenLogs) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_allGivenLogs.isEmpty) {
      return RefreshIndicator(
        onRefresh: () async {
          _givenLogsFetched = false;
          await _fetchGivenLogs();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          children: [
            _emptyStateCard(
              icon: Icons.local_shipping_outlined,
              title: 'No samples given yet',
              subtitle:
                  'Completed sample deliveries to doctors will be listed here.',
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () async {
        _givenLogsFetched = false;
        await _fetchGivenLogs();
      },
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        itemCount: _allGivenLogs.length,
        itemBuilder: (_, i) {
          final log = _allGivenLogs[i];
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: AppColors.primaryLight,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.medical_services_outlined,
                    color: AppColors.primary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        log['product_name'] as String? ?? '',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text,
                        ),
                      ),
                      if (log['doctor_name'] != null ||
                          log['staff_name'] != null)
                        Text(
                          '${log['staff_name'] != null ? 'Staff: ${log['staff_name']} · ' : ''}'
                          '${log['doctor_name'] != null ? 'Dr. ${log['doctor_name']}' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      if (log['created_at'] != null)
                        Text(
                          formatDate(log['created_at'] as String),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  '× ${log['quantity'] ?? log['quantity_given'] ?? 0}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
