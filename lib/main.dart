import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_information.dart';
import 'mobile_viewer.dart';
import 'directory_navigation.dart';
import 'filmstrip.dart';
import 'finder_open.dart';
import 'folder_access.dart';
import 'full_screen.dart';
import 'shooting_information.dart';
import 'localization.dart';
import 'trust_ui.dart';

import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'content_access.dart';
import 'settings.dart';
import 'source_access.dart';
import 'windows_file_status.dart';
import 'viewer_controller.dart';
export 'viewer_controller.dart';

/// Android documents, registered at startup.
final contentAccess = ContentSourceAccess();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    LocalSourceAccess.offlineCheck = windowsAvailableOffline;
  } else if (Platform.isIOS || Platform.isMacOS) {
    LocalSourceAccess.offlineCheck = DocumentPicker.isAvailableOffline;
  } else if (Platform.isAndroid) {
    SourceAccess.register(contentAccess);
  }
  await FolderAccess.restore();
  SettingsStore settings;
  try {
    settings = SettingsStore(await settingsFile());
    await settings.load();
  } catch (error) {
    settings = SettingsStore(
      File(
        '${Directory.systemTemp.path}/musha-viewer-unavailable-settings.json',
      ),
    );
    settings.writable = false;
    settings.warning = 'Settings are unavailable: $error';
  }
  var windowReady = false;
  if (!isDesktop) {
    runApp(ViewerApp(settings: settings));
    return;
  }
  try {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowReady = true;
    await restoreWindow(settings.value);
  } catch (error) {
    settings.warning = 'Window restoration unavailable: $error';
    if (windowReady) {
      try {
        await windowManager.show();
      } catch (_) {}
    }
  }
  runApp(
    ViewerApp(
      settings: settings,
      windowReady: windowReady,
      finder: Platform.isMacOS ? FinderOpenBridge() : null,
    ),
  );
}

/// Desktop platforms manage windows with `window_manager`; mobile platforms
/// have no application-controlled windows.
/// Fonts tried on Linux, per character, after the theme font (Roboto, which
/// desktops rarely install). Common Latin UI fonts come first so English text
/// keeps its usual look; the CJK fonts cover the Japanese UI, which Flutter's
/// own fallback can leave as boxes.
const linuxFontFallback = [
  'Ubuntu',
  'Cantarell',
  'Noto Sans',
  'DejaVu Sans',
  'Noto Sans CJK JP',
  'Noto Sans JP',
  'IPAexGothic',
  'IPAGothic',
  'TakaoGothic',
  'VL Gothic',
  'Droid Sans Fallback',
];

List<String>? get platformFontFallback =>
    Platform.isLinux ? linuxFontFallback : null;

bool get isDesktop =>
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Wayland compositors do not let clients read or set window positions.
bool get windowPositionSupported =>
    !Platform.isLinux ||
    (Platform.environment['WAYLAND_DISPLAY'] ?? '').isEmpty;

Future<void> restoreWindow(ViewerSettings settings) async {
  if (!windowPositionSupported) {
    await windowManager.setSize(Size(settings.width, settings.height));
    if (settings.maximized) await windowManager.maximize();
    await windowManager.show();
    return;
  }
  final displays = await screenRetriever.getAllDisplays();
  if (displays.isNotEmpty) {
    final requested = Rect.fromLTWH(
      settings.x ?? 0,
      settings.y ?? 0,
      settings.width,
      settings.height,
    );
    final display =
        displays
            .where(
              (d) =>
                  (Offset(
                            d.visiblePosition?.dx ?? 0,
                            d.visiblePosition?.dy ?? 0,
                          ) &
                          (d.visibleSize ?? d.size))
                      .overlaps(requested),
            )
            .firstOrNull ??
        displays.first;
    final area =
        (display.visiblePosition ?? Offset.zero) &
        (display.visibleSize ?? display.size);
    final w = settings.width.clamp(
          area.width < 320 ? area.width : 320.0,
          area.width,
        ),
        h = settings.height.clamp(
          area.height < 240 ? area.height : 240.0,
          area.height,
        );
    final x = (settings.x ?? area.left).clamp(area.left, area.right - w),
        y = (settings.y ?? area.top).clamp(area.top, area.bottom - h);
    await windowManager.setBounds(Rect.fromLTWH(x, y, w, h));
  }
  if (settings.maximized) await windowManager.maximize();
  await windowManager.show();
}

Future<void> flushWindowSettings(
  Future<void> pending,
  Future<void> Function() saveWindow,
  Future<void> Function() flush,
) async {
  try {
    await pending;
    await saveWindow();
  } catch (error) {
    debugPrint('Could not capture window settings: $error');
  }
  try {
    await flush();
  } catch (error) {
    debugPrint('Could not save settings: $error');
  }
}

AppLifecycleListener registerExitHandler(Future<void> Function() prepare) =>
    AppLifecycleListener(
      onExitRequested: () async {
        await prepare();
        return AppExitResponse.exit;
      },
    );

class ViewerApp extends StatefulWidget {
  const ViewerApp({
    super.key,
    this.settings,
    this.windowReady = false,
    this.finder,
  });
  final FinderOpenBridge? finder;
  final SettingsStore? settings;
  final bool windowReady;
  @override
  State<ViewerApp> createState() => _ViewerAppState();
}

class _ViewerAppState extends State<ViewerApp> with WindowListener {
  late final SettingsStore settings =
      widget.settings ??
      SettingsStore(
        File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}musha-viewer-test-settings.json',
        ),
      );
  late final ViewerController controller = ViewerController(ViewerService());
  late final fullScreen = FullScreenController(
    nativeWindow: widget.windowReady,
  );
  AppLifecycleListener? lifecycle;
  bool closing = false;
  Future<void> windowUpdates = Future.value();
  @override
  void initState() {
    super.initState();
    if (widget.windowReady) {
      windowManager.addListener(this);
      lifecycle = registerExitHandler(prepareForQuit);
    } else if (!isDesktop) {
      // Mobile apps receive no exit request and may be ended while in the
      // background, so settings are written whenever the app is hidden.
      lifecycle = AppLifecycleListener(
        onHide: () => unawaited(settings.flush()),
        onPause: () => unawaited(settings.flush()),
      );
    }
  }

  Future<void> saveWindow() async {
    if (fullScreen.active ||
        fullScreen.transitioning ||
        await windowManager.isFullScreen()) {
      return;
    }
    final maximized = await windowManager.isMaximized();
    final bounds = maximized ? null : await windowManager.getBounds();
    if (fullScreen.active ||
        fullScreen.transitioning ||
        await windowManager.isFullScreen()) {
      return;
    }
    settings.value.maximized = maximized;
    if (bounds != null) {
      settings.value.width = bounds.width;
      settings.value.height = bounds.height;
      if (windowPositionSupported) {
        settings.value.x = bounds.left;
        settings.value.y = bounds.top;
      }
    }
    settings.changed();
  }

  void scheduleWindowSave() {
    if (closing || fullScreen.active || fullScreen.transitioning) return;
    windowUpdates = windowUpdates.then((_) async {
      try {
        await saveWindow();
      } catch (error) {
        settings.reportWarning('Window settings unavailable: $error');
      }
    });
  }

  @override
  void onWindowMoved() => scheduleWindowSave();
  @override
  void onWindowResized() => scheduleWindowSave();
  @override
  void onWindowMaximize() => scheduleWindowSave();
  @override
  void onWindowUnmaximize() => scheduleWindowSave();
  @override
  void onWindowClose() {
    if (!closing) {
      closing = true;
      unawaited(_close());
    }
  }

  Future<void> prepareForQuit() async {
    closing = true;
    await flushWindowSettings(windowUpdates, saveWindow, settings.flush);
  }

  Future<void> _close() async {
    try {
      await prepareForQuit();
    } finally {
      await windowManager.destroy();
    }
  }

  @override
  void dispose() {
    if (widget.windowReady) windowManager.removeListener(this);
    lifecycle?.dispose();
    fullScreen.dispose();
    settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) => MaterialApp(
      title: 'Musha Viewer',
      supportedLocales: const [Locale('en'), Locale('ja')],
      localeListResolutionCallback: (locales, _) =>
          locales != null &&
              locales.isNotEmpty &&
              locales.first.languageCode == 'ja'
          ? const Locale('ja')
          : const Locale('en'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff526984)),
        fontFamilyFallback: platformFontFallback,
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff526984),
          brightness: Brightness.dark,
        ),
        fontFamilyFallback: platformFontFallback,
        useMaterial3: true,
      ),
      themeMode: settings.value.theme,
      home: ViewerScreen(
        controller: controller,
        settings: settings,
        fullScreen: fullScreen,
        finder: widget.finder,
      ),
    ),
  );
}

class ViewerScreen extends StatefulWidget {
  const ViewerScreen({
    super.key,
    required this.controller,
    this.settings,
    this.fullScreen,
    this.finder,
    this.directoryPicker,
    this.filePicker,
    this.mobileLayout,
  });
  final ViewerController controller;
  final FullScreenController? fullScreen;
  final FinderOpenBridge? finder;
  final SettingsStore? settings;
  final Future<String?> Function(String? initialDirectory)? directoryPicker;
  final Future<XFile?> Function()? filePicker;
  // Let tests exercise the touch layout without a platform file picker.
  final bool? mobileLayout;
  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

String? dropRejection(List<DropItem> files) =>
    files.length != 1 || files.single is DropItemDirectory
    ? 'Drop one image file; folders and multiple files are not supported.'
    : null;

enum _ViewAction {
  fullScreen,
  filmstrip,
  fit,
  actual,
  allowFolder,
  retryFolder,
  information,
}

class _ViewerScreenState extends State<ViewerScreen>
    with WidgetsBindingObserver {
  bool get mobile => widget.mobileLayout ?? !isDesktop;
  bool? _mobileInfoOpen;
  Drag? _sheetDrag;

  @override
  void didHaveMemoryPressure() => widget.controller.discardPrefetch();

  late final FullScreenController fullScreen =
      widget.fullScreen ?? FullScreenController(nativeWindow: false);
  FinderOpenBridge? get finder => widget.finder;
  final exitFocus = FocusNode();
  final viewerFocus = FocusNode();
  bool showExit = false;
  bool forceStrip = false;
  bool wasFullScreen = false;
  Completer<void>? _pickerClosed;
  bool get full => fullScreen.active;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    wasFullScreen = full;
    fullScreen.addListener(_fullScreenChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || finder == null) return;
      try {
        await finder!.start(_openExternal, _invalidFile);
      } on PlatformException {
        if (mounted) _message('Could not receive Finder requests.');
      } on MissingPluginException {
        if (mounted) _message('Could not receive Finder requests.');
      }
    });
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr(context, text))));
  }

  void _invalidFile() {
    if (mounted) _message('Open one supported image file at a time.');
  }

  void _fullScreenChanged() {
    if (full == wasFullScreen) return;
    wasFullScreen = full;
    setState(() => showExit = false);
    viewerFocus.requestFocus();
  }

  Future<void> _setFullScreen(bool value) async {
    if (fullScreen.transitioning) return;
    if (!await fullScreen.setActive(value) && mounted) {
      _message('Could not change full screen mode.');
    }
  }

  void _toggleExit({bool focus = false}) {
    if (!full) return;
    setState(() => showExit = focus || !showExit);
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && showExit) exitFocus.requestFocus();
      });
    } else if (!showExit) {
      viewerFocus.requestFocus();
    }
  }

  void _beginPicker() {
    _pickerClosed ??= Completer<void>();
    setState(() => activePickers++);
  }

  void _endPicker() {
    if (!mounted) return;
    setState(() => activePickers--);
    if (!picking) {
      _pickerClosed?.complete();
      _pickerClosed = null;
    }
  }

  Future<void> _openExternal(String path) => _openSelected(path, ++selection);

  Future<void> _openSelected(String path, int request) async {
    if (picking) await _pickerClosed!.future;
    if (!mounted || request != selection) return;
    if (!isSupportedImagePath(SourceAccess.forId(path).displayName(path))) {
      _invalidFile();
      return;
    }
    _resetPreview();
    await widget.controller.open(path);
  }

  void _selectTile(String path, int generation) {
    final c = widget.controller;
    if (picking ||
        generation != c.directoryGeneration ||
        !c.directoryEntries.any((entry) => entry.id == path)) {
      return;
    }
    unawaited(_openSelected(path, ++selection));
  }

  final transformation = TransformationController();
  int activePickers = 0;
  bool get picking => activePickers > 0;
  bool dragging = false;
  int selection = 0;
  double swipeDistance = 0;
  double swipeVertical = 0;
  double scrollHorizontal = 0;
  double scrollVertical = 0;
  bool panZoomEligible = false;
  Timer? scrollTimer;
  final Set<int> touchPointers = {};
  bool touchGestureEligible = false;
  Size previewSize = Size.zero;
  Offset doubleTapPosition = Offset.zero;
  bool get zoomed => (transformation.value.entry(0, 0).abs() - 1).abs() > .001;

  Future<String?> _selectDirectory(String? initialDirectory) =>
      widget.directoryPicker?.call(initialDirectory) ??
      FolderAccess.request(
        initialDirectory,
        message: tr(context, _folderAccessMessage),
        prompt: tr(context, 'Allow'),
      );

  static const _folderAccessMessage =
      'Allow access to this folder to show previous and next images.';

  bool get canRequestFolder =>
      !picking &&
      widget.controller.directoryNeedsPermission &&
      (widget.directoryPicker != null || FolderAccess.canRequest) &&
      widget.controller.currentPath != null;

  bool get canRetryFolder =>
      !picking &&
      widget.controller.directoryState == DirectoryStatus.failed &&
      widget.controller.currentPath != null;

  void retryFolder() {
    if (canRetryFolder) unawaited(widget.controller.retryDirectory());
  }

  Future<void> requestFolder() async {
    if (!canRequestFolder) return;
    final controller = widget.controller;
    final path = controller.currentPath!;
    final request = selection;
    final generation = controller.selectionGeneration;
    final parent = SourceAccess.forId(path).parentOf(path);
    if (parent == null) return;
    bool current() =>
        mounted &&
        request == selection &&
        generation == controller.selectionGeneration &&
        controller.currentPath == path;
    _beginPicker();
    String? candidate;
    try {
      candidate = await _selectDirectory(parent);
      if (candidate == null) return;
      final native =
          widget.directoryPicker == null && FolderAccess.usesNativeGrants;
      if (native) {
        final granted = await FolderAccess.confirm(candidate, current);
        candidate = null;
        if (!granted || !current()) return;
      } else if (!current()) {
        return;
      } else if (isDocumentPortalPath(path)) {
        // The portal path does not identify a file in the chosen folder.
        // Let the user choose the image explicitly instead of matching names.
        final files = <String>[];
        await for (final entity in Directory(
          candidate,
        ).list(followLinks: false)) {
          if (entity is File && isSupportedImagePath(entity.path)) {
            files.add(entity.path);
          }
        }
        if (!mounted || !current()) return;
        files.sort(naturalFilenameCompare);
        final chosen = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr(context, 'Choose an image from this folder')),
            content: files.isEmpty
                ? Text(tr(context, 'No supported images in this folder.'))
                : SizedBox(
                    width: 460,
                    height: 360,
                    child: ListView.builder(
                      itemCount: files.length,
                      itemBuilder: (context, i) => ListTile(
                        onTap: () => Navigator.pop(context, files[i]),
                        title: Text(basename(files[i])),
                      ),
                    ),
                  ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
            ],
          ),
        );
        if (chosen != null && current()) {
          unawaited(_openSelected(chosen, ++selection));
        }
        return;
      } else if (!folderCovers(candidate, parent)) {
        return;
      }
      await controller.retryDirectory();
    } catch (error) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(context, 'Could not open folder: $error'))),
        );
      }
    } finally {
      if (candidate != null &&
          widget.directoryPicker == null &&
          FolderAccess.usesNativeGrants) {
        try {
          await FolderAccess.discard(candidate);
        } catch (_) {}
      }
      _endPicker();
    }
  }

  void _resetPreview() {
    showExit = false;
    actualPixels = null;
    scrollTimer?.cancel();
    scrollHorizontal = scrollVertical = 0;
    transformation.value = Matrix4.identity();
  }

  void navigate(bool forward) {
    final c = widget.controller;
    if (picking || !(forward ? c.canNext : c.canPrevious)) return;
    selection++;
    _resetPreview();
    unawaited(
      forward ? widget.controller.next() : widget.controller.previous(),
    );
  }

  Size? actualPixels;
  double _actualScale(Size size, Size pixels) =>
      1 /
      (MediaQuery.devicePixelRatioOf(context) *
          (size.width / pixels.width).clamp(0.0, size.height / pixels.height));

  void _updateViewport(Size size) {
    final previous = previewSize;
    previewSize = size;
    if (previous == size ||
        previous.isEmpty ||
        size.isEmpty ||
        (!zoomed && actualPixels == null)) {
      return;
    }
    final old = transformation.value;
    final scale = old.entry(0, 0);
    final target = actualPixels == null
        ? scale
        : _actualScale(size, actualPixels!);
    double shift(int axis, double before, double after) {
      final center = (before / 2 - old.entry(axis, 3)) / (before * scale);
      return target <= 1
          ? after * (1 - target) / 2
          : (after * (.5 - center * target)).clamp(after * (1 - target), 0.0);
    }

    final next = Matrix4.diagonal3Values(target, target, 1)
      ..setEntry(0, 3, shift(0, previous.width, size.width))
      ..setEntry(1, 3, shift(1, previous.height, size.height));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && transformation.value == old && previewSize == size) {
        transformation.value = next;
      }
    });
  }

  Future<void> actualSize() async {
    final bytes = widget.controller.bytes;
    if (bytes == null || previewSize.isEmpty) return;
    // Only the oriented dimensions are needed. Decoding another full frame
    // here can exhaust mobile memory on large embedded JPEG previews.
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      var width = descriptor.width.toDouble();
      var height = descriptor.height.toDouble();
      descriptor.dispose();
      if (const [5, 6, 7, 8].contains(widget.controller.previewOrientation)) {
        final originalWidth = width;
        width = height;
        height = originalWidth;
      }
      if (!mounted || widget.controller.bytes != bytes || previewSize.isEmpty) {
        return;
      }
      actualPixels = Size(width, height);
      final scale = _actualScale(previewSize, actualPixels!);
      transformation.value = Matrix4.diagonal3Values(scale, scale, 1)
        ..setEntry(0, 3, previewSize.width * (1 - scale) / 2)
        ..setEntry(1, 3, previewSize.height * (1 - scale) / 2);
      setState(() {});
    } finally {
      buffer.dispose();
    }
  }

  late final SettingsStore settings =
      widget.settings ??
      SettingsStore(
        File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}musha-viewer-test-settings.json',
        ),
      );
  Future<void> dropped(List<DropItem> files) async {
    final request = ++selection;
    final rejection = dropRejection(files);
    if (rejection != null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr(context, rejection))));
      }
      return;
    }
    final item = files.single;
    final bookmark = item.extraAppleBookmark;
    var scoped = false;
    try {
      if (Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
        scoped = await DesktopDrop.instance
            .startAccessingSecurityScopedResource(bookmark: bookmark);
        if (!scoped) {
          throw StateError(
            'Permission to read the dropped file was not granted',
          );
        }
      }
      if (!mounted || request != selection) return;
      await _openSelected(item.path, request);
    } catch (error) {
      if (mounted && request == selection) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr(context, 'Could not open dropped file: $error')),
          ),
        );
      }
    } finally {
      if (scoped) {
        await DesktopDrop.instance.stopAccessingSecurityScopedResource(
          bookmark: bookmark!,
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    finder?.dispose();
    _pickerClosed?.complete();
    fullScreen.removeListener(_fullScreenChanged);
    if (widget.fullScreen == null) fullScreen.dispose();
    _sheetDrag?.cancel();
    exitFocus.dispose();
    viewerFocus.dispose();
    if (widget.settings == null) settings.dispose();
    scrollTimer?.cancel();
    transformation.dispose();
    widget.controller.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final request = ++selection;
    _beginPicker();
    try {
      final images = XTypeGroup(
        label: tr(context, 'Images'),
        extensions: supportedImageExtensions.toList(),
      );
      final file =
          await (widget.filePicker?.call() ??
              (DocumentPicker.isNative
                  ? DocumentPicker.openFile(supportedImageExtensions)
                        .then((path) async {
                          if (path == null) return null;
                          if (contentAccess.handles(path)) {
                            await contentAccess.prepare(path);
                          }
                          return XFile(path);
                        })
                  : openFile(acceptedTypeGroups: [images])));
      if (file != null && mounted && request == selection) {
        unawaited(_openSelected(file.path, request));
      }
    } catch (error) {
      if (mounted && request == selection) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr(context, 'Could not open file picker: $error')),
          ),
        );
      }
    } finally {
      _endPicker();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, settings]),
    builder: (context, _) {
      final c = widget.controller;
      final size = MediaQuery.sizeOf(context);
      final padding = MediaQuery.paddingOf(context);
      final sheet =
          mobile &&
          MobileViewer.usesSheet(
            Size(
              size.width - padding.horizontal,
              size.height - padding.vertical,
            ),
          );
      if (mobile) _mobileInfoOpen ??= !sheet && settings.value.inspectorVisible;
      final showingSheet = !full && sheet && _mobileInfoOpen == true;
      return PopScope(
        canPop: !full && !showingSheet,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (full) {
            unawaited(_setFullScreen(false));
          } else if (showingSheet) {
            _setMobileInfo(false, sheet: true);
          }
        },
        child: Focus(
          focusNode: viewerFocus,
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (ModalRoute.of(context)?.isCurrent == false || picking) {
              return KeyEventResult.ignored;
            }
            final key = event.logicalKey;
            if (showingSheet) {
              if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
                _setMobileInfo(false, sheet: true);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            }
            if (event is KeyDownEvent) {
              if (full && key == LogicalKeyboardKey.escape) {
                unawaited(_setFullScreen(false));
                return KeyEventResult.handled;
              }
              if (full && !showExit && key == LogicalKeyboardKey.tab) {
                _toggleExit(focus: true);
                return KeyEventResult.handled;
              }
              if ((Platform.isLinux || Platform.isWindows) &&
                  key == LogicalKeyboardKey.f11) {
                unawaited(_setFullScreen(!full));
                return KeyEventResult.handled;
              }
            }
            final focus = FocusManager.instance.primaryFocus?.context;
            if (focus != null &&
                focus.findAncestorWidgetOfExactType<EditableText>() != null) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              navigate(false);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              navigate(true);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            backgroundColor: full ? Colors.black : null,
            appBar: full || mobile
                ? null
                : AppBar(
                    bottom: _directoryNotice(c),
                    title: Text(
                      c.name == null
                          ? 'Musha Viewer'
                          : '${c.name}${c.imageCount > 0 && c.currentIndex >= 0 ? '  ${c.currentIndex + 1} / ${c.imageCount}' : ''}',
                      overflow: TextOverflow.ellipsis,
                    ),
                    actions: [
                      IconButton(
                        tooltip: tr(context, 'Previous image'),
                        onPressed: c.canPrevious ? () => navigate(false) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      IconButton(
                        tooltip: tr(context, 'Next image'),
                        onPressed: c.canNext ? () => navigate(true) : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                      if (compact)
                        IconButton(
                          tooltip: tr(context, 'Open image'),
                          onPressed: picking ? null : pick,
                          icon: const Icon(Icons.folder_open),
                        )
                      else
                        TextButton.icon(
                          onPressed: picking ? null : pick,
                          icon: const Icon(Icons.folder_open),
                          label: Text(tr(context, 'Open image')),
                        ),
                      IconButton(
                        tooltip: tr(context, 'Toggle inspector'),
                        onPressed: () {
                          if (inspectorAsSheet) {
                            unawaited(_showInspectorSheet(c));
                            return;
                          }
                          settings.value.inspectorVisible =
                              !settings.value.inspectorVisible;
                          settings.changed();
                        },
                        icon: Icon(
                          inspectorAsSheet
                              ? Icons.info_outline
                              : Icons.view_sidebar,
                        ),
                      ),
                      _viewMenu(c),
                      SizedBox(width: compact ? 4 : 12),
                    ],
                  ),
            // Keep content clear of the home indicator and rounded corners.
            body: SafeArea(
              top: full || mobile,
              child: DropTarget(
                onDragEntered: (_) => setState(() => dragging = true),
                onDragExited: (_) => setState(() => dragging = false),
                onDragDone: (details) {
                  setState(() => dragging = false);
                  unawaited(dropped(details.files));
                },
                child: Stack(
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (full) return _fullPreview(c);
                        if (mobile) {
                          return _mobileViewer(
                            c,
                            sheet,
                            showingSheet,
                            constraints.maxHeight < 480,
                          );
                        }
                        final preview = Column(
                          children: [
                            Expanded(child: _preview(c)),
                            if (stripVisible && c.directoryEntries.length > 1)
                              Filmstrip(viewer: c, onSelect: _selectTile),
                          ],
                        );
                        final inspector = _inspector(c);
                        if (!settings.value.inspectorVisible ||
                            inspectorAsSheet) {
                          return preview;
                        }
                        return constraints.maxWidth < 650
                            ? Column(
                                children: [
                                  Expanded(child: preview),
                                  SizedBox(
                                    height: constraints.maxHeight * .42,
                                    child: inspector,
                                  ),
                                ],
                              )
                            : Row(
                                children: [
                                  Expanded(child: preview),
                                  MouseRegion(
                                    cursor: SystemMouseCursors.resizeColumn,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onHorizontalDragUpdate: (details) {
                                        setState(() {
                                          settings.value.inspectorWidth =
                                              (settings.value.inspectorWidth -
                                                      details.delta.dx)
                                                  .clamp(
                                                    240,
                                                    (constraints.maxWidth - 200)
                                                        .clamp(240, 1000),
                                                  );
                                          settings.changed();
                                        });
                                      },
                                      child: const SizedBox(width: 8),
                                    ),
                                  ),
                                  SizedBox(
                                    width: settings.value.inspectorWidth.clamp(
                                      240,
                                      constraints.maxWidth - 200,
                                    ),
                                    child: inspector,
                                  ),
                                ],
                              );
                      },
                    ),
                    if (dragging)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Color(0x88526984),
                            child: Center(
                              child: Text(
                                tr(context, 'Drop one image'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 28,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  PreferredSizeWidget? _directoryNotice(ViewerController c) {
    final status = c.directoryStatus;
    if (status == null && !canRequestFolder) return null;
    return PreferredSize(
      preferredSize: const Size.fromHeight(48),
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (status != null)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    tr(context, status),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (canRetryFolder)
              IconButton(
                tooltip: tr(context, 'Retry listing images'),
                onPressed: retryFolder,
                icon: const Icon(Icons.refresh),
              ),
            if (canRequestFolder)
              Flexible(
                child: TextButton(
                  onPressed: requestFolder,
                  child: Text(
                    tr(context, 'Allow folder access'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _viewMenu(ViewerController c, {bool short = false}) =>
      PopupMenuButton<Object>(
        tooltip: tr(context, mobile ? 'More' : 'View'),
        onSelected: (action) {
          switch (action) {
            case _ViewAction.fullScreen:
              unawaited(_setFullScreen(true));
            case _ViewAction.information:
              unawaited(showAppInformation(context));
            case _ViewAction.fit:
              setState(_resetPreview);
            case _ViewAction.actual:
              unawaited(actualSize());
            case _ViewAction.retryFolder:
              retryFolder();
            case _ViewAction.allowFolder:
              unawaited(requestFolder());
            case _ViewAction.filmstrip:
              forceStrip = !stripVisible;
              settings.value.filmstripVisible = forceStrip;
              settings.changed();
            case ThemeMode mode:
              settings.value.theme = mode;
              settings.changed();
          }
        },
        itemBuilder: (_) => [
          if (!mobile)
            PopupMenuItem(
              value: _ViewAction.fullScreen,
              child: Text(tr(context, 'Full screen')),
            ),
          if (short && canRetryFolder)
            PopupMenuItem(
              value: _ViewAction.retryFolder,
              child: Text(tr(context, 'Retry listing images')),
            ),
          if (short && canRequestFolder)
            PopupMenuItem(
              value: _ViewAction.allowFolder,
              child: Text(tr(context, 'Allow folder access')),
            ),
          if (mobile && c.bytes != null) ...[
            PopupMenuItem(
              value: _ViewAction.fit,
              child: Text(tr(context, 'Fit')),
            ),
            const PopupMenuItem(value: _ViewAction.actual, child: Text('100%')),
          ],
          CheckedPopupMenuItem(
            value: _ViewAction.filmstrip,
            checked: stripVisible,
            child: Text(tr(context, 'Filmstrip')),
          ),
          const PopupMenuDivider(),
          for (final mode in ThemeMode.values)
            CheckedPopupMenuItem(
              checked: settings.value.theme == mode,
              value: mode,
              child: Text(tr(context, mode.name)),
            ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _ViewAction.information,
            child: Text(tr(context, 'Privacy and attribution')),
          ),
        ],
      );

  void _setMobileInfo(bool open, {required bool sheet}) {
    setState(() => _mobileInfoOpen = open);
    if (!sheet) {
      settings.value.inspectorVisible = open;
      settings.changed();
    }
    if (!open) viewerFocus.requestFocus();
  }

  Widget _mobileViewer(
    ViewerController c,
    bool sheet,
    bool showingSheet,
    bool short,
  ) {
    final open = _mobileInfoOpen == true;
    void close() => _setMobileInfo(false, sheet: true);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: showingSheet,
          child: MobileViewer(
            preview: _preview(c),
            filmstrip: stripVisible && c.directoryEntries.length > 1
                ? Filmstrip(viewer: c, onSelect: _selectTile)
                : null,
            inspector: !sheet && open ? _inspector(c) : null,
            name: c.name ?? 'Musha Viewer',
            position: c.imageCount > 0 && c.currentIndex >= 0
                ? '${c.currentIndex + 1} / ${c.imageCount}'
                : null,
            menu: _viewMenu(c, short: short),
            onOpen: picking ? null : pick,
            onPrevious: c.canPrevious && !picking
                ? () => navigate(false)
                : null,
            onNext: c.canNext && !picking ? () => navigate(true) : null,
            onInfo: () => _setMobileInfo(!open, sheet: sheet),
            onFullScreen: () => _setFullScreen(true),
            onGrant: canRequestFolder ? requestFolder : null,
            onRetry: canRetryFolder ? retryFolder : null,
            directoryStatus: c.directoryStatus,
            inspectorWidth: settings.value.inspectorWidth,
            onInspectorWidthChanged: (width) {
              settings.value.inspectorWidth = width;
              settings.changed();
            },
          ),
        ),
        if (showingSheet) ...[
          ModalBarrier(
            color: Colors.black45,
            onDismiss: close,
            semanticsLabel: MaterialLocalizations.of(context)
                .modalBarrierDismissLabel,
          ),
          NotificationListener<DraggableScrollableNotification>(
            onNotification: (event) {
              if (event.extent <= event.minExtent &&
                  event.shouldCloseOnMinExtent) {
                close();
              }
              return false;
            },
            child: DraggableScrollableSheet(
              initialChildSize: .55,
              minChildSize: .25,
              maxChildSize: .95,
              builder: (context, scroll) => Material(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 48),
                        Expanded(
                          child: GestureDetector(
                            key: const Key('infoSheetHandle'),
                            behavior: HitTestBehavior.opaque,
                            // Use the list's own drag so a downward gesture
                            // reaches the top of the content before closing.
                            onVerticalDragStart: (details) {
                              if (scroll.hasClients) {
                                _sheetDrag = scroll.position.drag(
                                  details,
                                  () => _sheetDrag = null,
                                );
                              }
                            },
                            onVerticalDragUpdate: (details) =>
                                _sheetDrag?.update(details),
                            onVerticalDragEnd: (details) =>
                                _sheetDrag?.end(details),
                            onVerticalDragCancel: () => _sheetDrag?.cancel(),
                            child: SizedBox(
                              height: 48,
                              child: Center(
                                child: Container(
                                  width: 40,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outline,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        CloseButton(onPressed: close),
                      ],
                    ),
                    Expanded(child: _inspector(c, scroll: scroll)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  bool get shortSplit {
    final size = MediaQuery.sizeOf(context);
    return !mobile &&
        size.width < 650 &&
        settings.value.inspectorVisible &&
        (size.height -
                    kToolbarHeight -
                    MediaQuery.paddingOf(context).vertical -
                    (widget.controller.directoryStatus == null &&
                            !canRequestFolder
                        ? 0
                        : 48)) *
                .58 <
            248;
  }

  bool get stripVisible =>
      settings.value.filmstripVisible && (!shortSplit || forceStrip);

  Widget _fullPreview(ViewerController c) {
    final preview = Semantics(
      onDismiss: () => _setFullScreen(false),
      child: _preview(c),
    );
    return Column(
      children: [
        if (showExit || (c.bytes == null && !c.loading))
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton.tonalIcon(
                focusNode: exitFocus,
                onPressed: () => _setFullScreen(false),
                icon: const Icon(Icons.fullscreen_exit),
                label: Text(tr(context, 'Exit full screen')),
              ),
            ),
          ),
        Expanded(child: preview),
      ],
    );
  }

  bool get inspectorAsSheet =>
      (shortSplit &&
      forceStrip &&
      widget.controller.directoryEntries.length > 1);

  /// Compact toolbar for narrow screens.
  bool get compact => MediaQuery.sizeOf(context).width < 600;

  Future<void> _showInspectorSheet(ViewerController c) => showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .55,
      minChildSize: .25,
      maxChildSize: .95,
      builder: (_, scroll) => ListenableBuilder(
        listenable: c,
        builder: (_, _) => _inspector(c, scroll: scroll),
      ),
    ),
  );

  /// Double tap or double click zooms in around the point, or back to fit.
  void _toggleZoom(Offset focus) {
    actualPixels = null;
    if (zoomed) {
      setState(() => transformation.value = Matrix4.identity());
      return;
    }
    const scale = 2.5;
    setState(
      () => transformation.value = Matrix4.translationValues(
        -focus.dx * (scale - 1),
        -focus.dy * (scale - 1),
        0,
      ).multiplied(Matrix4.diagonal3Values(scale, scale, 1)),
    );
  }

  Widget _preview(ViewerController c) => ColoredBox(
    color: full ? Colors.black : const Color(0xff20252b),
    child: Stack(
      children: [
        Positioned.fill(
          child: c.loading
              ? const Center(child: CircularProgressIndicator())
              : c.bytes != null
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    _updateViewport(constraints.biggest);
                    return Listener(
                      onPointerDown: (event) {
                        if (event.kind != PointerDeviceKind.touch) return;
                        touchPointers.add(event.pointer);
                        if (touchPointers.length == 1) {
                          swipeDistance = 0;
                          swipeVertical = 0;
                          touchGestureEligible = !zoomed;
                        } else {
                          touchGestureEligible = false;
                        }
                      },
                      onPointerMove: (event) {
                        if (touchGestureEligible &&
                            touchPointers.contains(event.pointer)) {
                          swipeDistance += event.delta.dx;
                          swipeVertical += event.delta.dy;
                        }
                      },
                      onPointerUp: (event) {
                        if (touchPointers.contains(event.pointer) &&
                            touchGestureEligible &&
                            !zoomed &&
                            full &&
                            swipeVertical > 55 &&
                            swipeVertical > swipeDistance.abs()) {
                          unawaited(_setFullScreen(false));
                        } else if (touchGestureEligible &&
                            !zoomed &&
                            swipeDistance.abs() > 80 &&
                            swipeDistance.abs() > swipeVertical.abs()) {
                          navigate(swipeDistance < 0);
                        }
                        touchPointers.remove(event.pointer);
                        touchGestureEligible = false;
                      },
                      onPointerCancel: (event) {
                        touchPointers.remove(event.pointer);
                        touchGestureEligible = false;
                      },
                      onPointerPanZoomStart: (_) {
                        swipeDistance = swipeVertical = 0;
                        panZoomEligible = !zoomed;
                      },
                      onPointerPanZoomUpdate: (event) {
                        if (zoomed || (event.scale - 1).abs() >= .01) {
                          panZoomEligible = false;
                          swipeDistance = swipeVertical = 0;
                        } else if (panZoomEligible) {
                          swipeDistance += event.panDelta.dx;
                          swipeVertical += event.panDelta.dy;
                        }
                      },
                      onPointerPanZoomEnd: (_) {
                        if (panZoomEligible &&
                            !zoomed &&
                            full &&
                            swipeVertical > 55 &&
                            swipeVertical > swipeDistance.abs()) {
                          unawaited(_setFullScreen(false));
                        } else if (panZoomEligible &&
                            !zoomed &&
                            swipeDistance.abs() > 60 &&
                            swipeDistance.abs() > swipeVertical.abs()) {
                          navigate(swipeDistance < 0);
                        }
                        swipeDistance = swipeVertical = 0;
                        panZoomEligible = false;
                      },
                      onPointerSignal: (event) {
                        if (event is! PointerScrollEvent || zoomed) return;
                        scrollHorizontal += event.scrollDelta.dx;
                        scrollVertical += event.scrollDelta.dy;
                        scrollTimer?.cancel();
                        scrollTimer = Timer(
                          const Duration(milliseconds: 180),
                          () {
                            final horizontal = scrollHorizontal;
                            final vertical = scrollVertical;
                            scrollHorizontal = scrollVertical = 0;
                            if (mounted &&
                                !zoomed &&
                                horizontal.abs() > 30 &&
                                horizontal.abs() > vertical.abs()) {
                              navigate(horizontal > 0);
                            }
                          },
                        );
                      },
                      child: GestureDetector(
                        onTap: full ? _toggleExit : null,
                        onDoubleTapDown: (details) =>
                            doubleTapPosition = details.localPosition,
                        onDoubleTap: () => _toggleZoom(doubleTapPosition),
                        child: InteractiveViewer(
                          transformationController: transformation,
                          panEnabled: zoomed,
                          minScale: 0.01,
                          maxScale: 100,
                          onInteractionUpdate: (details) {
                            if (details.scale != 1) actualPixels = null;
                          },
                          onInteractionEnd: (_) => setState(() {}),
                          child: SizedBox.expand(
                            child: _orientedPreview(
                              c,
                              Image.memory(
                                c.bytes!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, error, _) => Text(
                                  tr(context, 'Image display failed: $error'),
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tr(context, c.previewError ?? 'Open an image to begin'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
        ),
        if (!full && !mobile && c.bytes != null)
          Positioned(
            right: 12,
            bottom: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => setState(() {
                    actualPixels = null;
                    transformation.value = Matrix4.identity();
                  }),
                  icon: const Icon(Icons.fit_screen),
                  label: Text(tr(context, 'Fit')),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: actualSize,
                  child: const Text('100%'),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _orientedPreview(ViewerController c, Widget image) {
    final orientation = c.previewOrientation ?? 1;
    final turns = switch (orientation) {
      3 || 4 => 2,
      6 || 7 => 1,
      5 || 8 => 3,
      _ => 0,
    };
    final mirrored =
        orientation == 2 ||
        orientation == 4 ||
        orientation == 5 ||
        orientation == 7;
    return RotatedBox(
      quarterTurns: turns,
      child: mirrored ? Transform.flip(flipX: true, child: image) : image,
    );
  }

  Widget _inspector(ViewerController c, {ScrollController? scroll}) {
    final entries = [...c.fileEntries, ...c.imageEntries, ...c.exifEntries];
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Builder(
        builder: (context) {
          final header = <Widget>[
            Material(
              color: Colors.transparent,
              child: ShootingInformation(entries: c.exifEntries),
            ),
            if (c.c2paVisibility) ...[
              Text(
                tr(context, 'Content Credentials (C2PA)'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(tr(context, c.c2paStatus)),
              if (c.c2paResult case final result?) ...[
                TrustResults(result: result),
              ],
            ],
            if (c.canVerifyOnline ||
                c.onlineVerifying ||
                c.onlineStatus != null ||
                c.onlineResult != null) ...[
              const SizedBox(height: 12),
              Text(
                tr(context, 'Online verification'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: c.canVerifyOnline && !c.onlineVerifying
                      ? () => unawaited(c.verifyOnline())
                      : null,
                  child: Text(
                    tr(
                      context,
                      c.onlineVerifying ? 'Verifying online…' : 'Verify online',
                    ),
                  ),
                ),
              ),
              if (c.onlineStatus != null) Text(tr(context, c.onlineStatus!)),
              if (c.onlineResult case final online?) ...[
                TrustResults(result: online, online: true),
              ],
            ],
            if (settings.warning != null) Text(tr(context, settings.warning!)),
            const Divider(height: 32),
            Text(
              tr(context, 'Metadata'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (c.name == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(tr(context, 'No image selected.')),
              ),
            if (c.fileError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tr(context, c.fileError!)),
              ),
            if (c.exifStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tr(context, c.exifStatus!)),
              ),
          ];
          return ListView.builder(
            controller: scroll,
            padding: const EdgeInsets.all(16),
            itemCount: header.length + entries.length,
            itemBuilder: (context, index) {
              if (index < header.length) return header[index];
              final entry = entries[index - header.length];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        '${tr(context, entry.group)} · ${entry.group == 'EXIF' ? entry.key : tr(context, entry.key)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SelectableText(
                        entry.group == 'Image' ||
                                (entry.group == 'File' && entry.key == 'Size')
                            ? tr(context, entry.value)
                            : entry.value,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
