import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show translate;

import '../design/xia_tokens.dart';

/// White rounded surface used across the Xia pages.
class XiaCard extends StatelessWidget {
  const XiaCard({
    super.key,
    required this.child,
    this.padding,
    this.color,
    this.radius = XiaRadius.lg,
    this.bordered = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final double radius;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color ?? XiaColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: bordered ? Border.all(color: XiaColors.divider) : null,
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A18212B),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: padding,
      child: child,
    );
  }
}

class XiaSectionTitle extends StatelessWidget {
  const XiaSectionTitle(
    this.title, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.only(left: 2, bottom: 10),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: XiaColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Pill button matching the tokens' primary/ghost styles.
class XiaPillButton extends StatelessWidget {
  const XiaPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = true,
    this.danger = false,
    this.height = 38,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;
  final bool danger;
  final double height;

  @override
  Widget build(BuildContext context) {
    final color = danger ? XiaColors.danger : XiaColors.primary;
    final fg = filled ? Colors.white : (danger ? color : XiaColors.textPrimary);
    return SizedBox(
      height: height,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: filled ? color : XiaColors.surface,
          foregroundColor: fg,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(XiaRadius.pill),
            side: filled
                ? BorderSide.none
                : BorderSide(color: danger ? color : XiaColors.border),
          ),
        ).copyWith(
          backgroundColor: MaterialStateProperty.resolveWith((states) {
            if (!filled) return XiaColors.surface;
            final hovered = states.contains(MaterialState.hovered) ||
                states.contains(MaterialState.pressed);
            if (!hovered) return color;
            return danger ? const Color(0xFFDC2626) : XiaColors.primaryDeep;
          }),
          overlayColor: MaterialStateProperty.resolveWith((states) {
            if (filled) return Colors.transparent;
            final active = states.contains(MaterialState.hovered) ||
                states.contains(MaterialState.pressed);
            if (!active) return Colors.transparent;
            return danger
                ? XiaColors.danger.withOpacity(0.08)
                : XiaColors.hoverTint;
          }),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 17),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rounded search input shared by the desktop sidebar and mobile device page.
class XiaSearchField extends StatelessWidget {
  const XiaSearchField({
    super.key,
    required this.controller,
    this.hint,
    this.onChanged,
    this.height = 36,
    this.focusNode,
  });

  final TextEditingController controller;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final double height;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        style: TextStyle(color: XiaColors.textPrimary, fontSize: 13),
        decoration: InputDecoration(
          hintText: hint ?? translate('Search devices'),
          hintStyle: TextStyle(color: XiaColors.textTertiary, fontSize: 13),
          prefixIcon:
              Icon(Icons.search, size: 18, color: XiaColors.textTertiary),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          isDense: true,
          filled: true,
          fillColor: XiaColors.background,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(XiaRadius.md),
            borderSide: BorderSide.none,
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
      ),
    );
  }
}
