import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../services/hospital_service.dart';
import '../../widgets/app_page_content.dart';

class HospitalListScreen extends StatefulWidget {
  const HospitalListScreen({super.key});

  @override
  State<HospitalListScreen> createState() => _HospitalListScreenState();
}

class _HospitalListScreenState extends State<HospitalListScreen> {
  final _service = HospitalService();
  final _searchCtrl = TextEditingController();

  List<dynamic> _allItems = [];
  List<dynamic> _filtered = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_applyFilter);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_applyFilter);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final items = await _service.list();
      if (mounted) {
        setState(() {
          _allItems = items;
          _applyFilter();
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyFilter() {
    final q = _searchCtrl.text.trim().toLowerCase();
    setState(() {
      if (q.isEmpty) {
        _filtered = List.from(_allItems);
      } else {
        _filtered = _allItems.where((h) {
          final name = (h['name'] as String? ?? '').toLowerCase();
          final address = (h['address'] as String? ?? '').toLowerCase();
          final contact = (h['contact'] as String? ?? '').toLowerCase();
          return name.contains(q) || address.contains(q) || contact.contains(q);
        }).toList();
      }
    });
  }

  Future<void> _deleteHospital(Map<String, dynamic> h) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Hospital'),
        content: Text('Delete "${h['name']}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      try {
        await _service.delete(h['id'] as int);
        if (mounted) {
          setState(() {
            _allItems.removeWhere((item) => item['id'] == h['id']);
            _applyFilter();
          });
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to delete hospital.')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Hospitals'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Add Hospital',
            onPressed: () async {
              await context.push('/hospital-form');
              _load();
            },
          ),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: TextField(
            controller: _searchCtrl,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search hospitals',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () => _searchCtrl.clear(),
                    )
                  : null,
              filled: true,
              fillColor: AppColors.background,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none),
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _filtered.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.local_hospital_outlined,
                            size: 52, color: AppColors.grayMedium),
                        const SizedBox(height: 12),
                        Text(
                          _searchCtrl.text.isEmpty
                              ? 'No hospitals found'
                              : 'No hospitals match "${_searchCtrl.text}"',
                          style: const TextStyle(
                              fontSize: 16, color: AppColors.textSecondary),
                        ),
                      ]))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final h = _filtered[i] as Map<String, dynamic>;
                          return _HospitalCard(
                            hospital: h,
                            onTap: () async {
                              await context.push('/hospital/${h['id']}');
                              _load();
                            },
                            onEdit: () async {
                              await context.push('/hospital-form?id=${h['id']}');
                              _load();
                            },
                            onDelete: () => _deleteHospital(h),
                          );
                        },
                      ),
                    ),
        ),
      ]),
      ),
    );
  }
}

class _HospitalCard extends StatelessWidget {
  final Map<String, dynamic> hospital;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _HospitalCard({
    required this.hospital,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final doctorCount = hospital['doctors_count'] as int? ?? 0;
    final productCount = hospital['products_count'] as int? ?? 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.04), blurRadius: 6)
          ],
        ),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
                color: AppColors.primaryLight, shape: BoxShape.circle),
            child: const Icon(Icons.local_hospital_rounded,
                color: AppColors.primary, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text(hospital['name'] as String? ?? '',
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text)),
              if ((hospital['address'] as String?)?.isNotEmpty == true) ...[
                const SizedBox(height: 2),
                Text(hospital['address'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ],
              const SizedBox(height: 6),
              Row(children: [
                _chip(Icons.people_outlined, '$doctorCount doctors'),
                const SizedBox(width: 8),
                _chip(Icons.medication_outlined, '$productCount products'),
              ]),
            ]),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 18,
                color: AppColors.primary),
            tooltip: 'Edit',
            onPressed: onEdit,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 18,
                color: AppColors.danger),
            tooltip: 'Delete',
            onPressed: onDelete,
          ),
        ]),
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Row(children: [
      Icon(icon, size: 13, color: AppColors.textSecondary),
      const SizedBox(width: 3),
      Text(label,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
    ]);
  }
}
