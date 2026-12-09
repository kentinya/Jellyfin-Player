/// Language aliases from ISO 639 and BCP 47; never guess missing language.
String? localizedLanguage(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final code = value.toLowerCase().replaceAll('_', '-');
  if (['und', 'unknown', 'none', 'null'].contains(code)) return null;
  const aliases = <String, String>{
    'zh': '中文', 'chi': '中文', 'zho': '中文', 'cmn': '普通话',
    'zh-cn': '简体中文', 'zh-hans': '简体中文', 'zh-sg': '简体中文',
    'zh-tw': '繁体中文', 'zh-hant': '繁体中文', 'zh-hk': '繁体中文',
    'yue': '粤语', 'en': '英语', 'eng': '英语', 'english': '英语',
    'ja': '日语', 'jpn': '日语', 'ko': '韩语', 'kor': '韩语',
    'fr': '法语', 'fra': '法语', 'fre': '法语',
    'de': '德语', 'deu': '德语', 'ger': '德语',
    'es': '西班牙语', 'spa': '西班牙语', 'ru': '俄语', 'rus': '俄语',
    'it': '意大利语', 'ita': '意大利语', 'pt': '葡萄牙语', 'por': '葡萄牙语',
    'th': '泰语', 'tha': '泰语', 'vi': '越南语', 'vie': '越南语',
    'ar': '阿拉伯语', 'ara': '阿拉伯语', 'hi': '印地语', 'hin': '印地语',
  };
  return aliases[code] ?? aliases[code.split('-').first] ?? value;
}

bool isRealTrack(String id) => id != 'auto' && id != 'no';

String trackDisplayTitle({
  String? title,
  String? displayTitle,
  String? language,
  required String fallback,
}) {
  for (final candidate in [title, displayTitle]) {
    final value = candidate?.trim();
    if (value != null && value.isNotEmpty && value.toLowerCase() != 'unknown') {
      return value;
    }
  }
  return localizedLanguage(language) ?? fallback;
}

String trackName({String? title, String? language, required String fallback}) {
  final name = title?.trim();
  final lang = localizedLanguage(language);
  if (name == null || name.isEmpty || name.toLowerCase() == 'unknown') {
    return lang ?? fallback;
  }
  if (lang == null || name.contains(lang)) return name;
  if (localizedLanguage(name) == lang) return lang;
  return '$lang · $name';
}

String trackDetails({String? codec, String? channels, bool isDefault = false}) =>
    [if (codec != null && codec.trim().isNotEmpty) codec.toUpperCase(),
     if (channels != null && channels.trim().isNotEmpty) channels,
     if (isDefault) '默认'].join(' · ');
