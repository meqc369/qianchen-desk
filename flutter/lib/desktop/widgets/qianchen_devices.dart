// Qianchen Desk: device panel on the main window, modelled on ToDesk.
// Left: my devices (address book) and recent connections. Right: the selected
// device with its connection and power actions.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/login.dart';
import '../../common/widgets/qianchen_unlock.dart';
import '../../consts.dart';
import '../../models/ab_model.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import '../../utils/http_service.dart' as http;
import '../pages/connection_page.dart' show OnlineStatusWidget;
import '../pages/desktop_setting_page.dart';
import '../pages/desktop_tab_page.dart';
import '../../models/server_model.dart';
import '../../models/state_model.dart';
import 'qianchen_stage.dart';

/// The original peer tabs instead of the device panel.
final RxBool qcClassicView =
    (bind.getLocalFlutterOption(k: 'qc-classic-peer-view') == 'Y').obs;

void qcSetClassicView(bool v) {
  bind.setLocalFlutterOption(k: 'qc-classic-peer-view', v: v ? 'Y' : '');
  qcClassicView.value = v;
}

/// Screen of the selected device, tinting the whole window (title bar included).
final ValueNotifier<Uint8List?> qcAmbientScreen = ValueNotifier(null);

/// Qianchen Desk: this computer's heartbeat reaches the server even when UDP registration
/// does not (a VPN), so connections still work; the status bar shows that instead of
/// "not ready".
final qcHeartbeatOnline = false.obs;

String _qcGb(double b) => (b / 1024 / 1024 / 1024).toStringAsFixed(1);

/// Qianchen Desk: colour for a 0..1 load: teal, then amber, then red.
Color _qcLevelColor(double v) => v >= 0.85
    ? const Color(0xFFE5484D)
    : v >= 0.65
        ? const Color(0xFFF2A33A)
        : MyTheme.accent;

/// 270° arc gauge with a gradient, glow and ticks; the needle value animates.
class QcGauge extends StatelessWidget {
  final double size;
  final double value; // 0..1
  final String label;
  final String text;
  final String unit;
  final String sub;
  final Color? color;
  const QcGauge(
      {Key? key,
      required this.size,
      required this.value,
      required this.label,
      required this.text,
      this.unit = '',
      this.sub = '',
      this.color})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = Theme.of(context).textTheme.titleLarge?.color ?? Colors.black;
    final muted = Theme.of(context).textTheme.bodySmall?.color ?? Colors.grey;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        final c = color ?? _qcLevelColor(v);
        return SizedBox(
          width: size,
          height: size,
          child: Stack(alignment: Alignment.center, children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _QcGaugePainter(
                    v,
                    c,
                    dark ? Colors.white.withOpacity(0.08) : c.withOpacity(0.10),
                    muted.withOpacity(0.35),
                    size * 0.085),
              ),
            ),
            Container(
              width: size * 0.66,
              height: size * 0.5,
              padding: EdgeInsets.only(bottom: size * 0.04),
              child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(text,
                        style: TextStyle(
                            fontSize: size * (text.length > 5 ? 0.13 : 0.22),
                            height: 1.0,
                            fontWeight: FontWeight.w700,
                            color: fg,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                    if (unit.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(left: 1, bottom: size * 0.015),
                        child: Text(unit,
                            style: TextStyle(
                                fontSize: size * 0.10,
                                height: 1.0,
                                fontWeight: FontWeight.w600,
                                color: muted)),
                      ),
                  ],
                ),
                if (sub.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: size * 0.04),
                    child: Text(sub,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: size * 0.085, height: 1.0, color: muted)),
                  ),
              ]),
              ),
            ),
            Positioned(
              bottom: size * 0.02,
              child: Text(label,
                  style: TextStyle(
                      fontSize: size * 0.095,
                      height: 1.0,
                      fontWeight: FontWeight.w600,
                      color: c)),
            ),
          ]),
        );
      },
    );
  }
}

class _QcGaugePainter extends CustomPainter {
  final double v;
  final Color color;
  final Color track;
  final Color tick;
  final double stroke;
  _QcGaugePainter(this.v, this.color, this.track, this.tick, this.stroke);

  static const _start = 0.75 * pi;
  static const _sweep = 1.5 * pi;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2 - stroke / 2 - 1;
    final rect = Rect.fromCircle(center: center, radius: r);
    canvas.drawArc(
        rect,
        _start,
        _sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = track);
    // Ticks inside the track, every 10 %.
    final tp = Paint()
      ..color = tick
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 10; i++) {
      final a = _start + _sweep * i / 10;
      final r1 = r - stroke / 2 - 3;
      final r2 = r1 - (i % 5 == 0 ? stroke * 0.8 : stroke * 0.45);
      canvas.drawLine(center + Offset(cos(a), sin(a)) * r1,
          center + Offset(cos(a), sin(a)) * r2, tp);
    }
    if (v <= 0.002) return;
    final sweep = _sweep * v;
    final shader = SweepGradient(
      colors: [color.withOpacity(0.35), color],
      stops: const [0.0, 1.0],
      endAngle: max(sweep, 0.01),
      transform: const GradientRotation(_start),
    ).createShader(rect);
    // Soft glow under the value arc.
    canvas.drawArc(
        rect,
        _start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color.withOpacity(0.35)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, stroke * 0.6));
    canvas.drawArc(
        rect,
        _start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..shader = shader);
    // Bright dot at the tip.
    final a = _start + sweep;
    canvas.drawCircle(center + Offset(cos(a), sin(a)) * r, stroke * 0.32,
        Paint()..color = Colors.white.withOpacity(0.9));
  }

  @override
  bool shouldRepaint(_QcGaugePainter old) =>
      old.v != v || old.color != color || old.track != track;
}

String _qcShortRate(double b) {
  if (b < 1024) return '${b.toStringAsFixed(0)}B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(b < 10240 ? 1 : 0)}K';
  return '${(b / 1024 / 1024).toStringAsFixed(1)}M';
}

/// Qianchen Desk: CPU / memory / network / temperature gauges for a stats map from
/// qianchen_stats.rs (another computer's heartbeat, or this one directly).
/// [columns] 4 = one row (device panel), 2 = a 2×2 grid (left pane).
Widget qcStatsGauges(BuildContext context, Map stats,
    {int columns = 4, double maxSize = 132}) {
  double n(String k) => (stats[k] as num?)?.toDouble() ?? 0;
  final cpu = n('cpu').clamp(0, 100).toDouble();
  final memTotal = n('mem_total');
  final mem =
      memTotal > 0 ? (n('mem') / memTotal * 100).clamp(0, 100).toDouble() : 0.0;
  final rx = n('rx'), tx = n('tx');
  // Network on a log scale: 1 KB/s empty, 100 MB/s full.
  final total = rx + tx;
  final netV = total <= 1024
      ? 0.0
      : ((log(total) / ln10 - 3) / 5).clamp(0.0, 1.0).toDouble();
  final temp = (stats['temp'] as num?)?.toDouble();
  return LayoutBuilder(builder: (context, box) {
    const gap = 10.0;
    final size = min(maxSize, (box.maxWidth - gap * (columns - 1)) / columns);
    final gauges = <Widget>[
      QcGauge(
          size: size,
          value: cpu / 100,
          label: 'CPU',
          text: cpu.toStringAsFixed(0),
          unit: '%'),
      QcGauge(
          size: size,
          value: mem / 100,
          label: translate('qc-stat-mem'),
          text: mem.toStringAsFixed(0),
          unit: '%',
          sub: memTotal > 0
              ? '${_qcGb(n('mem'))}/${_qcGb(memTotal)}G'
              : ''),
      QcGauge(
          size: size,
          value: netV,
          label: translate('qc-stat-net'),
          text: '↓${_qcShortRate(rx)}',
          sub: '↑${_qcShortRate(tx)}',
          color: const Color(0xFF3B82F6)),
      QcGauge(
          size: size,
          value: temp == null ? 0 : (temp - 20) / 80,
          label: translate('qc-stat-temp'),
          text: temp == null ? '--' : temp.toStringAsFixed(0),
          unit: temp == null ? '' : '°C',
          sub: temp == null ? translate('qc-stat-na') : ''),
    ];
    final rows = <Widget>[];
    for (var i = 0; i < gauges.length; i += columns) {
      final row = gauges.sublist(i, min(i + columns, gauges.length));
      rows.add(Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: row));
    }
    return Column(
        children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const SizedBox(height: gap),
        rows[i],
      ]
    ]);
  });
}

/// Qianchen Desk: live stats of this computer for the left pane of the main window.
class QcLocalStatsCard extends StatefulWidget {
  const QcLocalStatsCard({Key? key}) : super(key: key);

  @override
  State<QcLocalStatsCard> createState() => _QcLocalStatsCardState();
}

class _QcLocalStatsCardState extends State<QcLocalStatsCard> {
  Map? _stats;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
  }

  Future<void> _poll() async {
    try {
      final s = jsonDecode(await bind.mainGetCommon(key: 'qc-sys-stats'));
      if (s is Map && mounted) setState(() => _stats = s);
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stats == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MyTheme.accent.withOpacity(0.12)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(translate('qc-local-status'),
            style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).textTheme.bodySmall?.color)),
        const SizedBox(height: 2),
        qcStatsGauges(context, _stats!, columns: 2, maxSize: 100),
      ]),
    );
  }
}

class QianchenDevicesPanel extends StatefulWidget {
  final VoidCallback onShowClassic;

  /// Permission, install and update notices of this computer, above its name.
  final Widget? notices;
  const QianchenDevicesPanel(
      {Key? key, required this.onShowClassic, this.notices})
      : super(key: key);

  @override
  State<QianchenDevicesPanel> createState() => _QianchenDevicesPanelState();
}

class _QianchenDevicesPanelState extends State<QianchenDevicesPanel> {
  static const _handlerName = 'qianchen_devices';
  final _search = TextEditingController();
  final Map<String, bool> _online = {};
  String _selectedId = bind.getLocalFlutterOption(k: 'qc-last-device');
  bool? _recentExpanded;
  bool? _offlineExpanded;
  bool _infoOpen = false;
  String _lastTapId = '';
  DateTime _lastTap = DateTime(0);
  // Large picture of the selected device.
  final Map<String, ({int t, Uint8List jpg, bool blank})> _screens = {};
  // Picture downloads under way: a slow one is waited for, not started again.
  final Set<String> _loading = {};
  String _tag = '';
  Timer? _timer;
  Worker? _loginWorker;
  final Set<String> _busy = {};
  // Public IP, region and LAN IPs per device, from the server.
  Map<String, Map<String, dynamic>> _ips = {};
  final Map<String, String> _savedLan = {};
  // LAN addresses that actually answered on the direct port (21118) from here.
  final Map<String, bool> _lanOk = {};
  String _myPublicIp = '';
  // Thumbnail view: on/off (remembered) and the latest JPEG per device.
  bool _grid = bind.getLocalFlutterOption(k: 'qc-grid-view') == 'Y';
  final Map<String, ({int t, Uint8List jpg, bool blank})> _thumbs = {};
  Timer? _thumbTimer;
  List<String> _myLanIps = [];
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    platformFFI.registerEventHandler('callback_query_onlines', _handlerName,
        (evt) async {
      final onlines = (evt['onlines'] as String? ?? '').split(',');
      final offlines = (evt['offlines'] as String? ?? '').split(',');
      if (!mounted) return;
      setState(() {
        for (final id in onlines) {
          if (id.isNotEmpty) _online[id] = true;
        }
        for (final id in offlines) {
          if (id.isNotEmpty) _online[id] = false;
        }
      });
    }, replace: true);
    // A device took control of this computer while a window here controlled it.
    platformFFI.registerEventHandler('qc_mutual_closed', _handlerName,
        (evt) async {
      final id = '${evt['id']}';
      final p = _myDevices().firstWhereOrNull((e) => e.id == id);
      showToast(
          '${p == null ? formatID(id) : _name(p)} ${translate('qc-mutual-closed')}',
          timeout: const Duration(seconds: 8));
    }, replace: true);
    bind.mainLoadRecentPeers();
    _pullAb();
    // userName is set before the login dialog stores access_token; pulling
    // right away gets a 401, which logs the user straight back out.
    _loginWorker = ever(gFFI.userModel.userName, (String name) async {
      if (name.isEmpty) return;
      for (var i = 0;
          i < 30 && bind.mainGetLocalOption(key: 'access_token').isEmpty;
          i++) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
      if (mounted) _pullAb();
      Future.delayed(const Duration(seconds: 2), _fetchIps);
    });
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      _queryOnlines();
      if (++_tick % 2 == 0) _fetchIps();
      if (_tick % 10 == 0) _syncAccount();
    });
    Future.delayed(const Duration(milliseconds: 800), () {
      _queryOnlines();
      _fetchIps();
    });
    _startThumbs();
  }

  @override
  void dispose() {
    platformFFI.unregisterEventHandler('callback_query_onlines', _handlerName);
    platformFFI.unregisterEventHandler('qc_mutual_closed', _handlerName);
    _timer?.cancel();
    _thumbTimer?.cancel();
    _loginWorker?.dispose();
    _search.dispose();
    qcAmbientScreen.value = null;
    super.dispose();
  }

  void _select(String id) {
    if (id == _selectedId) return;
    setState(() => _selectedId = id);
    bind.setLocalFlutterOption(k: 'qc-last-device', v: id);
    _fetchThumbs();
    _fetchScreen();
  }

  /// Every minute: check the login is still valid (changing the account password
  /// signs every device out) and pull remark names edited on other computers.
  Future<void> _syncAccount() async {
    if (!gFFI.userModel.isLogin) return;
    gFFI.userModel.refreshCurrentUser();
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    if (!gFFI.userModel.isLogin) {
      showToast(translate('qc-login-expired'));
      return;
    }
    gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true);
  }

  void _pullAb() {
    if (gFFI.userModel.isLogin) {
      gFFI.abModel.pullAb(force: null, quiet: true);
    }
  }

  void _queryOnlines() {
    final ids = {
      ..._myDevices().map((e) => e.id),
      ...gFFI.recentPeersModel.peers.map((e) => e.id),
    }.toList();
    if (ids.isNotEmpty) bind.queryOnlines(ids: ids);
  }

  bool _isOnline(Peer p) =>
      (_online[p.id] ?? p.online) || _ips[p.id]?['online'] == true;

  bool _isSelf(Peer p) =>
      p.id.isNotEmpty &&
      p.id == trimID(gFFI.serverModel.serverId.text);

  Future<void> _fetchIps() async {
    try {
      final mine = <String>[];
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final o = a.rawAddress;
          if (a.isLoopback || (o[0] == 169 && o[1] == 254)) continue;
          if (o[0] == 198 && (o[1] == 18 || o[1] == 19)) continue; // VPN fake IPs
          mine.add(a.address);
        }
      }
      _myLanIps = mine;
    } catch (_) {}
    final ids = {
      ..._myDevices().map((e) => e.id),
      ...gFFI.recentPeersModel.peers.map((e) => e.id),
    };
    for (final id in ids) {
      // LAN addresses the device reported on our last connection to it.
      _savedLan[id] = bind.mainGetPeerOptionSync(id: id, key: 'qc-lan-ips');
    }
    final selfId = trimID(gFFI.serverModel.serverId.text);
    if (selfId.isNotEmpty) ids.add(selfId);
    if (ids.isEmpty || !gFFI.userModel.isLogin) {
      if (mounted) setState(() {});
      return;
    }
    try {
      final api = await bind.mainGetApiServer();
      final resp = await http.get(
          Uri.parse('$api/qc-api/peer-ips?ids=${ids.join(',')}'),
          headers: getHttpHeaders());
      final body = jsonDecode(decode_http_response(resp));
      if (body is Map && body['code'] == 0 && body['data'] is Map) {
        final data = body['data'] as Map;
        _myPublicIp = data['me']?.toString() ?? '';
        _ips = (data['peers'] as Map? ?? {}).map((k, v) =>
            MapEntry(k.toString(), Map<String, dynamic>.from(v as Map)));
        // Keep LAN addresses and the server-signed identity with the peer, so a
        // connection can go straight over the LAN without asking the server first.
        qcHeartbeatOnline.value = _ips[selfId]?['online'] == true;
        await _probeLan();
        // One write at a time: each one loads and stores the whole peer file.
        for (final e in _ips.entries) {
          for (final kv in [
            ['qc-lan-ips', e.value['lan']?.toString() ?? ''],
            ['qc-signed-pk', e.value['spk']?.toString() ?? ''],
          ]) {
            if (kv[1].isNotEmpty &&
                bind.mainGetPeerOptionSync(id: e.key, key: kv[0]) != kv[1]) {
              await bind.mainSetPeerOption(id: e.key, key: kv[0], value: kv[1]);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('peer-ips: $e');
    }
    if (mounted) setState(() {});
  }

  /// Same subnet is not proof of being on the same network (another home may also use
  /// 192.168.0.x), and a VPN makes public IPs differ; so knock on the direct port.
  Future<void> _probeLan() async {
    final futures = <Future>[];
    for (final e in _ips.entries) {
      final ips = (e.value['lan']?.toString() ?? '')
          .split(',')
          .where((ip) => _myLanIps.any((m) => _sameSubnet(m, ip)))
          .toList();
      if (ips.isEmpty) {
        _lanOk.remove(e.key);
        continue;
      }
      futures.add(() async {
        var ok = false;
        for (final ip in ips) {
          try {
            final s = await Socket.connect(ip, 21118,
                timeout: const Duration(milliseconds: 500));
            s.destroy();
            ok = true;
            break;
          } catch (_) {}
        }
        _lanOk[e.key] = ok;
      }());
    }
    await Future.wait(futures);
  }

  static bool _sameSubnet(String a, String b) {
    final x = a.split('.'), y = b.split('.');
    return x.length == 4 && y.length == 4 && x[0] == y[0] && x[1] == y[1] && x[2] == y[2];
  }

  String _publicIp(Peer p) => _ips[p.id]?['ip']?.toString() ?? '';

  /// The device's own clock check, when it found a VPN (exit outside mainland China).
  Map? _vpnClock(Peer p) {
    final c = _ips[p.id]?['clock'];
    return c is Map && c['vpn'] == true && '${c['exit_ip'] ?? ''}'.isNotEmpty ? c : null;
  }

  /// Exit IP to show: the VPN exit the device sees itself (the server often sees the PC's
  /// real address, since our server is set to bypass the VPN), else what the server sees.
  String _exitIp(Peer p) => _vpnClock(p)?['exit_ip']?.toString() ?? _publicIp(p);

  /// "3 分钟前在线" style text for an offline device, from the server's last heartbeat.
  String _lastSeen(Peer p) {
    final last = (_ips[p.id]?['last'] as num?)?.toInt() ?? 0;
    if (last <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(last * 1000);
    final d = DateTime.now().difference(t);
    String two(int v) => v.toString().padLeft(2, '0');
    final hm = '${two(t.hour)}:${two(t.minute)}';
    final String when;
    if (d.inMinutes < 1) {
      when = translate('qc-just-now');
    } else if (d.inMinutes < 60) {
      when = '${d.inMinutes} ${translate('qc-minutes-ago')}';
    } else if (d.inHours < 24 && t.day == DateTime.now().day) {
      when = '${d.inHours} ${translate('qc-hours-ago')}';
    } else if (d.inDays < 2 &&
        DateTime.now().subtract(const Duration(days: 1)).day == t.day) {
      when = '${translate('qc-yesterday')} $hm';
    } else {
      when = '${t.month}-${t.day} $hm';
    }
    return '$when${translate('qc-was-online')}';
  }

  String _lastSeenShort(Peer p) {
    final s = _lastSeen(p);
    final tail = translate('qc-was-online');
    return s.endsWith(tail) ? s.substring(0, s.length - tail.length).trim() : s;
  }

  /// Our endpoints on the server (/qc-api/...), signed in as the current account.
  Future<dynamic> _qcApi(String path, {Map<String, dynamic>? body}) async {
    final api = await bind.mainGetApiServer();
    final headers = getHttpHeaders();
    headers['Content-Type'] = 'application/json';
    final uri = Uri.parse('$api/qc-api/$path');
    final resp = body == null
        ? await http.get(uri, headers: headers)
        : await http.post(uri, headers: headers, body: jsonEncode(body));
    final r = jsonDecode(decode_http_response(resp));
    if (r is Map && r['code'] == 0) return r['data'];
    throw (r is Map ? r['message'] : null) ?? 'HTTP ${resp.statusCode}';
  }

  void _setGrid(bool on) {
    setState(() => _grid = on);
    bind.setLocalFlutterOption(k: 'qc-grid-view', v: on ? 'Y' : '');
    _fetchThumbs();
  }

  void _startThumbs() {
    _fetchThumbs();
    _fetchScreen();
    _thumbTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      // Nobody is looking: do not make the devices take pictures.
      final s = WidgetsBinding.instance.lifecycleState;
      if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused) return;
      _fetchThumbs();
      _fetchScreen();
    });
  }

  /// The selected device also sends a large picture. Devices on an older version never do:
  /// their thumbnail is shown instead.
  Future<void> _fetchScreen() async {
    final id = _selectedId;
    if (!gFFI.userModel.isLogin || _grid) return;
    final p = _myDevices().firstWhereOrNull((e) => e.id == id);
    if (p == null || !_isOnline(p) || _isSelf(p)) return;
    if (!_loading.add(id)) return;
    try {
      final v = await _qcApi('screen?id=$id&have=${_screens[id]?.t ?? 0}');
      if (v is! Map || v['jpg'] is! String) return;
      final jpg = base64Decode(v['jpg'] as String);
      final px = await qcPixels(jpg);
      if (!mounted) return;
      setState(() {
        // Large pictures: keep the last few devices only.
        _screens.remove(id);
        while (_screens.length >= 4) {
          _screens.remove(_screens.keys.first);
        }
        _screens[id] = (
          t: (v['t'] as num).toInt(),
          jpg: jpg,
          blank: px != null && qcBlank(px)
        );
      });
    } catch (e) {
      debugPrint('screen: $e');
    } finally {
      _loading.remove(id);
    }
  }

  /// Online devices send a fresh screenshot within ~20 s of being asked.
  Future<void> _fetchThumbs() async {
    if (!gFFI.userModel.isLogin) return;
    final ids = _myDevices()
        .where((p) => _isOnline(p) && !_isSelf(p))
        .map((e) => e.id)
        .toList();
    if (ids.isEmpty || !_loading.add('thumbs')) return;
    try {
      final have = ids
          .where(_thumbs.containsKey)
          .map((id) => '$id:${_thumbs[id]!.t}')
          .join(',');
      final data = await _qcApi('thumbs?ids=${ids.join(',')}&have=$have');
      if (data is! Map || !mounted) return;
      var changed = false;
      for (final e in data.entries) {
        final t = (e.value['t'] as num?)?.toInt() ?? 0;
        if (_thumbs[e.key]?.t == t) continue;
        final jpg = base64Decode(e.value['jpg'] as String);
        final px = await qcPixels(jpg);
        _thumbs[e.key] = (t: t, jpg: jpg, blank: px != null && qcBlank(px));
        changed = true;
      }
      if (changed && mounted) setState(() {});
    } catch (e) {
      debugPrint('thumbs: $e');
    } finally {
      _loading.remove('thumbs');
    }
  }

  /// The latest small picture, null when there is none or nothing is on it.
  Uint8List? _picture(String id) {
    final s = _thumbs[id];
    return s == null || s.blank ? null : s.jpg;
  }

  IconData _noPictureIcon(Peer p) => _thumbs[p.id]?.blank == true
      ? Icons.desktop_access_disabled_outlined
      : _platformIconData(p.platform);

  /// LAN address to show: the one on our own subnet if there is one.
  String _lanIp(Peer p) {
    var raw = _ips[p.id]?['lan']?.toString() ?? '';
    if (raw.isEmpty) raw = _savedLan[p.id] ?? '';
    final list = raw.split(',').where((e) => e.trim().isNotEmpty).toList();
    if (list.isEmpty) return '';
    return list.firstWhere((ip) => _myLanIps.any((m) => _sameSubnet(m, ip)),
        orElse: () => list.first);
  }

  /// Same network as this computer: same subnet and, when known, the same public IP.
  bool _isLan(Peer p) {
    final lan = _lanIp(p);
    if (lan.isEmpty || !_myLanIps.any((m) => _sameSubnet(m, lan))) return false;
    final probed = _lanOk[p.id];
    if (probed != null) return probed;
    final pub = _publicIp(p);
    return pub.isEmpty || _myPublicIp.isEmpty || pub == _myPublicIp;
  }

  String _name(Peer p) {
    if (p.alias.isNotEmpty) return p.alias;
    if (p.hostname.isNotEmpty) return p.hostname;
    return formatID(p.id);
  }

  List<Peer> _myDevices() =>
      gFFI.userModel.isLogin ? gFFI.abModel.currentAbPeers.toList() : [];

  int _lastOnline(Peer p) => (_ips[p.id]?['last'] as num?)?.toInt() ?? 0;

  List<Peer> _filterSort(Iterable<Peer> peers) {
    final q = _search.text.trim().toLowerCase();
    final list = peers.where((p) {
      if (q.isEmpty) return true;
      return p.id.contains(q.replaceAll(' ', '')) ||
          p.alias.toLowerCase().contains(q) ||
          p.hostname.toLowerCase().contains(q) ||
          p.username.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) {
      final oa = _isOnline(a), ob = _isOnline(b);
      if (oa != ob) return oa ? -1 : 1;
      if (!oa) {
        // Offline: the one seen last comes first.
        final d = _lastOnline(b).compareTo(_lastOnline(a));
        if (d != 0) return d;
      }
      return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gFFI.recentPeersModel,
      builder: (context, _) => Obx(() {
        // Read the reactive values so Obx rebuilds on login and address book changes.
        final loggedIn = gFFI.userModel.userName.value.isNotEmpty;
        final abPeers = loggedIn ? gFFI.abModel.currentAbPeers.toList() : <Peer>[];
        final abIds = abPeers.map((e) => e.id).toSet();
        final tags = loggedIn ? gFFI.abModel.currentAbTags.toList() : <String>[];
        if (_tag.isNotEmpty && !tags.contains(_tag)) _tag = '';
        final mine = _filterSort(abPeers
            .where((p) => _tag.isEmpty || p.tags.contains(_tag)));
        final recent = _filterSort(
            gFFI.recentPeersModel.peers.where((p) => !abIds.contains(p.id)));
        final all = [...mine, ...recent];
        _syncAliases(abPeers);
        final others = all.where((p) => !_isSelf(p)).toList();
        final self = _selfPeer(all);
        Peer? selected = _isSelfId(_selectedId)
            ? self
            : others.firstWhereOrNull((p) => p.id == _selectedId);
        selected ??= others.isNotEmpty ? others.first : null;
        final shot = selected == null || !_isOnline(selected)
            ? null
            : _picture(selected.id);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) qcAmbientScreen.value = shot;
        });
        // First start: remember the device shown, so its picture is asked for.
        if (selected != null && _selectedId.isEmpty) {
          final id = selected.id;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selectedId.isEmpty) _select(id);
          });
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: kQcRailWidth,
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: _buildRail(context, loggedIn, mine, recent, abPeers, self,
                  selected?.id ?? '', tags),
            ),
            Expanded(
              child: _grid && loggedIn
                  ? _buildGrid(context, mine)
                  : selected == null
                      ? _buildEmptyDetail(context, loggedIn)
                      : _buildStage(
                          context, selected, abIds.contains(selected.id)),
            ),
          ],
        );
      }),
    );
  }

  bool _isSelfId(String id) =>
      id.isNotEmpty && id == trimID(gFFI.serverModel.serverId.text);

  /// This computer, also when it is not in the address book.
  Peer _selfPeer(List<Peer> all) =>
      all.firstWhereOrNull(_isSelf) ??
      Peer.fromJson({
        'id': trimID(gFFI.serverModel.serverId.text),
        'hostname': Platform.localHostname.split('.').first,
        'platform': Platform.isMacOS
            ? kPeerPlatformMacOS
            : Platform.isWindows
                ? kPeerPlatformWindows
                : kPeerPlatformLinux,
      });

  /// One click selects at once, a second one connects (an InkWell with onDoubleTap would
  /// hold every single click back for 300 ms).
  void _tap(Peer p) {
    final now = DateTime.now();
    final twice = _lastTapId == p.id &&
        now.difference(_lastTap) < const Duration(milliseconds: 350);
    _lastTapId = twice ? '' : p.id;
    _lastTap = now;
    if (twice && !_isSelf(p)) {
      connect(context, p.id);
    } else {
      _select(p.id);
      if (_grid) _setGrid(false);
    }
  }

  /// Remarks live in the account's address book, but remote window titles read the local
  /// peer option: copy them over (only when they differ) so titles show the remark.
  final Map<String, String> _syncedAlias = {};
  void _syncAliases(List<Peer> abPeers) {
    for (final p in abPeers) {
      if (p.alias.isEmpty || _syncedAlias[p.id] == p.alias) continue;
      _syncedAlias[p.id] = p.alias;
      if (bind.mainGetPeerOptionSync(id: p.id, key: 'alias') != p.alias) {
        bind.mainSetPeerAlias(id: p.id, alias: p.alias);
      }
    }
  }

  /// What the search box would connect to on Enter: a device code or an address.
  String? get _typedTarget {
    final t = _search.text.replaceAll(' ', '');
    final code = RegExp(r'^\d{6,}$').hasMatch(t);
    final address = RegExp(r'^(\d{1,3}\.){3}\d{1,3}(:\d+)?$').hasMatch(t);
    return code || address ? t : null;
  }

  Widget _buildRail(
      BuildContext context,
      bool loggedIn,
      List<Peer> mine,
      List<Peer> recent,
      List<Peer> abPeers,
      Peer self,
      String selectedId,
      List<String> tags) {
    final c = QcStageColors.of(context);
    final devices = mine.where((p) => !_isSelf(p)).toList();
    final online = devices.where(_isOnline).toList();
    final offline = devices.where((p) => !_isOnline(p)).toList();
    final others = recent.where((p) => !_isSelf(p)).toList();
    final searching = _search.text.trim().isNotEmpty;
    // Folded away while there is something online to look at.
    final offlineOpen = searching || (_offlineExpanded ?? online.isEmpty);
    final recentOpen = searching || (_recentExpanded ?? devices.isEmpty);
    final compact = online.length > 3;
    final target = _typedTarget;

    Widget tile(Peer p) => QcScreenTile(
          jpg: _picture(p.id),
          placeholder: _noPictureIcon(p),
          name: _name(p),
          idText: formatID(p.id),
          selected: p.id == selectedId && !_grid,
          compact: compact,
          onTap: () => _tap(p),
          onSecondaryTapDown: (d) => _showItemMenu(context, p, d.globalPosition),
        );
    Widget row(Peer p, [String? right]) => QcOfflineRow(
          name: _name(p),
          when: right ??
              (_isOnline(p) ? translate('Online') : _lastSeenShort(p)),
          selected: p.id == selectedId && !_grid,
          onTap: () => _tap(p),
          onSecondaryTapDown: (d) => _showItemMenu(context, p, d.globalPosition),
        );
    Widget inset(Widget w) =>
        Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: w);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      inset(_buildSearch(context, devices + others)),
      if (target != null) inset(_buildConnectRow(context, target)),
      Expanded(
        child: QcFadeEdges(
            child: ListView(
                padding: const EdgeInsets.only(top: 14, bottom: 32), children: [
          if (!loggedIn) inset(_buildLoginHint(context)),
          if (loggedIn && abPeers.isEmpty)
            _hint(context, translate('qc-no-devices-tip')),
          if (loggedIn)
            QcRailHeader(
              text: [translate('Online'), if (_tag.isNotEmpty) _tag].join(' · '),
              count: online.length,
              dot: online.isEmpty ? c.offline : c.online,
              actions: [
                QcIconButton(
                    _grid ? Icons.crop_square_rounded : Icons.grid_view_outlined,
                    translate(_grid ? 'qc-list-view' : 'qc-grid-view'),
                    () => _setGrid(!_grid)),
                _moreMenu(mine, tags),
              ],
            ),
          // The grid beside it already shows the pictures.
          if (_grid)
            for (final p in online) row(p, formatID(p.id))
          else if (compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 0, 5, 8),
              child: Wrap(children: [
                for (final p in online) SizedBox(width: 126, child: tile(p)),
              ]),
            )
          else
            for (final p in online)
              Padding(
                  padding: const EdgeInsets.fromLTRB(5, 0, 5, 8), child: tile(p)),
          if (offline.isNotEmpty) ...[
            const SizedBox(height: 4),
            QcRailHeader(
              text: translate('Offline'),
              count: offline.length,
              expanded: offlineOpen,
              onTap: () => setState(() => _offlineExpanded = !offlineOpen),
            ),
            if (offlineOpen) for (final p in offline) row(p),
          ],
          if (others.isNotEmpty) ...[
            const SizedBox(height: 4),
            QcRailHeader(
              text: translate('Recent sessions'),
              count: others.length,
              expanded: recentOpen,
              onTap: () => setState(() => _recentExpanded = !recentOpen),
            ),
            if (recentOpen) for (final p in others) row(p),
          ],
        ])),
      ),
      if (widget.notices != null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: SingleChildScrollView(child: widget.notices),
        ),
      _buildServiceState(context),
      _buildSelf(context, self, selectedId),
    ]);
  }

  Widget _buildSearch(BuildContext context, List<Peer> shown) {
    final c = QcStageColors.of(context);
    OutlineInputBorder border([Color? color]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: color == null
            ? BorderSide.none
            : BorderSide(color: color, width: 1.5));
    return SizedBox(
      height: 36,
      child: TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          final target = _typedTarget;
          if (target != null) {
            connect(context, target);
          } else if (_search.text.trim().isNotEmpty && shown.isNotEmpty) {
            _select(shown.first.id);
          }
        },
        cursorColor: c.ink,
        style: qcText(13.5, c.ink),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: c.field,
          hoverColor: Colors.transparent,
          hintText: translate('qc-search-or-id'),
          hintStyle: qcText(13.5, c.muted),
          prefixIcon: Icon(Icons.search_outlined, size: 18, color: c.muted),
          prefixIconConstraints: const BoxConstraints(minWidth: 37),
          suffixIcon: _search.text.isEmpty
              ? null
              : QcIconButton(Icons.close_rounded, translate('Clear'), () {
                  _search.clear();
                  setState(() {});
                }, size: 16),
          suffixIconConstraints: const BoxConstraints(minWidth: 32),
          contentPadding: const EdgeInsets.symmetric(vertical: 9),
          border: border(),
          enabledBorder: border(),
          focusedBorder: border(c.ink.withOpacity(0.55)),
        ),
      ),
    );
  }

  /// Shown under the search box once a whole code or address has been typed.
  Widget _buildConnectRow(BuildContext context, String target) {
    final c = QcStageColors.of(context);
    final shown = target.contains('.') ? target : formatID(target);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        Expanded(
          child: QcTap(
            onTap: () => connect(context, target),
            semantics: '${translate('Connect')} $shown',
            color: c.button,
            child: SizedBox(
              height: 36,
              child: Row(children: [
                const SizedBox(width: 11),
                Icon(Icons.desktop_windows_outlined, size: 17, color: c.onButton),
                const SizedBox(width: 9),
                Expanded(
                    child: Text('${translate('Connect')} $shown',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: qcText(13.5, c.onButton,
                            weight: FontWeight.w600))),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 2),
        QcIconButton(Icons.drive_file_move_outlined, translate('File transfer'),
            () => connect(context, target, isFileTransfer: true)),
        QcIconButton(Icons.terminal_outlined, translate('Terminal'),
            () => connect(context, target, isTerminal: true)),
      ]),
    );
  }

  /// Only speaks up when this computer cannot be reached or cannot reach the server.
  Widget _buildServiceState(BuildContext context) {
    final c = QcStageColors.of(context);
    final stopped = Get.find<RxBool>(tag: 'stop-service');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Polls the connection state once a second.
      if (!bind.isOutgoingOnly()) const Offstage(child: OnlineStatusWidget()),
      Obx(() {
        final status = stateGlobal.svcStatus.value;
        if (!stopped.value && status == SvcStatus.ready) {
          return const SizedBox.shrink();
        }
        final text = stopped.value
            ? 'Service is not running'
            : status == SvcStatus.connecting
                ? 'connecting_status'
                : qcHeartbeatOnline.value
                    ? 'qc-ready-fallback'
                    : 'not_ready_status';
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
                padding: const EdgeInsets.only(top: 6), child: QcDot(c.warn)),
            const SizedBox(width: 8),
            Expanded(
                child: Text(translate(text),
                    style: qcText(12.5, c.ink, height: 1.45))),
            if (stopped.value)
              TextButton(
                  onPressed: () => start_service(true),
                  child: Text(translate('Start service'))),
          ]),
        );
      }),
    ]);
  }

  /// This computer: name, code, settings.
  Widget _buildSelf(BuildContext context, Peer self, String selectedId) {
    final c = QcStageColors.of(context);
    return SizedBox(
      height: 72,
      child: Row(children: [
        Expanded(
          child: QcTap(
            onTap: () => _tap(self),
            selected: selectedId == self.id,
            semantics: '${translate('qc-this-device')} ${_name(self)}',
            color: selectedId == self.id && !_grid ? c.hover : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              child: Row(children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(8), child: loadIcon(34)),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(children: [
                            TextSpan(
                                text: _name(self),
                                style: qcText(14, c.ink,
                                    weight: FontWeight.w600)),
                            TextSpan(
                                text: '  ${translate('qc-this-device')}',
                                style: qcText(12.5, c.muted)),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(formatID(self.id),
                            style: qcText(12.5, c.muted, height: 1.45)),
                      ]),
                ),
              ]),
            ),
          ),
        ),
        QcIconButton(Icons.content_copy_outlined, translate('Copy'),
            () => _copy(self.id)),
        _selfMenu(context),
        const SizedBox(width: 4),
      ]),
    );
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    showToast(translate('Copied'));
  }

  Widget _selfMenu(BuildContext context) {
    final c = QcStageColors.of(context);
    final name = gFFI.userModel.userName.value;
    return PopupMenuButton<String>(
      tooltip: translate('Settings'),
      padding: EdgeInsets.zero,
      onSelected: (v) {
        switch (v) {
          case 'settings':
            DesktopTabPage.onAddSetting();
            break;
          case 'password':
            DesktopSettingPage.switch2page(SettingsTabKey.safety);
            break;
          case 'login':
            loginDialog();
            break;
          case 'logout':
            logOutConfirmDialog();
            break;
        }
      },
      itemBuilder: (_) => [
        if (!bind.isDisableSettings()) ...[
          PopupMenuItem(value: 'settings', child: Text(translate('Settings'))),
          if (!bind.isOutgoingOnly())
            PopupMenuItem(
                value: 'password', child: Text(translate('Change Password'))),
          const PopupMenuDivider(),
        ],
        PopupMenuItem(
            value: name.isEmpty ? 'login' : 'logout',
            child: Text(name.isEmpty
                ? translate('Login')
                : '${translate('Logout')} ($name)')),
        const PopupMenuDivider(),
        PopupMenuItem(
            enabled: false,
            height: 32,
            child: Text(bind.mainGetCommonSync(key: 'qc-version'),
                style: qcText(12, c.muted))),
      ],
      child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(Icons.settings_outlined, size: 19, color: c.muted)),
    );
  }

  /// Every device at once.
  Widget _buildGrid(BuildContext context, List<Peer> mine) {
    final devices = mine.where((p) => !_isSelf(p)).toList();
    if (devices.isEmpty) {
      return Center(child: _hint(context, translate('qc-no-devices-tip')));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(40, 20, 40, 32),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 340,
          childAspectRatio: kQcGridCellRatio,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14),
      itemCount: devices.length,
      itemBuilder: (context, i) {
        final p = devices[i];
        final online = _isOnline(p);
        return QcScreenTile(
          jpg: online ? _picture(p.id) : null,
          placeholder: online
              ? _noPictureIcon(p)
              : Icons.power_settings_new_outlined,
          name: _name(p),
          idText: online ? formatID(p.id) : _lastSeenShort(p),
          selected: false,
          compact: false,
          onTap: () => _tap(p),
          onSecondaryTapDown: (d) => _showItemMenu(context, p, d.globalPosition),
        );
      },
    );
  }

  Widget _moreMenu(List<Peer> mine, List<String> tags) => PopupMenuButton<String>(
        tooltip: translate('More'),
        padding: EdgeInsets.zero,
        child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(Icons.more_horiz_outlined,
                size: 19, color: QcStageColors.of(context).muted)),
        onSelected: (v) {
          if (v.startsWith('tag:')) {
            setState(() => _tag = v.substring(4));
            return;
          }
          switch (v) {
            case 'refresh':
              bind.mainLoadRecentPeers();
              if (gFFI.userModel.isLogin) {
                gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true);
              }
              _queryOnlines();
              _fetchIps();
              _fetchThumbs();
              _fetchScreen();
              break;
            case 'shutdown':
            case 'wake':
              _batch(mine, shutdown: v == 'shutdown');
              break;
            case 'schedule':
              _editSchedules();
              break;
            case 'alerts':
              _editAlerts();
              break;
            case 'classic':
              widget.onShowClassic();
              break;
          }
        },
        itemBuilder: (_) => [
          if (tags.isNotEmpty) ...[
            for (final t in ['', ...tags])
              CheckedPopupMenuItem(
                  value: 'tag:$t',
                  checked: _tag == t,
                  child: Text(t.isEmpty ? translate('All') : t)),
            const PopupMenuDivider(),
          ],
          PopupMenuItem(
              value: 'refresh', child: Text(translate('qc-refresh'))),
          const PopupMenuDivider(),
          PopupMenuItem(
              value: 'shutdown',
              enabled: mine.isNotEmpty,
              child: Text(translate('qc-batch-shutdown'))),
          PopupMenuItem(
              value: 'wake',
              enabled: mine.isNotEmpty,
              child: Text(translate('qc-batch-wake'))),
          const PopupMenuDivider(),
          PopupMenuItem(
              value: 'schedule',
              enabled: gFFI.userModel.isLogin,
              child: Text(translate('qc-schedule'))),
          PopupMenuItem(
              value: 'alerts',
              enabled: gFFI.userModel.isLogin,
              child: Text(translate('qc-alerts'))),
          const PopupMenuDivider(),
          PopupMenuItem(
              value: 'classic', child: Text(translate('Classic view'))),
        ],
      );

  Future<void> _batch(List<Peer> peers, {required bool shutdown}) async {
    final targets = peers.where((p) => _isOnline(p) == shutdown).toList();
    if (targets.isEmpty) {
      showToast(translate(shutdown
          ? 'qc-batch-none-online'
          : 'qc-batch-none-offline'));
      return;
    }
    final names = targets.map(_name).join('、');
    final ok = await gFFI.dialogManager.show<bool>(
        (setState, close, context) => CustomAlertDialog(
              title: Text(translate(
                  shutdown ? 'qc-batch-shutdown' : 'qc-batch-wake')),
              content: Text('$names (${targets.length})'),
              actions: [
                dialogButton('Cancel', onPressed: close, isOutline: true),
                dialogButton('OK', onPressed: () => close(true)),
              ],
              onCancel: close,
              onSubmit: () => close(true),
            ));
    if (ok != true) return;
    showToast(translate(shutdown
        ? 'Sending shutdown command...'
        : 'Sending wake-up command...'));
    final results = await Future.wait(targets.map((p) async {
      if (!shutdown) return await bind.mainWakePeer(id: p.id);
      final r = await _serverCommand(p.id, 'shutdown');
      return r == 'skip' ? await bind.mainShutdownPeer(id: p.id) : r;
    }));
    final failed = results.where((e) => e.isNotEmpty).length;
    showToast('${translate('Done')}: ${targets.length - failed}'
        '${failed > 0 ? ', ${translate('Failed')}: $failed' : ''}');
    Future.delayed(const Duration(seconds: 10), _queryOnlines);
  }

  Future<void> _addToMine(Peer p) async {
    final err = await gFFI.abModel
        .addIdToCurrent(p.id, p.alias, '', _tag.isEmpty ? [] : [_tag], '');
    showToast(err == null || err.isEmpty
        ? translate('qc-added-to-my-devices')
        : '${translate('Failed')}: $err');
  }

  Future<void> _removeFromMine(Peer p) async {
    final ok = await gFFI.dialogManager.show<bool>(
        (setState, close, context) => CustomAlertDialog(
              title: Text(translate('qc-remove-from-my-devices')),
              content: Text('${_name(p)} (${formatID(p.id)})'),
              actions: [
                dialogButton('Cancel', onPressed: close, isOutline: true),
                dialogButton('OK', onPressed: () => close(true)),
              ],
              onCancel: close,
              onSubmit: () => close(true),
            ));
    if (ok == true) await gFFI.abModel.deletePeers([p.id]);
  }

  Future<void> _showItemMenu(BuildContext context, Peer p, Offset pos) async {
    final online = _isOnline(p);
    final inAb = gFFI.userModel.isLogin &&
        gFFI.abModel.currentAbPeers.any((e) => e.id == p.id);
    final canEdit = inAb && gFFI.abModel.current.canWrite();
    final desktopPeer = p.platform != kPeerPlatformAndroid;
    PopupMenuItem<String> item(String value, IconData icon, String label) =>
        PopupMenuItem(
            value: value,
            height: 36,
            child: Row(children: [
              Icon(icon, size: 18),
              const SizedBox(width: 10),
              Text(translate(label)),
            ]));
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        item('connect', Icons.desktop_windows_rounded, 'Remote control'),
        item('file', Icons.drive_file_move_rounded, 'File transfer'),
        if (desktopPeer && online) ...[
          const PopupMenuDivider(),
          if (_locked(p))
            item('unlock', Icons.lock_open_rounded, 'qc-unlock')
          else
            item('lock', Icons.lock_rounded, 'Lock screen'),
          item('restart', Icons.restart_alt_rounded, 'Restart'),
          item('shutdown', Icons.power_settings_new_rounded, 'Shut down'),
        ],
        if (desktopPeer && !online)
          item('wake', Icons.power_rounded, 'Wake up remote device'),
        const PopupMenuDivider(),
        item('rename', Icons.edit_rounded, 'qc-edit-remark'),
        if (p.platform == kPeerPlatformWindows)
          item('os-password', Icons.password_rounded, 'qc-unlock-password'),
        if (!inAb && gFFI.userModel.isLogin)
          item('add', Icons.add_rounded, 'qc-add-to-my-devices'),
        if (canEdit)
          item('remove', Icons.delete_outline_rounded,
              'qc-remove-from-my-devices'),
      ],
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'connect':
        connect(context, p.id);
        break;
      case 'file':
        connect(context, p.id, isFileTransfer: true);
        break;
      case 'lock':
        _power(p, 'lock', 'Lock screen');
        break;
      case 'unlock':
        _unlock(p);
        break;
      case 'os-password':
        _askOsPassword(p);
        break;
      case 'restart':
        _power(p, 'restart', 'Restart');
        break;
      case 'shutdown':
        _power(p, 'shutdown', 'Shut down');
        break;
      case 'wake':
        _power(p, 'wake', 'Wake up remote device');
        break;
      case 'rename':
        _editRemark(p, canEdit);
        break;
      case 'add':
        _addToMine(p);
        break;
      case 'remove':
        _removeFromMine(p);
        break;
    }
  }

  Widget _hint(BuildContext context, String text) => Text(text,
          style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).textTheme.bodySmall?.color))
      .paddingSymmetric(horizontal: 14, vertical: 6);

  Widget _buildLoginHint(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _hint(context, translate('qc-login-tip')),
        ElevatedButton(onPressed: loginDialog, child: Text(translate('Login')))
            .paddingOnly(left: 14, top: 4, bottom: 8),
      ],
    );
  }

  IconData _platformIconData(String platform) {
    if (platform == kPeerPlatformMacOS) return Icons.apple;
    if (platform == kPeerPlatformLinux) return Icons.terminal_rounded;
    if (platform == kPeerPlatformAndroid) return Icons.android_rounded;
    if (platform.isEmpty) return Icons.devices_rounded;
    return Icons.window_rounded;
  }

  Widget _buildEmptyDetail(BuildContext context, bool loggedIn) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.devices_other_rounded,
            size: 56, color: MyTheme.accent.withOpacity(0.5)),
        const SizedBox(height: 12),
        Text(translate(loggedIn ? 'qc-select-device-tip' : 'qc-login-tip'),
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Theme.of(context).textTheme.bodySmall?.color)),
      ]).paddingAll(24),
    );
  }

  /// The selected device: its screen, what can be done with it, facts on request.
  Widget _buildStage(BuildContext context, Peer p, bool inAb) {
    final self = _isSelf(p);
    final online = self || _isOnline(p);
    final canEdit = inAb && gFFI.abModel.current.canWrite();
    final computer = p.platform != kPeerPlatformAndroid;
    final shot = _screens[p.id] ?? _thumbs[p.id];
    final Widget picture;
    if (self) {
      picture = QcNoPicture(
          large: true,
          icon: _platformIconData(p.platform),
          title: translate('qc-this-device'));
    } else if (!online) {
      final seen = _lastSeen(p);
      picture = QcNoPicture(
          large: true,
          title: translate('qc-not-on'),
          hint: [
            if (seen.isNotEmpty) seen,
            if (computer) translate('qc-wake-tip'),
          ].join('\n'));
    } else if (shot == null) {
      picture = QcNoPicture(
          large: true,
          icon: _platformIconData(p.platform),
          title: inAb ? translate('qc-thumb-loading') : '');
    } else if (shot.blank) {
      picture = QcNoPicture(
          large: true,
          icon: Icons.desktop_access_disabled_outlined,
          title: translate('qc-thumb-blank'),
          hint: translate('qc-thumb-blank-tip'));
    } else {
      picture = ColoredBox(
        color: const Color(0xFF111C19),
        child: Image.memory(shot.jpg,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true),
      );
    }
    QcAction power(IconData icon, String label, String action) => QcAction(
        icon, translate(label), () => _power(p, action, label),
        busy: _busy.contains('${p.id}/$action'));
    final waking = _busy.contains('${p.id}/wake');
    return QcStage(
      screen: QcScreen(
        onTap: self || !online ? null : () => connect(context, p.id),
        tooltip: self || !online ? null : translate('qc-thumb-click'),
        child: picture,
      ),
      name: _name(p),
      nameTrailing: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: QcIconButton(Icons.edit_outlined, translate('qc-edit-remark'),
            () => _editRemark(p, canEdit),
            size: 16),
      ),
      online: online,
      statusText: translate(online ? 'Online' : 'Offline'),
      facts: online ? _facts(p) : [QcFact(formatID(p.id))],
      actions: [
        if (online && !self)
          [
            QcAction(Icons.drive_file_move_outlined, translate('qc-file'),
                () => connect(context, p.id, isFileTransfer: true)),
            QcAction(Icons.terminal_outlined, translate('Terminal'),
                () => connect(context, p.id, isTerminal: true)),
            if (p.platform == kPeerPlatformWindows ||
                p.platform == kPeerPlatformLinux)
              QcAction(Icons.videocam_outlined, translate('qc-camera'),
                  () => connect(context, p.id, isViewCamera: true)),
          ],
        if (online && !self && computer)
          [
            if (_locked(p))
              QcAction(Icons.lock_open_outlined, translate('qc-unlock'),
                  () => _unlock(p),
                  busy: _busy.contains('${p.id}/unlock'))
            else
              power(Icons.lock_outlined, 'Lock screen', 'lock'),
            power(Icons.restart_alt_outlined, 'Restart', 'restart'),
            power(Icons.power_settings_new_outlined, 'Shut down', 'shutdown'),
          ],
        [
          if (!inAb && !self && gFFI.userModel.isLogin)
            QcAction(Icons.add_rounded, translate('qc-add'), () => _addToMine(p)),
          QcAction(
              _infoOpen ? Icons.expand_less_outlined : Icons.expand_more_outlined,
              translate('qc-info'),
              () => setState(() => _infoOpen = !_infoOpen),
              active: _infoOpen),
        ],
      ],
      mainButton: self
          ? QcMainButton(Icons.settings_outlined, translate('Settings'),
              DesktopTabPage.onAddSetting)
          : online || !computer
              ? QcMainButton(Icons.desktop_windows_outlined,
                  translate('Remote control'), () => connect(context, p.id))
              : QcMainButton(
                  Icons.power_settings_new_outlined,
                  translate('Wake up remote device'),
                  () => _power(p, 'wake', 'Wake up remote device'),
                  busy: waking),
      ratio: online && !self && shot != null
          ? qcJpegRatio(shot.jpg) ?? 16 / 9
          : 16 / 9,
      info: _infoOpen
          ? QcInfoPanel(
              title: translate('qc-info'),
              closeLabel: translate('Close'),
              onClose: () => setState(() => _infoOpen = false),
              child: _buildInfo(context, p, online))
          : null,
    );
  }

  /// CPU, memory, network, temperature in words; a colour only when something is wrong.
  List<QcFact> _facts(Peer p) {
    final st = _ips[p.id]?['stats'];
    if (st is! Map) return [QcFact(formatID(p.id))];
    double n(String k) => (st[k] as num?)?.toDouble() ?? 0;
    final cpu = n('cpu').clamp(0, 100).round();
    final mem = n('mem_total') > 0
        ? (n('mem') / n('mem_total') * 100).clamp(0, 100).round()
        : null;
    final temp = (st['temp'] as num?)?.round();
    final disk = n('disk_total') > 0 ? n('disk_free') / n('disk_total') : 1.0;
    final offAt = (st['off_at'] as num?)?.toInt();
    return [
      if (offAt != null)
        QcFact(
            '${_offTime(DateTime.fromMillisecondsSinceEpoch(offAt * 1000))} ${translate('qc-off-suffix')}',
            true,
            () => _planOff(p, 0),
            translate('qc-off-cancel')),
      QcFact('CPU $cpu%', cpu >= 90),
      if (mem != null) QcFact('${translate('qc-stat-mem')} $mem%', mem >= 90),
      QcFact('↓${_qcShortRate(n('rx'))} ↑${_qcShortRate(n('tx'))}'),
      if (temp != null) QcFact('$temp℃', temp >= 85),
      if (disk < 0.1)
        QcFact('${translate('qc-disk-left')} ${_qcGb(n('disk_free'))}G', true),
    ];
  }

  Widget _buildInfo(BuildContext context, Peer p, bool online) {
    final lanIp = _lanIp(p);
    final isLan = _isLan(p);
    final vpnClock = _vpnClock(p);
    final pub = _exitIp(p);
    final region = vpnClock != null
        ? '${vpnClock['exit_region'] ?? vpnClock['exit_cc'] ?? ''}'
        : _ips[p.id]?['region']?.toString() ?? '';
    final pubHint = [
      if (region.isNotEmpty) region,
      if (vpnClock != null)
        translate('qc-vpn-exit')
      else if (_ips[p.id]?['vpn'] == true)
        translate('qc-via-vpn'),
    ].join(' · ');
    // Qianchen Desk: hourly clock / time zone check reported by the device.
    final clock = _ips[p.id]?['clock'];
    var clockText = '';
    var clockHint = '';
    if (clock is Map) {
      final tzErr = '${clock['tz_err'] ?? ''}';
      final state = clock['vpn'] != true
          ? 'qc-clock-no-vpn'
          : tzErr.isNotEmpty
              ? 'qc-clock-tz-failed'
              : '${clock['applied'] ?? ''}'.isNotEmpty
                  ? 'qc-clock-follow'
                  : 'qc-clock-pending';
      clockText = '${clock['tz']}';
      final skew = clock['skew'];
      final fixed = clock['fixed'] is List
          ? (clock['fixed'] as List)
              .map((e) => translate('qc-clock-fix-$e'))
              .join('、')
          : '';
      clockHint = [
        translate(state),
        if (skew is num)
          '${translate('qc-clock-skew')} ${(skew.abs() / 1000).toStringAsFixed(1)} s',
        if (fixed.isNotEmpty) '${translate('qc-clock-fixed')}：$fixed',
        if (tzErr.isNotEmpty) tzErr,
      ].join(' · ');
    }
    final st = _ips[p.id]?['stats'];
    double n(String k) => st is Map ? (st[k] as num?)?.toDouble() ?? 0 : 0;
    Widget copy(String v) => QcIconButton(
        Icons.content_copy_outlined, translate('Copy'), () => _copy(v),
        size: 14, box: 24);
    final self = _isSelf(p);
    final server = gFFI.serverModel;
    final oneTime = self &&
        !bind.isOutgoingOnly() &&
        server.approveMode != 'click' &&
        server.verificationMethod != kUsePermanentPassword;
    return QcInfoGrid([
      QcInfoItem(translate('qc-device-id'), formatID(p.id),
          trailing: copy(p.id)),
      if (oneTime)
        QcInfoItem(
            translate('One-time Password'), server.serverPasswd.text,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              copy(server.serverPasswd.text),
              QcIconButton(Icons.refresh_rounded, translate('Refresh Password'),
                  () => bind.mainUpdateTemporaryPassword(),
                  size: 16, box: 24),
            ])),
      if (lanIp.isNotEmpty)
        QcInfoItem(translate('qc-lan-ip'), lanIp,
            hint: isLan ? translate('qc-lan-same-tip') : null,
            trailing: copy(lanIp)),
      if (pub.isNotEmpty)
        QcInfoItem(translate('qc-public-ip'), pub,
            hint: pubHint, trailing: copy(pub)),
      if (p.platform.isNotEmpty)
        QcInfoItem(translate('System'), p.platform,
            hint: [p.username, p.hostname].where((e) => e.isNotEmpty).join('@')),
      if (n('mem_total') > 0)
        QcInfoItem(translate('qc-stat-mem'),
            '${_qcGb(n('mem'))} / ${_qcGb(n('mem_total'))} G'),
      if (n('disk_total') > 0)
        QcInfoItem(translate('qc-disk-left'),
            '${_qcGb(n('disk_free'))} / ${_qcGb(n('disk_total'))} G'),
      if (clockText.isNotEmpty)
        QcInfoItem(translate('qc-clock'), clockText,
            hint: clockHint,
            trailing: online
                ? QcIconButton(Icons.sync_rounded, translate('qc-clock-apply'),
                    () => _clockApply(p),
                    size: 16, box: 24)
                : null),
      if (p.tags.isNotEmpty) QcInfoItem(translate('Tags'), p.tags.join('、')),
      if (p.note.isNotEmpty) QcInfoItem(translate('qc-note'), p.note),
    ]);
  }

  /// Ask the device to set time zone, region and time from its current VPN exit again.
  Future<void> _clockApply(Peer p) async {
    showToast(translate('qc-clock-apply-sent'));
    final err = await _serverCommand(p.id, 'clock_apply');
    if (!mounted) return;
    if (err.isEmpty) {
      showToast(translate('qc-clock-apply-ok'));
      Future.delayed(const Duration(seconds: 15), _fetchIps);
      Future.delayed(const Duration(seconds: 35), _fetchIps);
    } else {
      showToast(err == 'skip'
          ? translate('qc-clock-apply-old')
          : '${translate('Failed')}: ${translate(err)}');
    }
  }

  /// At its lock or logon screen right now (reported by Windows PCs from build 66 on).
  bool _locked(Peer p) => _ips[p.id]?['stats']?['locked'] == true;

  // The saved password did not open these: ask before typing it again, wrong ones lock accounts.
  final Set<String> _unlockFailed = {};

  /// Asks for the lock screen password of [p] and keeps it on this computer. "" if cancelled.
  Future<String> _askOsPassword(Peer p) async {
    final v = await qcAskOsPassword(gFFI.dialogManager, _name(p),
        bind.mainGetPeerOptionSync(id: p.id, key: 'os-password'));
    if (v == null) return '';
    await bind.mainSetPeerOption(id: p.id, key: 'os-password', value: v);
    _unlockFailed.remove(p.id);
    return v;
  }

  Future<void> _unlock(Peer p) async {
    if (_unlockFailed.contains(p.id) ||
        bind.mainGetPeerOptionSync(id: p.id, key: 'os-password').isEmpty) {
      if ((await _askOsPassword(p)).isEmpty) return;
    }
    if (!mounted) return;
    final key = '${p.id}/unlock';
    setState(() => _busy.add(key));
    final err = await bind.mainUnlockPeer(id: p.id);
    // The device tells with its next heartbeat (every 15 s).
    for (var i = 0; err.isEmpty && i < 9 && mounted && _locked(p); i++) {
      await Future.delayed(const Duration(seconds: 3));
      await _fetchIps();
    }
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err == 'Password Required') {
      showToast(translate('shutdown-password-required-tip'));
    } else if (err.isNotEmpty) {
      showToast('${translate('Failed')}: ${translate(err)}');
    } else if (_locked(p)) {
      _unlockFailed.add(p.id);
      showToast(translate('qc-unlock-failed'));
    } else {
      showToast(translate('qc-unlocked'));
    }
  }

  String _offTime(DateTime t) =>
      qcOffTime(t, DateTime.now(), translate('qc-tomorrow'));

  /// Seconds until the shutdown, 0 for now, null if cancelled.
  Future<int?> _askOffTime(Peer p) {
    const presets = {
      0: 'qc-off-now',
      30: 'qc-off-30m',
      60: 'qc-off-1h',
      120: 'qc-off-2h',
      -1: 'qc-off-custom',
    };
    var choice = 0;
    final hours = TextEditingController(text: '3');
    final minutes = TextEditingController(text: '0');
    return gFFI.dialogManager.show<int>((setState, close, context) {
      final mins = choice >= 0
          ? choice
          : (int.tryParse(hours.text) ?? 0) * 60 +
              (int.tryParse(minutes.text) ?? 0);
      final valid = choice == 0 || (mins >= 1 && mins <= 7 * 24 * 60);
      submit() {
        if (valid) close(mins * 60);
      }

      Widget option(int key, String label) {
        final on = choice == key;
        return Semantics(
          selected: on,
          child: Material(
            color: on ? MyTheme.accent : Theme.of(context).hoverColor,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => setState(() => choice = key),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: on ? Colors.white : null)),
                ),
              ),
            ),
          ),
        );
      }

      Widget number(TextEditingController c, String unit) =>
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 64,
              child: TextField(
                controller: c,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                textAlign: TextAlign.center,
                decoration: const InputDecoration(isDense: true),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Text(translate(unit)),
            const SizedBox(width: 16),
          ]);
      return CustomAlertDialog(
        title: Text('${translate('Shut down')} · ${_name(p)}'),
        content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 460,
                child: Row(children: [
                  for (final e in presets.entries) ...[
                    if (e.key != 0) const SizedBox(width: 6),
                    Expanded(child: option(e.key, translate(e.value))),
                  ],
                ]),
              ),
              if (choice < 0) ...[
                const SizedBox(height: 14),
                Row(children: [
                  number(hours, 'qc-hours'),
                  number(minutes, 'qc-minutes'),
                ]),
              ],
              const SizedBox(height: 16),
              Text(
                  !valid
                      ? translate('qc-off-range')
                      : choice == 0
                          ? translate('qc-off-now-tip')
                          : '${_offTime(DateTime.now().add(Duration(minutes: mins)))} ${translate('qc-off-suffix')}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(translate('qc-off-lost-tip'),
                  style: const TextStyle(fontSize: 13)),
            ]),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton(choice == 0 ? 'qc-off-do-now' : 'qc-off-do-plan',
              onPressed: valid ? submit : null),
        ],
        onCancel: close,
        onSubmit: submit,
      );
    });
  }

  /// Windows on the device counts down by itself; 0 takes a planned shutdown back.
  Future<void> _planOff(Peer p, int secs) async {
    if (!gFFI.userModel.isLogin) {
      showToast(translate('qc-login-tip'));
      return;
    }
    final key = '${p.id}/shutdown';
    setState(() => _busy.add(key));
    final err = await _serverCommand(
        p.id, secs > 0 ? 'shutdown_in' : 'shutdown_cancel',
        secs: secs);
    await _fetchIps();
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err.isEmpty) {
      showToast(secs > 0
          ? '${_offTime(DateTime.now().add(Duration(seconds: secs)))} ${translate('qc-off-suffix')}'
          : translate('qc-off-cancelled'));
    } else {
      // Never a direct connection instead: that one shuts down at once.
      showToast(err == 'skip'
          ? translate('qc-off-needs-update')
          : '${translate('Failed')}: ${translate(err)}');
    }
  }

  Future<void> _power(Peer p, String action, String label) async {
    if (action == 'shutdown' && p.platform == kPeerPlatformWindows) {
      final secs = await _askOffTime(p);
      if (secs == null || !mounted) return;
      if (secs > 0) return _planOff(p, secs);
    } else if (action == 'restart' || action == 'shutdown') {
      final ok = await gFFI.dialogManager.show<bool>(
          (setState, close, context) => CustomAlertDialog(
                title: Text(translate(label)),
                content: Text(translate(action == 'restart'
                        ? 'Are you sure you want to restart'
                        : 'Are you sure you want to shut down') +
                    ' ${_name(p)} (${formatID(p.id)}) ?'),
                actions: [
                  dialogButton('Cancel', onPressed: close, isOutline: true),
                  dialogButton('OK', onPressed: () => close(true)),
                ],
                onCancel: close,
                onSubmit: () => close(true),
              ));
      if (ok != true) return;
    }
    final key = '${p.id}/$action';
    setState(() => _busy.add(key));
    String err = 'skip';
    if (action != 'wake') err = await _serverCommand(p.id, action);
    if (err == 'skip') {
    switch (action) {
      case 'lock':
        err = await bind.mainLockPeer(id: p.id);
        break;
      case 'restart':
        err = await bind.mainRestartPeer(id: p.id);
        break;
      case 'shutdown':
        err = await bind.mainShutdownPeer(id: p.id);
        break;
      default:
        err = await bind.mainWakePeer(id: p.id);
    }
    }
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err.isEmpty) {
      showToast(translate(action == 'wake' ? 'wake-sent-tip' : 'Done'));
      if (action == 'shutdown') {
        Future.delayed(const Duration(seconds: 10), _queryOnlines);
      }
    } else if (err == 'Password Required') {
      showToast(translate('shutdown-password-required-tip'));
    } else {
      showToast('${translate('Failed')}: ${translate(err)}');
    }
  }

  /// Lock, restart or shut down through the server with the signed-in account, so no
  /// device password is needed. Returns "" on success, an error, or 'skip' to fall
  /// back to a direct connection (not signed in, no permission, older device).
  Future<String> _serverCommand(String id, String action, {int secs = 0}) async {
    if (!gFFI.userModel.isLogin) return 'skip';
    try {
      final api = '${await bind.mainGetApiServer()}/qc-api/peer-cmd';
      final headers = getHttpHeaders();
      headers['Content-Type'] = 'application/json';
      final resp = await http.post(Uri.parse(api),
          headers: headers,
          body: jsonEncode({
            'peer_id': id,
            'action': action,
            if (secs > 0) 'secs': secs,
          }));
      final body = jsonDecode(decode_http_response(resp));
      if (resp.statusCode == 409) return 'qc-device-offline';
      if (body is! Map || body['code'] != 0) return 'skip';
      final cid = body['data']['cid'];
      // The device picks the command up with its next heartbeat (every 15 s).
      for (var i = 0; i < 20; i++) {
        await Future.delayed(const Duration(seconds: 2));
        final r = await http.get(Uri.parse('$api?cid=$cid'), headers: headers);
        final d = jsonDecode(decode_http_response(r));
        final data = d is Map ? d['data'] : null;
        final status = data is Map ? data['status'] : null;
        if (status == 'ok') return '';
        if (status == 'failed') {
          final msg = '${data!['msg']}';
          return msg.startsWith('unknown action') ? 'skip' : msg;
        }
        if (status == 'expired') return 'qc-cmd-timeout';
        // Restart and shut down act a few seconds after the device acknowledges.
        if (status == 'delivered' &&
            !action.startsWith('shutdown_') &&
            action != 'lock' &&
            i >= 3) return '';
      }
      return 'qc-cmd-timeout';
    } catch (e) {
      debugPrint('peer-cmd: $e');
      return 'skip';
    }
  }

  /// Scheduled power on / off per tag ("*" = every device). Runs on the server.
  Future<void> _editSchedules() async {
    Map data;
    try {
      data = (await _qcApi('schedule')) as Map? ?? {};
    } catch (e) {
      showToast('$e');
      return;
    }
    final groups = ['*', ...gFFI.abModel.currentAbTags.toList()];
    final cfg = <String, Map<String, dynamic>>{
      for (final g in groups)
        g: {
          'enabled': data[g]?['enabled'] == true,
          'on': data[g]?['on'] ?? '',
          'off': data[g]?['off'] ?? '',
          'days': List<int>.from(data[g]?['days'] ?? [1, 2, 3, 4, 5, 6, 7]),
        }
    };
    final times = [
      '',
      for (var h = 0; h < 24; h++)
        for (final m in ['00', '30']) '${h.toString().padLeft(2, '0')}:$m'
    ];
    const dayNames = ['一', '二', '三', '四', '五', '六', '日'];
    gFFI.dialogManager.show((setState, close, context) {
      Widget timeBox(String g, String key) => DropdownButton<String>(
            value: cfg[g]![key] as String,
            isDense: true,
            items: times
                .map((t) => DropdownMenuItem(
                    value: t,
                    child: Text(t.isEmpty ? translate('qc-not-set') : t,
                        style: const TextStyle(fontSize: 13))))
                .toList(),
            onChanged: (v) => setState(() => cfg[g]![key] = v ?? ''),
          );
      Widget row(String g) {
        final c = cfg[g]!;
        final days = c['days'] as List<int>;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(4, 4, 10, 8),
          decoration: BoxDecoration(
            color: Theme.of(context).hoverColor.withOpacity(0.4),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Checkbox(
                  value: c['enabled'] as bool,
                  onChanged: (v) => setState(() => c['enabled'] = v == true)),
              Text(g == '*' ? translate('qc-all-devices') : g,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('${translate('qc-power-on-at')} ', style: const TextStyle(fontSize: 13)),
              timeBox(g, 'on'),
              const SizedBox(width: 14),
              Text('${translate('qc-power-off-at')} ', style: const TextStyle(fontSize: 13)),
              timeBox(g, 'off'),
            ]),
            Wrap(spacing: 4, children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text('周${dayNames[d - 1]}', style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  selected: days.contains(d),
                  selectedColor: MyTheme.accent.withOpacity(0.18),
                  showCheckmark: false,
                  onSelected: (on) => setState(() => on ? days.add(d) : days.remove(d)),
                ),
            ]).paddingOnly(left: 12),
          ]),
        );
      }

      submit() async {
        try {
          await _qcApi('schedule', body: {'schedules': cfg});
          close();
          showToast(translate('Successful'));
        } catch (e) {
          showToast('$e');
        }
      }

      return CustomAlertDialog(
        title: Text(translate('qc-schedule')),
        content: SizedBox(
          width: 560,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(translate('qc-schedule-tip'),
                style: TextStyle(fontSize: 12, color: Theme.of(context).textTheme.bodySmall?.color)),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: SingleChildScrollView(child: Column(children: groups.map(row).toList())),
            ),
          ]),
        ),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onCancel: close,
        onSubmit: submit,
      );
    });
  }

  /// WeChat alerts through PushPlus or Server酱; sent by the server.
  Future<void> _editAlerts() async {
    Map data;
    try {
      data = (await _qcApi('alerts')) as Map? ?? {};
    } catch (e) {
      showToast('$e');
      return;
    }
    var provider = data['provider'] == 'serverchan' ? 'serverchan' : 'pushplus';
    final token = TextEditingController(text: data['token']?.toString() ?? '');
    final opts = {
      'offline': data.isEmpty || data['offline'] == true,
      'cpu': data.isEmpty || data['cpu'] == true,
      'disk': data.isEmpty || data['disk'] == true,
    };
    Map<String, dynamic> body() =>
        {'provider': provider, 'token': token.text.trim(), ...opts};
    gFFI.dialogManager.show((setState, close, context) {
      final muted = Theme.of(context).textTheme.bodySmall?.color;
      submit() async {
        try {
          await _qcApi('alerts', body: body());
          close();
          showToast(translate('Successful'));
        } catch (e) {
          showToast('$e');
        }
      }

      Widget check(String key, String label) => CheckboxListTile(
            value: opts[key],
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(translate(label), style: const TextStyle(fontSize: 13)),
            onChanged: (v) => setState(() => opts[key] = v == true),
          );
      return CustomAlertDialog(
        title: Text(translate('qc-alerts')),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              ChoiceChip(
                  label: const Text('PushPlus'),
                  selected: provider == 'pushplus',
                  onSelected: (_) => setState(() => provider = 'pushplus')),
              const SizedBox(width: 8),
              ChoiceChip(
                  label: const Text('Server酱'),
                  selected: provider == 'serverchan',
                  onSelected: (_) => setState(() => provider = 'serverchan')),
            ]),
            const SizedBox(height: 6),
            Text(translate(provider == 'pushplus' ? 'qc-pushplus-tip' : 'qc-serverchan-tip'),
                style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 8),
            TextField(
              controller: token,
              decoration: InputDecoration(
                  isDense: true,
                  hintText: translate(provider == 'pushplus' ? 'qc-pushplus-token' : 'qc-serverchan-key')),
            ),
            const SizedBox(height: 10),
            check('offline', 'qc-alert-offline'),
            check('cpu', 'qc-alert-cpu'),
            check('disk', 'qc-alert-disk'),
          ]),
        ),
        actions: [
          dialogButton('qc-send-test', isOutline: true, onPressed: () async {
            try {
              await _qcApi('alerts/test', body: body());
              showToast(translate('qc-test-sent'));
            } catch (e) {
              showToast('$e');
            }
          }),
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onCancel: close,
        onSubmit: submit,
      );
    });
  }

  /// Remark name (alias) for any device; the note is kept in the address book.
  void _editRemark(Peer p, bool canEditAb) {
    final alias = TextEditingController(text: p.alias);
    final note = TextEditingController(text: p.note);
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        final newAlias = alias.text.trim();
        final newNote = note.text.trim();
        close();
        final inAb = gFFI.abModel.currentAbPeers.any((e) => e.id == p.id);
        if (!inAb && gFFI.userModel.isLogin && gFFI.abModel.current.canWrite()) {
          // Keep the name in the account so every signed-in computer sees it.
          await gFFI.abModel.addIdToCurrent(
              p.id, newAlias, '', _tag.isEmpty ? [] : [_tag], newNote);
        }
        if (newAlias != p.alias) {
          if (canEditAb) {
            await gFFI.abModel.changeAlias(id: p.id, alias: newAlias);
          }
          await bind.mainSetPeerAlias(id: p.id, alias: newAlias);
          bind.mainLoadRecentPeers();
        }
        if (canEditAb && newNote != p.note) {
          await gFFI.abModel.changeNote(id: p.id, note: newNote);
        }
        showToast(translate('Successful'));
      }

      return CustomAlertDialog(
        title: Text(translate('qc-edit-remark')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(translate('qc-remark-name'),
                style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 6),
            TextField(
              controller: alias,
              autofocus: true,
              decoration: InputDecoration(
                  hintText: p.hostname.isNotEmpty ? p.hostname : formatID(p.id)),
            ),
            if (canEditAb) ...[
              const SizedBox(height: 14),
              Text(translate('qc-note'), style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              TextField(
                controller: note,
                minLines: 2,
                maxLines: 4,
                decoration:
                    InputDecoration(hintText: translate('qc-note-hint')),
              ),
            ],
          ],
        ).paddingOnly(top: 4),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onCancel: close,
        onSubmit: submit,
      );
    });

  }
}
