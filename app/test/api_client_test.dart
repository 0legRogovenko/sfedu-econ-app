import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sfedu_econ/core/api_client.dart';
import 'package:sfedu_econ/core/release_config.dart';

class _StatusAdapter implements HttpClientAdapter {
  _StatusAdapter(this.statuses);

  final List<int> statuses;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final status = statuses[requests.length];
    requests.add(options);
    if (status == 200) {
      return ResponseBody.fromString(
        '{"lessons":[]}',
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      '<html>Starting up</html>',
      status,
      headers: {
        Headers.contentTypeHeader: ['text/html'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _client(_StatusAdapter adapter) {
  final container = ProviderContainer(
    overrides: [
      releaseConfigProvider.overrideWithValue(
        const ReleaseConfig(apiBaseUrl: 'https://beta.econ.example'),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container.read(dioProvider)..httpClientAdapter = adapter;
}

void main() {
  test('a GET succeeds after two startup responses with status 503', () async {
    final adapter = _StatusAdapter([503, 503, 200]);
    final dio = _client(adapter);

    final response = await dio.get<Map<String, dynamic>>(
      '/api/schedule',
      queryParameters: {'group_id': 9},
      options: Options(
        headers: {'If-None-Match': '"saved"'},
        validateStatus: (status) => status == 200 || status == 304,
      ),
    );

    expect(response.data, {'lessons': []});
    expect(adapter.requests, hasLength(3));
    for (final request in adapter.requests) {
      expect(request.uri.path, '/api/schedule');
      expect(request.uri.queryParameters['group_id'], '9');
      expect(request.headers['if-none-match'], '"saved"');
      expect(request.validateStatus(304), isTrue);
    }
  });

  test('a persistent 503 is returned after two retries', () async {
    final adapter = _StatusAdapter([503, 503, 503]);

    await expectLater(
      _client(adapter).get('/api/groups'),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'status',
          503,
        ),
      ),
    );
    expect(adapter.requests, hasLength(3));
  });

  test('a POST with status 503 is sent once', () async {
    final adapter = _StatusAdapter([503]);

    await expectLater(
      _client(adapter).post('/api/assistant/ask', data: {'question': 'Test'}),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'status',
          503,
        ),
      ),
    );
    expect(adapter.requests, hasLength(1));
  });
}
