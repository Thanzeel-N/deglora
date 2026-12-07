import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/visit_constants.dart';
import '../../services/visit_service.dart';
import '../../widgets/previous_doctor_visits.dart';
import '../../widgets/app_page_content.dart';

import 'visit_edit_screen.dart';

class VisitDetailScreen extends StatefulWidget {
  final int id;
  const VisitDetailScreen({super.key, required this.id});

  @override
  State<VisitDetailScreen> createState() => _VisitDetailScreenState();
}

class _VisitDetailScreenState extends State<VisitDetailScreen> {
  final _service = VisitService();
  Map<String, dynamic>? _visit;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final data = await _service.getById(widget.id);
      if (mounted) setState(() { _visit = data; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Visit #${widget.id}'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.text,
        elevation: 0,
        actions: [
          if (_visit != null && _visit!['can_edit'] != false)
            IconButton(
              icon: const Icon(Icons.edit, size: 20),
              onPressed: () async {
                final result = await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => VisitEditScreen(visit: _visit!)),
                );
                if (result == true) {
                  setState(() => _loading = true);
                  _load();
                }
              },
            ),
        ],
      ),
      body: AppPageContent(
        maxWidth: 880,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    final v = _visit;
    if (v == null) {
      if (_loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline, color: AppColors.danger, size: 40),
          const SizedBox(height: 8),
          Text(_error ?? 'Failed to load visit', style: const TextStyle(color: AppColors.danger)),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }

    final imageProof = v['image_proof'] as String?;
    final productsShown = (v['products_shown_detail'] as List?) ?? [];
    final samplesGiven = (v['samples_given_detail'] as List?) ?? [];
    final sampleRequests = (v['sample_requests_detail'] as List?) ?? [];
    final meetingWith = selectedMeetingRoles(v['meeting_done_with']);
    final notes = v['notes'] as String?;
    final visitTime = v['visit_time'] as String?;

    String formattedTime = '';
    if (visitTime != null) {
      try {
        final dt = DateTime.parse(visitTime).toLocal();
        formattedTime =
            '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}  '
            '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      } catch (_) {
        formattedTime = visitTime;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // ── Header card ───────────────────────────────────────────────────
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _row(Icons.person, v['doctor_name'] as String? ?? '—', bold: true),
          const SizedBox(height: 4),
          _row(Icons.local_hospital, v['hospital_name'] as String? ?? '—'),
          const SizedBox(height: 4),
          _row(Icons.access_time, formattedTime.isNotEmpty ? formattedTime : '—'),
          if (v['staff_name'] != null) ...[
            const SizedBox(height: 4),
            _row(Icons.badge, v['staff_name'] as String),
          ],
          if (jointVisitLabel(v) case final String label) ...[
            const SizedBox(height: 4),
            _row(Icons.groups, label),
          ],
        ])),

        const SizedBox(height: 12),

        // ── Status chips ──────────────────────────────────────────────────
        _card(child: Wrap(spacing: 8, runSpacing: 8, children: [
          _chip(
            icon: Icons.medication,
            label: 'Activity Asked',
            active: v['activated_asked'] == true,
          ),
          _chip(
            icon: Icons.science,
            label: 'Sample asked',
            active: v['sample_asked'] == true,
          ),
          _chip(
            icon: Icons.inventory_2,
            label: 'Sample given',
            active: v['sample_given'] == true,
          ),
        ])),

        const SizedBox(height: 12),

        // ── Product promoted ──────────────────────────────────────────────
        if (v['product_name'] != null) ...[
          _sectionHeader('Product Promoted'),
          _card(child: _row(Icons.star, v['product_name'] as String)),
          const SizedBox(height: 12),
        ],

        // ── Meeting done with ─────────────────────────────────────────────
        if (meetingWith.isNotEmpty) ...[
          _sectionHeader('Meeting Done With'),
          _card(child: _row(Icons.groups,
              meetingWith.join(', '))),
          const SizedBox(height: 12),
        ],

        // ── Products shown ────────────────────────────────────────────────
        if (productsShown.isNotEmpty) ...[
          _sectionHeader('Products Shown (${productsShown.length})'),
          _card(child: Column(
            children: productsShown.map<Widget>((p) =>
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: _row(Icons.check_circle_outline,
                    p['name'] as String? ?? p['id'].toString()),
              ),
            ).toList(),
          )),
          const SizedBox(height: 12),
        ],

        // ── Samples given ─────────────────────────────────────────────────
        if (samplesGiven.isNotEmpty) ...[
          _sectionHeader('Samples Given'),
          _card(child: Column(
            children: samplesGiven.map<Widget>((s) {
              final name = s['product_name'] as String? ?? '—';
              final qty = s['quantity'] ?? s['quantity_given'] ?? '';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: _row(Icons.inventory, '$name${qty != '' ? '  ×$qty' : ''}'),
              );
            }).toList(),
          )),
          const SizedBox(height: 12),
        ],

        // ── Sample requests ───────────────────────────────────────────────
        if (sampleRequests.isNotEmpty) ...[
          _sectionHeader('Sample Requests'),
          _card(child: Column(
            children: sampleRequests.map<Widget>((s) {
              final name = s['product_name'] as String? ?? '—';
              final qty = s['quantity_requested'] ?? '';
              final status = s['status'] as String? ?? '';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  const Icon(Icons.request_page, size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(child: Text('$name${qty != '' ? '  ×$qty' : ''}',
                      style: const TextStyle(fontSize: 13))),
                  if (status.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: status == 'approved'
                            ? AppColors.success.withValues(alpha: 0.15)
                            : AppColors.warning.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(status,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: status == 'approved'
                                  ? AppColors.success
                                  : AppColors.warning)),
                    ),
                ]),
              );
            }).toList(),
          )),
          const SizedBox(height: 12),
        ],

        // ── Notes ─────────────────────────────────────────────────────────
        if (notes != null && notes.isNotEmpty) ...[
          _sectionHeader('Notes'),
          _card(child: Text(notes, style: const TextStyle(fontSize: 13, color: AppColors.text))),
          const SizedBox(height: 12),
        ],

        // ── Image proof ───────────────────────────────────────────────────
        if (imageProof != null && imageProof.isNotEmpty) ...[
          _sectionHeader('Image Proof'),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: CachedNetworkImage(
              imageUrl: imageProof,
              width: double.infinity,
              fit: BoxFit.cover,
              placeholder: (_, __) => Container(
                height: 200,
                color: AppColors.grayLight,
                child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
              ),
              errorWidget: (_, __, ___) => Container(
                height: 120,
                color: AppColors.grayLight,
                child: const Center(child: Icon(Icons.broken_image, color: AppColors.gray)),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        const SizedBox(height: 12),
        PreviousDoctorVisits(
          key: ValueKey('${widget.id}-${v['updated_at'] ?? v['visit_time']}'),
          visitId: widget.id,
          staffName: v['staff_name']?.toString() ?? 'Staff member',
          onOpen: (id) => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => VisitDetailScreen(id: id))),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }

  Widget _card({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: child,
      );

  Widget _sectionHeader(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(title,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
                letterSpacing: 0.5)),
      );

  Widget _row(IconData icon, String text, {bool bold = false}) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
                    color: AppColors.text)),
          ),
        ],
      );

  Widget _chip({required IconData icon, required String label, bool active = false}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.success.withValues(alpha: 0.12)
              : AppColors.grayLight,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: active ? AppColors.success : AppColors.border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(active ? Icons.check_circle : icon,
              size: 14,
              color: active ? AppColors.success : AppColors.gray),
          const SizedBox(width: 5),
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active ? AppColors.success : AppColors.textSecondary)),
        ]),
      );
}

