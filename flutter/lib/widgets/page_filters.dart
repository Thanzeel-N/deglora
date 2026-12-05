import 'package:flutter/material.dart';

class PageFilterButton extends StatelessWidget {
  final bool expanded;
  final VoidCallback onPressed;
  const PageFilterButton(
      {super.key, required this.expanded, required this.onPressed});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: expanded ? 'Hide filters' : 'Filters',
        isSelected: expanded,
        onPressed: onPressed,
        icon: const Icon(Icons.tune_rounded),
      );
}

class PageFilterPanel extends StatelessWidget {
  final bool expanded;
  final Widget child;
  const PageFilterPanel(
      {super.key, required this.expanded, required this.child});

  @override
  Widget build(BuildContext context) => expanded
      ? ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .4),
          child: SingleChildScrollView(child: child),
        )
      : const SizedBox.shrink();
}
