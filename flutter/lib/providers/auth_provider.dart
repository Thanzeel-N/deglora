import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';
import '../core/storage/secure_storage.dart';
import '../core/constants/app_constants.dart';
import '../core/network/api_client.dart';

class AuthState {
  final UserModel? user;
  final String? accessToken;
  final String? refreshToken;
  final bool isLoading;
  final bool isAuthenticated;

  const AuthState({
    this.user,
    this.accessToken,
    this.refreshToken,
    this.isLoading = true,
    this.isAuthenticated = false,
  });

  AuthState copyWith({
    UserModel? user,
    String? accessToken,
    String? refreshToken,
    bool? isLoading,
    bool? isAuthenticated,
  }) =>
      AuthState(
        user: user ?? this.user,
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        isLoading: isLoading ?? this.isLoading,
        isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      );

  bool get isOwner => user?.role == 'owner';
  bool get isSupervisor => user?.isSupervisor ?? false;
  bool get isExpenseEnabled => isOwner || (user?.isExpenseEnabled ?? true);
}

class AuthNotifier extends Notifier<AuthState> {
  late final AuthService _service;

  @override
  AuthState build() {
    _service = ref.read(authServiceProvider);
    ApiClient.onUnauthorized = logout;
    _initialize();
    return const AuthState();
  }

  Future<void> _initialize() async {
    try {
      // Master timeout: 6 s gives Android Keystore enough time on cold start.
      await _doInit().timeout(
        const Duration(seconds: 6),
        onTimeout: () => state = state.copyWith(isLoading: false),
      );
    } catch (_) {
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> _doInit() async {
    try {
      // Read both keys in parallel so total wait is max(t1,t2) not t1+t2.
      // Each has a 2-second individual timeout; the outer _initialize() adds
      // a 4-second hard cap in case the Future.wait itself stalls.
      final results = await Future.wait([
        SecureStorageService.read(AppConstants.accessTokenKey)
            .timeout(const Duration(seconds: 5), onTimeout: () => null),
        SecureStorageService.read(AppConstants.userKey)
            .timeout(const Duration(seconds: 5), onTimeout: () => null),
      ]);
      final accessToken = results[0];
      final userStr = results[1];

      if (accessToken != null && userStr != null) {
        final user =
            UserModel.fromJson(jsonDecode(userStr) as Map<String, dynamic>);
        state = state.copyWith(
          user: user,
          accessToken: accessToken,
          isAuthenticated: true,
          isLoading: false,
        );
      } else {
        state = state.copyWith(isLoading: false);
      }
    } catch (_) {
      state = state.copyWith(isLoading: false);
    }
  }

  Future<UserModel> login(
    String username,
    String password, {
    bool rememberMe = false,
  }) async {
    final data = await _service.login(username, password, rememberMe: rememberMe);
    final access = data['access'] as String;
    final refresh = data['refresh'] as String;
    final user = UserModel.fromJson(data['user'] as Map<String, dynamic>);

    await Future.wait([
      SecureStorageService.write(AppConstants.accessTokenKey, access),
      SecureStorageService.write(AppConstants.refreshTokenKey, refresh),
      SecureStorageService.write(
          AppConstants.userKey, jsonEncode(user.toJson())),
    ]);

    state = state.copyWith(
      user: user,
      accessToken: access,
      refreshToken: refresh,
      isAuthenticated: true,
      isLoading: false,
    );
    return user;
  }

  Future<void> logout() async {
    try {
      final refresh =
          await SecureStorageService.read(AppConstants.refreshTokenKey);
      if (refresh != null) {
        await _service.logout(refresh);
      }
    } catch (_) {}

    await SecureStorageService.deleteMultiple([
      AppConstants.accessTokenKey,
      AppConstants.refreshTokenKey,
      AppConstants.userKey,
    ]);

    state = const AuthState(isLoading: false);
  }

  /// Refreshes the in-memory user after a profile update.
  Future<void> refreshUser() async {
    try {
      final data = await _service.me();
      final user = UserModel.fromJson(data);
      await SecureStorageService.write(
          AppConstants.userKey, jsonEncode(user.toJson()));
      state = state.copyWith(user: user);
    } catch (_) {}
  }
}

// ── Providers ──────────────────────────────────────────────────────────────

final authServiceProvider = Provider<AuthService>((ref) => AuthService());

final authProvider =
    NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);
