import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';

import '../design/xia_tokens.dart';

/// Accepts files dropped onto a remote session window and forwards them to a
/// file-transfer session for the selected peer.
class XiaRemoteDropArea extends StatefulWidget {
  const XiaRemoteDropArea({
    super.key,
    required this.controller,
    required this.child,
  });

  final DesktopTabController controller;
  final Widget child;

  @override
  State<XiaRemoteDropArea> createState() => _XiaRemoteDropAreaState();
}

class _XiaRemoteDropAreaState extends State<XiaRemoteDropArea> {
  final _dragging = ValueNotifier<bool>(false);

  RemotePage? get _selectedPage {
    final state = widget.controller.state.value;
    if (state.tabs.isEmpty) return null;
    final selected = state.selected < state.tabs.length
        ? state.tabs[state.selected]
        : state.tabs.first;
    final page = selected.page;
    return page is RemotePage && page.hasState ? page : null;
  }

  Future<void> _send(List<String> paths, {int? dropX, int? dropY}) async {
    final page = _selectedPage;
    if (page == null || paths.isEmpty) return;
    final ffi = page.ffi;
    if (ffi.connType != ConnType.defaultConn) return;
    await rustDeskWinManager.newFileTransfer(
      page.id,
      loginMethod: bind.sessionGetCommonSync(
              sessionId: ffi.sessionId, key: 'login_method', param: '') ??
          '',
      connToken: bind.sessionGetConnToken(sessionId: ffi.sessionId),
      files: paths,
      silent: true,
      dropX: dropX,
      dropY: dropY,
      dropSessionId: dropX == null || dropY == null ? null : ffi.sessionId.uuid,
    );
  }

  @override
  void dispose() {
    _dragging.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return DropTarget(
      onDragEntered: (_) => _dragging.value = true,
      onDragExited: (_) => _dragging.value = false,
      onDragDone: (detail) {
        _dragging.value = false;
        final page = _selectedPage;
        Offset? point;
        if (!isWeb &&
            page != null &&
            page.ffi.ffiModel.pi
                    .platformAdditions[kPlatformAdditionsDropFilesAtPoint] ==
                true) {
          point = page.ffi.inputModel
              .remotePointFromViewPosition(detail.globalPosition);
        }
        unawaited(_send(
          [for (final file in detail.files) file.path],
          dropX: point?.dx.round(),
          dropY: point?.dy.round(),
        ));
      },
      child: Stack(
        children: [
          widget.child,
          ValueListenableBuilder<bool>(
            valueListenable: _dragging,
            builder: (context, dragging, _) => dragging
                ? Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        color: Colors.black.withOpacity(0.3),
                        alignment: Alignment.center,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 28, vertical: 22),
                          decoration: BoxDecoration(
                            color: XiaColors.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: XiaColors.primary),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x3310181E),
                                blurRadius: 26,
                                offset: Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.upload_file,
                                size: 34,
                                color: XiaColors.primary,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                translate('File transfer'),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: XiaColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
