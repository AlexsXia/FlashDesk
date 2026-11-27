import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show translate;
import 'package:flutter_hbb/models/user_model.dart';

import 'xia_feedback.dart';

/// Pulls the account address book and reports the result.
Future<void> xiaRefreshDevices() async {
  await UserModel.updateOtherModels();
  xiaToast(translate('Devices refreshed'));
}

/// Asks before signing out of the account.
Future<bool> xiaConfirmLogout(BuildContext context) {
  return showXiaConfirm(
    context,
    title: translate('Sign out'),
    message: translate("After signing out, this account's devices are removed from the list. This device can still be controlled remotely."),
    confirmText: translate('Exit'),
    danger: true,
  );
}
