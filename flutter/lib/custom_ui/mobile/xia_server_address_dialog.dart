import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';

import '../design/xia_tokens.dart';
import '../xia_server_address.dart';
import '../xia_server_options.dart';
import '../widgets/xia_feedback.dart';

/// Lets the user replace the one server address the client talks to.
/// Returns true when a new address was saved.
Future<bool> showXiaServerAddressDialog(BuildContext context) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x52000000),
    builder: (dialogContext) {
      XiaColors.apply(dialogContext);
      return const _XiaServerAddressDialog();
    },
  );
  if (saved == true) {
    xiaToast(translate('Successful'));
  }
  return saved == true;
}

class _XiaServerAddressDialog extends StatefulWidget {
  const _XiaServerAddressDialog();

  @override
  State<_XiaServerAddressDialog> createState() => _XiaServerAddressDialogState();
}

class _XiaServerAddressDialogState extends State<_XiaServerAddressDialog> {
  late final _addressCtrl =
      TextEditingController(text: xiaCurrentServerAddress());
  late final _keyCtrl = TextEditingController(text: xiaEditableServerKey());
  String _error = '';
  bool _saving = false;

  @override
  void dispose() {
    _addressCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  bool get _isOfficial =>
      xiaIsOfficialServerHost(xiaParseServerAddress(_addressCtrl.text)?.host);

  Future<void> _save() async {
    final parsed = xiaParseServerAddress(_addressCtrl.text);
    if (parsed == null) {
      setState(() => _error = translate('invalid_http'));
      return;
    }
    setState(() {
      _error = '';
      _saving = true;
    });
    final ok = await xiaApplyServerAddress(parsed, key: _keyCtrl.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = translate('Failed');
    });
  }

  @override
  Widget build(BuildContext context) {
    XiaColors.apply(context);
    return AlertDialog(
      backgroundColor: XiaColors.surface,
      surfaceTintColor: Colors.transparent,
      title: Text(
        translate('Server'),
        style: TextStyle(
          color: XiaColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XiaTextField(
              controller: _addressCtrl,
              hint: xiaDefaultServerAddress,
              autofocus: true,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() {}),
            ),
            if (!_isOfficial) ...[
              const SizedBox(height: 12),
              XiaTextField(controller: _keyCtrl, hint: 'Key'),
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _error,
                style: const TextStyle(color: XiaColors.danger, fontSize: 12),
              ),
            ],
            if (_saving) ...[
              const SizedBox(height: 14),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(translate('Cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(backgroundColor: XiaColors.primary),
          child: Text(translate('Save')),
        ),
      ],
    );
  }
}
