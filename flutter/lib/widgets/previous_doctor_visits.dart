import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/visit_service.dart';

class PreviousDoctorVisits extends StatefulWidget {
  final int visitId;
  final String staffName;
  final void Function(int) onOpen;
  const PreviousDoctorVisits(
      {super.key,
      required this.visitId,
      required this.staffName,
      required this.onOpen});

  @override
  State<PreviousDoctorVisits> createState() => _PreviousDoctorVisitsState();
}

class _PreviousDoctorVisitsState extends State<PreviousDoctorVisits> {
  List<dynamic> _visits = [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final visits = await VisitService().previousVisits(widget.visitId);
      if (mounted) setState(() => _visits = visits);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _date(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    return date == null
        ? 'Date unavailable'
        : DateFormat('d MMM yyyy').format(date.toLocal());
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Previous visits to this doctor',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('${widget.staffName} · Up to 5 visits before this one',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          if (_loading)
            const LinearProgressIndicator()
          else if (_failed)
            TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Could not load previous visits. Retry'))
          else if (_visits.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                    'No earlier visits by this staff member to this doctor.'))
          else
            LayoutBuilder(builder: (context, constraints) {
              final width = (constraints.maxWidth - 16) / 3;
              return Wrap(spacing: 8, runSpacing: 8, children: [
                for (final visit in _visits)
                  SizedBox(width: width, child: Semantics(
                    label: 'Open visit on ${_date(visit['visit_time'])}', button: true,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        side: BorderSide(color: Theme.of(context).colorScheme.primary.withValues(alpha: .25)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => widget.onOpen(visit['id'] as int),
                      child: Text(_date(visit['visit_time']), textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  )),
              ]);
            }),
        ],
      );
}
