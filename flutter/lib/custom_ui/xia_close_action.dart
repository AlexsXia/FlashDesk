import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';

import 'design/xia_tokens.dart';
import 'widgets/xia_menu.dart';

/// What the main window does when it is closed.
const xiaCloseActionOption = 'xia-close-action';
const xiaCloseActionHide = 'hide';
const xiaCloseActionExit = 'exit';

String xiaCloseActionValue() {
  final value = bind.mainGetLocalOption(key: xiaCloseActionOption).trim();
  return value == xiaCloseActionExit ? xiaCloseActionExit : xiaCloseActionHide;
}

Future<void> xiaSetCloseAction(String value) =>
    bind.mainSetLocalOption(key: xiaCloseActionOption, value: value);

String xiaCloseActionLabel(String value) {
  if (value == xiaCloseActionExit) {
    return translate('Exit the app');
  }
  return isWindows ? translate('Hide to tray') : translate('Hide to menu bar');
}

/// Whether the main window close button should quit the app instead of hiding.
bool xiaQuitOnClose() =>
    bind.mainGetLocalOption(key: 'custom-ui') != 'N' &&
    xiaCloseActionValue() == xiaCloseActionExit;

/// Whether closing the main window hides it and leaves only the menu bar icon.
bool xiaHideOnClose() =>
    bind.mainGetLocalOption(key: 'custom-ui') != 'N' &&
    xiaCloseActionValue() == xiaCloseActionHide;

/// Drops the Dock icon once the window is hidden, so only the menu bar icon
/// remains while the app keeps running in the background.
Future<void> xiaOnMainWindowHidden() async {
  if (!isMacOS || !xiaHideOnClose()) return;
  // Other (session) windows may still be on screen; the app keeps its Dock
  // icon as long as any of them is visible.
  if (rustDeskWinManager.getActiveWindows().isNotEmpty) return;
  await RdPlatformChannel.instance.setDockIconVisible(false);
}

/// Quits the whole app: close every window, allow the main window to close and
/// terminate the process on macOS.
Future<void> xiaQuitApp() => quitApp();

/// Row for the stock general settings page: pick what closing the window does.
class XiaCloseActionCard extends StatefulWidget {
  const XiaCloseActionCard({super.key});

  @override
  State<XiaCloseActionCard> createState() => _XiaCloseActionCardState();
}

class _XiaCloseActionCardState extends State<XiaCloseActionCard> {
  String _value = xiaCloseActionValue();

  Future<void> _select(String value) async {
    await xiaSetCloseAction(value);
    if (mounted) {
      setState(() => _value = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: XiaColors.settingsCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: XiaColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                translate('When closing the window'),
                style: TextStyle(color: XiaColors.textPrimary, fontSize: 13),
              ),
            ),
          ),
          XiaMenuButton<String>(
            width: 200,
            entriesBuilder: (context) => [
              for (final value in [xiaCloseActionHide, xiaCloseActionExit])
                XiaMenuItem<String>(
                  value: value,
                  label: xiaCloseActionLabel(value),
                  selected: value == _value,
                  checkLeading: true,
                  height: 34,
                ),
            ],
            onSelected: _select,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    xiaCloseActionLabel(_value),
                    style: TextStyle(
                      color: XiaColors.textPrimary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.unfold_more,
                      size: 14, color: XiaColors.textSecondary),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}
