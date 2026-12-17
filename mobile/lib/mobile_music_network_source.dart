import 'dart:io';

/// The native service only receives this boolean, not the source URI or token.
/// A trusted local relay reads an upstream network stream even though the
/// player's URL is loopback. Ordinary loopback and local files don't need Wi-Fi.
bool isRemoteMusicStream(Uri uri, {bool trustedRelay = false}) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  if (trustedRelay) return true;
  if (host == 'localhost' || host == 'localhost.') return false;
  final address = InternetAddress.tryParse(host);
  if (address != null) {
    if (address.isLoopback || address.address == '0.0.0.0') return false;
    final bytes = address.rawAddress;
    // IPv4-mapped loopback may not be marked loopback by the platform.
    if (bytes.length == 16 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 255 &&
        bytes[11] == 255 &&
        bytes[12] == 127) {
      return false;
    }
  }
  return host != '::';
}
