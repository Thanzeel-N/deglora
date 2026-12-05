import '../../widgets/page_filters.dart';
import '../../widgets/confirm_removal.dart';
import '../../widgets/prescribing_record.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import '../../services/field_history_service.dart';
import '../../widgets/history_choice_dialog.dart';
import '../../utils/api_error.dart';
import '../../utils/reports_pdf.dart';
import '../../core/constants/app_colors.dart';

class PrescribingScreen extends StatefulWidget {
  final int? doctorId;
  final int? staffId;
  final bool allowCreate;
  final bool embedded;
  const PrescribingScreen(
      {super.key,
      this.doctorId,
      this.staffId,
      this.embedded = false,
      this.allowCreate = true})
      : assert(!embedded || doctorId != null);
  @override
  State<PrescribingScreen> createState() => _PrescribingScreenState();
}

class _PrescribingScreenState extends State<PrescribingScreen> {
  bool _showFilters = false;

  final _service = FieldHistoryService();
  List<dynamic> _rows = [];
  Map<String, dynamic>? _doctor, _product;
  bool _busy = false, _more = false;
  int _page = 1, _count = 0;
  String? _error;
  bool _printing = false;

  Map<String, dynamic> get _filters => {
        if (widget.staffId != null) 'staff_id': widget.staffId,
        if (widget.doctorId != null || _doctor != null)
          'doctor': widget.doctorId ?? _doctor!['id'],
        if (_product != null) 'product': _product!['id'],
      };

  Future<void> _print() async {
    if (_busy) return;
    final filters = _filters;
    setState(() {
      _busy = true;
      _printing = true;
    });
    try {
      final rows = await _service.all('/doctor-prescribing/', params: filters);
      if (!mounted) return;
      await printPrescribingReport(
          rows: rows,
          doctorLabel: _doctor?['name'] ??
              (widget.doctorId == null
                  ? 'All doctors'
                  : (rows.isEmpty
                      ? 'Doctor #${widget.doctorId}'
                      : rows.first['doctor_name'].toString())),
          productLabel: _product?['name'] ?? 'All products');
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Could not print prescribing report. ${readableApiError(e)}')));
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          _printing = false;
        });
    }
  }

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
      if (!next) _rows = [];
    });
    final page = next ? _page + 1 : 1;
    try {
      final data = await _service.page('/doctor-prescribing/', params: {
        'page': page,
        ..._filters,
      });
      if (!mounted) return;
      setState(() {
        _rows =
            next ? [..._rows, ...data['results']] : List.from(data['results']);
        _page = page;
        _more = data['next'] != null;
        _count = data['count'];
      });
    } catch (e) {
      if (mounted) setState(() => _error = readableApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([Map<String, dynamic>? row]) async {
    int? doctor = widget.doctorId ?? _doctor?['id'];
    Map<String, dynamic>? product;
    if (row == null) {
      if (doctor == null) {
        final choice =
            await chooseHistoryItem(context, 'Choose doctor', '/doctors/');
        if (!mounted || choice == null) return;
        doctor = choice['id'];
      }
      product = await chooseHistoryItem(
          context, 'Choose prescribed product', '/products/');
      if (!mounted || product == null) return;
    }
    if (!mounted) return;
    final notes = TextEditingController(text: row?['notes'] ?? '');
    bool active = row?['is_active'] ?? true;
    bool saving = false;
    String? saveError;
    DateTime date =
        DateTime.tryParse(row?['reported_on'] ?? '') ?? DateTime.now();
    final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => PopScope(
                canPop: !saving,
                child: AlertDialog(
                  title: Text(row == null
                      ? 'Add prescribing: ${product!['name']}'
                      : 'Update ${row['product_name']}'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text(
                        'Record the products this doctor prescribes. Do not enter patient details.'),
                    ListTile(
                        title: Text(
                            'Reported on ${date.toIso8601String().substring(0, 10)}'),
                        trailing: const Icon(Icons.calendar_month),
                        onTap: saving
                            ? null
                            : () async {
                                final selected = await showDatePicker(
                                    context: ctx,
                                    initialDate: date,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime.now());
                                if (selected != null && ctx.mounted)
                                  update(() => date = selected);
                              }),
                    SwitchListTile(
                        title: const Text('Currently prescribing'),
                        value: active,
                        onChanged:
                            saving ? null : (v) => update(() => active = v)),
                    TextField(
                        enabled: !saving,
                        controller: notes,
                        maxLength: 2000,
                        maxLines: 3,
                        decoration: const InputDecoration(
                            labelText: 'Notes (optional)')),
                    if (saveError != null)
                      Text(saveError!,
                          style: const TextStyle(color: Colors.red)),
                  ])),
                  actions: [
                    TextButton(
                        onPressed:
                            saving ? null : () => Navigator.pop(ctx, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                update(() {
                                  saving = true;
                                  saveError = null;
                                });
                                try {
                                  await _service.savePrescribing({
                                    if (row == null) 'doctor': doctor,
                                    if (row == null) 'product': product!['id'],
                                    'notes': notes.text,
                                    'is_active': active,
                                    'reported_on':
                                        date.toIso8601String().substring(0, 10),
                                  }, id: row?['id']);
                                  if (ctx.mounted) {
                                    update(() => saving = false);
                                    Navigator.pop(ctx, true);
                                  }
                                } catch (e) {
                                  if (ctx.mounted)
                                    update(() {
                                      saving = false;
                                      saveError = readableApiError(e);
                                    });
                                }
                              },
                        child: Text(saving ? 'Saving…' : 'Save'))
                  ],
                ))));
    // Dialog route finishes its exit animation before its controller is disposed.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    notes.dispose();
    if (accepted != true || !mounted) return;
    await _load();
  }

  Future<void> _remove(Map<String, dynamic> row) async {
    final confirmed = await confirmRemoval(
      context,
      title: 'Remove prescribed product?',
      message:
          'Remove ${row['product_name']} from this doctor\'s prescribing list? The product stays in the product catalogue.',
      actionLabel: 'Remove',
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _service.removePrescribing(row['id']);
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not remove product: ${readableApiError(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildContent();
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
          title: Text(widget.doctorId == null
              ? 'Prescribing report'
              : 'Doctor prescribing'),
          actions: [
            IconButton(
                tooltip: 'Print prescribing',
                onPressed: _busy ? null : _print,
                icon: const Icon(Icons.print_outlined)),
            PageFilterButton(
                expanded: _showFilters,
                onPressed: () => setState(() => _showFilters = !_showFilters)),
          ]),
      floatingActionButton: widget.doctorId == null || !widget.allowCreate
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add prescribing')),
      body: _buildReport(),
    );
  }

  Future<void> _chooseFilter(bool doctor) async {
    final item = await chooseHistoryItem(
        context,
        doctor ? 'Filter by doctor' : 'Filter by product',
        doctor ? '/doctors/' : '/products/');
    if (item == null || !mounted) return;
    setState(() {
      if (doctor) {
        _doctor = item;
      } else {
        _product = item;
      }
    });
    await _load();
  }

  Widget _filterField(
          String label, String value, IconData icon, VoidCallback onTap) =>
      InkWell(
          onTap: _busy ? null : onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: AppColors.background,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Icon(icon, size: 20, color: AppColors.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(label.toUpperCase(),
                          style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 5),
                      Text(value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14, color: AppColors.text)),
                    ])),
                const Icon(Icons.keyboard_arrow_down, color: AppColors.gray),
              ])));

  Widget _panel(Widget child) => Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.border),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: 0.025),
                blurRadius: 12,
                offset: const Offset(0, 4))
          ]),
      child: child);

  Widget _buildReport() => Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                _panel(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(12)),
                            child: const Icon(Icons.medication_outlined,
                                color: AppColors.primary, size: 26)),
                        const SizedBox(width: 12),
                        const Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text('Doctor prescribing',
                                  style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.text)),
                              SizedBox(height: 4),
                              Text(
                                  'View prescribed products and print a filtered report.',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary)),
                            ])),
                      ]),
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(color: AppColors.border)),
                      PageFilterPanel(
                          expanded: _showFilters,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            LayoutBuilder(builder: (context, constraints) {
                              final product = _filterField(
                                  'Product',
                                  _product?['name'] ?? 'All products',
                                  Icons.medication_outlined,
                                  () => _chooseFilter(false));
                              if (widget.doctorId != null) return product;
                              final doctor = _filterField(
                                  'Doctor',
                                  _doctor?['name'] ?? 'All doctors',
                                  Icons.person_outline,
                                  () => _chooseFilter(true));
                              return constraints.maxWidth >= 600
                                  ? Row(children: [
                                      Expanded(child: doctor),
                                      const SizedBox(width: 12),
                                      Expanded(child: product)
                                    ])
                                  : Column(children: [
                                      doctor,
                                      const SizedBox(height: 12),
                                      product
                                    ]);
                            }),
                            if (_doctor != null || _product != null)
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () {
                                              setState(() {
                                                _doctor = null;
                                                _product = null;
                                              });
                                              _load();
                                            },
                                      child: const Text('Clear filters'))),
                          ])),
                      const SizedBox(height: 16),
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                              onPressed: _busy ? null : _print,
                              style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 16),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12))),
                              icon: const Icon(Icons.print_outlined, size: 20),
                              label: Text(_printing
                                  ? 'Preparing report…'
                                  : 'Print / Save PDF'))),
                    ])),
                const SizedBox(height: 20),
                Row(children: [
                  const Expanded(
                      child: Text('Prescribing records',
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.text))),
                  Text(_busy ? 'Loading…' : '${_rows.length} of $_count',
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 12))
                ]),
                const SizedBox(height: 12),
                if (_busy)
                  const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: LinearProgressIndicator()),
                if (_error != null)
                  _panel(Column(children: [
                    const Icon(Icons.cloud_off_outlined,
                        color: AppColors.textSecondary, size: 32),
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(
                        onPressed: _busy ? null : () => _load(),
                        child: const Text('Retry')),
                  ])),
                if (!_busy && _error == null && _rows.isEmpty)
                  _panel(const Column(children: [
                    Icon(Icons.medication_outlined,
                        size: 38, color: AppColors.gray),
                    SizedBox(height: 12),
                    Text('No prescribing records',
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppColors.text)),
                    SizedBox(height: 6),
                    Text('Try another doctor or product filter.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary)),
                  ])),
                for (final row in _rows)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _reportRecord(Map<String, dynamic>.from(row))),
                if (_more)
                  OutlinedButton(
                      onPressed: _busy ? null : () => _load(next: true),
                      child: const Text('Load more')),
              ],
            )),
      ));

  Widget _reportRecord(Map<String, dynamic> row) {
    final active = row['is_active'] == true;
    return _panel(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const CircleAvatar(
            backgroundColor: AppColors.primaryLight,
            foregroundColor: AppColors.primary,
            child: Icon(Icons.person_outline)),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(row['doctor_name'] ?? 'Doctor',
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text)),
          const SizedBox(height: 4),
          Text(row['hospital_name'] ?? '',
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
        ])),
        const SizedBox(width: 8),
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
                color:
                    active ? const Color(0xFFECFDF5) : const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(20)),
            child: Text(active ? 'Prescribing' : 'Stopped',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? const Color(0xFF047857)
                        : const Color(0xFF9A3412)))),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        const Icon(Icons.medication_outlined,
            size: 18, color: AppColors.primary),
        const SizedBox(width: 8),
        Expanded(
            child: Text(row['product_name'] ?? '',
                style: const TextStyle(
                    color: AppColors.primary, fontWeight: FontWeight.w600)))
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 18, runSpacing: 6, children: [
        Text('Reported on ${row['reported_on'] ?? '-'}',
            style:
                const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        Text('Recorded by ${row['staff_name'] ?? '-'}',
            style:
                const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      ]),
      if ((row['notes'] ?? '').toString().trim().isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(row['notes'].toString(),
            style: const TextStyle(fontSize: 13, color: AppColors.text)),
      ],
      if (widget.doctorId != null && row['can_edit'] == true)
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          IconButton(
              tooltip: 'Edit prescribing',
              onPressed: _busy ? null : () => _edit(row),
              icon: const Icon(Icons.edit_outlined)),
          IconButton(
              tooltip: 'Remove prescribed product',
              onPressed: _busy ? null : () => _remove(row),
              icon: const Icon(Icons.remove_circle_outline,
                  color: AppColors.danger)),
        ]),
    ]));
  }

  Widget _buildContent() => Column(children: [
        if (widget.embedded)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(children: [
                const Expanded(
                    child: Text('Prescribed products',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700))),
                IconButton(
                    tooltip: 'Print prescribing',
                    onPressed: _busy ? null : _print,
                    icon: const Icon(Icons.print_outlined)),
                if (widget.allowCreate)
                  TextButton.icon(
                      onPressed: _busy ? null : () => _edit(),
                      icon: const Icon(Icons.add),
                      label: const Text('Add')),
              ])),
        if (!widget.embedded)
          Wrap(spacing: 8, children: [
            if (widget.doctorId == null)
              TextButton.icon(
                  icon: const Icon(Icons.person_search),
                  label: Text(_doctor?['name'] ?? 'All doctors'),
                  onPressed: _busy
                      ? null
                      : () async {
                          final item = await chooseHistoryItem(
                              context, 'Filter by doctor', '/doctors/');
                          if (item != null && mounted) {
                            setState(() => _doctor = item);
                            _load();
                          }
                        }),
            TextButton.icon(
                icon: const Icon(Icons.medication),
                label: Text(_product?['name'] ?? 'All products'),
                onPressed: _busy
                    ? null
                    : () async {
                        final item = await chooseHistoryItem(
                            context, 'Filter by product', '/products/');
                        if (item != null && mounted) {
                          setState(() => _product = item);
                          _load();
                        }
                      }),
            if (_doctor != null || _product != null)
              TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() {
                            _doctor = null;
                            _product = null;
                          });
                          _load();
                        },
                  child: const Text('Clear filters')),
          ]),
        if (_busy) const LinearProgressIndicator(),
        if (_printing)
          const Text('Preparing all matching records for printing…'),
        if (_error != null)
          TextButton(
              onPressed: _busy ? null : () => _load(), child: Text(_error!)),
        Expanded(
            child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        16, 8, 16, widget.embedded ? 16 : 90),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      if (!_busy && _error == null)
                        ListTile(
                            title: Text(_count == 0
                                ? 'No prescribed products added'
                                : '$_count prescribing records')),
                      for (final row in _rows)
                        PrescribingRecord(
                          record: Map<String, dynamic>.from(row),
                          showDoctor: !widget.embedded,
                          onEdit: widget.doctorId != null &&
                                  row['can_edit'] == true &&
                                  !_busy
                              ? () => _edit(Map<String, dynamic>.from(row))
                              : null,
                          onRemove: widget.doctorId != null &&
                                  row['can_edit'] == true &&
                                  !_busy
                              ? () => _remove(Map<String, dynamic>.from(row))
                              : null,
                        ),
                      if (_more)
                        TextButton(
                            onPressed: _busy ? null : () => _load(next: true),
                            child: const Text('Load more')),
                    ]))),
      ]);
}
