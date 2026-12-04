import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:url_launcher/url_launcher.dart';

import 'design/xia_tokens.dart';
import 'widgets/xia_feedback.dart';

const _updateEventName = 'flashdesk-update-state';

/// Local option overriding the update manifest URL; empty means the manifest
/// of the project's latest GitHub release.
const kXiaUpdateManifestUrlOption = 'update-manifest-url';

/// The latest update state pushed by the Rust side.
class XiaUpdateCenter {
  XiaUpdateCenter._();

  static final instance = XiaUpdateCenter._();

  final state = ValueNotifier<Map<String, dynamic>?>(null);
  bool _registered = false;
  bool _quitting = false;
  String? _notifiedVersion;

  void ensureRegistered() {
    if (_registered || isWeb) {
      return;
    }
    _registered = true;
    platformFFI.registerEventHandler(_updateEventName, _updateEventName,
        (Map<String, dynamic> evt) async {
      state.value = evt;
      final phase = evt['phase'];
      final version = evt['version'];
      if (phase == 'installed' && !_quitting) {
        _quitting = true;
        Timer(const Duration(milliseconds: 600), quitApp);
      }
      if (phase == 'available' &&
          version is String &&
          version != _notifiedVersion &&
          !isWeb) {
        _notifiedVersion = version;
        xiaToast('${translate('New version available')}: v$version');
      }
    }, replace: true);
  }
}

bool _watcherStarted = false;

/// Starts the startup update check once the main page is up.
void startXiaUpdateWatcher() {
  if (isWeb || _watcherStarted) {
    return;
  }
  _watcherStarted = true;
  final center = XiaUpdateCenter.instance;
  center.ensureRegistered();
  if (bind.mainGetLocalOption(key: 'enable-check-update') == 'N') {
    return;
  }
  Timer(const Duration(seconds: 20), () {
    if (center.state.value?['phase'] == null ||
        center.state.value?['phase'] == 'idle') {
      bind.mainFlashdeskUpdateCheck();
    }
  });
}

/// Opens the update dialog; an existing download or available version is
/// shown as it is, otherwise a fresh check starts.
Future<void> showXiaUpdateDialog(BuildContext context) async {
  if (isWeb) {
    return;
  }
  final center = XiaUpdateCenter.instance;
  center.ensureRegistered();
  if (center.state.value == null) {
    final raw = bind.mainFlashdeskUpdateState();
    final decoded = raw.isEmpty ? null : jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      center.state.value = decoded;
    }
  }
  final phase = center.state.value?['phase'];
  if (phase == null || phase == 'idle' || phase == 'error' || phase == 'up_to_date') {
    bind.mainFlashdeskUpdateCheck();
  }
  await showDialog<void>(
    context: context,
    barrierColor: const Color(0x52000000),
    builder: (_) => const _XiaUpdateDialog(),
  );
}

/// The manifest URL the updater currently reads, for the settings card.
String xiaUpdateSourceLabel() {
  if (isWeb) {
    return '';
  }
  final url = bind.mainFlashdeskUpdateManifestUrl();
  return url.isEmpty ? translate('Default') : url;
}

/// Lets the user point the updater at another manifest, such as a file on
/// their own server. Returns true when the value was saved.
Future<bool> showXiaUpdateSourceDialog(BuildContext context) async {
  if (isWeb) {
    return false;
  }
  final controller = TextEditingController(
      text: bind.mainGetLocalOption(key: kXiaUpdateManifestUrlOption));
  final saved = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x52000000),
    builder: (dialogContext) {
      XiaColors.apply(dialogContext);
      return AlertDialog(
        backgroundColor: XiaColors.surface,
        surfaceTintColor: Colors.transparent,
        title: Text(
          translate('Update source'),
          style: TextStyle(
            color: XiaColors.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XiaTextField(
                controller: controller,
                hint: 'https://example.com/update-{target}.json',
                autofocus: true,
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: 10),
              Text(
                translate('Leave empty to use the default update source'),
                style: TextStyle(fontSize: 12, color: XiaColors.textTertiary),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(translate('Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              await bind.mainSetLocalOption(
                  key: kXiaUpdateManifestUrlOption, value: controller.text.trim());
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            style: FilledButton.styleFrom(backgroundColor: XiaColors.primary),
            child: Text(translate('Save')),
          ),
        ],
      );
    },
  );
  controller.dispose();
  return saved == true;
}

class _XiaUpdateDialog extends StatefulWidget {
  const _XiaUpdateDialog();

  @override
  State<_XiaUpdateDialog> createState() => _XiaUpdateDialogState();
}

class _XiaUpdateDialogState extends State<_XiaUpdateDialog> {
  final _center = XiaUpdateCenter.instance;

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return ValueListenableBuilder<Map<String, dynamic>?>(
      valueListenable: _center.state,
      builder: (context, state, _) {
        final phase = state?['phase'] as String? ?? 'checking';
        return Dialog(
          backgroundColor: XiaColors.surface,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(XiaRadius.lg),
          ),
          child: Container(
            width: 430,
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(state),
                const SizedBox(height: 12),
                _body(phase, state),
                const SizedBox(height: 18),
                _actions(phase, state),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(Map<String, dynamic>? state) {
    final version = state?['version'];
    return Row(
      children: [
        Icon(Icons.system_update_alt, size: 18, color: XiaColors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${bind.mainGetAppNameSync()} ${translate('Update')}',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: XiaColors.textPrimary,
            ),
          ),
        ),
        if (version is String && version.isNotEmpty)
          Text(
            'v$version',
            style: TextStyle(fontSize: 13, color: XiaColors.textSecondary),
          ),
      ],
    );
  }

  Widget _body(String phase, Map<String, dynamic>? state) {
    final currentVersion = state?['current_version'] as String? ?? '';
    switch (phase) {
      case 'checking':
      case 'idle':
        return _loadingRow(translate('Checking for updates...'));
      case 'up_to_date':
        return _messageBody(
          Icons.check_circle_outline,
          XiaColors.success,
          translate('You are using the latest version'),
          '${translate('Version')} v$currentVersion',
        );
      case 'available':
        return _availableBody(state);
      case 'downloading':
        return _downloadingBody(state);
      case 'ready':
        return _messageBody(
          Icons.download_done_outlined,
          XiaColors.success,
          translate('Ready to install'),
          '${translate('Version')} v$currentVersion → v${state?['version'] ?? ''}',
        );
      case 'installing':
        return _loadingRow(translate('Installing ...'));
      case 'installed':
        return _loadingRow('${translate('Restart')}...');
      case 'error':
        return _errorBody(state);
      default:
        return _loadingRow(translate('Checking for updates...'));
    }
  }

  Widget _availableBody(Map<String, dynamic>? state) {
    final notes = state?['notes'] as String? ?? '';
    final currentVersion = state?['current_version'] as String? ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${translate('Version')} v$currentVersion → v${state?['version'] ?? ''}',
          style: TextStyle(fontSize: 13, color: XiaColors.textSecondary),
        ),
        if (notes.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            constraints: const BoxConstraints(maxHeight: 180),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: XiaColors.background,
              borderRadius: BorderRadius.circular(XiaRadius.md),
              border: Border.all(color: XiaColors.border),
            ),
            child: SingleChildScrollView(
              child: Text(
                notes,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: XiaColors.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _downloadingBody(Map<String, dynamic>? state) {
    final downloaded = (state?['downloaded'] as num?)?.toInt() ?? 0;
    final total = (state?['total'] as num?)?.toInt() ?? 0;
    final progress = total > 0 ? (downloaded / total).clamp(0.0, 1.0) : null;
    final percent = progress == null ? '' : '${(progress * 100).floor()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: progress, minHeight: 8),
        ),
        const SizedBox(height: 8),
        Text(
          [
            translate('Downloading {}').replaceAll('{}', percent),
            if (total > 0) '${_bytes(downloaded)} / ${_bytes(total)}',
          ].join('  '),
          style: TextStyle(fontSize: 12, color: XiaColors.textSecondary),
        ),
      ],
    );
  }

  Widget _errorBody(Map<String, dynamic>? state) {
    final kind = state?['error_kind'] as String?;
    final message = switch (kind) {
      'dev_build' => translate('This build cannot update itself'),
      'not_writable' => translate(
          'Cannot write to the app folder, so automatic updates are unavailable'),
      'not_app_bundle' => translate('This app is not installed as an app bundle'),
      'unsupported' => translate(
          'This platform cannot install updates in the app yet'),
      _ => state?['error'] as String? ?? translate('Failed'),
    };
    return _messageBody(
        Icons.error_outline, XiaColors.danger, translate('Error'), message);
  }

  Widget _loadingRow(String text) {
    return Row(
      children: [
        const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: XiaColors.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _messageBody(
      IconData icon, Color color, String title, String message) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: XiaColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              SelectionArea(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: XiaColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(String phase, Map<String, dynamic>? state) {
    final canInstall = state?['can_install'] == true;
    final downloadUrl = state?['download_url'] as String? ?? '';
    final retryable = switch (state?['error_kind']) {
      'dev_build' || 'not_writable' || 'not_app_bundle' || 'unsupported' => false,
      _ => true,
    };
    final closeButton =
        xiaDialogTextButton(translate('Close'), () => Navigator.of(context).pop());
    switch (phase) {
      case 'available':
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            closeButton,
            const SizedBox(width: 8),
            if (!canInstall && downloadUrl.isNotEmpty)
              xiaDialogFilledButton(translate('Download new version'), () {
                launchUrl(Uri.parse(downloadUrl));
              })
            else
              xiaDialogFilledButton(translate('Download new version'),
                  () => bind.mainFlashdeskUpdateDownload()),
          ],
        );
      case 'downloading':
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            xiaDialogTextButton(
                translate('Cancel'), () => bind.mainFlashdeskUpdateCancel()),
          ],
        );
      case 'ready':
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            closeButton,
            const SizedBox(width: 8),
            if (canInstall)
              xiaDialogFilledButton(translate('Install and restart'),
                  () => bind.mainFlashdeskUpdateInstall())
            else if (downloadUrl.isNotEmpty)
              xiaDialogFilledButton(translate('Download new version'),
                  () => launchUrl(Uri.parse(downloadUrl))),
          ],
        );
      case 'error':
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            closeButton,
            if (retryable) ...[
              const SizedBox(width: 8),
              xiaDialogFilledButton(translate('Retry'),
                  () => bind.mainFlashdeskUpdateCheck()),
            ],
          ],
        );
      case 'installing':
      case 'installed':
        return const SizedBox.shrink();
      default:
        return Row(mainAxisAlignment: MainAxisAlignment.end, children: [closeButton]);
    }
  }
}

String _bytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}
