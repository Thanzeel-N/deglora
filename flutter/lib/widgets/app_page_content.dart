import 'package:flutter/material.dart';

/// Keeps forms readable on desktop while using the available width on phones.
class AppPageContent extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const AppPageContent({super.key, required this.child, this.maxWidth = 800});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );
}
