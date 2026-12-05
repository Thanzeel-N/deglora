import 'package:flutter/material.dart';
import 'confirm_removal.dart';
import '../services/field_history_service.dart';
import '../utils/api_error.dart';

/// Used inside staff forms. Existing grants are loaded before edits are enabled.
class StaffHandoverEditor extends StatefulWidget {
  final int? recipientId;
  final bool saveSeparately;
  final bool disabled;
  final bool profileStyle;
  const StaffHandoverEditor(
      {super.key,
      this.recipientId,
      this.saveSeparately = false,
      this.disabled = false,
      this.profileStyle = false});
  @override
  State<StaffHandoverEditor> createState() => StaffHandoverEditorState();
}

class StaffHandoverEditorState extends State<StaffHandoverEditor> {
  final _service = FieldHistoryService();
  List<Map<String, dynamic>> _staff = [];
  final Set<int> _selected = {};
  Set<int> _savedSelection = {};
  bool _enabled = false, _loading = true, _saving = false, _changed = false;
  String? _error;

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
      final results = await Future.wait([
        _service.all('/staff-handovers/staff_options/'),
        if (widget.recipientId != null)
          _service.all('/staff-handovers/',
              params: {'recipient': widget.recipientId}),
      ]);
      if (!mounted) return;
      setState(() {
        _staff =
            results.first.where((s) => s['id'] != widget.recipientId).toList();
        _selected.clear();
        if (results.length > 1) {
          _selected.addAll(results[1]
              .where((g) => g['revoked_at'] == null)
              .map((g) => g['source'] as int));
        }
        _enabled = _selected.isNotEmpty;
        _savedSelection = Set.of(_selected);
        _changed = false;
      });
    } catch (e) {
      if (mounted) setState(() => _error = readableApiError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool validate() {
    if (_enabled && _selected.isEmpty) {
      setState(() => _error = 'Select previous staff for the handover.');
      return false;
    }
    return true;
  }

  void reset() => setState(() {
        _selected
          ..clear()
          ..addAll(_savedSelection);
        _enabled = _selected.isNotEmpty;
        _changed = false;
        _error = null;
      });

  // Null means leave access unchanged (including when loading failed).
  List<int>? get sources =>
      _changed ? (_enabled ? _selected.toList() : <int>[]) : null;

  Future<void> _save() async {
    if (!validate() || sources == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.configureHandover(widget.recipientId!, sources!);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Work history handover saved.')));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = readableApiError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = _loading || _saving || widget.disabled;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
            widget.profileStyle
                ? 'WORK HISTORY HANDOVER'
                : 'Work history handover',
            style: widget.profileStyle
                ? const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF94A3B8),
                    letterSpacing: 0.3)
                : null),
        subtitle: Text(
            _enabled
                ? 'Shared doctors allow new reports. Previous records stay read-only.'
                : 'Enable to select previous staff. Turning off removes access when saved.',
            style: widget.profileStyle
                ? const TextStyle(fontSize: 14, color: Color(0xFF475569))
                : null),
        value: _enabled,
        onChanged: locked || (_staff.isEmpty && _error != null)
            ? null
            : (v) => setState(() {
                  _enabled = v;
                  _changed = true;
                  _error = null;
                }),
      ),
      if (_loading || _saving) const LinearProgressIndicator(),
      if (_enabled) ...[
        DropdownButtonFormField<int>(
          key: ValueKey(_selected.join(',')),
          decoration: InputDecoration(
              labelText: 'Select previous staff',
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide:
                      const BorderSide(color: Color(0xFFE2E8F0), width: 1.5))),
          isExpanded: true,
          items: _staff
              .where((s) => !_selected.contains(s['id']))
              .map((s) => DropdownMenuItem<int>(
                  value: s['id'],
                  child: Text(
                      '${s['name']}${s['is_active'] == false ? ' (inactive)' : ''}')))
              .toList(),
          onChanged: locked
              ? null
              : (v) {
                  if (v != null)
                    setState(() {
                      _selected.add(v);
                      _changed = true;
                      _error = null;
                    });
                },
        ),
        Wrap(
            spacing: 6,
            children: _selected.map((id) {
              final staff = _staff.where((s) => s['id'] == id).firstOrNull;
              return InputChip(
                  label: Text(staff?['name'] ?? 'Staff #$id'),
                  onDeleted: locked
                      ? null
                      : () async {
                          if (!await confirmRemoval(context, title: 'Remove handover selection?',
                              message: 'Remove ${staff?['name'] ?? 'this staff member'} from the handover selection? The change takes effect when saved.')) return;
                          setState(() {
                            _selected.remove(id);
                            _changed = true;
                          });
                        });
            }).toList()),
      ],
      if (_error != null)
        Text(_error!, style: const TextStyle(color: Colors.red)),
      if (_error != null && !_changed)
        TextButton(
            onPressed: locked ? null : _load,
            child: const Text('Retry handover')),
      if (widget.saveSeparately)
        TextButton.icon(
            onPressed: locked || !_changed ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save handover')),
    ]);
  }
}
