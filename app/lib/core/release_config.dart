import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_origin.dart';

export 'api_origin.dart';

const configuredApiBaseUrl = String.fromEnvironment('API_BASE_URL');
const _netrun = 'https://sfedu-econ-api-smoke.de2.netrun.io';
const _vercel = 'https://econ-yufu-api.vercel.app';

class ReleaseConfig {
  const ReleaseConfig({required this.apiBaseUrl});

  final String apiBaseUrl;

  String? get fallbackApiBaseUrl => switch (apiBaseUrl) {
    _netrun => _vercel,
    _vercel => _netrun,
    _ => null,
  };
}

ReleaseConfig loadReleaseConfig({
  String configured = configuredApiBaseUrl,
  bool requireHttps = kReleaseMode || kProfileMode,
}) {
  return ReleaseConfig(
    apiBaseUrl: resolveApiBaseUrl(
      configured: configured,
      requireHttps: requireHttps,
    ),
  );
}

final releaseConfigProvider = Provider<ReleaseConfig>((ref) {
  return loadReleaseConfig();
});
