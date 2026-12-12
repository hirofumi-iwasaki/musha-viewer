import 'package:flutter/material.dart';

import 'viewer_controller.dart';

/// Values derived only from the primary Image and EXIF IFDs.
List<String?> shootingInformationValues(List<MetadataEntry> entries) {
  MetadataEntry? find(String ifd, int tag) {
    for (final entry in entries) {
      if (entry.group == 'EXIF' &&
          entry.key.startsWith('$ifd ') &&
          entry.tag == tag) {
        return entry;
      }
    }
    return null;
  }

  String? stringValue(MetadataEntry? entry) {
    final values = entry?.rawValues;
    if (values == null || values.isEmpty || values.any((v) => v is! int)) {
      return null;
    }
    final text = String.fromCharCodes(
      values.cast<int>().takeWhile((v) => v != 0),
    ).trim();
    return text.isEmpty ? null : text;
  }

  (int, int)? number(MetadataEntry? entry) {
    final values = entry?.rawValues;
    if (values == null || values.isEmpty) return null;
    final first = values.first;
    if (first is int) return first > 0 ? (first, 1) : null;
    if (first is List &&
        first.length == 2 &&
        first[0] is int &&
        first[1] is int) {
      final n = first[0] as int, d = first[1] as int;
      if (n > 0 && d > 0) return (n, d);
    }
    return null;
  }

  String decimal((int, int) value) {
    final v = value.$1 / value.$2;
    if (v < 0.001) return double.parse(v.toStringAsPrecision(6)).toString();
    return v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String? combine(String? make, String? model) {
    if (model == null) return make;
    if (make == null) return model;
    final brand = make
        .toLowerCase()
        .replaceAll(RegExp(r'\b(corporation|corp|inc|ltd|co)\b\.?'), '')
        .trim();
    if (model.toLowerCase().contains(make.toLowerCase()) ||
        (brand.isNotEmpty && model.toLowerCase().startsWith(brand))) {
      return model;
    }
    return '$make $model';
  }

  final camera = combine(
    stringValue(find('Image', 0x010f)),
    stringValue(find('Image', 0x0110)),
  );
  final lens = combine(
    stringValue(find('EXIF', 0xa433)),
    stringValue(find('EXIF', 0xa434)),
  );
  final aperture = number(find('EXIF', 0x829d));
  final exposure = number(find('EXIF', 0x829a));
  var iso = number(find('EXIF', 0x8827));
  if (iso == null || iso.$1 / iso.$2 == 65535) {
    iso = number(find('EXIF', 0x8833));
  }
  final focal = number(find('EXIF', 0x920a));
  final date = stringValue(find('EXIF', 0x9003));
  final offset = stringValue(find('EXIF', 0x9011));
  String? datetime;
  if (date != null) {
    final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})$')
        .firstMatch(date);
    if (match != null) {
      final parts = List.generate(6, (i) => int.parse(match[i + 1]!));
      final parsed = DateTime.utc(
        parts[0],
        parts[1],
        parts[2],
        parts[3],
        parts[4],
        parts[5],
      );
      if (parts[0] > 0 &&
          parsed.year == parts[0] &&
          parsed.month == parts[1] &&
          parsed.day == parts[2] &&
          parsed.hour == parts[3] &&
          parsed.minute == parts[4] &&
          parsed.second == parts[5]) {
        datetime =
            '${match[1]}-${match[2]}-${match[3]} ${match[4]}:${match[5]}:${match[6]}';
        if (offset != null &&
            RegExp(r'^[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00)$')
                .hasMatch(offset)) {
          datetime += ' $offset';
        }
      }
    }
  }
  return [
    camera,
    lens,
    aperture == null ? null : 'f/${decimal(aperture)}',
    exposure == null
        ? null
        : exposure.$1 < exposure.$2 && exposure.$2 % exposure.$1 == 0
        ? '1/${exposure.$2 ~/ exposure.$1}'
        : decimal(exposure),
    iso == null ? null : 'ISO ${decimal(iso)}',
    focal == null ? null : '${decimal(focal)} mm',
    datetime,
  ];
}

class ShootingInformation extends StatefulWidget {
  const ShootingInformation({super.key, required this.entries});
  final List<MetadataEntry> entries;

  @override
  State<ShootingInformation> createState() => _ShootingInformationState();
}

class _ShootingInformationState extends State<ShootingInformation> {
  bool expanded = true;

  @override
  Widget build(BuildContext context) {
    final values = shootingInformationValues(widget.entries);
    if (values.every((value) => value == null)) return const SizedBox.shrink();
    final japanese = Localizations.localeOf(context).languageCode == 'ja';
    final labels = japanese
        ? ['カメラ', 'レンズ', '絞り', 'シャッター速度', 'ISO 感度', '焦点距離', '撮影日時']
        : [
            'Camera',
            'Lens',
            'Aperture',
            'Shutter speed',
            'ISO',
            'Focal length',
            'Date taken',
          ];
    return ExpansionTile(
      key: const PageStorageKey('shooting-information'),
      initiallyExpanded: expanded,
      onExpansionChanged: (value) => expanded = value,
      title: Text(japanese ? '撮影情報' : 'Shooting information'),
      children: [
        for (var i = 0; i < values.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(labels[i])),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    values[i] == null
                        ? '—'
                        : i == 3
                        ? '${values[i]} ${japanese ? '秒' : 's'}'
                        : values[i]!,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
