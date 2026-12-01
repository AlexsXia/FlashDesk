import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 保存或删除壁纸预览后自增，设备卡片据此刷新。
final ValueNotifier<int> xiaWallpaperRevision = ValueNotifier<int>(0);

/// 本次运行已向服务端确认过的设备，避免同一设备重复下载。
final Set<String> _checkedThisRun = {};

Directory? _dir;

Future<Directory?> _wallpaperDir() async {
  if (_dir != null) return _dir;
  try {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/xia_wallpapers');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _dir = dir;
    return dir;
  } catch (_) {
    return null;
  }
}

String _fileName(String peerId) =>
    'wallpaper_${peerId.replaceAll(RegExp(r'[^0-9a-zA-Z_.-]'), '_')}.jpg';

final Set<String> _fetching = {};

/// 从账号服务拉取该设备的桌面壁纸预览。未登录或服务端没有壁纸时返回 false。
Future<bool> _fetchWallpaper(String peerId, File file) async {
  if (peerId.isEmpty || !_fetching.add(peerId)) return false;
  try {
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token.isEmpty) return false;
    final apiServer = await bind.mainGetApiServer();
    if (apiServer.isEmpty) return false;
    final resp = await http.get(
      Uri.parse('$apiServer/api/wallpaper/${Uri.encodeComponent(peerId)}/json'),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (resp.statusCode != 200) return false;
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) return false;
    final data = decoded['data'];
    if (data is! String || data.isEmpty) return false;
    final bytes = base64Decode(data);
    if (bytes.isEmpty) return false;
    await file.writeAsBytes(bytes, flush: true);
    await FileImage(file).evict();
    return true;
  } catch (_) {
    return false;
  } finally {
    _fetching.remove(peerId);
  }
}

/// 设备卡片与详情页上的壁纸预览；没有保存过壁纸时显示 [fallback]。
class XiaWallpaperLayer extends StatefulWidget {
  const XiaWallpaperLayer({
    super.key,
    required this.peerId,
    required this.fallback,
    this.fit = BoxFit.cover,
    this.onAvailabilityChanged,
  });

  final String peerId;
  final Widget fallback;
  final BoxFit fit;
  final ValueChanged<bool>? onAvailabilityChanged;

  @override
  State<XiaWallpaperLayer> createState() => _XiaWallpaperLayerState();
}

class _XiaWallpaperLayerState extends State<XiaWallpaperLayer> {
  File? _file;
  String? _loadedPeerId;
  int _loadedRevision = -1;

  @override
  void initState() {
    super.initState();
    xiaWallpaperRevision.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(XiaWallpaperLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peerId != widget.peerId) {
      _file = null;
      _refresh();
    }
  }

  @override
  void dispose() {
    xiaWallpaperRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final peerId = widget.peerId;
    final revision = xiaWallpaperRevision.value;
    if (peerId == _loadedPeerId && revision == _loadedRevision) return;
    _loadedPeerId = peerId;
    _loadedRevision = revision;
    final dir = await _wallpaperDir();
    if (dir == null) return;
    final file = File('${dir.path}/${_fileName(peerId)}');
    final loggedIn = bind.mainGetLocalOption(key: 'access_token').isNotEmpty;
    final checked = loggedIn && _checkedThisRun.add(peerId);
    var exists = await file.exists();
    if ((checked || !exists) && await _fetchWallpaper(peerId, file)) {
      exists = true;
      scheduleMicrotask(() => xiaWallpaperRevision.value++);
    }
    if (!mounted || widget.peerId != peerId) return;
    setState(() => _file = exists ? file : null);
    widget.onAvailabilityChanged?.call(exists);
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file == null) return widget.fallback;
    return Image.file(
      file,
      fit: widget.fit,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }
}

/// 按窗口大小展示完整壁纸（不按原始尺寸），可双指/滚轮缩放。
Future<void> showXiaWallpaperPreviewForPeer(
    BuildContext context, String peerId) async {
  final dir = await _wallpaperDir();
  if (dir == null) return;
  final file = File('${dir.path}/${_fileName(peerId)}');
  if (!await file.exists() && !await _fetchWallpaper(peerId, file)) {
    return;
  }
  if (!context.mounted) return;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'wallpaper',
    barrierColor: Colors.black87,
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogContext, _, __) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            InteractiveViewer(
              minScale: 1,
              maxScale: 4,
              child: Image.file(
                file,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(dialogContext).maybePop(),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.close, size: 20, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}
