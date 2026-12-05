import 'package:flutter/material.dart';
import '../core/constants/app_colors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/auth_provider.dart';

class AppDrawer extends ConsumerWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final isOwner = user?.isOwner ?? false;
    final isSup = user?.isSupervisor ?? false;

    final items = <Map<String, dynamic>>[
      {'label': 'Samples', 'icon': Icons.card_giftcard, 'color': const Color(0xFF0891B2), 'path': '/sample-requests'},
      {'label': 'Expenses', 'icon': Icons.receipt, 'color': const Color(0xFFDC2626), 'path': '/expenses'},
      {'label': 'Salary', 'icon': Icons.account_balance_wallet, 'color': const Color(0xFF059669), 'path': '/salary'},
    ];

    if (isOwner || isSup) {
      items.add({
        'label': 'Supervisor Access',
        'icon': Icons.admin_panel_settings_outlined,
        'color': const Color(0xFFD97706),
        'path': '/supervisor-access'
      });
      items.add({
        'label': 'Live Map',
        'icon': Icons.location_on,
        'color': const Color(0xFF2563EB),
        'path': '/live-map'
      });
    }

    if (isOwner) {
      items.insert(0, {
        'label': 'Owner Dashboard',
        'icon': Icons.admin_panel_settings,
        'color': const Color(0xFFDC2626),
        'path': '/owner-dashboard'
      });
    }

    return Drawer(
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              UserAccountsDrawerHeader(
                accountName: Text(user?.displayName ?? 'Staff'),
                accountEmail: Text(user?.role ?? ''),
                currentAccountPicture: const CircleAvatar(
                  backgroundColor: Colors.white,
                  child: Icon(Icons.person, color: AppColors.primary),
                ),
                decoration: const BoxDecoration(color: AppColors.primary),
              ),
              ...items.map((i) => ListTile(
                    leading: Icon(i['icon'] as IconData, color: i['color'] as Color),
                    title: Text(i['label'] as String),
                    onTap: () {
                      Navigator.pop(context);
                      context.push(i['path'] as String);
                    },
                  )),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.logout, color: Colors.red),
                title: const Text('Logout', style: TextStyle(color: Colors.red)),
                onTap: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Confirm Logout', style: TextStyle(fontWeight: FontWeight.bold)),
                      content: const Text('Are you sure you want to log out?'),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Logout', style: TextStyle(color: Colors.red)),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      ref.read(authProvider.notifier).logout();
                    });
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

