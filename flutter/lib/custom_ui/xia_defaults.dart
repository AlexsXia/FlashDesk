import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'xia_keymap.dart';
import 'xia_server_address.dart';
import 'xia_view_style.dart';

/// Built-in rendezvous/relay server for this client.
const xiaDefaultServer = xiaOfficialServerHost;

/// Built-in account (API) server for this client.
const xiaDefaultApiServer = xiaDefaultServerAddress;

/// Public key of the built-in server (`id_ed25519.pub`).
const xiaDefaultServerKey = 'RVLGia9OPjX4YfLTkL8PolQ82aznKixdV3D8ZAUE1yQ=';

/// Applies the built-in server only when the user has not configured one, so
/// settings changed from the UI are kept.
Future<void> applyXiaServerDefaults() async {
  if (bind.mainGetOptionSync(key: 'api-server').trim().isEmpty) {
    await bind.mainSetOption(key: 'api-server', value: xiaDefaultApiServer);
  }
  if (bind
      .mainGetOptionSync(key: 'custom-rendezvous-server')
      .trim()
      .isNotEmpty) {
    return;
  }
  await bind.mainSetOption(
    key: 'custom-rendezvous-server',
    value: xiaDefaultServer,
  );
  await bind.mainSetOption(key: 'relay-server', value: xiaDefaultServer);
  await bind.mainSetOption(key: 'key', value: xiaDefaultServerKey);
}

/// 像 Xia 远程一样默认在“鼠标指针”模式下显示滚轮和左右键，
/// 用户手动关掉后不再覆盖。
Future<void> applyXiaInputDefaults() async {
  if (bind.mainGetLocalOption(key: kOptionShowVirtualMouse).isEmpty) {
    await bind.mainSetLocalOption(key: kOptionShowVirtualMouse, value: 'Y');
  }
  // 首次升级到触控板方案时，清掉旧版遗留的屏幕触控状态，避免同时显示
  // 触摸光标和触控板指针。
  if (bind.mainGetLocalOption(key: xiaInputModeOption).isEmpty) {
    await bind.mainSetLocalOption(key: xiaInputModeOption, value: 'trackpad');
    await bind.mainSetLocalOption(key: kOptionTouchMode, value: 'N');
  }
}

/// 桌面远控每次连接都从窗口自适应开始：Retina 高分屏按原始大小只占中间
/// 一小块，手动选了大分辨率又会超出窗口。手动缩放只在当前会话生效；
/// 画面超出窗口时用滚动条查看，而不是跟随鼠标平移。
Future<void> applyXiaViewStyle(FFI ffi) async {
  await bind.sessionSetScrollStyle(
      sessionId: ffi.sessionId, value: kRemoteScrollStyleBar);
  await ffi.canvasModel.updateScrollStyle();
  String? sessionStyle;
  for (var i = 0; i < 20; i++) {
    sessionStyle = await bind.sessionGetViewStyle(sessionId: ffi.sessionId);
    if (sessionStyle != null) break;
    await Future.delayed(const Duration(milliseconds: 100));
  }
  if (sessionStyle == null) {
    return;
  }
  final style = xiaInitialViewStyle(sessionStyle);
  if (style != sessionStyle) {
    await bind.sessionSetViewStyle(sessionId: ffi.sessionId, value: style);
  }
  await ffi.canvasModel.updateViewStyle();
}

/// “启用按键映射”：键盘按键直接以电脑按键发送，而不是走手机输入法。
const xiaKeyMappingOption = 'xia-key-mapping';

bool xiaKeyMappingEnabled() =>
    bind.mainGetLocalOption(key: xiaKeyMappingOption) == 'Y';

Future<void> setXiaKeyMapping(bool on) {
  xiaKeymapHidden.value = false;
  return bind.mainSetLocalOption(
      key: xiaKeyMappingOption, value: on ? 'Y' : 'N');
}

/// 移动端远控输入方式：触控板（默认）、屏幕触控、鼠标指针。
enum XiaInputMode { touch, mouse, trackpad }

const xiaInputModeOption = 'xia-input-mode';

XiaInputMode xiaInputMode() {
  switch (bind.mainGetLocalOption(key: xiaInputModeOption)) {
    case 'touch':
      return XiaInputMode.touch;
    case 'mouse':
      return XiaInputMode.mouse;
    default:
      return XiaInputMode.trackpad;
  }
}

final ValueNotifier<XiaInputMode> xiaInputModeNotifier =
    ValueNotifier(xiaInputMode());

Future<void> setXiaInputMode(XiaInputMode mode) {
  xiaInputModeNotifier.value = mode;
  return bind.mainSetLocalOption(key: xiaInputModeOption, value: mode.name);
}

/// 触控板指针速度。
enum XiaPointerSpeed { slow, normal, fast }

const xiaPointerSpeedOption = 'xia-pointer-speed';

XiaPointerSpeed xiaPointerSpeed() {
  switch (bind.mainGetLocalOption(key: xiaPointerSpeedOption)) {
    case 'slow':
      return XiaPointerSpeed.slow;
    case 'fast':
      return XiaPointerSpeed.fast;
    default:
      return XiaPointerSpeed.normal;
  }
}

final ValueNotifier<XiaPointerSpeed> xiaPointerSpeedNotifier =
    ValueNotifier(xiaPointerSpeed());

Future<void> setXiaPointerSpeed(XiaPointerSpeed speed) {
  xiaPointerSpeedNotifier.value = speed;
  return bind.mainSetLocalOption(
      key: xiaPointerSpeedOption, value: speed.name);
}

/// 小窗模式打开期间不再发起新的远控，同一时间只维持一个会话。
final ValueNotifier<bool> xiaMiniWindowOpen = ValueNotifier<bool>(false);
