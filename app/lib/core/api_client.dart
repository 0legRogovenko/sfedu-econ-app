import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'release_config.dart';

const _unavailableRetryKey = 'http503RetryCount';
const _unavailableRetryDelays = [Duration(seconds: 2), Duration(seconds: 4)];

final dioProvider = Provider<Dio>((ref) {
  final config = ref.watch(releaseConfigProvider);
  final dio = Dio(
    BaseOptions(
      baseUrl: config.apiBaseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );

  dio.interceptors.add(
    InterceptorsWrapper(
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
    ),
  );
  return dio;
});
