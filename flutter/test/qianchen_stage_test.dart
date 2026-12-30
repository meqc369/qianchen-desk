import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/desktop/widgets/qianchen_stage.dart';
import 'package:flutter_test/flutter_test.dart';

// QC_SHOT_DIR=/some/dir renders PNGs there (QC_SHOT_A / QC_SHOT_B: pictures to use as screens).
final _dir = Platform.environment['QC_SHOT_DIR'];

Uint8List? _pic(String name) {
  final p = Platform.environment[name];
  return p == null ? null : File(p).readAsBytesSync();
}

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files.where((f) => File(f).existsSync())) {
    l.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
  }
  await l.load();
}

Widget _window(
    {required bool dark,
    required bool online,
    int count = 2,
    bool info = false,
    String name = '5070',
    Uint8List? a,
    Uint8List? b}) {
  const names = [
    '5070',
    '中文战争拆解',
    'if they were us',
    'the full file',
    '日文历史',
    '1060小任',
    '中文科普'
  ];
  const offline = [
    ['if they were us', '19 分钟前'],
    ['英文城市发展史（德文睡前宇宙）', '今天 08:51'],
    ['日文历史', '昨天 23:01'],
    ['Iron & Oath（工控）', '昨天 22:59'],
  ];
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
        useMaterial3: false),
    home: Scaffold(
      body: Builder(builder: (context) {
        final c = QcStageColors.of(context);
        Widget tile(int i) => QcScreenTile(
            jpg: i.isEven ? a : b,
            placeholder: Icons.window_rounded,
            name: names[i],
            idText: '90 242 647',
            selected: online && i == 0,
            compact: count > 3,
            onTap: () {});
        return Stack(children: [
          Positioned.fill(child: QcAmbient(jpg: online ? a : null)),
          Column(children: [
            const SizedBox(height: 28),
            Expanded(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: kQcRailWidth,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: ListView(children: [
                        const SizedBox(height: 58),
                        QcRailHeader(
                            text: '在线',
                            count: count,
                            dot: c.online,
                            actions: [
                              QcIconButton(Icons.grid_view_outlined, '', () {}),
                              QcIconButton(
                                  Icons.more_horiz_outlined, '', () {}),
                            ]),
                        if (count > 3)
                          Wrap(children: [
                            for (var i = 0; i < count; i++)
                              SizedBox(width: 126, child: tile(i))
                          ])
                        else
                          for (var i = 0; i < count; i++) tile(i),
                        QcRailHeader(
                            text: '离线',
                            count: 13,
                            expanded: !online,
                            onTap: () {}),
                        if (!online)
                          for (final o in offline)
                            QcOfflineRow(
                                name: o[0],
                                when: o[1],
                                selected: o[0] == '日文历史',
                                onTap: () {}),
                      ]),
                    ),
                    Expanded(
                      child: QcStage(
                        screen: QcScreen(
                            onTap: online ? () {} : null,
                            child: !online
                                ? const QcNoPicture(
                                    large: true,
                                    title: '没有开机',
                                    hint: '昨天 23:01在线')
                                : a == null
                                    ? const QcNoPicture(
                                        large: true, title: '正在获取画面…')
                                    : Image.memory(a,
                                        fit: info
                                            ? BoxFit.cover
                                            : BoxFit.contain,
                                        alignment: info
                                            ? Alignment.topCenter
                                            : Alignment.center)),
                        name: online ? name : '日文历史',
                        nameTrailing: QcIconButton(
                            Icons.edit_outlined, '', () {},
                            size: 16),
                        online: online,
                        statusText: online ? '在线' : '离线',
                        facts: online
                            ? const [
                                QcFact('CPU 4%'),
                                QcFact('内存 27%'),
                                QcFact('↓12K ↑11K'),
                                QcFact('28℃'),
                                QcFact('系统盘剩余 12G', true)
                              ]
                            : const [QcFact('437 712 660')],
                        actions: [
                          if (online) ...[
                            [
                              QcAction(
                                  Icons.drive_file_move_outlined, '文件', () {}),
                              QcAction(Icons.terminal_outlined, '终端', () {}),
                              QcAction(Icons.videocam_outlined, '摄像头', () {}),
                            ],
                            [
                              QcAction(Icons.lock_outlined, '锁屏', () {}),
                              QcAction(Icons.restart_alt_outlined, '重启', () {}),
                              QcAction(Icons.power_settings_new_outlined, '关机',
                                  () {}),
                            ],
                          ],
                          [
                            QcAction(Icons.expand_more_outlined, '信息', () {},
                                active: info)
                          ],
                        ],
                        mainButton: online
                            ? QcMainButton(
                                Icons.desktop_windows_outlined, '远程控制', () {})
                            : QcMainButton(Icons.power_settings_new_outlined,
                                '远程开机', () {}),
                        info: !info
                            ? null
                            : const QcInfoGrid([
                                QcInfoItem('设备代码', '90 242 647'),
                                QcInfoItem('出口 IP', '38.49.38.96',
                                    hint: '美国 · VPN 落地'),
                                QcInfoItem('时间时区', 'Pacific Standard Time',
                                    hint: '已按 VPN 落地设置 · 时间误差 0.2 s'),
                                QcInfoItem('系统', 'Windows',
                                    hint: 'Administrator@pc-20261219rfij'),
                              ]),
                      ),
                    ),
                  ]),
            ),
          ]),
        ]);
      }),
    ),
  );
}

Future<void> _pump(WidgetTester t, String shot, Size size, Widget w) async {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  debugDisableShadows = _dir == null;
  addTearDown(t.view.reset);
  final key = GlobalKey();
  await t.runAsync(() async {
    await t.pumpWidget(RepaintBoundary(key: key, child: w));
    for (final e in find.byType(Image).evaluate().toList()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump(const Duration(seconds: 1));
  await t.pump(const Duration(seconds: 1));
  expect(t.takeException(), isNull, reason: shot);
  if (_dir == null) return;
  debugDisableShadows = true; // the framework checks it is back to the default
  await t.runAsync(() async {
    final img =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$shot.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  // Real shadows in the pictures.
  debugDisableShadows = _dir == null;
  setUpAll(() async {
    await _font('Manrope', [
      for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Manrope-$w.ttf'
    ]);
    if (_dir == null) return;
    await _font('PingFang SC', ['/System/Library/Fonts/STHeiti Medium.ttc']);
    await _font('MaterialIcons', [Platform.environment['QC_ICONS'] ?? '']);
  });

  final a = _pic('QC_SHOT_A'), b = _pic('QC_SHOT_B');
  const full = Size(1512, 870), min = Size(960, 640);

  testWidgets('light, dark, offline, many devices', (t) async {
    await _pump(
        t, 'light', full, _window(dark: false, online: true, a: a, b: b));
    await _pump(t, 'dark', full, _window(dark: true, online: true, a: a, b: b));
    await _pump(
        t, 'offline', full, _window(dark: false, online: false, a: a, b: b));
    await _pump(t, 'many', full,
        _window(dark: false, online: true, count: 7, a: a, b: b));
  });

  testWidgets('nothing overflows in the smallest window or with long names',
      (t) async {
    const long = '英文城市发展史（德文睡前宇宙）第二工作室剪辑电脑';
    await _pump(t, 'small', min,
        _window(dark: false, online: true, count: 7, name: long, a: a, b: b));
    await _pump(t, 'small_info', min,
        _window(dark: true, online: true, info: true, a: a, b: b));
    await _pump(t, 'info', full,
        _window(dark: false, online: true, info: true, name: long, a: a, b: b));
    await _pump(t, 'wide', const Size(2560, 1300),
        _window(dark: false, online: true, a: a, b: b));
  });
}
