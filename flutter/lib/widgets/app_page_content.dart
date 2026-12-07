import 'package:flutter/material.dart';

/// Shared responsive breakpoints matching phone, tablet, and desktop layouts.
abstract final class AppBreakpoints {
  static const double compactPhone = 360;
  static const double phone = 600;
  static const double tablet = 1024;

  static bool isPhone(BuildContext context) =>
      MediaQuery.sizeOf(context).width < phone;

  static int columns(
    double width, {
    int narrow = 1,
    int phoneCols = 2,
    int tabletCols = 3,
    int desktopCols = 4,
  }) {
    if (width < compactPhone) return narrow;
    if (width < phone) return phoneCols;
    if (width < tablet) return tabletCols;
    return desktopCols;
  }
}

/// Keeps pages readable on desktop while using full available width on phones.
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

/// Displays an adaptive filter/detail modal: a rounded bottom sheet on phones
/// and a constrained centered dialog on tablets and desktops.
Future<T?> showResponsiveModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 540,
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < AppBreakpoints.phone) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFD1C5C9),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Flexible(child: builder(ctx)),
            ],
          ),
        ),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
        ),
        child: builder(ctx),
      ),
    ),
  );
}
