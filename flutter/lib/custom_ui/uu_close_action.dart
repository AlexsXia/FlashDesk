import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';

import 'design/uu_tokens.dart';
import 'widgets/uu_menu.dart';

/// What the main window does when it is closed.
const uuCloseActionOption = 'uu-close-action';
const uuCloseActionHide = 'hide';
const uuCloseActionExit = 'exit';

String uuCloseActionValue() {
  final value = bind.mainGetLocalOption(key: uuCloseActionOption).trim();
  return value == uuCloseActionExit ? uuCloseActionExit : uuCloseActionHide;
}

Future<void> uuSetCloseAction(String value) =>
    bind.mainSetLocalOption(key: uuCloseActionOption, value: value);

String uuCloseActionLabel(String value) {
  if (value == uuCloseActionExit) {
    return translate('Exit the app');
  }
  return isWindows ? translate('Hide to tray') : translate('Hide to menu bar');
}

/// Whether the main window close button should quit the app instead of hiding.
bool uuQuitOnClose() =>
    bind.mainGetLocalOption(key: 'custom-ui') != 'N' &&
    uuCloseActionValue() == uuCloseActionExit;

/// Whether closing the main window hides it and leaves only the menu bar icon.
bool uuHideOnClose() =>
    bind.mainGetLocalOption(key: 'custom-ui') != 'N' &&
    uuCloseActionValue() == uuCloseActionHide;

/// Drops the Dock icon once the window is hidden, so only the menu bar icon
/// remains while the app keeps running in the background.
Future<void> uuOnMainWindowHidden() async {
  if (!isMacOS || !uuHideOnClose()) return;
  // Other (session) windows may still be on screen; the app keeps its Dock
  // icon as long as any of them is visible.
  if (rustDeskWinManager.getActiveWindows().isNotEmpty) return;
  await RdPlatformChannel.instance.setDockIconVisible(false);
}

/// Quits the whole app: close every window, allow the main window to close and
/// terminate the process on macOS.
Future<void> uuQuitApp() => quitApp();

/// Row for the stock general settings page: pick what closing the window does.
class UuCloseActionCard extends StatefulWidget {
  const UuCloseActionCard({super.key});

  @override
  State<UuCloseActionCard> createState() => _UuCloseActionCardState();
}

class _UuCloseActionCardState extends State<UuCloseActionCard> {
  String _value = uuCloseActionValue();

  Future<void> _select(String value) async {
    await uuSetCloseAction(value);
    if (mounted) {
      setState(() => _value = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    UuColors.apply(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: UuColors.settingsCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: UuColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                translate('When closing the window'),
                style: TextStyle(color: UuColors.textPrimary, fontSize: 13),
              ),
            ),
          ),
          UuMenuButton<String>(
            width: 200,
            entriesBuilder: (context) => [
              for (final value in [uuCloseActionHide, uuCloseActionExit])
                UuMenuItem<String>(
                  value: value,
                  label: uuCloseActionLabel(value),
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
                    uuCloseActionLabel(_value),
                    style: TextStyle(
                      color: UuColors.textPrimary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.unfold_more,
                      size: 14, color: UuColors.textSecondary),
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
