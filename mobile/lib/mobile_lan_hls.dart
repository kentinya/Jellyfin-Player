/// Rewrite the URI-bearing subset used by Jellyfin HLS. The player never sees
/// an upstream URI or its query credentials. Reject encryption, LL-HLS and
/// other extensions that require outbound requests not represented here.
String rewriteLanHls(String source, String Function(String, bool) rewrite) {
  final lines = source.split(RegExp(r'\r?\n'));
  if (lines.isEmpty ||
      lines.first.trim() != '#EXTM3U' ||
      lines.length > 20000 ||
      source.contains('\u0000')) {
    throw const FormatException('局域网 HLS 列表无效');
  }
  final output = <String>['#EXTM3U'];
  var variantNext = false;
  final uriAttribute = RegExp(r'(^|,)URI="([^"\r\n]+)"(?=,|$)');
  const plainTags = {
    'EXTINF',
    'EXT-X-VERSION',
    'EXT-X-TARGETDURATION',
    'EXT-X-MEDIA-SEQUENCE',
    'EXT-X-DISCONTINUITY-SEQUENCE',
    'EXT-X-DISCONTINUITY',
    'EXT-X-ENDLIST',
    'EXT-X-PLAYLIST-TYPE',
    'EXT-X-INDEPENDENT-SEGMENTS',
    'EXT-X-START',
    'EXT-X-PROGRAM-DATE-TIME',
    'EXT-X-BYTERANGE',
    'EXT-X-GAP',
    'EXT-X-BITRATE',
  };
  for (final raw in lines.skip(1)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (!line.startsWith('#')) {
      output.add(rewrite(line, variantNext));
      variantNext = false;
      continue;
    }
    if (!line.startsWith('#EXT')) continue;
    final colon = line.indexOf(':');
    final tag = line.substring(1, colon == -1 ? line.length : colon);
    final attributes = colon == -1 ? '' : line.substring(colon + 1);
    switch (tag) {
      case 'EXT-X-KEY' when attributes == 'METHOD=NONE':
        output.add(line);
      case 'EXT-X-STREAM-INF':
        if (variantNext || attributes.contains('URI=')) {
          throw const FormatException('不支持此 HLS 变体');
        }
        variantNext = true;
        output.add(line);
      case 'EXT-X-MEDIA':
      case 'EXT-X-I-FRAME-STREAM-INF':
      case 'EXT-X-MAP':
        final matches = uriAttribute.allMatches(attributes).toList();
        if (matches.isEmpty &&
            tag == 'EXT-X-MEDIA' &&
            !attributes.contains('URI=')) {
          output.add(line);
          continue;
        }
        if (matches.length != 1 || attributes.split('URI=').length != 2) {
          throw const FormatException('无效的 HLS 资源');
        }
        output.add(
            '#$tag:${attributes.replaceAllMapped(uriAttribute, (match) => '${match.group(1)}URI="${rewrite(match.group(2)!, tag != 'EXT-X-MAP')}"')}');
      default:
        if (!plainTags.contains(tag) || attributes.contains('URI=')) {
          throw const FormatException('不支持此 HLS 列表功能');
        }
        output.add(line);
    }
  }
  if (variantNext) throw const FormatException('HLS 变体地址不完整');
  return '${output.join('\n')}\n';
}
