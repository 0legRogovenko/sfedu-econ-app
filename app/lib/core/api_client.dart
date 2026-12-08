import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'release_config.dart';

const _unavailableRetryKey = 'http503RetryCount';
const _unavailableRetryDelays = [Duration(seconds: 2), Duration(seconds: 4)];

final dioProvider = Provider<Dio>((ref) {
  final config = ref.watch(releaseConfigProvider);
  final fallback = config.fallbackApiBaseUrl;
  final dio = Dio(
    BaseOptions(
      baseUrl: config.apiBaseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );

  dio.interceptors.add(
    fallback == null
        ? _startupRetry(dio)
        : _ApiFailover(dio, config.apiBaseUrl, fallback),
  );
  ref.onDispose(() => dio.close(force: true));
  return dio;
});

Interceptor _startupRetry(Dio dio) => InterceptorsWrapper(
  onError: (error, handler) async {
    final request = error.requestOptions;
    final attempt = request.extra[_unavailableRetryKey] as int? ?? 0;
    if (error.response?.statusCode != 503 ||
        request.method != 'GET' ||
        attempt >= _unavailableRetryDelays.length) {
      handler.next(error);
      return;
    }

    await Future<void>.delayed(_unavailableRetryDelays[attempt]);
    try {
      final response = await dio.fetch<dynamic>(
        request.copyWith(
          extra: {...request.extra, _unavailableRetryKey: attempt + 1},
        ),
      );
      handler.resolve(response);
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  },
);

class _ApiFailover extends Interceptor {
  _ApiFailover(this._dio, this._primary, this._fallback);

  static const _attempted = 'apiFailoverAttempted';
  static const _preferFallbackFor = Duration(seconds: 30);
  final Dio _dio;
  final String _primary;
  final String _fallback;
  final _clock = Stopwatch()..start();
  var _preferFallbackUntil = Duration.zero;

  bool _isApiRequest(RequestOptions request) =>
      (request.baseUrl == _primary || request.baseUrl == _fallback) &&
      (request.path == '/health' || request.path.startsWith('/api/'));

  @override
  void onRequest(
    RequestOptions request,
    RequestInterceptorHandler handler,
  ) async {
    if (!_isApiRequest(request) || request.extra[_attempted] == true) {
      handler.next(request);
      return;
    }

    request.baseUrl = _clock.elapsed < _preferFallbackUntil
        ? _fallback
        : _primary;
    request.connectTimeout = const Duration(seconds: 3);
    if (request.method != 'GET' && request.path.startsWith('/api/assistant/')) {
      // Check availability before sending the operation. A submitted question
      // may have spent quota even when its response was lost.
      try {
        final health = await _dio.get<Map<String, dynamic>>(
          '/health',
          cancelToken: request.cancelToken,
        );
        request.baseUrl = health.requestOptions.baseUrl;
      } on DioException catch (error) {
        handler.reject(error.copyWith(requestOptions: request));
        return;
      }
    }
    handler.next(request);
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) async {
    final request = error.requestOptions;
    if (!_isApiRequest(request) ||
        request.method != 'GET' ||
        request.extra[_attempted] == true ||
        !_backendUnavailable(error)) {
      handler.next(error);
      return;
    }

    final target = request.baseUrl == _primary ? _fallback : _primary;
    try {
      final response = await _dio.fetch<dynamic>(
        request.copyWith(
          baseUrl: target,
          extra: {...request.extra, _attempted: true},
        ),
      );
      _preferFallbackUntil = target == _fallback
          ? _clock.elapsed + _preferFallbackFor
          : Duration.zero;
      handler.resolve(response);
    } on DioException catch (error) {
      handler.next(error);
    }
  }

  bool _backendUnavailable(DioException error) => switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.badCertificate ||
    DioExceptionType.connectionError => true,
    DioExceptionType.badResponse => switch (error.response?.statusCode ?? 0) {
      451 || >= 500 && < 600 => true,
      _ => false,
    },
    _ => false,
  };
}
