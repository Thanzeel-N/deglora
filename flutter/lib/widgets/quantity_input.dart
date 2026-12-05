import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Editable positive quantity with single-step shortcuts.
class QuantityInput extends StatefulWidget {
  final int value;
  final ValueChanged<int?> onChanged;
  const QuantityInput(
      {super.key, required this.value, required this.onChanged});

  @override
  State<QuantityInput> createState() => _QuantityInputState();
}

class _QuantityInputState extends State<QuantityInput> {
  late final _controller = TextEditingController(text: '${widget.value}');
  int? get _quantity => int.tryParse(_controller.text);

  @override
  void didUpdateWidget(covariant QuantityInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _quantity != widget.value) {
      _controller.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _step(int delta) {
    final value = ((_quantity ?? 1) + delta).clamp(1, 999999);
    setState(() => _controller.text = '$value');
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: 'Decrease quantity',
        onPressed: (_quantity ?? 1) > 1 ? () => _step(-1) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      SizedBox(
        width: 100,
        child: TextField(
          controller: _controller,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: InputDecoration(
            labelText: 'Quantity',
            errorText: (_quantity ?? 0) < 1 ? 'Enter 1 or more' : null,
          ),
          onChanged: (_) {
            setState(() {});
            widget.onChanged((_quantity ?? 0) > 0 ? _quantity : null);
          },
        ),
      ),
      IconButton(
        tooltip: 'Increase quantity',
        onPressed: (_quantity ?? 0) < 999999 ? () => _step(1) : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ]);
  }
}
