import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';

import '../design/uu_tokens.dart';
import '../uu_server_address.dart';
import '../uu_server_options.dart';
import '../widgets/uu_feedback.dart';

/// Lets the user replace the one server address the client talks to.
/// Returns true when a new address was saved.
Future<bool> showUuServerAddressDialog(BuildContext context) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x52000000),
    builder: (dialogContext) {
      UuColors.apply(dialogContext);
      return const _UuServerAddressDialog();
    },
  );
  if (saved == true) {
    uuToast(translate('Successful'));
  }
  return saved == true;
}

class _UuServerAddressDialog extends StatefulWidget {
  const _UuServerAddressDialog();

  @override
  State<_UuServerAddressDialog> createState() => _UuServerAddressDialogState();
}

class _UuServerAddressDialogState extends State<_UuServerAddressDialog> {
  late final _addressCtrl =
      TextEditingController(text: uuCurrentServerAddress());
  late final _keyCtrl = TextEditingController(text: uuEditableServerKey());
  String _error = '';
  bool _saving = false;

  @override
  void dispose() {
    _addressCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  bool get _isOfficial =>
      uuIsOfficialServerHost(uuParseServerAddress(_addressCtrl.text)?.host);

  Future<void> _save() async {
    final parsed = uuParseServerAddress(_addressCtrl.text);
    if (parsed == null) {
      setState(() => _error = translate('invalid_http'));
      return;
    }
    setState(() {
      _error = '';
      _saving = true;
    });
    final ok = await uuApplyServerAddress(parsed, key: _keyCtrl.text);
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
    UuColors.apply(context);
    return AlertDialog(
      backgroundColor: UuColors.surface,
      surfaceTintColor: Colors.transparent,
      title: Text(
        translate('Server'),
        style: TextStyle(
          color: UuColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UuTextField(
              controller: _addressCtrl,
              hint: uuDefaultServerAddress,
              autofocus: true,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() {}),
            ),
            if (!_isOfficial) ...[
              const SizedBox(height: 12),
              UuTextField(controller: _keyCtrl, hint: 'Key'),
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _error,
                style: const TextStyle(color: UuColors.danger, fontSize: 12),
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
          style: FilledButton.styleFrom(backgroundColor: UuColors.primary),
          child: Text(translate('Save')),
        ),
      ],
    );
  }
}
