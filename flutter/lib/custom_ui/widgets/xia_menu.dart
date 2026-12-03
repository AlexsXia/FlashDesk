import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;

import '../design/xia_tokens.dart';

/// Palette for a [XiaMenu]. The light style follows the app theme; [session]
/// matches the dark chrome shown above a remote desktop.
class XiaMenuStyle {
  const XiaMenuStyle({
    required this.background,
    required this.text,
    required this.muted,
    required this.hover,
    required this.divider,
    required this.border,
    required this.selected,
    required this.danger,
    this.dark = false,
  });

  final Color background;
  final Color text;
  final Color muted;
  final Color hover;
  final Color divider;
  final Color border;
  final Color selected;
  final Color danger;
  final bool dark;

  static XiaMenuStyle get light => XiaMenuStyle(
        background: XiaColors.surface,
        text: XiaColors.textPrimary,
        muted: XiaColors.textSecondary,
        hover: XiaColors.hoverTint,
        divider: XiaColors.divider,
        border: XiaColors.border,
        selected: XiaColors.primary,
        danger: XiaColors.danger,
        dark: XiaColors.isDark,
      );

  static const session = XiaMenuStyle(
    background: XiaColors.sessionMenu,
    text: XiaColors.sessionText,
    muted: XiaColors.sessionMuted,
    hover: XiaColors.sessionHoverTint,
    divider: XiaColors.sessionDivider,
    border: XiaColors.sessionLine,
    selected: XiaColors.success,
    danger: XiaColors.dangerOnDark,
    dark: true,
  );
}

abstract class XiaMenuEntry<T> {
  const XiaMenuEntry();
}

class XiaMenuItem<T> extends XiaMenuEntry<T> {
  const XiaMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.selected = false,
    this.danger = false,
    this.enabled = true,
    this.trailing,
    this.height = 42,
    this.checkLeading = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool selected;
  final bool danger;
  final bool enabled;
  final Widget? trailing;
  final double height;

  /// Places the selection check in a leading gutter, macOS menu style.
  final bool checkLeading;
}

class XiaMenuCaption<T> extends XiaMenuEntry<T> {
  const XiaMenuCaption({required this.label, this.icon});

  final String label;
  final IconData? icon;
}

class XiaMenuDivider<T> extends XiaMenuEntry<T> {
  const XiaMenuDivider();
}

/// Shows a Xia-styled menu below [anchorRect] and resolves to the tapped value.
Future<T?> showXiaMenu<T>(
  BuildContext context, {
  required Rect anchorRect,
  required List<XiaMenuEntry<T>> entries,
  double width = 216,
  double? maxHeight,
  XiaMenuStyle? style,
  Offset offset = Offset.zero,
}) {
  return Navigator.of(context).push(_XiaMenuRoute<T>(
    anchorRect: anchorRect.shift(offset),
    entries: entries,
    width: width,
    maxHeight: maxHeight,
    style: style,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ));
}

/// Drop-in replacement for [PopupMenuButton] that opens a [showXiaMenu].
class XiaMenuButton<T> extends StatelessWidget {
  const XiaMenuButton({
    super.key,
    required this.entriesBuilder,
    required this.onSelected,
    this.child,
    this.icon,
    this.tooltip = '',
    this.width = 216,
    this.maxHeight,
    this.style,
    this.offset = Offset.zero,
    this.iconSize = 18,
    this.iconButtonSize = 32,
  }) : assert(child != null || icon != null, 'Provide a child or an icon');

  final List<XiaMenuEntry<T>> Function(BuildContext context) entriesBuilder;
  final ValueChanged<T> onSelected;
  final Widget? child;
  final IconData? icon;
  final String tooltip;
  final double width;
  final double? maxHeight;
  final XiaMenuStyle? style;
  final Offset offset;
  final double iconSize;
  final double iconButtonSize;

  @override
  Widget build(BuildContext context) {
    Widget target = child ??
        _XiaIconTarget(
          icon: icon!,
          iconSize: iconSize,
          size: iconButtonSize,
        );
    if (tooltip.isNotEmpty) {
      target = Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 600),
        child: target,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) {
          return;
        }
        final value = await showXiaMenu<T>(
          context,
          anchorRect: box.localToGlobal(Offset.zero) & box.size,
          entries: entriesBuilder(context),
          width: width,
          maxHeight: maxHeight,
          style: style,
          offset: offset,
        );
        if (value != null) {
          onSelected(value);
        }
      },
      child: target,
    );
  }
}

class _XiaIconTarget extends StatefulWidget {
  const _XiaIconTarget({
    required this.icon,
    required this.iconSize,
    required this.size,
  });

  final IconData icon;
  final double iconSize;
  final double size;

  @override
  State<_XiaIconTarget> createState() => _XiaIconTargetState();
}

class _XiaIconTargetState extends State<_XiaIconTarget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: _hovered
              ? XiaColors.hoverTint
              : XiaColors.hoverTint.withOpacity(0),
          borderRadius: BorderRadius.circular(XiaRadius.pill),
        ),
        child: Center(
          child: Icon(
            widget.icon,
            size: widget.iconSize,
            color: _hovered ? XiaColors.primary : XiaColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _XiaMenuRoute<T> extends PopupRoute<T> {
  _XiaMenuRoute({
    required this.anchorRect,
    required this.entries,
    required this.width,
    required this.maxHeight,
    required this.style,
    required this.barrierLabel,
  });

  final Rect anchorRect;
  final List<XiaMenuEntry<T>> entries;
  final double width;
  final double? maxHeight;
  final XiaMenuStyle? style;

  @override
  final String? barrierLabel;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 130);

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return CustomSingleChildLayout(
      delegate: _XiaMenuLayout(anchorRect: anchorRect),
      child: _XiaMenuPanel<T>(
        entries: entries,
        width: width,
        maxHeight: maxHeight,
        style: style,
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    final screenWidth = MediaQuery.of(context).size.width;
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
        alignment: anchorRect.center.dx > screenWidth / 2
            ? Alignment.topRight
            : Alignment.topLeft,
        child: child,
      ),
    );
  }
}

class _XiaMenuLayout extends SingleChildLayoutDelegate {
  _XiaMenuLayout({required this.anchorRect});

  final Rect anchorRect;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    const gap = 6.0;
    var left = anchorRect.left;
    if (left + childSize.width > size.width - margin) {
      left = size.width - childSize.width - margin;
    }
    if (left < margin) {
      left = margin;
    }
    var top = anchorRect.bottom + gap;
    if (top + childSize.height > size.height - margin) {
      final above = anchorRect.top - gap - childSize.height;
      top = above >= margin
          ? above
          : math.max(margin, size.height - childSize.height - margin);
    }
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _XiaMenuLayout oldDelegate) =>
      oldDelegate.anchorRect != anchorRect;
}

class _XiaMenuPanel<T> extends StatelessWidget {
  const _XiaMenuPanel({
    required this.entries,
    required this.width,
    required this.maxHeight,
    required this.style,
  });

  final List<XiaMenuEntry<T>> entries;
  final double width;
  final double? maxHeight;
  final XiaMenuStyle? style;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    final resolved = style ?? XiaMenuStyle.light;
    final limit =
        math.max(80.0, maxHeight ?? MediaQuery.of(context).size.height - 16);
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: limit),
          child: Container(
            width: width,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: resolved.background,
              borderRadius: BorderRadius.circular(XiaRadius.md),
              border: Border.all(color: resolved.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(resolved.dark ? 0.45 : 0.16),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in entries)
                    _buildEntry(context, entry, resolved),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEntry(
    BuildContext context,
    XiaMenuEntry<T> entry,
    XiaMenuStyle style,
  ) {
    if (entry is XiaMenuDivider<T>) {
      return Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        color: style.divider,
      );
    }
    if (entry is XiaMenuCaption<T>) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            if (entry.icon != null) ...[
              Icon(entry.icon, size: 16, color: style.muted),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                entry.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: style.muted, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }
    return _XiaMenuRow<T>(item: entry as XiaMenuItem<T>, style: style);
  }
}

class _XiaMenuRow<T> extends StatefulWidget {
  const _XiaMenuRow({required this.item, required this.style});

  final XiaMenuItem<T> item;
  final XiaMenuStyle style;

  @override
  State<_XiaMenuRow<T>> createState() => _XiaMenuRowState<T>();
}

class _XiaMenuRowState<T> extends State<_XiaMenuRow<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final style = widget.style;
    final labelColor =
        item.danger ? style.danger : style.text;
    final iconColor = item.danger ? style.danger : style.muted;
    return Semantics(
      button: true,
      enabled: item.enabled,
      child: MouseRegion(
        cursor:
            item.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: item.enabled
              ? () => Navigator.of(context).pop(item.value)
              : null,
          child: Container(
            height: item.height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: _hovered && item.enabled
                  ? style.hover
                  : style.hover.withOpacity(0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                if (item.checkLeading) ...[
                  SizedBox(
                    width: 18,
                    child: item.selected
                        ? Icon(Icons.check, size: 15, color: style.selected)
                        : null,
                  ),
                  const SizedBox(width: 8),
                ],
                if (item.icon != null) ...[
                  Icon(item.icon, size: 18, color: iconColor),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: item.enabled ? labelColor : style.muted,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (item.selected && !item.checkLeading) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check, size: 15, color: style.selected),
                ],
                if (item.trailing != null) ...[
                  const SizedBox(width: 8),
                  item.trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
