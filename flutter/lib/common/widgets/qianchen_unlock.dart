// Qianchen Desk: the lock screen password of a remote computer. It is kept on this computer
// (encrypted, with the peer's other settings) and never goes to the server.
import 'package:flutter/material.dart';

import '../../common.dart';
import 'dialog.dart';

/// Returns the password entered, null if cancelled. An empty one removes the saved password.
Future<String?> qcAskOsPassword(
    OverlayDialogManager manager, String name, String saved) {
  final controller = TextEditingController(text: saved);
  return manager.show<String>((setState, close, context) {
    submit() => close(controller.text);
    return CustomAlertDialog(
      title: Text('${translate('qc-unlock-password')} · $name'),
      content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            PasswordWidget(controller: controller),
            const SizedBox(height: 10),
            Text(translate('qc-unlock-password-tip'),
                style: const TextStyle(fontSize: 13)),
          ]),
      actions: [
        dialogButton('Cancel', onPressed: close, isOutline: true),
        dialogButton('OK', onPressed: submit),
      ],
      onCancel: close,
      onSubmit: submit,
    );
  });
}
