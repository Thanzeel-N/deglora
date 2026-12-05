import 'package:flutter/material.dart';

Future<List<Map<String, dynamic>>?> pickVisitProducts(
  BuildContext context, {
  required List<Map<String, dynamic>> catalog,
  required List<Map<String, dynamic>> preferred,
  required List<Map<String, dynamic>> selected,
}) {
  return showModalBottomSheet<List<Map<String, dynamic>>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _VisitProductsPicker(
      catalog: catalog,
      preferred: preferred,
      selected: selected,
    ),
  );
}

class _VisitProductsPicker extends StatefulWidget {
  final List<Map<String, dynamic>> catalog, preferred, selected;
  const _VisitProductsPicker({
    required this.catalog,
    required this.preferred,
    required this.selected,
  });
  @override
  State<_VisitProductsPicker> createState() => _VisitProductsPickerState();
}

class _VisitProductsPickerState extends State<_VisitProductsPicker> {
  late final Map<int, Map<String, dynamic>> _chosen;
  late bool _showAll;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _chosen = {
      for (final product in widget.selected) product['id'] as int: product,
    };
    _showAll = widget.preferred.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final source = _showAll
        ? {
            for (final p in [...widget.preferred, ...widget.catalog])
              p['id'] as int: p,
          }.values
        : widget.preferred;
    final products = source
        .where(
          (p) => '${p['name'] ?? ''} ${p['description'] ?? ''}'
              .toLowerCase()
              .contains(_query),
        )
        .toList();
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Products shown during visit',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Cancel product selection',
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            decoration: const InputDecoration(
                              labelText: 'Search products',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase(),
                            ),
                          ),
                        ),
                        if (widget.preferred.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Wrap(
                              spacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text("Doctor's products"),
                                  selected: !_showAll,
                                  onSelected: (_) =>
                                      setState(() => _showAll = false),
                                ),
                                ChoiceChip(
                                  label: const Text('All products'),
                                  selected: _showAll,
                                  onSelected: (_) =>
                                      setState(() => _showAll = true),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (products.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No products match this selection.'),
                      ),
                    )
                  else
                    SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final product = products[index];
                        final id = product['id'] as int;
                        return CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(product['name'] as String? ?? 'Product'),
                          value: _chosen.containsKey(id),
                          onChanged: (checked) => setState(() {
                            if (checked == true) {
                              _chosen[id] = product;
                            } else {
                              _chosen.remove(id);
                            }
                          }),
                        );
                      }, childCount: products.length),
                    ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, _chosen.values.toList()),
                      child: Text('Apply (${_chosen.length})'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
