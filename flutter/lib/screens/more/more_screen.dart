import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/app_page_content.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final destinations = [
      if (auth.isExpenseEnabled) (Icons.receipt_long, 'Expenses', '/expenses'),
      (Icons.calendar_month, 'Attendance', '/attendance'),
      (Icons.card_giftcard, 'Samples', '/sample-requests'),
      (
        Icons.swap_horiz,
        auth.isOwner || auth.isSupervisor
            ? 'Staff handover'
            : 'Shared field history',
        '/staff-handover'
      ),
      (Icons.medication_outlined, 'Prescribing report', '/prescribing'),
      (Icons.payments, 'Salary', '/salary'),
      if (auth.isOwner || auth.isSupervisor)
        (Icons.bar_chart, 'Reports', '/reports'),
      if (auth.isOwner)
        (Icons.category_outlined, 'Expense Templates', '/expense-categories'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: AppPageContent(
        maxWidth: 800,
        child: ListView(
          children: [
            for (final (icon, label, path) in destinations)
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go(path),
              ),
          ],
        ),
      ),
    );
  }
}
