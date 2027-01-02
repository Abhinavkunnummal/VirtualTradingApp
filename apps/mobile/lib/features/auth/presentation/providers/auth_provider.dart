import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tradeverse_mobile/core/network/api_client.dart';
import 'package:tradeverse_mobile/core/network/token_storage.dart';
import 'package:tradeverse_mobile/core/network/api_exceptions.dart';
import 'package:tradeverse_mobile/core/constants/api_constants.dart';
import 'package:tradeverse_mobile/core/network/live_ticker_service.dart';
import 'package:tradeverse_mobile/core/storage/local_cache.dart';
import 'package:tradeverse_mobile/features/auth/domain/auth_models.dart';

final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return TokenStorage();
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  return ApiClient(
    tokenStorage: tokenStorage,
  );
});

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final tokenStorage = ref.watch(tokenStorageProvider);
  return AuthNotifier(
    apiClient: apiClient,
    tokenStorage: tokenStorage,
    onAuthSuccess: (token) {
      ref.read(liveQuotesProvider.notifier).updateAuthToken(token);
    },
    onTokenRefreshed: (token) {
      ref.read(liveQuotesProvider.notifier).setAuthToken(token);
    },
    onLogout: () {
      ref.read(liveQuotesProvider.notifier).updateAuthToken(null);
      ref.read(localCacheProvider).clear();
    },
  );
});

final currentUserProvider = Provider<UserModel?>((ref) {
  return ref.watch(authProvider).user;
});

class AuthNotifier extends StateNotifier<AuthState> {
  final ApiClient apiClient;
  final TokenStorage tokenStorage;
  final void Function(String token)? onAuthSuccess;
  final void Function()? onLogout;
  final void Function(String token)? onTokenRefreshed;

  AuthNotifier({
    required this.apiClient,
    required this.tokenStorage,
    this.onAuthSuccess,
    this.onLogout,
    this.onTokenRefreshed,
  }) : super(AuthState.initial()) {
    apiClient.onSessionExpired = handleSessionExpired;
    apiClient.onTokenRefreshed = (token) => onTokenRefreshed?.call(token);
    checkAuthStatus();
  }

  Future<void> checkAuthStatus() async {
    state = AuthState.loading();
    UserModel? cachedUser;
    try {
      if (await tokenStorage.isDemoMode()) {
        state = AuthState.demoMode();
        return;
      }

      final token = await tokenStorage.getAccessToken();
      if (token == null || token.isEmpty) {
        state = AuthState.unauthenticated();
        return;
      }

      apiClient.setAuthToken(token);
      onAuthSuccess?.call(token);

      // Open the app straight away for a returning user; the server may take a minute to
      // wake, so the session is verified in the background.
      final cachedJson = await tokenStorage.getCachedUser();
      if (cachedJson != null) {
        cachedUser = UserModel.fromJson(cachedJson);
        state = AuthState.authenticated(cachedUser);
      }

      final response = await apiClient.get<Map<String, dynamic>>(ApiConstants.me);
      if (!mounted || await tokenStorage.getAccessToken() == null) return; // logged out meanwhile
      final user = UserModel.fromJson(response.data!['user'] as Map<String, dynamic>);
      await tokenStorage.saveCachedUser(user.toJson());
      // Screens reload on every auth change, so skip it when nothing is different
      if (!mounted) return;
      if (cachedUser == null || jsonEncode(cachedUser.toJson()) != jsonEncode(user.toJson())) {
        state = AuthState.authenticated(user);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 401 || e.statusCode == 404) {
        // The session was rejected, or the account no longer exists
        await tokenStorage.clearTokens();
        apiClient.clearAuthToken();
        onLogout?.call();
        if (mounted) state = AuthState.unauthenticated('Your session has expired. Please log in again.');
      } else if (cachedUser == null) {
        // Server unreachable: the tokens stay valid, so the next launch can still sign in
        state = AuthState.unauthenticated('Could not reach the server. Please try again in a moment.');
      }
    } catch (_) {
      if (mounted && cachedUser == null) state = AuthState.unauthenticated();
    }
  }

  Future<bool> login({required String email, required String password}) async {
    state = AuthState.loading();
    try {
      final response = await apiClient.post<Map<String, dynamic>>(
        ApiConstants.login,
        data: {'email': email.trim(), 'password': password},
      );

      if (response.statusCode == 200 && response.data?['success'] == true) {
        final accessToken = response.data!['accessToken'] as String;
        final refreshToken = response.data!['refreshToken'] as String;
        final user = UserModel.fromJson(response.data!['user'] as Map<String, dynamic>);

        apiClient.setAuthToken(accessToken);
        await tokenStorage.saveTokens(accessToken: accessToken, refreshToken: refreshToken);
        await tokenStorage.setDemoMode(false);
        await tokenStorage.saveCachedUser(user.toJson());
        onAuthSuccess?.call(accessToken);

        state = AuthState.authenticated(user);
        return true;
      } else {
        state = AuthState.unauthenticated(response.data?['message'] as String? ?? 'Login failed');
        return false;
      }
    } on ApiException catch (e) {
      state = AuthState.unauthenticated(e.message);
      return false;
    } catch (e) {
      state = AuthState.unauthenticated('Unable to connect to TradeVerse server. Check network connection.');
      return false;
    }
  }

  Future<bool> register({
    required String email,
    required String password,
    required String displayName,
    double? startingCapital,
  }) async {
    state = AuthState.loading();
    try {
      final response = await apiClient.post<Map<String, dynamic>>(
        ApiConstants.register,
        data: {
          'email': email.trim(),
          'password': password,
          'displayName': displayName.trim(),
          if (startingCapital != null) 'startingCapital': startingCapital,
        },
      );

      if (response.statusCode == 201 && response.data?['success'] == true) {
        final accessToken = response.data!['accessToken'] as String;
        final refreshToken = response.data!['refreshToken'] as String;
        final user = UserModel.fromJson(response.data!['user'] as Map<String, dynamic>);

        apiClient.setAuthToken(accessToken);
        await tokenStorage.saveTokens(accessToken: accessToken, refreshToken: refreshToken);
        await tokenStorage.setDemoMode(false);
        await tokenStorage.saveCachedUser(user.toJson());
        onAuthSuccess?.call(accessToken);

        state = AuthState.authenticated(user);
        return true;
      } else {
        state = AuthState.unauthenticated(response.data?['message'] as String? ?? 'Registration failed');
        return false;
      }
    } on ApiException catch (e) {
      state = AuthState.unauthenticated(e.message);
      return false;
    } catch (e) {
      state = AuthState.unauthenticated('Unable to connect to server. Check network connection.');
      return false;
    }
  }

  Future<void> enableDemoMode() async {
    await tokenStorage.setDemoMode(true);
    state = AuthState.demoMode();
  }

  Future<void> logout() async {
    try {
      final refreshToken = await tokenStorage.getRefreshToken();
      if (refreshToken != null) {
        await apiClient.post<dynamic>(ApiConstants.logout, data: {'refreshToken': refreshToken});
      }
    } catch (_) {}
    apiClient.clearAuthToken();
    await tokenStorage.clearTokens();
    await tokenStorage.setDemoMode(false);
    onLogout?.call();
    state = AuthState.unauthenticated();
  }

  void handleSessionExpired() {
    apiClient.clearAuthToken();
    onLogout?.call();
    state = AuthState.unauthenticated('Your session has expired. Please log in again.');
  }
}
