import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_hbb/models/model.dart';

/// Sends [paths] (files or folders dropped onto a remote session) through the
/// file transfer session behind [ffi] as soon as its remote directory is known.
void xiaQueueDroppedFiles(FFI ffi, List<String> paths) {
  if (paths.isEmpty) return;
  var sent = false;
  Timer? poll;
  Timer? giveUp;

  void attempt() {
    if (sent) return;
    final model = ffi.fileModel;
    final remote = model.remoteController;
    if (remote.directory.value.path.isEmpty) return;
    sent = true;
    poll?.cancel();
    giveUp?.cancel();
    final items = SelectedItems(isLocal: true);
    for (final path in paths) {
      var isDir = false;
      var size = 0;
      try {
        isDir = FileSystemEntity.isDirectorySync(path);
        if (!isDir) {
          size = File(path).lengthSync();
        }
      } catch (e) {
        debugPrint('Skip dropped path $path: $e');
        continue;
      }
      items.add(Entry()
        ..path = path
        ..name = _fileName(path)
        ..size = size
        ..entryType = isDir ? 0 : 4);
    }
    if (items.items.isEmpty) return;
    model.localController.sendFiles(items, remote.directoryData());
  }

  poll = Timer.periodic(const Duration(milliseconds: 400), (_) => attempt());
  giveUp = Timer(const Duration(seconds: 60), () => poll?.cancel());
  attempt();
}

String _fileName(String path) {
  final trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
  return trimmed.split(RegExp(r'[\\/]')).last;
}
