import 'package:dio/dio.dart';
import '../constants/api_constants.dart';
import 'api_exceptions.dart';
import 'token_storage.dart';

class ApiClient {
  late final Dio dio;
  final TokenStorage tokenStorage;
  void Function()? onSessionExpired;
  void Function(String accessToken)? onTokenRefreshed;

  ApiClient({
    required this.tokenStorage,
    this.onSessionExpired,
    String? baseUrl,
  }) {
    dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? ApiConstants.baseUrl,
        connectTimeout: ApiConstants.connectTimeout,
        receiveTimeout: ApiConstants.receiveTimeout,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Attach authorization token if present and not explicitly omitted
          if (!options.headers.containsKey('Authorization')) {
            final token = await tokenStorage.getAccessToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          return handler.next(options);
        },
        onError: (DioException error, handler) async {
          final request = error.requestOptions;
          if (error.response?.statusCode != 401 ||
              _isCredentialRequest(request.path) ||
              request.extra['authRetried'] == true) {
            return handler.next(error);
          }

          // Guard: Do not trigger session-expired logout if the request was never authenticated!
          final authHeader = request.headers['Authorization'] as String?;
          if (authHeader == null || !authHeader.startsWith('Bearer ')) {
            return handler.next(error);
          }

          try {
            // Another request may have renewed the token while this one was in flight
            var token = await tokenStorage.getAccessToken();
            if (token == null || token.isEmpty || authHeader == 'Bearer $token') {
              token = await _refreshSession();
            }
            if (token == null) return handler.next(error);

            request.headers['Authorization'] = 'Bearer $token';
            request.extra['authRetried'] = true;
            return handler.resolve(await dio.fetch<dynamic>(request));
          } on DioException catch (retryError) {
            // Offline or server asleep: report that, and keep the session
            return handler.next(retryError);
          } catch (_) {
            // Never leave the request hanging, e.g. when secure storage fails
            return handler.next(error);
          }
        },
      ),
    );
  }

  /// Requests that present credentials themselves; a 401 there is final.
  static bool _isCredentialRequest(String path) =>
      path.contains(ApiConstants.login) ||
      path.contains(ApiConstants.register) ||
      path.contains(ApiConstants.refresh) ||
      path.contains(ApiConstants.logout);

  Future<String?>? _refreshInFlight;

  /// Renews the session once, however many requests fail together. Refresh tokens are
  /// single use: sending one twice makes the server revoke every session of the user.
  Future<String?> _refreshSession() => _refreshInFlight ??=
      _performRefresh().whenComplete(() => _refreshInFlight = null);

  /// Returns the new access token, or null when the server rejected the session.
  /// Throws a [DioException] when the server could not be reached.
  Future<String?> _performRefresh() async {
    final refreshToken = await tokenStorage.getRefreshToken();
    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        final response = await dio.post<Map<String, dynamic>>(
          ApiConstants.refresh,
          data: {'refreshToken': refreshToken},
          options: Options(headers: {'Authorization': ''}),
        );
        final access = response.data?['accessToken'] as String?;
        final refresh = response.data?['refreshToken'] as String?;
        if (access != null && refresh != null) {
          await tokenStorage.saveTokens(accessToken: access, refreshToken: refresh);
          setAuthToken(access);
          onTokenRefreshed?.call(access);
          return access;
        }
      } on DioException catch (e) {
        if (e.response?.statusCode != 401) rethrow;
      }
    }
    await tokenStorage.clearTokens();
    clearAuthToken();
    onSessionExpired?.call();
    return null;
  }

  void setAuthToken(String token) {
    dio.options.headers['Authorization'] = 'Bearer $token';
  }

  void clearAuthToken() {
    dio.options.headers.remove('Authorization');
  }

  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    for (var attempt = 1;; attempt++) {
      try {
        return await dio.get<T>(path, queryParameters: queryParameters);
      } on DioException catch (e) {
        if (attempt >= _maxGetAttempts || !_isServerWaking(e)) {
          throw ApiException.fromDioError(e);
        }
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    }
  }

  static const int _maxGetAttempts = 3;

  /// The hosted server sleeps when idle and takes up to a minute to wake. Until then
  /// requests time out or its proxy answers 502-504 without our JSON body.
  static bool _isServerWaking(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return true;
    }
    final status = e.response?.statusCode;
    return (status == 502 || status == 503 || status == 504) &&
        e.response?.data is! Map;
  }

  Future<Response<T>> post<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      return await dio.post<T>(path, data: data, queryParameters: queryParameters);
    } on DioException catch (e) {
      throw ApiException.fromDioError(e);
    }
  }

  Future<Response<T>> delete<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      return await dio.delete<T>(path, data: data, queryParameters: queryParameters);
    } on DioException catch (e) {
      throw ApiException.fromDioError(e);
    }
  }
}
