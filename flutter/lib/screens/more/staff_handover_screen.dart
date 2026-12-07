import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../../providers/auth_provider.dart';
import '../../services/field_history_service.dart';
import '../../utils/api_error.dart';
import '../../widgets/app_page_content.dart';

class StaffHandoverScreen extends ConsumerStatefulWidget {
  final int? recipientId;
  const StaffHandoverScreen({super.key, this.recipientId});
  @override
  ConsumerState<StaffHandoverScreen> createState() =>
      _StaffHandoverScreenState();
}

class _StaffHandoverScreenState extends ConsumerState<StaffHandoverScreen> {
  final _service = FieldHistoryService();
  List<dynamic> _grants = [];
  bool _busy = false, _more = false;
  int _page = 1;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool next = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final page = next ? _page + 1 : 1;
    try {
      final data = await _service.page('/staff-handovers/', params: {
        'page': page,
        if (widget.recipientId != null) 'recipient': widget.recipientId
      });
      if (mounted)
        setState(() {
          _grants = next
              ? [..._grants, ...data['results']]
              : List.from(data['results']);
          _page = page;
          _more = data['next'] != null;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _error = 'Could not load access. Check connection and retry.';
          _grants = [];
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _grant() async {
    setState(() => _busy = true);
    List<dynamic> staff;
    try {
      staff =
          (await _service.page('/staff-handovers/staff_options/'))['results'];
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not load staff. Retry when connected.')));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (widget.recipientId != null &&
        !staff.any(
            (s) => s['id'] == widget.recipientId && s['is_active'] == true)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'The receiving staff member must be active and under your management.')));
      return;
    }
    int? source;
    int? recipient = widget.recipientId;
    final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: const Text('Grant field-work history access'),
                  content: SizedBox(
                      width: 440,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text(
                            'Previous doctors appear in My Doctors. The receiving staff member can add their own visits and prescribing. Previous records stay read-only. Access can be revoked.'),
                        DropdownButtonFormField<int>(
                            isExpanded: true,
                            initialValue: source,
                            decoration: const InputDecoration(
                                labelText: 'Previous staff'),
                            items: [
                              for (final s in staff
                                  .where((s) => s['id'] != widget.recipientId))
                                DropdownMenuItem(
                                    value: s['id'] as int,
                                    child: Text(
                                        '${s['name']}${s['is_active'] == true ? '' : ' (inactive)'}'))
                            ],
                            onChanged: (v) => update(() {
                                  source = v;
                                  if (recipient == v) recipient = null;
                                })),
                        DropdownButtonFormField<int>(
                            key: ValueKey(source),
                            isExpanded: true,
                            initialValue: recipient,
                            decoration: const InputDecoration(
                                labelText: 'Receiving staff'),
                            items: [
                              for (final s in staff.where((s) =>
                                  s['is_active'] == true && s['id'] != source))
                                DropdownMenuItem(
                                    value: s['id'] as int,
                                    child: Text(s['name']))
                            ],
                            onChanged: widget.recipientId != null
                                ? null
                                : (v) => update(() => recipient = v)),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: source == null || recipient == null
                            ? null
                            : () => Navigator.pop(ctx, true),
                        child: const Text('Grant access'))
                  ],
                )));
    if (accepted == true && mounted)
      await _mutate(() => _service.grant(source!, recipient!));
  }

  Future<void> _mutate(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    } on DioException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Could not change access: ${readableApiError(e)}')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final manager = auth.isOwner || auth.isSupervisor;
    return Scaffold(
      appBar: AppBar(
          title: Text(manager ? 'Staff handover' : 'Shared field history')),
      floatingActionButton: manager
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : _grant,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Grant access'))
          : null,
      body: AppPageContent(
        maxWidth: 880,
        child: Column(children: [
        const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'Previous field-work history stays read-only. Receiving staff can add their own reports on shared doctors. Internet is required to check access. Expenses, attendance, salary and GPS routes are not shared.')),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          TextButton(
              onPressed: _busy ? null : () => _load(), child: Text(_error!)),
        Expanded(
            child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                    padding: const EdgeInsets.only(bottom: 90),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      if (!_busy && _error == null && _grants.isEmpty)
                        const ListTile(title: Text('No shared history access')),
                      for (final g in _grants)
                        Card(
                            child: ListTile(
                          title: Text(
                              '${g['source_name']} → ${g['recipient_name']}'),
                          subtitle: Text(
                              '${g['revoked_at'] == null ? 'Active · Read-only' : 'Revoked'}\nGranted by ${g['granted_by_name']}'),
                          onTap: _busy || g['revoked_at'] != null
                              ? null
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => SharedFieldHistoryScreen(
                                          grantId: g['id'],
                                          sourceName: g['source_name']))),
                          trailing: manager && g['revoked_at'] == null
                              ? IconButton(
                                  tooltip: 'Revoke access',
                                  icon: const Icon(Icons.lock_outline),
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          final yes = await showDialog<bool>(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                      title: const Text(
                                                          'Revoke access?'),
                                                      content: Text(
                                                          '${g['recipient_name']} will no longer be able to open this shared history.'),
                                                      actions: [
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, false),
                                                            child: const Text(
                                                                'Cancel')),
                                                        FilledButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, true),
                                                            child: const Text(
                                                                'Revoke'))
                                                      ]));
                                          if (yes == true && mounted)
                                            await _mutate(
                                                () => _service.revoke(g['id']));
                                        })
                              : null,
                        )),
                      if (_more)
                        TextButton(
                            onPressed: _busy ? null : () => _load(next: true),
                            child: const Text('Load more')),
                    ]))),
      ]),
      ),
    );
  }
}

class SharedFieldHistoryScreen extends StatefulWidget {
  final int grantId;
  final String sourceName;
  const SharedFieldHistoryScreen(
      {super.key, required this.grantId, required this.sourceName});
  @override
  State<SharedFieldHistoryScreen> createState() =>
      _SharedFieldHistoryScreenState();
}

class _SharedFieldHistoryScreenState extends State<SharedFieldHistoryScreen>
    with WidgetsBindingObserver {
  String _kind = 'doctors';
  List<dynamic> _rows = [];
  bool _busy = false, _more = false;
  int _page = 1, _version = 0;
  String? _error;
  static const _kinds = {
    'doctors': 'Doctors',
    'prescribing': 'Prescribing',
    'visits': 'Visits',
    'samples': 'Samples given',
    'sample_requests': 'Sample requests'
  };
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _load();
    } else {
      _version++;
      setState(() {
        _rows = [];
        _busy = false;
      });
    }
  }

  Future<void> _load({bool next = false}) async {
    final version = ++_version;
    final page = next ? _page + 1 : 1;
    setState(() {
      _busy = true;
      _error = null;
      if (!next) _rows = [];
    });
    try {
      final data = await FieldHistoryService().page(
          '/staff-handovers/${widget.grantId}/history/',
          params: {'kind': _kind, 'page': page});
      if (mounted && version == _version)
        setState(() {
          _rows = next
              ? [..._rows, ...data['results']]
              : List.from(data['results']);
          _page = page;
          _more = data['next'] != null;
        });
    } catch (_) {
      if (mounted && version == _version)
        setState(() {
          _rows = [];
          _more = false;
          _error =
              'History unavailable. Check your connection or ask your manager to confirm access.';
        });
    } finally {
      if (mounted && version == _version) setState(() => _busy = false);
    }
  }

  String _details(Map row) {
    switch (_kind) {
      case 'doctors':
        final overdue = row['is_overdue'] == true
            ? (row['days_since'] != null ? ' · Overdue (${row['days_since']}d)' : ' · Overdue (Never visited)')
            : (row['days_since'] != null ? ' · Visited ${row['days_since']}d ago' : '');
        return '${row['hospital']}\n${row['specialization']}\n${row['is_active'] == true ? 'Active' : 'Inactive'}$overdue\nPreferred: ${(row['preferred_products'] as List).join(', ')}';
      case 'prescribing':
        return '${row['product_name']} · ${row['is_active'] == true ? 'Prescribing' : 'Stopped'}\n${row['reported_on']}\n${row['notes']}';
      case 'visits':
        return '${row['hospital']}\n${row['visit_time']}\nProducts: ${(row['products'] as List).join(', ')}\n${row['notes']}';
      case 'samples':
        return '${row['product_name']} · Quantity ${row['quantity']}\n${row['created_at']}';
      default:
        return '${row['product_name']} · Requested ${row['quantity_requested']}\n${row['status']} · ${row['created_at']}';
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${widget.sourceName} · Read-only')),
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  itemHeight: null,
                  initialValue: _kind,
                  items: [
                    for (final e in _kinds.entries)
                      DropdownMenuItem(value: e.key, child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(e.value)))
                  ],
                  onChanged: _busy
                      ? null
                      : (v) {
                          if (v != null) {
                            setState(() => _kind = v);
                            _load();
                          }
                        })),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            TextButton(
                onPressed: _busy ? null : () => _load(), child: Text(_error!)),
          Expanded(
              child: RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        if (!_busy && _error == null && _rows.isEmpty)
                          const ListTile(title: Text('No records')),
                        for (final row in _rows)
                          Card(
                              child: ListTile(
                                  title: Text(row['name'] ??
                                      row['doctor_name'] ??
                                      'No doctor'),
                                  subtitle: Text(_details(row)))),
                        if (_more)
                          TextButton(
                              onPressed: _busy ? null : () => _load(next: true),
                              child: const Text('Load more')),
                      ]))),
        ]),
      );
}
