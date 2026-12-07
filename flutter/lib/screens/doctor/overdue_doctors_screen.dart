import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import 'dart:convert';
import 'package:printing/printing.dart';
import '../../services/doctor_service.dart';
import '../../services/supervisor_service.dart';
import '../../widgets/app_page_content.dart';

class OverdueDoctorsScreen extends ConsumerStatefulWidget {
  const OverdueDoctorsScreen({super.key});

  @override
  ConsumerState<OverdueDoctorsScreen> createState() => _OverdueDoctorsScreenState();
}

class _OverdueDoctorsScreenState extends ConsumerState<OverdueDoctorsScreen> {
  final _service = DoctorService();
  final _supervisorService = SupervisorService();
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _data;

  List<dynamic> _subordinates = [];
  int? _selectedStaffId;
  int _loadVersion = 0;

  int? get _effectiveStaffId {
    final auth = ref.read(authProvider);
    return auth.isSupervisor && !auth.isOwner ? auth.user?.id : _selectedStaffId;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSubordinates();
      _load();
    });
  }

  Future<void> _loadSubordinates() async {
    final authState = ref.read(authProvider);
    if (authState.isOwner) {
      try {
        final subs = await _supervisorService.subordinates();
        if (mounted) {
          setState(() {
            _subordinates = subs as List<dynamic>? ?? [];
          });
        }
      } catch (e) {
        // ignore error silently as it's a non-blocking filter
      }
    }
  }

  Future<void> _load() async {
    final version = ++_loadVersion;
    setState(() { _loading = true; _error = null; });
    try {
      final staffId = _effectiveStaffId;
      final data = await _service.overdueList(staffId: staffId);
      if (mounted && version == _loadVersion) setState(() { _data = data; _loading = false; });
    } catch (e) {
      if (mounted && version == _loadVersion) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _exportCsv(BuildContext context) async {
    if (_data == null) return;
    try {
      final groups = _data!['groups'] as Map<String, dynamic>? ?? {};
      final List<String> csvRows = [];
      // Header
      csvRows.add('Name,Hospital,Specialization,Visits,Last Visit,Days Overdue,Category');

      final categories = {
        'never': 'Never Visited',
        'over_60': '60+ Days Overdue',
        '30_60': '30-60 Days Overdue',
        '15_30': '15-30 Days Overdue',
      };

      for (final entry in categories.entries) {
        final list = groups[entry.key] as List? ?? [];
        for (final doc in list) {
          final m = doc as Map<String, dynamic>;
          final name = (m['name'] ?? '').toString().replaceAll(',', ' ');
          final hospital = (m['hospital'] ?? '').toString().replaceAll(',', ' ');
          final spec = (m['specialization'] ?? '').toString().replaceAll(',', ' ');
          final visits = m['visit_count'] ?? 0;
          final lastVisit = m['last_visit'] ?? 'Never';
          final daysSince = m['days_since'] ?? 'N/A';
          final category = entry.value;

          csvRows.add('$name,$hospital,$spec,$visits,$lastVisit,$daysSince,$category');
        }
      }

      final csvString = csvRows.join('\n');
      final bytes = utf8.encode(csvString);
      
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'overdue_doctors.csv',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to export: $e')),
        );
      }
    }
  }

  List<DropdownMenuItem<int?>> _buildFilterItems() {
    final List<DropdownMenuItem<int?>> items = [
      const DropdownMenuItem<int?>(
        value: null,
        child: Text('All Staff', style: TextStyle(fontWeight: FontWeight.w600)),
      ),
    ];

    for (final sub in _subordinates) {
      final name = '${sub['first_name'] ?? ''} ${sub['last_name'] ?? ''}'.trim();
      items.add(DropdownMenuItem<int?>(
        value: sub['id'] as int,
        child: Text(name.isNotEmpty ? name : (sub['username'] ?? '')),
      ));
    }

    return items;
  }

  Widget _buildFilterDropdown() {
    final items = _buildFilterItems();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Filter by Staff Member',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFD1D5DB)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int?>(
                value: _selectedStaffId,
                isExpanded: true,
                items: items,
                onChanged: (v) {
                  setState(() {
                    _selectedStaffId = v;
                  });
                  _load();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final personalSupervisorView = authState.isSupervisor && !authState.isOwner;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(personalSupervisorView ? 'My Due Doctors' : 'Overdue Doctors',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.text,
        elevation: 0,
        actions: [
          if (_data != null)
            IconButton(
              icon: const Icon(Icons.download),
              tooltip: 'Export CSV',
              onPressed: () => _exportCsv(context),
            ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: AppPageContent(
        maxWidth: 960,
        child: Column(
          children: [
            if (authState.isOwner) _buildFilterDropdown(),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.error_outline,
                                size: 48, color: AppColors.danger),
                            const SizedBox(height: 12),
                            const Text('Failed to load overdue doctors'),
                            const SizedBox(height: 12),
                            ElevatedButton(
                                onPressed: _load, child: const Text('Retry')),
                          ]),
                        )
                      : _buildBody(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final groups = _data?['groups'] as Map<String, dynamic>? ?? {};
    final groupsList = groups.values;
    final total = (_data?['total'] ?? _data?['total_overdue']) as int? ??
        groupsList.fold<int>(0, (sum, list) => sum + ((list as List?)?.length ?? 0));

    final sections = [
      {
        'key': 'never',
        'label': 'Never Visited',
        'color': const Color(0xFF7C3AED),
        'icon': Icons.person_off_outlined,
      },
      {
        'key': 'over_60',
        'label': '60+ Days Overdue',
        'color': AppColors.danger,
        'icon': Icons.warning_amber_rounded,
      },
      {
        'key': '30_60',
        'label': '30–60 Days Overdue',
        'color': AppColors.warning,
        'icon': Icons.schedule,
      },
      {
        'key': '15_30',
        'label': '15–30 Days Overdue',
        'color': const Color(0xFF2563EB),
        'icon': Icons.access_time,
      },
    ];

    if (total == 0) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 80, height: 80,
            decoration: const BoxDecoration(
                color: AppColors.grayLight, shape: BoxShape.circle),
            child: const Icon(Icons.check_circle_outline,
                size: 40, color: AppColors.success),
          ),
          const SizedBox(height: 16),
          const Text('All Doctors Up to Date!',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text)),
          const SizedBox(height: 6),
          const Text('No doctors are overdue for a visit.',
              style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        ]),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Summary banner
          Container(
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: AppColors.danger.withValues(alpha: 0.2)),
            ),
            child: Row(children: [
              const Icon(Icons.people_outline, color: AppColors.danger, size: 32),
              const SizedBox(width: 12),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$total Overdue Doctors',
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.danger)),
                const Text('Require a visit',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary)),
              ]),
            ]),
          ),

          // Group sections
          for (final section in sections)
            ..._buildSection(section, groups),
        ],
      ),
    );
  }

  List<Widget> _buildSection(
      Map<String, dynamic> section, Map<String, dynamic> groups) {
    final list = (groups[section['key'] as String] as List? ?? []);
    if (list.isEmpty) return [];
    return [
      _SectionHeader(
        label: section['label'] as String,
        count: list.length,
        color: section['color'] as Color,
        icon: section['icon'] as IconData,
      ),
      const SizedBox(height: 8),
      ...list.map((doc) => _DoctorCard(
            doc: doc as Map<String, dynamic>,
            accentColor: section['color'] as Color,
            onTap: () => context.push('/doctor/${doc['id']}${_effectiveStaffId == null ? '' : '?staff_id=$_effectiveStaffId'}'),
          )),
      const SizedBox(height: 16),
    ];
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final IconData icon;

  const _SectionHeader({
    required this.label,
    required this.count,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Icon(icon, color: color, size: 18),
      const SizedBox(width: 8),
      Text(label,
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: color)),
      const Spacer(),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20)),
        child: Text('$count',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color)),
      ),
    ]);
  }
}

class _DoctorCard extends StatelessWidget {
  final Map<String, dynamic> doc;
  final Color accentColor;
  final VoidCallback onTap;

  const _DoctorCard({
    required this.doc,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final daysSince = doc['days_since'] as int?;
    final hospital = doc['hospital'] as String?;
    final spec = doc['specialization'] as String?;
    final visits = doc['visit_count'] as int? ?? 0;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 0,
      color: Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  (doc['name'] as String? ?? '?')[0].toUpperCase(),
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: accentColor),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(doc['name'] as String? ?? '',
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text)),
                    if (hospital != null || spec != null)
                      Text(
                          [if (spec != null) spec, if (hospital != null) hospital]
                              .join(' · '),
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary)),
                    const SizedBox(height: 4),
                    Row(children: [
                      const Icon(Icons.history,
                          size: 12, color: AppColors.textSecondary),
                      const SizedBox(width: 3),
                      Text('$visits visits total',
                          style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary)),
                      if (doc['created_by_name'] != null) ...[
                        const Text(' · ',
                            style: TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary)),
                        Flexible(
                          child: Text('By ${doc['created_by_name']}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary)),
                        ),
                      ],
                    ]),
                  ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                daysSince != null ? '$daysSince days' : 'Never',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accentColor),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
