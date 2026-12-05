import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';

/// Keeps filter controls off the page until requested, without clearing them.
class CollapsibleFilters extends StatelessWidget {
  final bool expanded;
  final VoidCallback onToggle;
  final String summary;
  final Widget child;
  final bool showToggle;
  const CollapsibleFilters({
    super.key,
    required this.expanded,
    required this.onToggle,
    required this.summary,
    this.showToggle = true,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.white,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (showToggle) const SizedBox(width: 12),
              if (showToggle)
                Semantics(
                  expanded: expanded,
                  child: OutlinedButton.icon(
                    onPressed: onToggle,
                    icon: Icon(
                      expanded ? Icons.close_rounded : Icons.tune_rounded,
                      size: 18,
                    ),
                    label: Text(expanded ? 'Hide filters' : 'Filters'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      minimumSize: const Size(100, 44),
                      side: const BorderSide(color: AppColors.primaryLight),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (expanded)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.38,
            ),
            child: SingleChildScrollView(child: child),
          ),
      ],
    ),
  );
}
