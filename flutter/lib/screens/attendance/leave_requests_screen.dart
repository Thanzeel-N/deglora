import '../../widgets/page_filters.dart';
import 'package:flutter/material.dart';
import '../../services/attendance_service.dart';
import '../../core/constants/app_colors.dart';
import 'package:intl/intl.dart';

class LeaveRequestsScreen extends StatefulWidget {
  final int userId;
  final bool canReview;
  final int? staffId;
  const LeaveRequestsScreen({
    super.key,
    required this.userId,
    required this.canReview,
    this.staffId,
  });

  @override
  State<LeaveRequestsScreen> createState() => _LeaveRequestsScreenState();
}

class _LeaveRequestsScreenState extends State<LeaveRequestsScreen> {
  bool _showFilters = false;

  final _service = LeaveApplicationService();
  List<dynamic> _requests = [];
  bool _loading = true;
  String? _error;
  final Set<int> _saving = {};
  String _filter = 'all';

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    return parsed == null
        ? '—'
        : DateFormat('d MMM yyyy').format(parsed.toLocal());
  }

  String _label(String value) =>
      '${value[0].toUpperCase()}${value.substring(1)}';

  Widget _requestCard(dynamic request) {
    final id = request['id'] as int;
    final status = request['status'] as String;
    final pending = status == 'pending';
    final color = pending
        ? const Color(0xFF9A5700)
        : status == 'approved'
            ? const Color(0xFF087F5B)
            : const Color(0xFFB42340);
    final day = DateTime.tryParse(request['leave_date'] as String? ?? '');
    final own = request['staff'] == widget.userId;
    final name = (request['staff_name'] as String? ?? '').trim();
    final remarks = (request['remarks'] as String? ?? '').trim();
    final reviewer = (request['approved_by_name'] as String? ?? '').trim();
    final canReview = widget.canReview && !own && pending;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1B3150).withValues(alpha: 0.035),
            blurRadius: 24,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 58,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F3F9),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      Text(
                        day == null
                            ? '--'
                            : DateFormat('MMM').format(day).toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          letterSpacing: 1.3,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF56647B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        day == null ? '--' : '${day.day}',
                        style: const TextStyle(
                          fontSize: 27,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF16243C),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            own
                                ? 'Personal leave'
                                : (name.isEmpty ? 'Staff member' : name),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF16243C),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _label(status),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: color,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        request['reason'] as String,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: Color(0xFF56647B),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        day == null
                            ? _date(request['leave_date'])
                            : DateFormat('EEEE, yyyy').format(day),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF65738A),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (remarks.isNotEmpty ||
                reviewer.isNotEmpty ||
                request['applied_at'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(
                      request['applied_at'] != null
                          ? 'Submitted ${_date(request['applied_at'])}'
                          : 'Request details',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF65738A),
                      ),
                    ),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (reviewer.isNotEmpty)
                              Text('${_label(status)} by $reviewer'),
                            if (remarks.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  remarks,
                                  style: const TextStyle(height: 1.5),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (canReview)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _saving.contains(id)
                          ? null
                          : () => _review(id, 'approved'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryLight,
                        foregroundColor: AppColors.primary,
                        minimumSize: const Size(120, 46),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('Approve'),
                    ),
                    TextButton(
                      onPressed: _saving.contains(id)
                          ? null
                          : () => _review(id, 'rejected'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFB42340),
                        minimumSize: const Size(100, 46),
                      ),
                      child: const Text('Reject'),
                    ),
                  ],
                ),
              ),
            if (_saving.contains(id))
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final pending = _requests.where((r) => r['status'] == 'pending').length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Time off.',
            style: TextStyle(
              fontSize: 38,
              height: 1.1,
              letterSpacing: -1.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF16243C),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.canReview
                ? 'Your team. Their time. All in one place.'
                : 'A little space for life outside work.',
            style: const TextStyle(fontSize: 14, color: Color(0xFF65738A)),
          ),
          const SizedBox(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Wrap(
              spacing: 36,
              runSpacing: 16,
              children: [
                _metric(
                  '${_requests.length}',
                  'Total requests',
                  AppColors.primary,
                ),
                _metric('$pending', 'Awaiting review', AppColors.primary),
              ],
            ),
          ),
          const SizedBox(height: 24),
          PageFilterPanel(
              expanded: _showFilters,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final status in [
                      'all',
                      'pending',
                      'approved',
                      'rejected'
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          showCheckmark: false,
                          selected: _filter == status,
                          selectedColor: AppColors.primaryLight,
                          backgroundColor: Colors.white,
                          side: BorderSide.none,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          label: Text(_label(status)),
                          labelStyle: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _filter == status
                                ? AppColors.primary
                                : const Color(0xFF56647B),
                          ),
                          onSelected: (_) => setState(() => _filter = status),
                        ),
                      ),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _metric(String value, String label, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style:
                const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ],
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final requests = await _service.list(
        params: {if (widget.staffId != null) 'staff_id': widget.staffId},
      );
      if (mounted) setState(() => _requests = requests);
    } catch (e) {
      if (mounted) setState(() => _error = leaveErrorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _review(int id, String action) async {
    if (_saving.contains(id)) return;
    setState(() => _saving.add(id));
    try {
      await _service.action(id, {'action': action});
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(leaveErrorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _requests
        .where((r) => _filter == 'all' || r['status'] == _filter)
        .toList();
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6FA),
      appBar: AppBar(
        title: const Text(
          'Leave history',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: const Color(0xFFF5F6FA),
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: 'Refresh history',
            icon: const Icon(Icons.refresh_rounded),
          ),
          PageFilterButton(
              expanded: _showFilters,
              onPressed: () => setState(() => _showFilters = !_showFilters)),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _emptyState(
                        Icons.cloud_off_outlined,
                        "Could not load history",
                        _error!,
                        retry: true,
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(child: _header()),
                            if (visible.isEmpty)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: _emptyState(
                                  Icons.event_available_outlined,
                                  _requests.isEmpty
                                      ? 'No leave requests yet.'
                                      : 'No $_filter requests',
                                  _requests.isEmpty
                                      ? 'Requests you submit will appear here.'
                                      : 'Choose another status to see more requests.',
                                ),
                              )
                            else
                              SliverPadding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 0, 20, 24),
                                sliver: SliverList(
                                  delegate: SliverChildBuilderDelegate(
                                    (context, index) =>
                                        _requestCard(visible[index]),
                                    childCount: visible.length,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState(
    IconData icon,
    String title,
    String description, {
    bool retry = false,
  }) =>
      Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: const BoxDecoration(
                    color: AppColors.primaryLight,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 32, color: AppColors.primary),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    height: 1.5,
                  ),
                ),
                if (retry) ...[
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _load, child: const Text('Retry')),
                ],
              ],
            ),
          ),
        ),
      );
}
