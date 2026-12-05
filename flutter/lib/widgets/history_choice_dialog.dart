import 'package:flutter/material.dart';
import '../services/field_history_service.dart';

/// Search and page through choices without truncating large doctor/product lists.
Future<Map<String, dynamic>?> chooseHistoryItem(
    BuildContext context, String title, String path) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _ChoiceDialog(title: title, path: path),
  );
}

class _ChoiceDialog extends StatefulWidget {
  final String title, path;
  const _ChoiceDialog({required this.title, required this.path});
  @override
  State<_ChoiceDialog> createState() => _ChoiceDialogState();
}

class _ChoiceDialogState extends State<_ChoiceDialog> {
  final _search = TextEditingController();
  List<dynamic> _items = [];
  int _page = 1;
  bool _busy = false, _more = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final page = next ? _page + 1 : 1;
    try {
      final data = await FieldHistoryService().page(widget.path, params: {
        'page': page,
        'page_size': 50,
        'search': _search.text.trim(),
        'active': 'all',
      });
      if (!mounted) return;
      setState(() {
        _items =
            next ? [..._items, ...data['results']] : List.from(data['results']);
        _page = page;
        _more = data['next'] != null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load choices. Retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
            width: 440,
            height: 420,
            child: Column(children: [
              TextField(
                  controller: _search,
                  enabled: !_busy,
                  decoration: InputDecoration(
                      labelText: 'Search',
                      suffixIcon: IconButton(
                          icon: const Icon(Icons.search),
                          onPressed: _busy ? null : () => _load())),
                  onSubmitted: (_) => _load()),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                TextButton(onPressed: () => _load(), child: Text(_error!)),
              Expanded(
                  child: ListView(children: [
                if (!_busy && _items.isEmpty && _error == null)
                  const ListTile(title: Text('No results')),
                for (final item in _items)
                  ListTile(
                      title: Text(item['name'] ?? ''),
                      subtitle: item['hospital_name'] == null
                          ? null
                          : Text(item['hospital_name']),
                      onTap: () => Navigator.pop(
                          context, Map<String, dynamic>.from(item))),
                if (_more)
                  TextButton(
                      onPressed: _busy ? null : () => _load(next: true),
                      child: const Text('Load more')),
              ])),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'))
        ],
      );
}
