/// Validates before any credentials leave the process. Only loopback HTTP is
/// available for synthetic development; remote clinic connections require TLS.
String normalizeApiBaseUrl(String value) {
  final normalized = value.trim().replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      (uri.scheme != 'https' &&
          !(uri.scheme == 'http' &&
              {
                'localhost',
                '127.0.0.1',
                '::1',
              }.contains(uri.host.toLowerCase())))) {
    throw ArgumentError(
      'HTTPS API origin required; loopback HTTP is development-only.',
    );
  }
  return uri.origin;
}
