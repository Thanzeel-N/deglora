import '../../widgets/page_filters.dart';
import '../../widgets/confirm_removal.dart';
import '../../widgets/doctor_recency_badge.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../services/doctor_service.dart';
import '../../services/offline_cache_service.dart';
import '../../services/supervisor_service.dart';
import '../../widgets/app_page_content.dart';

class DoctorListScreen extends ConsumerStatefulWidget {
  const DoctorListScreen({super.key});

  @override
  ConsumerState<DoctorListScreen> createState() => _DoctorListScreenState();
}

class _DoctorListScreenState extends ConsumerState<DoctorListScreen> {
  bool _showFilters = false;

  final _service = DoctorService();
  final _supService = SupervisorService();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  List<dynamic> _items = [];
  bool _loading = false;
  int _loadVersion = 0;
  bool _hasMore = true;
  int _page = 1;
  bool _mineOnly = true;
  String _statusFilter = 'true'; // 'true', 'false', 'all'
  int? _staffId;
  String _staffName = 'All Staff';
  List<Map<String, dynamic>> _staffList = [];
  static const _pageSize = 500;

  // Bulk select
  bool _selectMode = false;
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final auth = ref.read(authProvider);
        final isOwner = auth.isOwner;
        final isSupervisor = auth.isSupervisor;

        setState(() => _mineOnly = (!isOwner && !isSupervisor));

        if (isOwner || isSupervisor) {
          _loadStaff();
        }
        _load(reset: true);
      }
    });
  }

  Future<void> _loadStaff() async {
    try {
      // Keep doctors owned by deactivated staff reachable through historical filters.
      final data = await _supService.staffList(includeInactive: true);
      final list = (data is List ? data : (data['results'] ?? [])) as List;
      setState(() => _staffList = list.cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleSelect(int id) {
    if (_items.any((d) => d['id'] == id && d['can_edit'] == false)) return;
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _bulkDeleteSelected() async {
    final auth = ref.read(authProvider);
    if (!auth.isOwner && !auth.isSupervisor) return;
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;
    final count = ids.length;
    final confirm = await confirmRemoval(
      context,
      title: 'Delete Doctors?',
      message:
          'This will permanently delete $count selected doctor(s) and any hospitals that only belong to them. This cannot be undone.',
      actionLabel: 'Delete',
    );
    if (confirm != true || !mounted) return;

    try {
      final res = await _service.bulkDelete(ids);
      if (!mounted) return;
      _exitSelectMode();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['detail'] as String? ?? 'Deleted.'),
            backgroundColor: Colors.green,
          ),
        );
        _load(reset: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bulk delete failed.')),
        );
      }
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    if (!_hasMore && !reset) return;
    final version = ++_loadVersion;
    setState(() => _loading = true);

    final isDefaultSearch = _searchCtrl.text.trim().isEmpty &&
        (reset || _page == 1) &&
        _staffId == null;
    final cacheKey =
        _mineOnly ? 'doctors_list_mine_true' : 'doctors_list_all_true';

    if (reset) {
      // Instant cache load ONLY for default active doctors list
      if (isDefaultSearch && _statusFilter == 'true') {
        try {
          final cached = await OfflineCacheService.instance.get(cacheKey);
          if (!mounted || version != _loadVersion) return;
          if (cached is Map) {
            var cachedResults =
                List<dynamic>.from((cached['results'] as List?) ?? []);
            if (mounted) {
              setState(() {
                _items = cachedResults;
                _page = 2;
                _hasMore = cached['next'] != null;
              });
            }
          }
        } catch (_) {}
      } else {
        // Deactivated or All tab: clear items to show clean spinner while loading original server data
        setState(() {
          _items = [];
          _page = 1;
          _hasMore = true;
        });
      }
    }

    if (!_hasMore && !reset) return;
    setState(() => _loading = true);
    try {
      final isDue = _statusFilter == 'due';
      final activeParam = isDue ? 'true' : _statusFilter;
      final data = await _service.searchCached(
        q: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
        page: reset ? 1 : (isDefaultSearch ? 1 : _page),
        pageSize: _pageSize,
        mine: _mineOnly,
        staffId: _staffId,
        isActive: activeParam,
        isDue: isDue,
      );
      if (!mounted || version != _loadVersion) return;
      var results = List<dynamic>.from((data['results'] as List?) ?? []);
      if (isDue) {
        results = results.where((doc) {
          final d = doc as Map;
          return d['is_overdue'] == true;
        }).toList();
      } else if (_statusFilter != 'all') {
        final targetActive = _statusFilter == 'true';
        results = results.where((doc) {
          final d = doc as Map;
          final val = d['is_active'];
          final active =
              val == null ? true : (val == true || val == 'true' || val == 1);
          return active == targetActive;
        }).toList();
      }
      setState(() {
        if (reset) {
          _items = results;
        } else {
          _items = [..._items, ...results];
        }
        _page = (reset ? 1 : _page) + 1;
        _hasMore = data['next'] != null;
      });
    } catch (_) {
      if (mounted && version == _loadVersion && !reset) {
        setState(() => _hasMore = false);
      }
    } finally {
      if (mounted && version == _loadVersion) setState(() => _loading = false);
    }
  }

  Future<void> _bulkImport() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx'],
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    final path = file.path;
    final bytes = file.bytes;
    if (path == null && bytes == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read file data.')),
        );
      }
      return;
    }

    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Text('Importing doctors…'),
          ],
        ),
      ),
    );

    try {
      final res = await _service.bulkUploadCsv(
        filePath: path,
        fileBytes: bytes,
        fileName: file.name,
      );
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      final detail = res['detail'] as String? ?? 'Import complete.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(detail), backgroundColor: Colors.green),
        );
        _load(reset: true);
      }
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      final msg = e.toString().contains('detail')
          ? e.toString()
          : 'Import failed. Please check the CSV format.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _showUploadHistory() async {
    final auth = ref.read(authProvider);
    final canDeleteDoctors = auth.isOwner || auth.isSupervisor;
    List uploads = [];
    bool loading = true;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setS) {
            if (loading) {
              _service.uploadsList().then((data) {
                if (ctx.mounted)
                  setS(() {
                    uploads = data;
                    loading = false;
                  });
              }).catchError((_) {
                if (ctx.mounted) setS(() => loading = false);
              });
            }
            return AlertDialog(
              title: const Text('Doctor Upload History'),
              content: SizedBox(
                width: double.maxFinite,
                height: 320,
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : uploads.isEmpty
                        ? const Center(child: Text('No uploads yet.'))
                        : ListView.builder(
                            itemCount: uploads.length,
                            itemBuilder: (_, i) {
                              final u = uploads[i] as Map<String, dynamic>;
                              return ListTile(
                                leading: const Icon(Icons.upload_file,
                                    color: AppColors.primary),
                                title: Text(
                                    u['original_filename'] as String? ?? ''),
                                subtitle: Text(
                                  '${u['rows_imported']} doctors  •  ${(u['created_at'] as String? ?? '').substring(0, 10)}',
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  tooltip: 'Delete upload record',
                                  onPressed: () async {
                                    // Ask whether to also delete doctors
                                    bool? deleteDoctors;
                                    await showDialog(
                                      context: ctx,
                                      builder: (_) => AlertDialog(
                                        title: const Text('Delete upload?'),
                                        content: Text(canDeleteDoctors
                                            ? 'Do you also want to delete the doctors imported by this upload?\n\nTheir hospitals will also be removed if no other doctors belong to them.'
                                            : 'Delete this upload record? The imported doctors will be kept.'),
                                        actions: [
                                          TextButton(
                                              onPressed: () {
                                                deleteDoctors = null;
                                                Navigator.pop(_);
                                              },
                                              child: const Text('Cancel')),
                                          TextButton(
                                              onPressed: () {
                                                deleteDoctors = false;
                                                Navigator.pop(_);
                                              },
                                              child: const Text('Record Only')),
                                          if (canDeleteDoctors)
                                            TextButton(
                                              onPressed: () {
                                                deleteDoctors = true;
                                                Navigator.pop(_);
                                              },
                                              child: const Text(
                                                  'Delete Doctors Too',
                                                  style: TextStyle(
                                                      color: Colors.red)),
                                            ),
                                        ],
                                      ),
                                    );
                                    if (deleteDoctors == null) return;
                                    final res = await _service.deleteUpload(
                                        u['id'] as int,
                                        deleteDoctors: deleteDoctors!);
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                              res['detail'] as String? ??
                                                  'Deleted.'),
                                          backgroundColor: Colors.green,
                                        ),
                                      );
                                    }
                                    setS(() {
                                      uploads.removeAt(i);
                                    });
                                    if (deleteDoctors == true)
                                      _load(reset: true);
                                  },
                                ),
                              );
                            },
                          ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Close')),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickStaff() async {
    final ctrl = TextEditingController();
    int? chosen = _staffId;
    String chosenName = _staffName;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setModal) {
        final q = ctrl.text.toLowerCase();
        final filtered = _staffList.where((s) {
          if (q.isEmpty) return true;
          final name =
              s['full_name'] as String? ?? s['username'] as String? ?? '';
          return name.toLowerCase().contains(q);
        }).toList();

        return Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.6,
            child: Column(children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                    color: const Color(0xFFD1D5DB),
                    borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: ctrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: 'Search staff...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    filled: true,
                    fillColor: const Color(0xFFF3F4F6),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(
                        vertical: 10, horizontal: 12),
                  ),
                  onChanged: (_) => setModal(() {}),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final s = filtered[i];
                    final id = s['id'] as int?;
                    final name = s['full_name'] as String? ??
                        s['username'] as String? ??
                        '—';
                    final isInactive = s['is_active'] == false;
                    final sel = chosen == id;
                    return ListTile(
                      title: Text(name,
                          style: TextStyle(
                              fontWeight:
                                  sel ? FontWeight.w700 : FontWeight.normal,
                              color: sel ? AppColors.primary : AppColors.text)),
                      subtitle: isInactive
                          ? const Text('Deactivated — historical data')
                          : null,
                      trailing: sel
                          ? const Icon(Icons.check,
                              color: AppColors.primary, size: 18)
                          : null,
                      onTap: () {
                        chosen = id;
                        chosenName = name;
                        Navigator.of(ctx).pop();
                      },
                    );
                  },
                ),
              ),
            ]),
          ),
        );
      }),
    );

    if (chosen != _staffId) {
      setState(() {
        _staffId = chosen;
        _staffName = chosenName;
      });
      _load(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final isOwner = auth.isOwner;
    final canDeleteDoctors = isOwner || auth.isSupervisor;
    final selectMode = canDeleteDoctors && _selectMode;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: selectMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: _exitSelectMode,
              )
            : null,
        title: selectMode
            ? Text('${_selectedIds.length} selected')
            : const Text('Doctors'),
        actions: selectMode
            ? [
                if (_selectedIds.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.delete, color: Colors.red),
                    tooltip: 'Delete selected',
                    onPressed: _bulkDeleteSelected,
                  ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      if (_selectedIds.length ==
                          _items.where((d) => d['can_edit'] != false).length) {
                        _selectedIds.clear();
                      } else {
                        _selectedIds.addAll(_items
                            .where((d) => d['can_edit'] != false)
                            .map((d) => (d['id'] as int)));
                      }
                    });
                  },
                  child: Text(
                    _selectedIds.length ==
                            _items.where((d) => d['can_edit'] != false).length
                        ? 'Deselect All'
                        : 'Select All',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'Add Doctor',
                  onPressed: () async {
                    await context.push('/doctor-form');
                    _load(reset: true);
                  },
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert),
                  onSelected: (v) {
                    if (v == 'import') _bulkImport();
                    if (v == 'history') _showUploadHistory();
                    if (v == 'select' && canDeleteDoctors)
                      setState(() => _selectMode = true);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                        value: 'import',
                        child: Row(children: [
                          Icon(Icons.upload_file, size: 18),
                          SizedBox(width: 8),
                          Text('Import from CSV/XLSX')
                        ])),
                    const PopupMenuItem(
                        value: 'history',
                        child: Row(children: [
                          Icon(Icons.history, size: 18),
                          SizedBox(width: 8),
                          Text('Upload History')
                        ])),
                    if (canDeleteDoctors)
                      const PopupMenuItem(
                          value: 'select',
                          child: Row(children: [
                            Icon(Icons.checklist, size: 18),
                            SizedBox(width: 8),
                            Text('Select & Delete')
                          ])),
                  ],
                ),
                PageFilterButton(
                    expanded: _showFilters,
                    onPressed: () =>
                        setState(() => _showFilters = !_showFilters)),
              ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(children: [
        PageFilterPanel(
            expanded: _showFilters,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: TextField(
                  controller: _searchCtrl,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search doctors…',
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
              ),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                width: double.infinity,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  _buildStatusChip('Active', 'true', Colors.green),
                  _buildStatusChip('Due', 'due', Colors.amber[800]!),
                  _buildStatusChip('Deactivated', 'false', Colors.orange[800]!),
                  _buildStatusChip('All', 'all', AppColors.primary),
                ]),
              ),
              if (isOwner || ref.watch(authProvider).isSupervisor)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(children: [
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _mineOnly = !_mineOnly;
                          if (_mineOnly) _staffId = null;
                        });
                        _load(reset: true);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: _mineOnly
                              ? AppColors.primary
                              : AppColors.grayLight,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: _mineOnly
                                  ? AppColors.primary
                                  : AppColors.border),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            _mineOnly ? Icons.person : Icons.people_outline,
                            size: 14,
                            color: _mineOnly
                                ? Colors.white
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _mineOnly ? 'My Doctors' : 'All Doctors',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _mineOnly ? Colors.white : AppColors.text,
                            ),
                          ),
                        ]),
                      ),
                    ),
                    if (!_mineOnly) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: GestureDetector(
                          onTap: _pickStaff,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: _staffId != null
                                  ? AppColors.primaryLight
                                  : AppColors.grayLight,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: _staffId != null
                                      ? AppColors.primary
                                      : AppColors.border),
                            ),
                            child: Row(children: [
                              Icon(Icons.person_search,
                                  size: 14,
                                  color: _staffId != null
                                      ? AppColors.primary
                                      : AppColors.textSecondary),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _staffId != null
                                      ? _staffName
                                      : 'Filter by Staff',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _staffId != null
                                          ? AppColors.primary
                                          : AppColors.textSecondary),
                                ),
                              ),
                              if (_staffId != null)
                                GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _staffId = null;
                                      _staffName = 'All Staff';
                                    });
                                    _load(reset: true);
                                  },
                                  child: const Icon(Icons.close,
                                      size: 14, color: AppColors.primary),
                                ),
                            ]),
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              const Divider(height: 1),
            ])),
        Expanded(
          child: _loading && _items.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.person_search_outlined,
                          size: 52, color: AppColors.grayMedium),
                      const SizedBox(height: 12),
                      Text(
                        _mineOnly
                            ? 'You haven\'t added any doctors yet'
                            : 'No doctors found',
                        style: const TextStyle(
                            fontSize: 16, color: AppColors.textSecondary),
                      ),
                      if (_mineOnly) ...[
                        const SizedBox(height: 12),
                        TextButton.icon(
                          onPressed: () async {
                            await context.push('/doctor-form');
                            _load(reset: true);
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('Add Doctor'),
                        ),
                      ],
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
                            final d = _items[i] as Map<String, dynamic>;
                            final id = d['id'] as int;
                            final isSelected = _selectedIds.contains(id);
                            return _DoctorCard(
                              doctor: d,
                              selectMode: selectMode,
                              isSelected: isSelected,
                              onTap: () async {
                                if (selectMode) {
                                  _toggleSelect(id);
                                } else {
                                  final staff = _staffId ??
                                      (_mineOnly
                                          ? ref.read(authProvider).user?.id
                                          : null);
                                  await context.push(
                                      '/doctor/${d['id']}${staff == null ? '' : '?staff_id=$staff'}');
                                  _load(reset: true);
                                }
                              },
                              onLongPress:
                                  !canDeleteDoctors || d['can_edit'] == false
                                      ? null
                                      : () {
                                          if (!_selectMode) {
                                            setState(() {
                                              _selectMode = true;
                                              _selectedIds.add(id);
                                            });
                                          }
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

  Widget _buildStatusChip(String label, String value, Color color) {
    final sel = _statusFilter == value;
    return GestureDetector(
      onTap: () {
        if (_statusFilter != value) {
          setState(() => _statusFilter = value);
          _load(reset: true);
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: sel ? color : color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: sel ? color : color.withValues(alpha: 0.3)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: sel ? Colors.white : color,
          ),
        ),
      ),
    );
  }
}

class _DoctorCard extends StatelessWidget {
  final Map<String, dynamic> doctor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selectMode;
  final bool isSelected;
  const _DoctorCard({
    required this.doctor,
    required this.onTap,
    this.onLongPress,
    this.selectMode = false,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final specialization = doctor['specialization'] as String? ?? '';
    final hospitalName = (doctor['hospital_name'] as String? ?? '').trim();
    final rawActive = doctor['is_active'];
    final isActive = rawActive == null
        ? true
        : (rawActive == true || rawActive == 'true' || rawActive == 1);
    final isHandedOver = doctor['is_handed_over'] == true;
    final createdByName = doctor['created_by_name'] as String?;
    final isOverdue = doctor['is_overdue'] == true;
    final daysSince = doctor['days_since_last_visit'] as int?;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.primaryLight
              : (!isActive
                  ? Colors.grey.withValues(alpha: 0.06)
                  : Colors.white),
          borderRadius: BorderRadius.circular(12),
          border: isSelected
              ? Border.all(color: AppColors.primary, width: 1.5)
              : (!isActive
                  ? Border.all(color: Colors.orange.withValues(alpha: 0.3))
                  : null),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
          ],
        ),
        child: Row(children: [
          if (selectMode)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Icon(
                isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: isSelected ? AppColors.primary : AppColors.grayMedium,
                size: 22,
              ),
            )
          else
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: isActive
                      ? AppColors.primaryLight
                      : Colors.orange.withValues(alpha: 0.1),
                  shape: BoxShape.circle),
              child: Icon(Icons.person_rounded,
                  color: isActive ? AppColors.primary : Colors.orange[800],
                  size: 22),
            ),
          if (!selectMode) const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doctor['name'] as String? ?? '',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color:
                          isActive ? AppColors.text : AppColors.textSecondary)),
              ...[
                const SizedBox(height: 2),
                Row(children: [
                  const Icon(Icons.local_hospital_outlined,
                      size: 12, color: AppColors.textSecondary),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                        hospitalName.isEmpty
                            ? 'Hospital / clinic not specified'
                            : hospitalName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.textSecondary)),
                  ),
                ]),
              ],
              const SizedBox(height: 6),
              DoctorRecencyBadge(
                  days: daysSince, overdue: isOverdue, active: isActive),
              const SizedBox(height: 6),
              if (specialization.isNotEmpty || isHandedOver) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (specialization.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primaryLight,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(specialization,
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.primary,
                                fontWeight: FontWeight.w500)),
                      ),
                    if (isHandedOver)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.blue.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: Colors.blue.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.swap_horiz,
                                size: 12, color: Colors.blue),
                            const SizedBox(width: 3),
                            Text(
                              createdByName != null && createdByName.isNotEmpty
                                  ? 'Handover · '
                                  : 'Handover',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.blue,
                                  fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ]),
          ),
          const Icon(Icons.chevron_right, color: AppColors.grayMedium),
        ]),
      ),
    );
  }
}
