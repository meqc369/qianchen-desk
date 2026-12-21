// Qianchen Desk: lock / restart / shut down a computer from the phone's device list.
// Phones cannot open the direct power connection the desktop uses, so this goes through
// the server's /qc-api/peer-cmd with the signed-in account (no device password needed).
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import '../../utils/http_service.dart' as http;

bool qcIsComputer(Peer p) =>
    p.platform == kPeerPlatformWindows ||
    p.platform == kPeerPlatformMacOS ||
    p.platform == kPeerPlatformLinux;

/// Sends [action] through the server. Returns "" on success, otherwise a message.
Future<String> _serverCommand(String id, String action) async {
  try {
    final api = '${await bind.mainGetApiServer()}/qc-api/peer-cmd';
    final headers = getHttpHeaders();
    headers['Content-Type'] = 'application/json';
    final resp = await http.post(Uri.parse(api),
        headers: headers, body: jsonEncode({'peer_id': id, 'action': action}));
    if (resp.statusCode == 409) return translate('qc-device-offline');
    final body = jsonDecode(decode_http_response(resp));
    if (body is! Map || body['code'] != 0) {
      return '没有权限，或对方不是新版千尘desk';
    }
    final cid = body['data']['cid'];
    // The device picks the command up with its next heartbeat (every 15 s).
    for (var i = 0; i < 20; i++) {
      await Future.delayed(const Duration(seconds: 2));
      final r = await http.get(Uri.parse('$api?cid=$cid'), headers: headers);
      final d = jsonDecode(decode_http_response(r));
      final data = d is Map ? d['data'] : null;
      final status = data is Map ? data['status'] : null;
      if (status == 'ok') return '';
      if (status == 'failed') return '${data!['msg']}';
      if (status == 'expired') return translate('qc-cmd-timeout');
      // Restart and shut down act a few seconds after the device acknowledges.
      if (status == 'delivered' && action != 'lock' && i >= 3) return '';
    }
    return translate('qc-cmd-timeout');
  } catch (e) {
    return '$e';
  }
}

Future<void> _run(Peer peer, String action, String label) async {
  final name = peer.alias.isNotEmpty ? peer.alias : peer.hostname;
  if (action != 'lock') {
    final ok = await gFFI.dialogManager.show<bool>((setState, close, context) =>
        CustomAlertDialog(
          title: Text(translate(label)),
          content: Text(translate(action == 'restart'
                  ? 'Are you sure you want to restart'
                  : 'Are you sure you want to shut down') +
              ' $name (${peer.id}) ?'),
          actions: [
            dialogButton('Cancel', onPressed: close, isOutline: true),
            dialogButton('OK', onPressed: () => close(true)),
          ],
          onCancel: close,
          onSubmit: () => close(true),
        ));
    if (ok != true) return;
  }
  showToast('正在发送${translate(label)}指令…');
  final err = await _serverCommand(peer.id, action);
  showToast(err.isEmpty
      ? '${translate(label)}：${translate('Done')}'
      : '${translate('Failed')}：$err');
}

/// Bottom sheet with lock / restart / shut down for [peer].
void showQcPowerSheet(BuildContext context, Peer peer) {
  if (!gFFI.userModel.isLogin) {
    showToast('请先登录千尘desk 账号');
    return;
  }
  final name = peer.alias.isNotEmpty ? peer.alias : peer.hostname;
  Widget item(BuildContext ctx, String action, IconData icon, String label,
          {Color? color}) =>
      ListTile(
        leading: Icon(icon, color: color),
        title: Text(translate(label), style: TextStyle(color: color)),
        onTap: () {
          Navigator.pop(ctx);
          _run(peer, action, label);
        },
      );
  showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text(name.isNotEmpty ? name : peer.id,
              style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(peer.online
              ? peer.id
              : '${peer.id} · ${translate('qc-device-offline')}'),
        ),
        const Divider(height: 1),
        item(ctx, 'lock', Icons.lock_rounded, 'Lock screen'),
        item(ctx, 'restart', Icons.restart_alt_rounded, 'Restart'),
        item(ctx, 'shutdown', Icons.power_settings_new_rounded, 'Shut down',
            color: Colors.red),
      ]),
    ),
  );
}
