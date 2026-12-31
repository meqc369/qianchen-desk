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
    bool planned = false, // locked, with a shutdown ahead
    String name = '5070',
    Uint8List? a,
    Uint8List? b}) {
  final tall = _pic('QC_SHOT_TALL');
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
            jpg: i == 3 ? null : i == 4 ? tall : i.isEven ? a : b,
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
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      child: QcFadeEdges(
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
                          Padding(
                            padding: const EdgeInsets.fromLTRB(5, 0, 5, 8),
                            child: Wrap(children: [
                              for (var i = 0; i < count; i++)
                                SizedBox(width: 126, child: tile(i))
                            ]),
                          )
                        else
                          for (var i = 0; i < count; i++)
                            Padding(
                                padding: const EdgeInsets.fromLTRB(5, 0, 5, 8),
                                child: tile(i)),
                        QcRailHeader(
                            text: '离线',
                            count: 13,
                            expanded: !online || info,
                            onTap: () {}),
                        if (!online || info)
                          for (final o in [...offline, ...offline, ...offline])
                            QcOfflineRow(
                                name: o[0],
                                when: o[1],
                                selected: !online && o[0] == '日文历史',
                                onTap: () {}),
                      ])),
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
                                    : Image.memory(a, fit: BoxFit.contain)),
                        ratio: online && a != null
                            ? qcJpegRatio(a) ?? 16 / 9
                            : 16 / 9,
                        name: online ? name : '日文历史',
                        nameTrailing: QcIconButton(
                            Icons.edit_outlined, '', () {},
                            size: 16),
                        online: online,
                        statusText: online ? '在线' : '离线',
                        facts: online
                            ? [
                                if (planned)
                                  QcFact('明天 01:30 关机', true, () {}, '取消定时关机'),
                                const QcFact('CPU 4%'),
                                const QcFact('内存 27%'),
                                const QcFact('↓12K ↑11K'),
                                const QcFact('28℃'),
                                const QcFact('系统盘剩余 12G', true)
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
                              planned
                                  ? QcAction(
                                      Icons.lock_open_outlined, '解锁', () {})
                                  : QcAction(Icons.lock_outlined, '锁屏', () {}),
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
                            : QcInfoPanel(
                                title: '信息',
                                closeLabel: '关闭',
                                onClose: () {},
                                child: QcInfoGrid([
                                  for (final f in const [
                                    ['设备代码', '390 964 808', '', 'c'],
                                    ['局域网 IP', '192.168.0.100', '', 'c'],
                                    [
                                      '出口 IP',
                                      '38.60.91.193',
                                      '美国 · VPN 落地',
                                      'c'
                                    ],
                                    [
                                      '系统',
                                      'Windows',
                                      'Administrator@pc-202611191717',
                                      ''
                                    ],
                                    ['内存', '2.3 / 7.9 G', '', ''],
                                    ['系统盘剩余', '95.0 / 119.2 G', '', ''],
                                    [
                                      '时间时区',
                                      'Pacific Standard Time',
                                      '已按 VPN 落地设置 · 时间误差 3.5 s',
                                      'c'
                                    ],
                                    ['标签', '家里', '', ''],
                                  ])
                                    QcInfoItem(f[0], f[1],
                                        hint: f[2],
                                        trailing: f[3].isEmpty
                                            ? null
                                            : QcIconButton(
                                                Icons.content_copy_outlined,
                                                '',
                                                () {},
                                                size: 14,
                                                box: 24)),
                                ])),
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

  Uint8List jpeg(int w, int h) => Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, //
        0xFF, 0xC0, 0, 17, 8, h >> 8, h & 255, w >> 8, w & 255, 3, 0, 0, 0
      ]);

  test('screen proportions come from the JPEG header', () {
    expect(qcJpegRatio(jpeg(1920, 1080)), closeTo(16 / 9, 1e-9));
    expect(qcJpegRatio(jpeg(1280, 1024)), closeTo(1.25, 1e-9));
    expect(qcJpegRatio(Uint8List.fromList([1, 2, 3])), isNull);
    expect(qcJpegRatio(jpeg(0, 0)), isNull);
  });

  testWidgets('a 16:10 or 5:4 screen fits its cell in the narrowest grid',
      (t) async {
    for (final j in [jpeg(1920, 1200), jpeg(1280, 1024)]) {
      await t.pumpWidget(MaterialApp(
          home: Center(
              child: SizedBox(
                  width: 227,
                  height: 227 / kQcGridCellRatio,
                  child: QcScreenTile(
                      jpg: j,
                      placeholder: Icons.window_rounded,
                      name: '5070 中文',
                      idText: '90 242 647',
                      selected: false,
                      compact: false,
                      onTap: () {})))));
      await t.pump();
      expect(t.takeException(), isNull);
    }
  });

  test('the time of a planned shutdown', () {
    final now = DateTime(2026, 12, 31, 22, 40);
    String at(DateTime t) => qcOffTime(t, now, '明天');
    expect(at(DateTime(2026, 12, 31, 23, 30)), '23:30');
    expect(at(DateTime(2027, 1, 1, 1, 5)), '明天 01:05');
    expect(at(DateTime(2027, 1, 3, 8, 0)), '1-3 08:00');
  });

  testWidgets('a planned shutdown can be taken back from the status line',
      (t) async {
    var cleared = 0;
    t.view.physicalSize = full;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: QcStage(
                screen: const SizedBox(),
                name: '5070',
                online: true,
                statusText: '在线',
                facts: [
                  QcFact('23:30 关机', true, () => cleared++, '取消定时关机'),
                  const QcFact('CPU 4%'),
                ],
                actions: const [],
                mainButton: const SizedBox()))));
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    await t.tap(find.byIcon(Icons.close_rounded));
    expect(cleared, 1);
  });

  test('a picture of one colour counts as blank', () {
    Uint8List px(List<int> last) => Uint8List.fromList([
          for (var i = 0; i < 63; i++) ...[1, 72, 126, 255],
          ...last
        ]);
    expect(qcBlank(px([1, 72, 126, 255])), isTrue);
    expect(qcBlank(px([2, 71, 128, 255])), isTrue);
    expect(qcBlank(px([240, 240, 240, 255])), isFalse);
    expect(qcBlank(Uint8List(0)), isFalse);
  });

  testWidgets('screens of any shape get the same frame', (t) async {
    Widget tile(int w, int h) => SizedBox(
        width: 126,
        child: QcScreenTile(
            jpg: jpeg(w, h),
            placeholder: Icons.window_rounded,
            name: '$w',
            idText: '',
            selected: false,
            compact: true,
            onTap: () {}));
    await t.pumpWidget(MaterialApp(
        home: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [tile(1920, 1080), tile(1280, 1024), tile(3440, 1440)])));
    await t.pump();
    final y = t.getTopLeft(find.text('1920')).dy;
    expect(t.getTopLeft(find.text('1280')).dy, y);
    expect(t.getTopLeft(find.text('3440')).dy, y);
  });

  testWidgets('names in Chinese and in digits sit on one line', (t) async {
    Widget tile(String n) => SizedBox(
        width: 126,
        child: QcScreenTile(
            placeholder: Icons.window_rounded,
            name: n,
            idText: '',
            selected: false,
            compact: true,
            onTap: () {}));
    await t.pumpWidget(MaterialApp(
        home: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [tile('5070'), tile('中文战争拆解')])));
    double baseline(String n) {
      final r = t.renderObject<RenderBox>(find.text(n));
      return r.localToGlobal(Offset.zero).dy +
          r.getDryBaseline(r.constraints, TextBaseline.alphabetic)!;
    }

    expect(baseline('5070'), closeTo(baseline('中文战争拆解'), 0.01));
  });

  test('the ground keeps its lightness and ignores colourless screens', () {
    final ground = QcStageColors.light.ground;
    Uint8List fill(int r, int g, int b) => Uint8List.fromList([
          for (var i = 0; i < 64; i++) ...[r, g, b, 255]
        ]);
    expect(qcTint(ground, fill(255, 255, 255)), ground);
    expect(qcTint(ground, fill(90, 90, 90)), ground);
    for (final p in [fill(200, 30, 30), fill(20, 60, 200), fill(10, 40, 20)]) {
      final t = qcTint(ground, p);
      expect(t, isNot(ground));
      expect(HSLColor.fromColor(t).lightness,
          closeTo(HSLColor.fromColor(ground).lightness, 0.02));
    }
  });

  testWidgets('light, dark, offline, many devices', (t) async {
    await _pump(
        t, 'light', full, _window(dark: false, online: true, a: a, b: b));
    await _pump(t, 'dark', full, _window(dark: true, online: true, a: a, b: b));
    await _pump(t, 'planned', full,
        _window(dark: false, online: true, planned: true, a: a, b: b));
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
    await _pump(
        t,
        'small_planned',
        min,
        _window(
            dark: false, online: true, planned: true, name: long, a: a, b: b));
    await _pump(t, 'info', full,
        _window(dark: false, online: true, info: true, name: long, a: a, b: b));
    for (final n in ['QC_SHOT_TALL', 'QC_SHOT_ULTRA']) {
      final p = _pic(n);
      if (p == null) continue;
      await _pump(t, n.substring(8).toLowerCase(), full,
          _window(dark: false, online: true, a: p, b: b));
    }
    await _pump(t, 'wide', const Size(2560, 1300),
        _window(dark: false, online: true, a: a, b: b));
  });
}
