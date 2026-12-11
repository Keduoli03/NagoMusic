import 'natural_sort.dart';

final _artistSeparators = RegExp(r'[&/、，,;；]');

List<String> splitArtists(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const [];
  final normalized = text
      .replaceAll(' feat. ', '&')
      .replaceAll(' ft. ', '&')
      .replaceAll('Feat.', '&')
      .replaceAll('FT.', '&')
      .replaceAll('Feat', '&')
      .replaceAll('Ft', '&');
  return [
    for (final part in normalized.split(_artistSeparators))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

String primaryArtistLabel(String rawArtist) {
  final list = splitArtists(rawArtist);
  if (list.isEmpty) return '未知艺术家';
  if (list.length == 1) return list.first;
  return '${list.first} 等';
}

String pinyinKey(String text) => naturalPinyinSortKey(text);

int Function(T, T) compareByPinyin<T>(String Function(T) textOf) {
  final keys = <String, String>{};
  String keyOf(T item) {
    final text = textOf(item);
    return keys.putIfAbsent(text, () => pinyinKey(text));
  }

  return (a, b) => keyOf(a).compareTo(keyOf(b));
}

String libraryAlbumName(String? album) {
  final name = album?.trim() ?? '';
  return name.isEmpty ? '未知专辑' : name;
}
