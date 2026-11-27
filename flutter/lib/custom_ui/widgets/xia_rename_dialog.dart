import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'xia_feedback.dart';

/// Renames a device: the alias is saved locally for recent entries and pushed
/// to the account address book when the device belongs to it.
/// Returns the new alias, or null when cancelled.
Future<String?> showXiaRenameDevice(
  BuildContext context, {
  required String id,
  required String currentAlias,
}) async {
  final controller = TextEditingController(text: currentAlias);
  final alias = await showXiaDialog<String>(
    context,
    title: translate('Rename device'),
    content: XiaTextField(
      controller: controller,
      hint: translate('Device name'),
      autofocus: true,
    ),
    actions: [
      xiaDialogTextButton(translate('Cancel'), () => Navigator.of(context).pop()),
      xiaDialogFilledButton(
        translate('Save'),
        () => Navigator.of(context).pop(controller.text.trim()),
      ),
    ],
  );
  controller.dispose();
  if (alias == null || alias == currentAlias) {
    return null;
  }
  if (gFFI.abModel.currentAbPeers.any((peer) => peer.id == id)) {
    await gFFI.abModel.changeAlias(id: id, alias: alias);
  }
  await bind.mainSetPeerAlias(id: id, alias: alias);
  bind.mainLoadRecentPeers();
  xiaToast(alias.isEmpty ? translate('Default name restored') : translate('Renamed to {$alias}'));
  return alias;
}
