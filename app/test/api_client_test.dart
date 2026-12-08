import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sfedu_econ/core/api_client.dart';
import 'package:sfedu_econ/core/release_config.dart';
import 'package:sfedu_econ/features/assistant/assistant_api.dart';
import 'package:sfedu_econ/features/assistant/assistant_providers.dart';

const _netrun = 'https://sfedu-econ-api-smoke.de2.netrun.io';
const _vercel = 'https://econ-yufu-api.vercel.app';

class _StatusAdapter implements HttpClientAdapter {
  _StatusAdapter(this.statuses);

  final List<Object> statuses;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final status = statuses[requests.length];
    requests.add(options);
    if (status is DioExceptionType) {
      throw DioException(requestOptions: options, type: status);
    }
    if (status == 200) {
      return ResponseBody.fromString(
        switch (options.path) {
          '/health' => '{"status":"ok"}',
          '/api/assistant/ask' => '{"answer":"Ответ","fallback":false}',
          _ => '{"lessons":[]}',
        },
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      '<html>Starting up</html>',
      status as int,
      headers: {
        Headers.contentTypeHeader: ['text/html'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _client(
  _StatusAdapter adapter, {
  String origin = 'https://beta.econ.example',
  bool forAssistant = false,
}) {
  final container = ProviderContainer(
    overrides: [
      releaseConfigProvider.overrideWithValue(
        ReleaseConfig(apiBaseUrl: origin),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container.read(forAssistant ? assistantDioProvider : dioProvider)
    ..httpClientAdapter = adapter;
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

  test(
    'Netrun 502 switches reads to Vercel and preserves cache headers',
    () async {
      final adapter = _StatusAdapter([502, 200, 200]);
      final dio = _client(adapter, origin: _netrun);

      await dio.get<Map<String, dynamic>>(
        '/api/schedule',
        queryParameters: {'group_id': 9},
        options: Options(
          headers: {'If-None-Match': '"saved"'},
          validateStatus: (status) => status == 200 || status == 304,
        ),
      );
      await dio.get('/api/groups');

      expect(adapter.requests.map((request) => request.baseUrl), [
        _netrun,
        _vercel,
        _vercel,
      ]);
      final retried = adapter.requests[1];
      expect(retried.uri.path, '/api/schedule');
      expect(retried.uri.queryParameters['group_id'], '9');
      expect(retried.headers['if-none-match'], '"saved"');
      expect(retried.validateStatus(304), isTrue);
      expect(retried.receiveTimeout, const Duration(seconds: 10));
    },
  );

  test('a connection timeout to Vercel switches to Netrun', () async {
    final adapter = _StatusAdapter([DioExceptionType.connectionTimeout, 200]);
    final dio = _client(adapter, origin: _vercel);

    await dio.get('/api/groups');

    expect(adapter.requests.map((request) => request.baseUrl), [
      _vercel,
      _netrun,
    ]);
  });

  test('after both origins fail the request finishes without a loop', () async {
    final adapter = _StatusAdapter([502, DioExceptionType.receiveTimeout]);
    final dio = _client(adapter, origin: _netrun);

    await expectLater(dio.get('/api/news'), throwsA(isA<DioException>()));

    expect(adapter.requests.map((request) => request.baseUrl), [
      _netrun,
      _vercel,
    ]);
  });

  test(
    'a failed standby is replaced by a reachable primary immediately',
    () async {
      final adapter = _StatusAdapter([502, 200, 504, 200, 200]);
      final dio = _client(adapter, origin: _netrun);

      await dio.get('/api/groups');
      await dio.get('/api/news');
      await dio.get('/api/contacts');

      expect(adapter.requests.map((request) => request.baseUrl), [
        _netrun,
        _vercel,
        _vercel,
        _netrun,
        _netrun,
      ]);
    },
  );

  test('a client error never sends a request to the other server', () async {
    final adapter = _StatusAdapter([429]);
    final dio = _client(adapter, origin: _netrun);

    await expectLater(dio.get('/api/groups'), throwsA(isA<DioException>()));

    expect(adapter.requests.map((request) => request.baseUrl), [_netrun]);
  });

  test('assistant sends the question once to the reachable origin', () async {
    final adapter = _StatusAdapter([502, 200, 200]);
    final api = DioAssistantApi(
      _client(adapter, origin: _netrun, forAssistant: true),
    );

    expect(await api.ask('Вопрос', 'dev-42'), isA<AskAnswer>());

    expect(adapter.requests.map((request) => request.uri.toString()), [
      '$_netrun/health',
      '$_vercel/health',
      '$_vercel/api/assistant/ask',
    ]);
    final post = adapter.requests.last;
    expect(post.method, 'POST');
    expect(post.receiveTimeout, const Duration(seconds: 60));
    expect(post.data, {'question': 'Вопрос', 'device_id': 'dev-42'});
  });

  test(
    'assistant does not replay a submitted question on a gateway error',
    () async {
      final adapter = _StatusAdapter([200, 502]);
      final api = DioAssistantApi(
        _client(adapter, origin: _netrun, forAssistant: true),
      );

      expect(await api.ask('Вопрос', 'dev-42'), isA<AskUnavailable>());

      expect(adapter.requests.map((request) => request.method), [
        'GET',
        'POST',
      ]);
    },
  );
}
