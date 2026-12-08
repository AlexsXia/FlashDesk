import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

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

/// Where on the remote screen files were dropped.
class DropAt {
  const DropAt(this.x, this.y, this.sessionId);

  final int x;
  final int y;
  final String sessionId;
}

/// Sends [paths] dropped onto a remote session straight to the remote desktop
/// folder, or to the file manager folder shown at [dropAt], without opening a
/// file transfer window. Returns true when every queued job finished, false
/// when the transfer failed or the session closed.
Future<bool> xiaSendDroppedFilesToDesktop(FFI ffi, List<String> paths,
    {DropAt? dropAt}) async {
  if (paths.isEmpty) return true;
  final model = ffi.fileModel;
  final remote = model.remoteController;
  final readyDeadline = DateTime.now().add(const Duration(seconds: 60));
  while (remote.directory.value.path.isEmpty) {
    if (ffi.closed) return false;
    if (DateTime.now().isAfter(readyDeadline)) {
      throw TimeoutException('Remote directory is not ready');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  final options = remote.options.value;
  final currentDir = remote.directory.value.path;
  if (dropAt != null) {
    return _sendToDropAt(ffi, model, paths, dropAt, currentDir, options);
  }
  final desktopPath = PathUtil.join(currentDir, 'Desktop', options.isWindows);
  var target = currentDir;
  var taken = <String>{};
  try {
    final desktop = await model.fileFetcher
        .fetchDirectory(desktopPath, false, options.showHidden);
    if (desktop.path.isNotEmpty) {
      target = desktop.path;
      taken = {
        for (final entry in desktop.entries)
          options.isWindows ? entry.name.toLowerCase() : entry.name
      };
    }
  } catch (e) {
    debugPrint('No remote Desktop folder at $desktopPath: $e');
  }

  String uniqueName(String name) {
    final key = options.isWindows ? name.toLowerCase() : name;
    if (!taken.contains(key)) {
      taken.add(key);
      return name;
    }
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 1; i < 1000; i++) {
      final candidate = '$base ($i)$ext';
      final candidateKey =
          options.isWindows ? candidate.toLowerCase() : candidate;
      if (!taken.contains(candidateKey)) {
        taken.add(candidateKey);
        return candidate;
      }
    }
    return name;
  }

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
    final name = _fileName(path);
    items.add(Entry()
      ..path = path
      // sendFiles maps empty subfolders by their local path, so only files
      // can be renamed to avoid an overwrite prompt.
      ..name = isDir ? name : uniqueName(name)
      ..size = size
      ..entryType = isDir ? 0 : 4);
  }
  if (items.items.isEmpty) return true;

  final before = model.jobController.jobTable.map((job) => job.id).toSet();
  await model.localController
      .sendFiles(items, DirectoryData(FileDirectory()..path = target, options));
  final ids = model.jobController.jobTable
      .where((job) => !before.contains(job.id))
      .map((job) => job.id)
      .toSet();
  if (ids.isEmpty) return false;

  final jobDeadline = DateTime.now().add(const Duration(minutes: 30));
  while (true) {
    if (ffi.closed) return false;
    final jobs = model.jobController.jobTable
        .where((job) => ids.contains(job.id))
        .toList();
    if (jobs.isNotEmpty &&
        jobs.every((job) =>
            job.state == JobState.done || job.state == JobState.error)) {
      return jobs.every((job) => job.state == JobState.done);
    }
    if (DateTime.now().isAfter(jobDeadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}

/// Uploads [paths] into a temp folder under the remote current directory,
/// then asks the peer to move them into the file manager folder shown at
/// [dropAt].
Future<bool> _sendToDropAt(FFI ffi, FileModel model, List<String> paths,
    DropAt dropAt, String currentDir, DirectoryOptions options) async {
  final tempDir = PathUtil.join(
      PathUtil.join(currentDir, '.flashdesk_drop', options.isWindows),
      '${DateTime.now().millisecondsSinceEpoch}',
      options.isWindows);
  model.remoteController.createDirWithRemote(tempDir, true);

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
  if (items.items.isEmpty) return true;

  final jobController = model.jobController;
  final before = jobController.jobTable.map((job) => job.id).toSet();
  await model.localController.sendFiles(
      items, DirectoryData(FileDirectory()..path = tempDir, options));
  final ids = jobController.jobTable
      .where((job) => !before.contains(job.id))
      .map((job) => job.id)
      .toSet();
  if (ids.isEmpty) return false;

  final jobDeadline = DateTime.now().add(const Duration(minutes: 30));
  while (true) {
    if (ffi.closed) return false;
    final jobs =
        jobController.jobTable.where((job) => ids.contains(job.id)).toList();
    if (jobs.isNotEmpty &&
        jobs.every((job) =>
            job.state == JobState.done || job.state == JobState.error)) {
      if (!jobs.every((job) => job.state == JobState.done)) return false;
      break;
    }
    if (DateTime.now().isAfter(jobDeadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  bind.sessionDropFilesAtPoint(
      sessionId: SessionID(dropAt.sessionId),
      x: dropAt.x,
      y: dropAt.y,
      paths: [
        for (final entry in items.items)
          PathUtil.join(tempDir, entry.name, options.isWindows)
      ]);
  return true;
}

String _fileName(String path) {
  final trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
  return trimmed.split(RegExp(r'[\\/]')).last;
}
