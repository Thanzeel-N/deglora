import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../core/constants/app_colors.dart';
import '../providers/auth_provider.dart';
import '../providers/punch_provider.dart';

class SidebarCategory {
  final String title;
  final List<SidebarItem> items;
  const SidebarCategory({required this.title, required this.items});
}

class SidebarItem {
  final IconData icon;
  final String label;
  final String path;
  final bool requiresSupervisorOrOwner;
  final bool requiresOwner;

  const SidebarItem({
    required this.icon,
    required this.label,
    required this.path,
    this.requiresSupervisorOrOwner = false,
    this.requiresOwner = false,
  });
}

const _sidebarCategories = [
  SidebarCategory(
    title: 'NAVIGATION',
    items: [
      SidebarItem(icon: Icons.home_rounded, label: 'Home', path: '/'),
      SidebarItem(icon: Icons.people_rounded, label: 'Doctors', path: '/doctors'),
      SidebarItem(icon: Icons.medication_rounded, label: 'Products', path: '/products'),
      SidebarItem(icon: Icons.calendar_month, label: 'Attendance', path: '/attendance'),
      SidebarItem(icon: Icons.card_giftcard, label: 'Samples', path: '/sample-requests'),
      SidebarItem(icon: Icons.medication_outlined, label: 'Prescribing report', path: '/prescribing'),
      SidebarItem(icon: Icons.swap_horiz, label: 'Staff handover', path: '/staff-handover'),
      SidebarItem(
        icon: Icons.bar_chart,
        label: 'Reports',
        path: '/reports',
        requiresSupervisorOrOwner: true,
      ),
      SidebarItem(
        icon: Icons.analytics_rounded,
        label: 'Team',
        path: '/supervisor',
        requiresSupervisorOrOwner: true,
      ),
    ],
  ),
  SidebarCategory(
    title: 'ACCOUNT & EXPENSES',
    items: [
      SidebarItem(icon: Icons.receipt_long_rounded, label: 'Expenses', path: '/expenses'),
      SidebarItem(icon: Icons.payments_rounded, label: 'Salary', path: '/salary'),
      SidebarItem(
        icon: Icons.settings_rounded,
        label: 'Expense Templates',
        path: '/expense-categories',
        requiresOwner: true,
      ),
      SidebarItem(icon: Icons.account_circle_rounded, label: 'Profile', path: '/profile'),
    ],
  ),
];

class WebSidebar extends ConsumerWidget {
  final String currentPath;
  const WebSidebar({super.key, required this.currentPath});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final punchState = ref.watch(punchProvider);
    final isPunchedIn = punchState.activeSession != null;
    final user = auth.user;
    final userRole = auth.isOwner
        ? 'Owner'
        : auth.isSupervisor
            ? 'Supervisor'
            : 'Staff';

    final isOwnerOrSup = auth.isOwner || auth.isSupervisor;
    final isOwner = auth.isOwner;

    final avatarUrl = user?.profilePictureUrl;
    final displayName = user?.fullName ?? user?.username ?? 'User';
    final initialLetter = (user?.firstName?.isNotEmpty == true)
        ? user!.firstName![0].toUpperCase()
        : (user?.username.isNotEmpty == true)
            ? user!.username[0].toUpperCase()
            : 'U';

    return Container(
      width: 260,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          right: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          // ── Brand Header ─────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 1),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image.asset(AppConfig.logoAsset,
                    width: 220, height: 48, fit: BoxFit.contain,
                    semanticLabel: AppConfig.companyName),
                const SizedBox(height: 8),
                const Text('Professional Portal',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 12)),
              ],
            ),
          ),

          // ── User Banner Card ─────────────────────────────────────
          if (user != null)
            Container(
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: AppColors.primaryLight,
                    backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
                        ? CachedNetworkImageProvider(avatarUrl)
                        : null,
                    child: (avatarUrl == null || avatarUrl.isEmpty)
                        ? Text(
                            initialLetter,
                            style: const TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          displayName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                userRole,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: isPunchedIn ? AppColors.success : AppColors.gray,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    isPunchedIn ? 'On duty' : !punchState.isInitialized
                                        ? (punchState.isLoading ? 'Checking...' : 'Status unavailable')
                                        : 'Off duty',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: isPunchedIn ? AppColors.success : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          // ── Scrollable Menu Categories ───────────────────────────
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final cat in _sidebarCategories) ...[
                  _buildCategoryHeader(cat.title, isOwnerOrSup, isOwner),
                  for (final item in cat.items)
                    if (!item.requiresSupervisorOrOwner && !item.requiresOwner ||
                        (item.requiresSupervisorOrOwner && isOwnerOrSup) ||
                        (item.requiresOwner && isOwner))
                      _buildMenuItem(context, item),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),

          // ── Footer: Logout & App Version ─────────────────────────
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: AppColors.border, width: 1),
              ),
            ),
            child: InkWell(
              onTap: () async {
                await ref.read(authProvider.notifier).logout();
                if (context.mounted) context.go('/login');
              },
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.logout_rounded, size: 18, color: AppColors.danger),
                    SizedBox(width: 10),
                    Text(
                      'Log Out',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.danger,
                      ),
                    ),
                    Spacer(),
                    Text(
                      'v4.2',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryHeader(String title, bool isOwnerOrSup, bool isOwner) {
    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 12, top: 8, bottom: 6),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: AppColors.textSecondary,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _buildMenuItem(BuildContext context, SidebarItem item) {
    final isSelected = currentPath == item.path ||
        (item.path != '/' && currentPath.startsWith(item.path));

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => context.go(item.path),
          borderRadius: BorderRadius.circular(10),
          hoverColor: AppColors.primary.withValues(alpha: 0.05),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? AppColors.primary.withValues(alpha: 0.1)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  item.icon,
                  size: 20,
                  color: isSelected ? AppColors.primary : AppColors.gray,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected ? AppColors.primary : AppColors.text,
                    ),
                  ),
                ),
                if (isSelected)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
