import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'source_access.dart';
import 'thumbnail_cache.dart';
import 'thumbnail_decode.dart';
import 'viewer_controller.dart';

class Filmstrip extends StatefulWidget {
  const Filmstrip({super.key, required this.viewer, required this.onSelect});
  final ViewerController viewer;
  final void Function(String id, int generation) onSelect;
  @override
  State<Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends State<Filmstrip> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  late final ThumbnailCache _cache;
  final _orientations = <Object, int?>{};
  List<int> _wanted = [];
  bool _busy = false;
  int _epoch = 0;
  int? _generation;
  String? _selected;
  int? _selectedBytesIdentity;
  final _metadata = <Object, (int, DateTime)>{};
  final _attempted = <Object>{};
  Set<int> _previousWanted = {};
  double _width = 0;
  int _size = 128;
  static const _extent = 82.0;

  @override
  void initState() {
    super.initState();
    _cache = ThumbnailCache(
      (Platform.isAndroid || Platform.isIOS ? 8 : 16) * 1024 * 1024,
      onEvict: (key) {
        _metadata.remove(key);
        _orientations.remove(key);
      },
    );
    WidgetsBinding.instance.addObserver(this);
    widget.viewer.addListener(_changed);
    _scroll.addListener(_schedule);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _revealSelection();
      _changed();
    });
  }

  @override
  void didUpdateWidget(Filmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewer != widget.viewer) {
      oldWidget.viewer.removeListener(_changed);
      widget.viewer.addListener(_changed);
      _generation = null;
      _changed();
    }
  }

  @override
  void didHaveMemoryPressure() {
    _epoch++;
    _cache.clear();
    _orientations.clear();
    _metadata.clear();
    // Do not refill all discarded thumbnails on the very next frame.
    // A changed selection or a scroll will populate visible items again.
    _wanted.clear();
    for (final index in _previousWanted) {
      if (index < widget.viewer.directoryEntries.length) {
        _attempted.add(_key(widget.viewer.directoryEntries[index]));
      }
    }
    if (mounted) setState(() {});
  }

  void _changed() {
    final viewer = widget.viewer;
    final selectionChanged = _selected != viewer.currentPath;
    final folderChanged = _generation != viewer.directoryGeneration;
    if (folderChanged) {
      _generation = viewer.directoryGeneration;
      _epoch++;
      _cache.clear();
      _orientations.clear();
      _metadata.clear();
      _attempted.clear();
    }
    if (folderChanged ||
        selectionChanged ||
        _selectedBytesIdentity != identityHashCode(viewer.bytes)) {
      _selected = viewer.currentPath;
      _selectedBytesIdentity = identityHashCode(viewer.bytes);
      // Recheck the source before reusing an existing thumbnail. Selecting an
      // unchanged image should not force another decode of the full input.
      _attempted.clear();
      _epoch++;
      if (folderChanged || selectionChanged) {
        setState(() {});
        WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelection());
      }
    }
    _schedule();
  }

  void _revealSelection() {
    if (!mounted ||
        !_scroll.hasClients ||
        _scroll.position.isScrollingNotifier.value) {
      return;
    }
    final index = widget.viewer.currentIndex;
    if (index < 0) return;
    final start = index * _extent;
    final end = start + _extent;
    final offset = _scroll.offset;
    final target = start < offset
        ? start
        : end > offset + _width
        ? end - _width
        : offset;
    if (target != offset) {
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    }
  }

  Object _key(SourceEntry entry) =>
      (widget.viewer.directoryGeneration, entry.id, _size);

  void _schedule() {
    if (!mounted || _width <= 0) return;
    final entries = widget.viewer.directoryEntries;
    if (entries.isEmpty) return;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    final first = (offset / _extent).floor().clamp(0, entries.length - 1);
    final last = ((offset + _width) / _extent).floor().clamp(
      0,
      entries.length - 1,
    );
    _wanted = [
      for (var i = first; i <= last; i++) i,
      for (var d = 1; d <= 2; d++) ...[
        if (first - d >= 0) first - d,
        if (last + d < entries.length) last + d,
      ],
    ];
    final wantedSet = _wanted.toSet();
    if (!_previousWanted.containsAll(wantedSet) ||
        !wantedSet.containsAll(_previousWanted)) {
      final visibleKeys = _wanted.map((i) => _key(entries[i])).toSet();
      _attempted.retainAll(visibleKeys);
      _previousWanted = wantedSet;
    }
    if (!_busy && !widget.viewer.loading) unawaited(_run());
  }

  Future<void> _run() async {
    _busy = true;
    try {
      while (mounted && !widget.viewer.loading) {
        final entries = widget.viewer.directoryEntries;
        SourceEntry? entry;
        for (final index in _wanted) {
          if (index >= entries.length) continue;
          final candidate = entries[index];
          final key = _key(candidate);
          if (!_attempted.contains(key)) {
            entry = candidate;
            break;
          }
        }
        if (entry == null) break;
        final key = _key(entry);
        _attempted.add(key);
        final epoch = _epoch;
        final generation = widget.viewer.directoryGeneration;
        try {
          Uint8List? bytes;
          int? orientation;
          (int, DateTime)? metadata;
          final cached = _cache.get(key);
          if (cached != null) {
            final previous = _metadata[key];
            final selected = entry.id == widget.viewer.currentPath;
            final access = SourceAccess.forId(entry.id);
            SourceStat? stat;
            try {
              stat = await access.stat(entry.id);
            } catch (_) {
              // The entry may have disappeared or lost read access.
            }
            if (epoch != _epoch || !mounted) continue;
            if (stat != null &&
                stat.isFile &&
                previous == (stat.size, stat.modified) &&
                (!selected ||
                    (_orientations[key] == widget.viewer.previewOrientation &&
                        widget.viewer.bytes != null))) {
              continue;
            }
            _cache.remove(key);
            _metadata.remove(key);
            _orientations.remove(key);
            setState(() {});
          }
          if (entry.id == widget.viewer.currentPath &&
              widget.viewer.bytes != null) {
            bytes = widget.viewer.bytes;
            orientation = widget.viewer.previewOrientation;
          } else {
            final source = await widget.viewer.thumbnailSource(
              entry.id,
              generation,
            );
            if (!mounted || epoch != _epoch) continue;
            bytes = source?.bytes;
            orientation = source?.orientation;
            if (source != null) metadata = (source.size, source.modified);
          }
          if (bytes == null) {
            continue;
          }
          final image = await decodeThumbnail(bytes, _size);
          if (!mounted ||
              epoch != _epoch ||
              generation != widget.viewer.directoryGeneration ||
              !_wanted.any(
                (i) =>
                    i < widget.viewer.directoryEntries.length &&
                    widget.viewer.directoryEntries[i].id == entry!.id,
              )) {
            image.dispose();
            continue;
          }
          if (entry.id == widget.viewer.currentPath) {
            try {
              final stat = await SourceAccess.forId(entry.id).stat(entry.id);
              if (stat.isFile) metadata = (stat.size, stat.modified);
            } catch (_) {}
            if (!mounted || epoch != _epoch) {
              image.dispose();
              continue;
            }
          }
          _cache.put(key, image);
          if (metadata != null) _metadata[key] = metadata;
          _orientations[key] = orientation;
          if (mounted) setState(() {});
        } catch (_) {
          // Keep a selectable name tile for unavailable or damaged previews.
        }
      }
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.viewer.removeListener(_changed);
    _scroll.dispose();
    _epoch++;
    _cache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.viewer.directoryEntries;
    final generation = widget.viewer.directoryGeneration;
    if (entries.length < 2) return const SizedBox.shrink();
    final japanese = Localizations.localeOf(context).languageCode == 'ja';
    final touch = Platform.isAndroid || Platform.isIOS;
    return SizedBox(
      height: touch ? 76 : 88,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _width = constraints.maxWidth;
          final size = (72 * MediaQuery.devicePixelRatioOf(context))
              .ceil()
              .clamp(1, 256);
          if (_size != size) {
            _size = size;
            _attempted.clear();
            _epoch++;
          }
          SchedulerBinding.instance.addPostFrameCallback((_) => _schedule());
          return ListView.builder(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            itemExtent: _extent,
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final selected = entry.id == widget.viewer.currentPath;
              final key = _key(entry);
              final image = _cache.get(key);
              final orientation = _orientations[key] ?? 1;
              final turns = switch (orientation) {
                3 || 4 => 2,
                6 || 7 => 1,
                5 || 8 => 3,
                _ => 0,
              };
              final mirrored = const [2, 4, 5, 7].contains(orientation);
              Widget picture = image == null
                  ? Center(
                      child: Text(
                        entry.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    )
                  : RawImage(image: image, fit: BoxFit.contain);
              picture = RotatedBox(
                quarterTurns: turns,
                child: mirrored
                    ? Transform.flip(flipX: true, child: picture)
                    : picture,
              );
              return Semantics(
                button: true,
                onTap: () => widget.onSelect(entry.id, generation),
                selected: selected,
                label: japanese
                    ? '${entry.name}、${index + 1} / ${entries.length}'
                    : '${entry.name}, ${index + 1} of ${entries.length}',
                child: ExcludeSemantics(
                  child: InkWell(
                    onTap: () => widget.onSelect(entry.id, generation),
                    child: Container(
                      margin: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                          width: selected ? 3 : 1,
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          picture,
                          if (selected)
                            const Positioned(
                              right: 2,
                              top: 2,
                              child: Icon(Icons.check_circle, size: 18),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
