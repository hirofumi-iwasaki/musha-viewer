import 'dart:io';

import 'package:flutter/material.dart';

import 'localization.dart';

/// Responsive controls surrounding the viewer. The caller owns viewer state.
class MobileViewer extends StatelessWidget {
  const MobileViewer({
    super.key,
    required this.preview,
    this.filmstrip,
    this.inspector,
    required this.name,
    required this.position,
    required this.menu,
    required this.onOpen,
    required this.onPrevious,
    required this.onNext,
    required this.onInfo,
    required this.onFullScreen,
    required this.onGrant,
    this.onRetry,
    required this.directoryStatus,
    required this.inspectorWidth,
    required this.onInspectorWidthChanged,
  });

  static bool usesSheet(Size size) => size.width < 650 || size.height < 480;

  final Widget preview;
  final Widget? filmstrip;
  final Widget? inspector;
  final String name;
  final String? position;
  final Widget menu;
  final VoidCallback? onOpen;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onInfo;
  final VoidCallback onFullScreen;
  final VoidCallback? onGrant;
  final VoidCallback? onRetry;
  final String? directoryStatus;
  final double inspectorWidth;
  final ValueChanged<double> onInspectorWidthChanged;

  Widget _control(
    BuildContext context,
    String tooltip,
    String label,
    IconData icon,
    VoidCallback? action,
    bool wide,
  ) {
    if (wide && MediaQuery.textScalerOf(context).scale(1) <= 1.2) {
      return Tooltip(
        message: tr(context, tooltip),
        child: TextButton.icon(
          onPressed: action,
          icon: Icon(icon),
          label: Text(tr(context, label)),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        ),
      );
    }
    return IconButton(
      tooltip: tr(context, tooltip),
      onPressed: action,
      icon: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final small = usesSheet(constraints.biggest);
        final showStatus =
            (directoryStatus != null || onGrant != null) &&
            constraints.maxHeight >= 480;
        // Match Filmstrip’s touch and desktop heights when calculating space.
        final stripHeight = Platform.isAndroid || Platform.isIOS ? 76 : 88;
        final showFilmstrip =
            filmstrip != null &&
            constraints.maxHeight -
                    56 -
                    56 -
                    (showStatus ? 48 : 0) -
                    stripHeight >=
                180;
        final imageArea = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: preview),
            if (showFilmstrip) filmstrip!,
          ],
        );
        final body = !small && inspector != null
            ? Row(
                children: [
                  Expanded(child: imageArea),
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) =>
                          onInspectorWidthChanged(
                            (inspectorWidth - details.delta.dx).clamp(
                              280.0,
                              (constraints.maxWidth - 370).clamp(280.0, 360.0),
                            ),
                          ),
                      child: const SizedBox(width: 10),
                    ),
                  ),
                  SizedBox(
                    width: inspectorWidth.clamp(
                      280.0,
                      (constraints.maxWidth - 370).clamp(280.0, 360.0),
                    ),
                    child: inspector,
                  ),
                ],
              )
            : imageArea;
        return Column(
          children: [
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  IconButton(
                    tooltip: tr(context, 'Open image'),
                    onPressed: onOpen,
                    icon: const Icon(Icons.folder_open),
                  ),
                  Expanded(
                    child: Semantics(
                      label: [name, ?position].join(', '),
                      child: ExcludeSemantics(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (position != null) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  position!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 48, height: 48, child: menu),
                ],
              ),
            ),
            Expanded(child: body),
            if (showStatus)
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        directoryStatus == null
                            ? ''
                            : tr(context, directoryStatus!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (onRetry != null)
                      IconButton(
                        tooltip: tr(context, 'Retry listing images'),
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh),
                      ),
                    if (onGrant != null)
                      if (constraints.maxWidth >= 360 &&
                          MediaQuery.textScalerOf(context).scale(1) <= 1.2)
                        TextButton(
                          onPressed: onGrant,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          child: Text(tr(context, 'Allow folder access')),
                        )
                      else
                        IconButton(
                          tooltip: tr(context, 'Allow folder access'),
                          onPressed: onGrant,
                          icon: const Icon(Icons.folder_open),
                        ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            SizedBox(
              height: 56,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _control(
                    context,
                    'Previous image',
                    'Previous',
                    Icons.chevron_left,
                    onPrevious,
                    !small,
                  ),
                  _control(
                    context,
                    'Next image',
                    'Next',
                    Icons.chevron_right,
                    onNext,
                    !small,
                  ),
                  _control(
                    context,
                    'Toggle inspector',
                    'Info',
                    Icons.info_outline,
                    onInfo,
                    !small,
                  ),
                  _control(
                    context,
                    'Full screen',
                    'Full screen',
                    Icons.fullscreen,
                    onFullScreen,
                    !small,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
