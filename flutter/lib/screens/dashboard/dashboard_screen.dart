import 'package:fieldwork_app/core/config/app_config.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../utils/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/punch_provider.dart';
import '../../services/offline_draft_service.dart';
import '../../services/offline_sync_service.dart';
import '../../services/punch_service.dart';
import '../../services/visit_service.dart';
import '../../services/product_notification_service.dart';
import '../../utils/helpers.dart';
import '../../utils/location_utils.dart';
import '../../widgets/offline_banner.dart';
import '../../widgets/visit_log_modal.dart';
import '../../widgets/app_page_content.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _punching = false;
  bool _punchingOut = false;
  bool _statsLoading = true;
  String? _statsError;
  List<dynamic> _scheduledVisits = [];
  Map<String, dynamic>? _stats;
  Timer? _statsTimer;
  Timer? _statsRetryTimer;
  int _statsLoadId = 0;
  int _statsAutoRetries = 0;
  int? _lastAuthUserId;

  final _dashboardService = DashboardService();
  final _visitService = VisitService();
  final _notificationService = ProductNotificationService();

  List<dynamic> _notifications = [];
  bool _notificationsLoading = false;
  int _pendingDraftCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _lastAuthUserId = ref.read(authProvider).user?.id;
        _loadAll();
        _loadDraftCount();
        _statsTimer = Timer.periodic(
            const Duration(seconds: 60), (_) => _loadAll());
        // Listen for connectivity changes and auto-sync drafts + reload overview
        ref.listenManual(isOnlineProvider, (prev, next) {
          if (next && prev == false) {
            unawaited(ref.read(punchProvider.notifier).loadActiveSession());
            _syncOfflineDrafts();
            _statsAutoRetries = 0;
            unawaited(_loadAll());
          }
        });
        // Reload stats when user identity arrives or switches account
        ref.listenManual<int?>(authProvider.select((a) => a.user?.id),
            (prev, next) {
          if (next == null) {
            _lastAuthUserId = null;
            _statsRetryTimer?.cancel();
            if (mounted) {
              setState(() {
                _stats = null;
                _statsError = null;
                _statsLoading = false;
              });
            }
            return;
          }
          if (next != _lastAuthUserId) {
            _lastAuthUserId = next;
            _statsAutoRetries = 0;
            _statsRetryTimer?.cancel();
            if (mounted) {
              setState(() {
                _stats = null;
                _statsError = null;
                _statsLoading = true;
              });
            }
            unawaited(_loadAll());
          }
        });
      }
    });
  }

  Future<void> _loadDraftCount() async {
    final count = await OfflineDraftService.instance.pendingCount();
    if (mounted) setState(() => _pendingDraftCount = count);
  }

  Future<void> _syncOfflineDrafts() async {
    final result = await OfflineSyncService.instance.syncPendingDrafts();
    await _loadDraftCount();
    if (result.synced > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${result.synced} offline visit${result.synced > 1 ? 's' : ''} synced successfully'),
        backgroundColor: AppColors.success,
      ));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statsTimer?.cancel();
    _statsRetryTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isPunchedIn = ref.read(punchProvider).activeSession != null;
    if (state == AppLifecycleState.paused && isPunchedIn) {
      // App going to background while punched in — schedule warning
      NotificationService.scheduleBackgroundPunchOutWarning();
    } else if (state == AppLifecycleState.resumed) {
      // App came back to foreground — cancel pending warning and refresh data
      NotificationService.cancelBackgroundPunchOutWarning();
      unawaited(ref.read(punchProvider.notifier).loadActiveSession());
      _statsAutoRetries = 0;
      unawaited(_loadAll());
    }
  }

  Future<void> _pushAndRefresh(String path) async {
    await context.push(path);
    if (mounted) {
      _statsAutoRetries = 0;
      unawaited(_loadAll());
    }
  }

  Future<void> _loadStats() async {
    _statsRetryTimer?.cancel();
    final loadId = ++_statsLoadId;
    if (mounted && _stats == null) {
      setState(() {
        _statsLoading = true;
        _statsError = null;
      });
    }

    try {
      final stats =
          await _dashboardService.stats().timeout(const Duration(seconds: 15));
      if (!mounted || loadId != _statsLoadId) return;
      if (stats != null) {
        _statsAutoRetries = 0;
        setState(() {
          _stats = stats;
          _statsError = null;
          _statsLoading = false;
        });
      } else if (_stats == null) {
        _scheduleStatsRetryOrFail(loadId);
      } else {
        setState(() {
          _statsError = null;
          _statsLoading = false;
        });
      }
    } catch (_) {
      if (!mounted || loadId != _statsLoadId) return;
      if (_stats == null) {
        _scheduleStatsRetryOrFail(loadId);
      } else {
        // Keep displaying the last valid overview if a background refresh fails.
        setState(() => _statsLoading = false);
      }
    }
  }

  void _scheduleStatsRetryOrFail(int loadId) {
    if (!mounted || loadId != _statsLoadId) return;
    if (_stats == null && _statsAutoRetries < 1 && ref.read(isOnlineProvider)) {
      _statsAutoRetries++;
      _statsRetryTimer?.cancel();
      _statsRetryTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && _stats == null && loadId == _statsLoadId) {
          unawaited(_loadStats());
        }
      });
      return;
    }
    setState(() {
      _statsLoading = false;
      _statsError = "Unable to load today's overview.";
    });
  }

  Future<void> _loadAll() async {
    if (mounted && _notifications.isEmpty) {
      setState(() => _notificationsLoading = true);
    }

    await Future.wait([
      ref
          .read(authProvider.notifier)
          .refreshUser()
          .timeout(const Duration(seconds: 8), onTimeout: () {})
          .catchError((_) {}),
      ref
          .read(punchProvider.notifier)
          .loadActiveSession()
          .timeout(const Duration(seconds: 10), onTimeout: () {})
          .catchError((_) {}),
      _visitService
          .scheduledToday()
          .timeout(const Duration(seconds: 10), onTimeout: () => [])
          .then((visits) {
        if (mounted) setState(() => _scheduledVisits = visits);
      }).catchError((_) {}),
      _loadStats(),
      _notificationService
          .list()
          .timeout(const Duration(seconds: 10), onTimeout: () => [])
          .then((notifications) {
        if (mounted) {
          setState(() {
            _notifications = notifications;
            _notificationsLoading = false;
          });
        }
      }).catchError((_) {
        if (mounted) setState(() => _notificationsLoading = false);
      }),
    ]);
  }

  Future<void> _onRefresh() async {
    _statsAutoRetries = 0;
    await _loadAll();
  }

  Future<void> _handlePunchIn() async {
    setState(() => _punching = true);
    try {
      final pos = await LocationUtils.safeGetPosition();
      final lat = pos?['latitude'] as double?;
      final lng = pos?['longitude'] as double?;

      await ref.read(punchProvider.notifier).punchIn(
            latitude: lat,
            longitude: lng,
          );
      _loadAll();
      if (mounted) {
        if (pos == null) {
          _snack('Punched in. GPS location was unavailable.');
        } else {
          _snack('Punched in successfully!');
        }
      }
    } catch (e) {
      if (mounted) {
        final data = e is DioException ? e.response?.data : null;
        final detail = data is Map ? data['detail'] : null;
        _snack(detail is String ? detail :
            'Connect to the internet to punch in. Existing shifts can continue offline.',
            color: AppColors.danger);
      }
    } finally {
      if (mounted) setState(() => _punching = false);
    }
  }

  Future<void> _handlePunchOut() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Punch Out'),
        content: const Text('Are you sure you want to punch out?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
                foregroundColor: AppColors.danger),
            child: const Text('Punch Out'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    if (!mounted) return;

    setState(() => _punchingOut = true);
    try {
      final pos = await LocationUtils.safeGetPosition();
      if (!mounted) return;

      await ref.read(punchProvider.notifier).punchOut(
            latitude: pos?['latitude'],
            longitude: pos?['longitude'],
          );

      if (mounted) {
        _snack('Punch-out saved. It will upload when connected.');
        _loadAll();
      }
    } catch (e) {
      if (mounted) {
        String msg = 'Failed to punch out.';
        if (e is DioException) {
          final detail = e.response?.data?['detail'];
          if (detail is String) msg = detail;
        }
        _snack(msg, color: AppColors.danger);
      }
    } finally {
      if (mounted) setState(() => _punchingOut = false);
    }
  }

  void _snack(String msg, {Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(msg), backgroundColor: color ?? AppColors.success),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final punch = ref.watch(punchProvider);
    final user = auth.user;
    final isOwner = auth.isOwner;
    final isSup = auth.isSupervisor;
    final isExpenseEnabled = auth.isExpenseEnabled;
    final session = punch.activeSession;
    final isDesktop = MediaQuery.sizeOf(context).width >= 800;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.background,
      body: OfflineBanner(
        child: AppPageContent(
          maxWidth: 1080,
          child: RefreshIndicator(
        onRefresh: _onRefresh,
        child: CustomScrollView(
          slivers: [
            // Header
            SliverToBoxAdapter(
              child: Container(
                padding: EdgeInsets.fromLTRB(
                    16, MediaQuery.of(context).padding.top + 16, 16, 16),
                color: Colors.white,
                child: Row(
                  children: [
                    // Profile button (opens drawer on mobile, profile on desktop)
                    GestureDetector(
                      onTap: isDesktop
                          ? () => context.go('/profile')
                          : () => _scaffoldKey.currentState?.openDrawer(),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.primary.withValues(alpha: 0.2), width: 1.5),
                        ),
                        child: CircleAvatar(
                          radius: 18,
                          backgroundColor: AppColors.primaryLight,
                          backgroundImage: user?.profilePictureUrl != null
                              ? CachedNetworkImageProvider(ensureFullUrl(user!.profilePictureUrl!))
                              : null,
                          child: user?.profilePictureUrl == null
                              ? Text(
                                  (user?.displayName ?? 'U')[0].toUpperCase(),
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.primary),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Welcome & Role Info
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Welcome back,',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary)),
                          Text(user?.displayName ?? '',
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.text)),
                          const SizedBox(height: 2),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primaryLight,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              isOwner ? 'Owner' : isSup ? 'Supervisor' : 'Field Staff',
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppColors.primary),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Notification Bell (Right Side)
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        IconButton(
                          onPressed: _showNotificationsPanel,
                          icon: const Icon(Icons.notifications_none_rounded, color: AppColors.text, size: 24),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // Punch card (staff/supervisor only)
                  if (!isOwner) ...[
                    _PunchCard(
                      session: session,
                      punching: _punching,
                      punchingOut: _punchingOut,
                      onPunchIn: _handlePunchIn,
                      onPunchOut: _handlePunchOut,
                      onLogVisit: () async {
                        final saved = await showVisitLogModal(context);
                        if (saved == true && mounted) {
                          unawaited(_loadAll());
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Stats
                  if (_statsLoading && _stats == null) ...[
                    _buildStatsLoadingSection(),
                    const SizedBox(height: 16),
                  ] else if (_stats != null) ...[
                    _buildStatsSection(isOwner, isSup, _stats!, user?.id),
                    const SizedBox(height: 16),
                  ] else ...[
                    _buildStatsErrorSection(),
                    const SizedBox(height: 16),
                  ],

                  // Overdue card
                  if ((_stats?['overdue_doctors'] as int? ?? 0) > 0) ...[
                    _OverdueCard(
                      count: _stats!['overdue_doctors'] as int,
                      onTap: () => _pushAndRefresh('/overdue-doctors'),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Scheduled visits (shown only when visits exist, like overdue card)
                  if (_scheduledVisits.isNotEmpty) ...[  
                    _ScheduledVisitsCard(
                      visits: _scheduledVisits,
                      isOwner: isOwner || isSup,
                      onSchedule: () => _pushAndRefresh('/schedule-visit'),
                      onComplete: (id) async {
                        await _visitService.completeScheduled(id);
                        _loadAll();
                      },
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Quick actions
                  _buildQuickActions(isOwner, isSup, user?.id, isExpenseEnabled),
                  const SizedBox(height: 16),

                  const SizedBox(height: 40),
                ]),
              ),
            ),
          ],
        ),
      ),
      ),
      ),

      // Side drawer (mobile only; desktop uses WebSidebar in MainShell)
      drawer: isDesktop
          ? null
          : _buildDrawer(isOwner, isSup, user?.id, isExpenseEnabled),
    );
  }

  Widget _buildStatsLoadingSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Today's Overview",
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.text)),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatsErrorSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Today's Overview",
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.text)),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              const Icon(Icons.refresh_rounded,
                  color: AppColors.textSecondary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _statsError ?? "Unable to load today's overview.",
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () {
                  _statsAutoRetries = 0;
                  unawaited(_loadStats());
                },
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatsSection(
      bool isOwner, bool isSup, Map<String, dynamic> stats, int? myId) {
    if (isOwner || isSup) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Today's Overview",
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text)),
          const SizedBox(height: 10),
          Row(children: [
            _StatCard(
                icon: Icons.people,
                color: AppColors.primary,
                bg: const Color(0xFFDBEAFE),
                value: '${stats['present_today'] ?? '—'}',
                label: 'Present',
                onTap: () => _pushAndRefresh('/attendance')),
            const SizedBox(width: 8),
            _StatCard(
                icon: Icons.location_on,
                color: AppColors.success,
                bg: const Color(0xFFD1FAE5),
                value: '${stats['active_now'] ?? '—'}',
                label: 'Active Now',
                onTap: isOwner
                    ? () => _pushAndRefresh('/live-map')
                    : null),
            const SizedBox(width: 8),
            _StatCard(
                icon: Icons.medical_services,
                color: const Color(0xFF7C3AED),
                bg: const Color(0xFFEDE9FE),
                value: '${stats['total_visits'] ?? '—'}',
                label: 'Visits',
                onTap: () => _pushAndRefresh('/visit-report?staffId=0')),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            _StatCard(
                icon: Icons.card_giftcard,
                color: const Color(0xFF0891B2),
                bg: const Color(0xFFCFFAFE),
                value: '${stats['sample_pending'] ?? '—'}',
                label: 'Samples',
                onTap: () => _pushAndRefresh('/sample-requests')),
            const SizedBox(width: 8),
            _StatCard(
                icon: Icons.group,
                color: AppColors.gray,
                bg: AppColors.grayLight,
                value: '${stats['total_staff'] ?? '—'}',
                label: isSup && !isOwner ? 'Team' : 'Staff',
                onTap: isOwner
                    ? () => _pushAndRefresh('/supervisor')
                    : null),
            const SizedBox(width: 8),
            _StatCard(
                icon: Icons.warning_amber,
                color: const Color(0xFFDC2626),
                bg: const Color(0xFFFEE2E2),
                value: '${stats['overdue_doctors'] ?? '—'}',
                label: 'Overdue',
                onTap: () => _pushAndRefresh('/overdue-doctors')),
          ]),
        ],
      );
    }

    // Staff view
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Today's Overview",
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.text)),
        const SizedBox(height: 10),
        Row(children: [
          _StatCard(
              icon: Icons.medical_services,
              color: const Color(0xFF7C3AED),
              bg: const Color(0xFFEDE9FE),
              value: '${stats['visits_today'] ?? '—'}',
              label: 'Visits Today',
              onTap: () => _pushAndRefresh('/visit-report?staffId=${myId ?? 0}')),
          const SizedBox(width: 8),
          _StatCard(
              icon: Icons.card_giftcard,
              color: const Color(0xFF0891B2),
              bg: const Color(0xFFCFFAFE),
              value: '${stats['samples_pending'] ?? '—'}',
              label: 'Pending',
              onTap: () => _pushAndRefresh('/sample-requests')),
          const SizedBox(width: 8),
          _StatCard(
              icon: Icons.warning_amber,
              color: const Color(0xFFDC2626),
              bg: const Color(0xFFFEE2E2),
              value: '${stats['overdue_doctors'] ?? '—'}',
              label: 'Overdue',
              onTap: () => _pushAndRefresh('/overdue-doctors')),
        ]),
      ],
    );
  }

  void _showNotificationsPanel() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.75,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.notifications_active_outlined, color: AppColors.primary),
                  SizedBox(width: 12),
                  Text(
                    'Notifications',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: AppColors.text,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: _notifications.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.notifications_off_outlined, size: 48, color: Colors.grey[400]),
                          const SizedBox(height: 16),
                          Text(
                            'No new notifications',
                            style: TextStyle(color: Colors.grey[500], fontSize: 16),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _notifications.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (ctx, i) {
                        final n = _notifications[i] as Map<String, dynamic>;
                        final type = n['notification_type'] as String;
                        
                        Color color;
                        IconData icon;
                        if (type == 'added') {
                          color = Colors.green;
                          icon = Icons.add_box_rounded;
                        } else if (type == 'deleted') {
                          color = Colors.red;
                          icon = Icons.delete_forever_rounded;
                        } else if (type == 'mrp_changed') {
                          color = Colors.blue;
                          icon = Icons.currency_rupee_rounded;
                        } else if (type == 'holiday_alert') {
                          color = const Color(0xFFD97706);
                          icon = Icons.celebration_rounded;
                        } else {
                          color = Colors.orange;
                          icon = Icons.photo_library_rounded;
                        }

                        return Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: color.withValues(alpha: 0.1)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(icon, color: color, size: 20),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          n['notification_type_display'] ?? '',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: color,
                                          ),
                                        ),
                                        Text(
                                          timeAgo(n['created_at']),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey[500],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      n['product_name'] ?? '',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.text,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      n['message'] ?? '',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.textSecondary,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationsSection() {
    if (_notificationsLoading && _notifications.isEmpty) {
      return const SizedBox();
    }
    if (_notifications.isEmpty) return const SizedBox();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(Icons.notifications_active_outlined, size: 18, color: AppColors.primary),
              SizedBox(width: 8),
              Text(
                'Product Updates',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 110,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _notifications.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (ctx, i) {
              final n = _notifications[i] as Map<String, dynamic>;
              final type = n['notification_type'] as String;
              
              Color color;
              IconData icon;
              if (type == 'added') {
                color = Colors.green;
                icon = Icons.add_box_rounded;
              } else if (type == 'deleted') {
                color = Colors.red;
                icon = Icons.delete_forever_rounded;
              } else if (type == 'mrp_changed') {
                color = Colors.blue;
                icon = Icons.currency_rupee_rounded;
              } else if (type == 'holiday_alert') {
                color = const Color(0xFFD97706);
                icon = Icons.celebration_rounded;
              } else {
                color = Colors.orange;
                icon = Icons.photo_library_rounded;
              }

              return Container(
                width: 220,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(icon, color: color, size: 14),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            n['notification_type_display'] ?? '',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                        Text(
                          timeAgo(n['created_at']),
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      n['product_name'] ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      n['message'] ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildQuickActions(bool isOwner, bool isSup, int? myId, bool isExpenseEnabled) {
    const iconColor = AppColors.primary;
    const iconBg = AppColors.primaryLight;
    final actions = <Map<String, dynamic>>[
      {'label': 'Schedule', 'icon': Icons.calendar_month, 'color': iconColor, 'bg': iconBg, 'path': '/schedule-visit'},
      {'label': 'Doctors', 'icon': Icons.people, 'color': iconColor, 'bg': iconBg, 'path': '/doctors'},
      {'label': 'Timeline', 'icon': Icons.timeline, 'color': iconColor, 'bg': iconBg, 'path': (isOwner || isSup) ? '/owner-timeline' : '/timeline?staffId=${myId ?? 0}&date=${todayStr()}'},
      {'label': 'Samples', 'icon': Icons.card_giftcard, 'color': iconColor, 'bg': iconBg, 'path': '/sample-requests'},
      {'label': 'Visit Log', 'icon': Icons.summarize, 'color': iconColor, 'bg': iconBg, 'path': (isOwner || isSup) ? '/visit-report?staffId=0' : '/visit-report?staffId=${myId ?? 0}'},
      if (isOwner) ...[ 
        {'label': 'Live Map', 'icon': Icons.location_on, 'color': iconColor, 'bg': iconBg, 'path': '/live-map'},
        {'label': 'Attendance', 'icon': Icons.calendar_month, 'color': iconColor, 'bg': iconBg, 'path': '/attendance'},
        {'label': 'Reports', 'icon': Icons.bar_chart_rounded, 'color': iconColor, 'bg': iconBg, 'path': '/reports'},
      ],
      if (isOwner || isSup)
        {'label': 'Team', 'icon': Icons.groups, 'color': iconColor, 'bg': iconBg, 'path': '/supervisor'},
    ];

    final screenWidth = MediaQuery.of(context).size.width;
    final crossAxisCount = screenWidth >= 1100 ? 6 : (screenWidth >= 700 ? 5 : 4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('Quick Actions',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text)),
            if (_pendingDraftCount > 0) ...[
              const SizedBox(width: 8),
              OfflineDraftBadge(count: _pendingDraftCount),
            ],
          ],
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: actions.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.02,
          ),
          itemBuilder: (context, i) {
            final a = actions[i];
            return InkWell(
              onTap: () => _pushAndRefresh(a['path'] as String),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                decoration: BoxDecoration(
                  color: a['bg'] as Color,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(a['icon'] as IconData,
                        color: a['color'] as Color, size: 26),
                    const SizedBox(height: 6),
                    Text(
                      a['label'] as String,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: a['color'] as Color),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Drawer _buildDrawer(bool isOwner, bool isSup, int? myId, bool isExpenseEnabled) {
    final user = ref.watch(authProvider).user;
    final items = <Map<String, dynamic>>[
      {'label': 'Prescribing report', 'icon': Icons.medication_outlined,
        'color': AppColors.primary, 'path': '/prescribing'},
      {'label': 'Profile', 'icon': Icons.person, 'color': const Color(0xFF4F46E5), 'path': '/profile?staffId=$myId'},
      if (isExpenseEnabled)
        {'label': 'Expenses', 'icon': Icons.receipt, 'color': const Color(0xFFDC2626), 'path': '/expenses'},
      {'label': 'Attendance', 'icon': Icons.calendar_month, 'color': AppColors.success, 'path': isOwner ? '/attendance' : '/attendance?staffId=$myId'},
      {'label': 'Salary', 'icon': Icons.payments, 'color': AppColors.success, 'path': isOwner ? '/salary' : '/salary?staffId=$myId'},
      if (isOwner) ...[ 
        {'label': 'Expense Templates', 'icon': Icons.settings, 'color': const Color(0xFFD97706), 'path': '/expense-categories'},

      ],
    ];

    return Drawer(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 20, 20, 20),
            decoration: const BoxDecoration(
              color: AppColors.primary,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                    image: user?.profilePictureUrl != null
                        ? DecorationImage(
                            image: CachedNetworkImageProvider(ensureFullUrl(user!.profilePictureUrl!)),
                            fit: BoxFit.cover)
                        : null,
                  ),
                  child: user?.profilePictureUrl == null
                      ? const Icon(Icons.person, color: Colors.white, size: 30)
                      : null,
                ),
                const SizedBox(height: 16),
                Text(
                  ref.watch(authProvider).user?.displayName ?? 'User',
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Text(
                  ref.watch(authProvider).user?.email ?? '',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                ...items.map((i) => ListTile(
                      leading: Icon(i['icon'] as IconData,
                          color: i['color'] as Color),
                      title: Text(i['label'] as String),
                      onTap: () {
                        Navigator.pop(context);
                        context.push(i['path'] as String);
                      },
                    )),
              ],
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout_rounded, color: Colors.red),
            title: const Text('Logout', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
            onTap: () async {
              Navigator.pop(context);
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
                ref.read(authProvider.notifier).logout();
              }
            },
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

// ─── Sub-widgets ────────────────────────────────────────────────────────────

class _PunchCard extends ConsumerStatefulWidget {
  final dynamic session;
  final bool punching;
  final bool punchingOut;
  final VoidCallback onPunchIn;
  final VoidCallback onPunchOut;
  final VoidCallback onLogVisit;

  const _PunchCard({
    required this.session,
    required this.punching,
    required this.punchingOut,
    required this.onPunchIn,
    required this.onPunchOut,
    required this.onLogVisit,
  });

  @override
  ConsumerState<_PunchCard> createState() => _PunchCardState();
}

class _PunchCardState extends ConsumerState<_PunchCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulse;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1000))
      ..repeat(reverse: true);
    _scale = Tween(begin: 1.0, end: 1.15).animate(
        CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final punch = ref.watch(punchProvider);

    if (session == null && !punch.isInitialized) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            if (punch.isLoading) const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(punch.isLoading ? 'Checking punch status...' :
                (punch.statusError ?? 'Punch status unavailable. Please retry.')),
            if (!punch.isLoading)
              TextButton(onPressed: () => ref.read(punchProvider.notifier).loadActiveSession(),
                  child: const Text('Retry punch status')),
          ]),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4))
        ],
      ),
      child: session != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  ScaleTransition(
                    scale: _scale,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                          color: AppColors.punchIn,
                          shape: BoxShape.circle),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text('Active Session',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.punchIn)),
                  const Spacer(),
                  const Icon(Icons.radio_button_checked,
                      color: AppColors.punchIn, size: 14),
                  const SizedBox(width: 4),
                  const Text('GPS',
                      style: TextStyle(
                          fontSize: 11, color: AppColors.punchIn)),
                ]),
                const SizedBox(height: 6),
                Row(children: [
                  const Icon(Icons.access_time,
                      size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                      'Since ${formatTime(session.punchInTime.toIso8601String())}',
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.textSecondary)),
                ]),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: widget.punchingOut || punch.isLoading ? null : widget.onLogVisit,
                      icon: const Icon(Icons.medical_services,
                          size: 16),
                      label: const Text('Log Visit'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: widget.punchingOut || punch.isLoading
                          ? null
                          : widget.onPunchOut,
                      icon: const Icon(Icons.stop_circle_outlined,
                          size: 16, color: AppColors.danger),
                      label: Text(
                          widget.punchingOut
                              ? 'Punching...'
                              : 'Punch Out',
                          style: const TextStyle(
                              color: AppColors.danger)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                            color: AppColors.danger),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ]),
              ],
            )
          : Column(
              children: [
                const Icon(Icons.wb_sunny,
                    size: 32, color: AppColors.warning),
                const SizedBox(height: 10),
                const Text('Ready to start?',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text)),
                const SizedBox(height: 4),
                const Text('Punch in to begin tracking',
                    style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary)),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: widget.punching || punch.isLoading ? null : widget.onPunchIn,
                  icon: const Icon(Icons.access_time, size: 16,
                      color: Colors.white),
                  label: Text(
                      widget.punching ? 'Starting...' : 'Punch In',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.punchIn,
                    padding: const EdgeInsets.symmetric(
                        vertical: 12, horizontal: 32),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                ),
              ],
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color bg;
  final String value;
  final String label;
  final VoidCallback? onTap;

  const _StatCard({
    required this.icon,
    required this.color,
    required this.bg,
    required this.value,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: color, width: 3.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, color: color, size: 18),
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: color,
                        height: 1.1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverdueCard extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const _OverdueCard({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF5F5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.warning_amber,
                  color: Color(0xFFDC2626), size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Overdue Doctor Visits',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFDC2626))),
                  Text(
                      '$count doctor${count > 1 ? 's' : ''} not visited in 15+ days',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: const Color(0xFFDC2626),
                  borderRadius: BorderRadius.circular(12)),
              child: Text('$count',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, color: Color(0xFFDC2626)),
          ],
        ),
      ),
    );
  }
}

class _ScheduledVisitsCard extends StatelessWidget {
  final List<dynamic> visits;
  final bool isOwner;
  final VoidCallback onSchedule;
  final void Function(int id) onComplete;

  const _ScheduledVisitsCard({
    required this.visits,
    required this.isOwner,
    required this.onSchedule,
    required this.onComplete,
  });

  String _formatTime(String? t) {
    if (t == null || t.isEmpty) return '';
    final parts = t.split(':');
    if (parts.length < 2) return t;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = parts[1].padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:$m $period';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2))
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notifications_active_outlined,
                  size: 18, color: Color(0xFFD97706)),
              const SizedBox(width: 6),
              const Expanded(
                child: Text("Today's Schedule",
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text)),
              ),
              if (visits.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(10)),
                  child: Text('${visits.length}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFD97706))),
                ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onSchedule,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      borderRadius: BorderRadius.circular(10)),
                  child: const Text('+ Add',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary)),
                ),
              ),
            ],
          ),
          ...[
            const SizedBox(height: 10),
            ...visits.take(6).map((v) {
              final id = v['id'] as int? ?? 0;
              final doctorId = v['doctor'] as int? ?? 0;
              final doctor = v['doctor_name'] as String? ?? '—';
              final hospital = v['hospital_name'] as String?;
              final staffName = v['staff_name'] as String?;
              final time = _formatTime(v['scheduled_time'] as String?);
              // Staff taps → log a visit; owner/supervisor taps → doctor detail
              final navPath = isOwner
                  ? '/doctor/$doctorId'
                  : '/visit-entry?doctorId=$doctorId';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                        color: AppColors.primary, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => context.push(navPath),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Dr. $doctor',
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary)),
                            if (hospital != null && hospital.isNotEmpty)
                              Text(hospital,
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary)),
                          if (isOwner &&
                              staffName != null &&
                              staffName.isNotEmpty)
                            Text('👤 $staffName',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary)),
                        ]),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (time.isNotEmpty)
                        Text(time,
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary)),
                      const SizedBox(height: 2),
                      GestureDetector(
                        onTap: () => onComplete(id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                              color: const Color(0xFFD1FAE5),
                              borderRadius: BorderRadius.circular(8)),
                          child: const Text('Done',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.success)),
                        ),
                      ),
                    ],
                  ),
                ]),
              );
            }),
          ],
        ],
      ),
    );
  }
}



String ensureFullUrl(String? path) {
  if (path == null || path.isEmpty) return '';
  if (path.startsWith('http')) return path;
  const baseUrl = AppConfig.serverUrl;
  return '$baseUrl${path.startsWith('/') ? '' : '/'}$path';
}

