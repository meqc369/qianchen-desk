// Qianchen Desk: the main window. Left: devices (online ones as live screens). Right: the
// selected device's screen with its actions underneath, on a ground tinted by that screen.
// Only depends on Flutter, so it can be rendered in a plain widget test without the Rust side.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'qianchen_style.dart';

class QcStageColors {
  final bool dark;
  final Color ground, rail, veil, ink, muted, field, hover, button, onButton;
  final Color online, offline, warn, shadow;
  final double ambient;
  const QcStageColors._(
      this.dark,
      this.ground,
      this.rail,
      this.veil,
      this.ink,
      this.muted,
      this.field,
      this.hover,
      this.button,
      this.onButton,
      this.online,
      this.offline,
      this.warn,
      this.shadow,
      this.ambient);

  static const light = QcStageColors._(
      false,
      Color(0xFFE9F0EE),
      Color(0x8CF4F8F7),
      Color(0x00000000),
      Color(0xFF10231F),
      Color(0xFF445752),
      Color(0x9EFFFFFF),
      Color(0x12102A24),
      Color(0xFF0C3A30),
      Color(0xFFF3FBF8),
      Color(0xFF16AE6B),
      Color(0xFF8B9693),
      Color(0xFFB4530F),
      Color(0x6B0A2A2C),
      0.42);
  static const dark_ = QcStageColors._(
      true,
      Color(0xFF0D1513),
      Color(0xB30D1513),
      Color(0x990A110F),
      Color(0xFFE6F0ED),
      Color(0xFFA1AFAB),
      Color(0x14FFFFFF),
      Color(0x17FFFFFF),
      Color(0xFFC2EBDB),
      Color(0xFF0A2A22),
      Color(0xFF43D38E),
      Color(0xFF6E7976),
      Color(0xFFF0A860),
      Color(0xCC000504),
      0.85);

  static QcStageColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark_ : light;
}

TextStyle qcText(double size, Color color,
        {FontWeight weight = FontWeight.w500,
        double? height,
        double? spacing}) =>
    TextStyle(
        fontFamily: kQcFont,
        fontFamilyFallback: kQcFontFallback,
        fontSize: size,
        height: height,
        letterSpacing: spacing ?? 0,
        color: color,
        fontWeight: weight,
        fontFeatures: const [ui.FontFeature.tabularFigures()]);

/// Width of the device column. Its tint is part of [QcAmbient], so it reaches the top edge.
const double kQcRailWidth = 276;

/// The remote screen's own colours, very soft, behind everything.
class QcAmbient extends StatelessWidget {
  final Uint8List? jpg;
  const QcAmbient({super.key, this.jpg});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(color: c.ground),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 700),
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current]),
          child: jpg == null
              ? const SizedBox.shrink()
              : ClipRect(
                  key: ValueKey(jpg.hashCode),
                  child: CustomPaint(
                    foregroundPainter: c.dark ? null : _KeepLight(c.ground),
                    child: Opacity(
                      opacity: c.ambient,
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                            sigmaX: 90, sigmaY: 90, tileMode: TileMode.clamp),
                        // A few pixels are enough: it is blurred away anyway.
                        child: Image.memory(jpg!,
                            fit: BoxFit.cover,
                            cacheWidth: 48,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink()),
                      ),
                    ),
                  ),
                ),
        ),
        Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: kQcRailWidth, child: ColoredBox(color: c.rail)),
          Expanded(child: ColoredBox(color: c.veil)),
        ]),
      ]),
    );
  }
}

/// Light theme: take the hue of the screen but keep the ground's own lightness, so a dark
/// screen does not turn the window grey.
class _KeepLight extends CustomPainter {
  final Color ground;
  _KeepLight(this.ground);
  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = ground
        ..blendMode = BlendMode.luminosity);
  @override
  bool shouldRepaint(_KeepLight old) => old.ground != ground;
}

/// Button feedback shared by every quiet control: hover tint, focus ring, tooltip.
class QcTap extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final String? tooltip;
  final String? semantics;
  final double radius;
  final Color? color;
  final bool selected;
  const QcTap(
      {super.key,
      required this.child,
      this.onTap,
      this.onDoubleTap,
      this.onSecondaryTapDown,
      this.tooltip,
      this.semantics,
      this.radius = 10,
      this.color,
      this.selected = false});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    Widget w = Material(
      color: color ?? Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        hoverColor: c.hover,
        focusColor: c.ink.withOpacity(0.16),
        highlightColor: c.hover,
        splashFactory: NoSplash.splashFactory,
        mouseCursor:
            onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onSecondaryTapDown: onSecondaryTapDown,
        child: child,
      ),
    );
    w = Semantics(
        button: true,
        selected: selected,
        label: semantics ?? tooltip,
        child: w);
    return tooltip == null
        ? w
        : Tooltip(
            message: tooltip!,
            excludeFromSemantics: true,
            waitDuration: const Duration(milliseconds: 500),
            child: w);
  }
}

class QcIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  const QcIconButton(this.icon, this.tooltip, this.onTap,
      {super.key, this.size = 19});

  @override
  Widget build(BuildContext context) => QcTap(
        tooltip: tooltip,
        onTap: onTap,
        radius: 8,
        child: SizedBox(
            width: 30,
            height: 30,
            child:
                Icon(icon, size: size, color: QcStageColors.of(context).muted)),
      );
}

class QcDot extends StatelessWidget {
  final Color color;
  const QcDot(this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color));
}

/// "在线 2" / "离线 13" above a group of devices.
class QcRailHeader extends StatelessWidget {
  final String text;
  final int count;
  final Color? dot;
  final bool? expanded; // null: not collapsible
  final VoidCallback? onTap;
  final List<Widget> actions;
  const QcRailHeader(
      {super.key,
      required this.text,
      required this.count,
      this.dot,
      this.expanded,
      this.onTap,
      this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    final row = SizedBox(
      height: 32,
      child: Row(children: [
        if (dot != null) ...[QcDot(dot!), const SizedBox(width: 8)],
        Expanded(
          child: Row(children: [
            Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: qcText(13, c.ink, weight: FontWeight.w600))),
            const SizedBox(width: 7),
            Text('$count', style: qcText(13, c.muted)),
          ]),
        ),
        ...actions,
        if (expanded != null)
          SizedBox(
            width: 30,
            child: AnimatedRotation(
              turns: expanded! ? 0.25 : 0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child:
                  Icon(Icons.chevron_right_outlined, size: 19, color: c.muted),
            ),
          ),
      ]),
    );
    if (onTap == null) return row;
    return QcTap(
        onTap: onTap, radius: 8, semantics: '$text $count', child: row);
  }
}

/// What a screen shows when there is no picture of it.
class QcNoPicture extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? hint;
  final bool large;
  const QcNoPicture(
      {super.key, this.icon, this.title = '', this.hint, this.large = false});

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment(-0.2, -1),
              end: Alignment(0.2, 1),
              stops: [0, 0.58],
              colors: [Color(0xFF1F2F2B), Color(0xFF111C19)]),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null)
              Icon(icon, size: large ? 34 : 24, color: const Color(0xFF8FA39D)),
            if (title.isNotEmpty) ...[
              if (icon != null) SizedBox(height: large ? 14 : 6),
              Text(title,
                  textAlign: TextAlign.center,
                  style: qcText(large ? 21 : 12, const Color(0xFFE2ECE9),
                      weight: large ? FontWeight.w600 : FontWeight.w500)),
            ],
            if (hint != null && hint!.isNotEmpty) ...[
              const SizedBox(height: 9),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Text(hint!,
                    textAlign: TextAlign.center,
                    style: qcText(14, const Color(0xFFA7B6B1), height: 1.5)),
              ),
            ],
          ]),
        ),
      );
}

/// An online device: its live screen with the name below. [compact] is the two-column form.
class QcScreenTile extends StatelessWidget {
  final Uint8List? jpg;
  final IconData placeholder;
  final String name;
  final String idText;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  const QcScreenTile(
      {super.key,
      this.jpg,
      required this.placeholder,
      required this.name,
      required this.idText,
      required this.selected,
      required this.compact,
      required this.onTap,
      this.onDoubleTap,
      this.onSecondaryTapDown});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    final r = compact ? 7.0 : 10.0;
    return Semantics(
      button: true,
      selected: selected,
      label: '$name $idText',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onDoubleTap: onDoubleTap,
          onSecondaryTapDown: onSecondaryTapDown,
          borderRadius: BorderRadius.circular(r + 4),
          hoverColor: c.hover,
          focusColor: c.ink.withOpacity(0.16),
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The ring sits outside the picture, with a gap, so it never covers it.
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(r + 5),
                    border: Border.all(
                        width: 2,
                        color: selected ? c.ink : c.ink.withOpacity(0)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(r),
                    child: AspectRatio(
                      aspectRatio: 16 / 10,
                      child: jpg == null
                          ? QcNoPicture(icon: placeholder)
                          : Image.memory(jpg!,
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) =>
                                  QcNoPicture(icon: placeholder)),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(5, compact ? 3 : 5, 5, 4),
                  child: Row(children: [
                    Expanded(
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: qcText(compact ? 13 : 14.5, c.ink,
                                weight: FontWeight.w600))),
                    if (!compact) ...[
                      const SizedBox(width: 8),
                      Text(idText, style: qcText(12.5, c.muted)),
                    ],
                  ]),
                ),
              ]),
        ),
      ),
    );
  }
}

/// An offline device: name and when it was last seen.
class QcOfflineRow extends StatelessWidget {
  final String name;
  final String when;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  const QcOfflineRow(
      {super.key,
      required this.name,
      required this.when,
      required this.selected,
      required this.onTap,
      this.onDoubleTap,
      this.onSecondaryTapDown});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    final fg = selected ? c.ground : c.ink;
    return QcTap(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onSecondaryTapDown: onSecondaryTapDown,
      selected: selected,
      semantics: '$name $when',
      radius: 8,
      color: selected ? c.ink : null,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              Expanded(
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: qcText(14, fg,
                          weight:
                              selected ? FontWeight.w600 : FontWeight.w500))),
              const SizedBox(width: 10),
              Text(when,
                  style:
                      qcText(12.5, selected ? fg.withOpacity(0.78) : c.muted)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The big screen. [child] fills it; the size comes from [QcStage].
class QcScreen extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;
  const QcScreen({super.key, required this.child, this.onTap, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    Widget w = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: c.shadow,
              offset: const Offset(0, 28),
              blurRadius: 60,
              spreadRadius: -18)
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(fit: StackFit.expand, children: [
          child,
          if (onTap != null)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                hoverColor: Colors.white.withOpacity(0.05),
                splashFactory: NoSplash.splashFactory,
              ),
            ),
        ]),
      ),
    );
    if (tooltip != null) {
      w = Tooltip(
          message: tooltip!,
          waitDuration: const Duration(milliseconds: 900),
          child: w);
    }
    return Semantics(button: onTap != null, label: tooltip, child: w);
  }
}

/// Icon over a word: file transfer, terminal, lock...
class QcAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final bool active;
  const QcAction(this.icon, this.label, this.onTap,
      {super.key, this.busy = false, this.active = false});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    return QcTap(
      onTap: busy ? null : onTap,
      semantics: label,
      radius: 12,
      color: active ? c.hover : null,
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minWidth: 58, minHeight: 58, maxHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: busy
                        ? Padding(
                            padding: const EdgeInsets.all(3),
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: c.ink))
                        : Icon(icon, size: 22, color: c.ink),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      maxLines: 1, style: qcText(12.5, c.ink, height: 1.2)),
                ]),
          ),
        ),
      ),
    );
  }
}

/// The one main action of the window.
class QcMainButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  const QcMainButton(this.icon, this.label, this.onTap,
      {super.key, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    return SizedBox(
      height: 50,
      child: ElevatedButton(
        style: ButtonStyle(
          elevation: const MaterialStatePropertyAll(0),
          padding:
              const MaterialStatePropertyAll(EdgeInsets.fromLTRB(22, 0, 26, 0)),
          backgroundColor: MaterialStateProperty.resolveWith((s) {
            final over = s.contains(MaterialState.hovered) ||
                s.contains(MaterialState.focused);
            return over
                ? Color.lerp(c.button, c.dark ? Colors.white : c.online, 0.18)
                : c.button;
          }),
          foregroundColor: MaterialStatePropertyAll(c.onButton),
          overlayColor: const MaterialStatePropertyAll(Colors.transparent),
          shape: MaterialStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
        ),
        onPressed: busy ? null : onTap,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          busy
              ? SizedBox(
                  width: 21,
                  height: 21,
                  child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: c.onButton)))
              : Icon(icon, size: 21, color: c.onButton),
          const SizedBox(width: 10),
          Text(label, style: qcText(15.5, c.onButton, weight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// A short fact in the status line, coloured only when something is wrong.
class QcFact {
  final String text;
  final bool warn;
  const QcFact(this.text, [this.warn = false]);
}

/// Screen, title, status and actions, all on the same two edges.
class QcStage extends StatelessWidget {
  final Widget screen;
  final String name;
  final Widget? nameTrailing;
  final bool online;
  final String statusText;
  final List<QcFact> facts;
  final List<List<Widget>> actions; // groups, separated by space
  final Widget mainButton;
  final Widget? info; // unfolds under the actions
  const QcStage(
      {super.key,
      required this.screen,
      required this.name,
      this.nameTrailing,
      required this.online,
      required this.statusText,
      required this.facts,
      required this.actions,
      required this.mainButton,
      this.info});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 1000;
      final side = box.maxWidth < 900 ? 28.0 : 48.0;
      final status = DefaultTextStyle(
        style: qcText(13.5, c.muted, height: 1.4),
        child: Wrap(
            spacing: 14,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                QcDot(online ? c.online : c.offline),
                const SizedBox(width: 8),
                Text(statusText,
                    style: qcText(13.5, c.ink,
                        weight: FontWeight.w600, height: 1.4)),
              ]),
              for (final f in facts)
                Text(f.text,
                    style: f.warn
                        ? qcText(13.5, c.warn,
                            weight: FontWeight.w600, height: 1.4)
                        : null),
            ]),
      );
      final title = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: qcText(30, c.ink,
                        weight: FontWeight.w700,
                        height: 34 / 30,
                        spacing: -0.6)),
              ),
              if (nameTrailing != null) nameTrailing!,
            ]),
            const SizedBox(height: 5),
            status,
          ]);
      final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) SizedBox(width: narrow ? 10 : 22),
          ...actions[i],
        ],
      ]);
      final caption = narrow
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: title),
                const SizedBox(width: 16),
                mainButton,
              ]),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    // Icons line up with the edge, not their hover boxes.
                    child: buttons),
              ),
            ])
          : Row(children: [
              Expanded(child: title),
              const SizedBox(width: 20),
              buttons,
              const SizedBox(width: 28),
              mainButton,
            ]);
      final captionHeight = narrow ? 126.0 : 60.0;
      const top = 28.0, gap = 28.0, bottom = 32.0;
      final infoOpen = info != null;
      final freeH = box.maxHeight - top - gap - captionHeight - bottom;
      final maxW = box.maxWidth - side * 2;
      // The screen is as large as the window allows; the caption shares its width.
      final full = min(max(freeH, 200.0), maxW * 10 / 16);
      final h = infoOpen ? max(200.0, full - 200) : full;
      final w = min(maxW, max(full * 16 / 10, min(maxW, 620.0)));
      final body = Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: w, height: h, child: screen),
        const SizedBox(height: gap),
        SizedBox(width: w, child: caption),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: infoOpen
              ? SizedBox(
                  width: w,
                  child: Padding(
                      padding: const EdgeInsets.only(top: 24), child: info))
              : SizedBox(width: w),
        ),
      ]);
      return SingleChildScrollView(
        padding: const EdgeInsets.only(top: top, bottom: bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minWidth: box.maxWidth,
              minHeight: max(0, box.maxHeight - top - bottom)),
          child: Center(child: body),
        ),
      );
    });
  }
}

/// A labelled value under "信息".
class QcInfoItem extends StatelessWidget {
  final String label;
  final String value;
  final String? hint;
  final Widget? trailing;
  const QcInfoItem(this.label, this.value,
      {super.key, this.hint, this.trailing});

  @override
  Widget build(BuildContext context) {
    final c = QcStageColors.of(context);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: qcText(12.5, c.muted, height: 1.4)),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
                child: SelectableText(value,
                    style: qcText(14, c.ink,
                        weight: FontWeight.w600, height: 1.4))),
            if (trailing != null) trailing!,
          ]),
          if (hint != null && hint!.isNotEmpty)
            Text(hint!, style: qcText(12.5, c.muted, height: 1.45)),
        ]);
  }
}

/// Facts in columns as wide as the window allows.
class QcInfoGrid extends StatelessWidget {
  final List<Widget> items;
  const QcInfoGrid(this.items, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 28.0;
        final n = max(1, ((box.maxWidth + gap) / (220 + gap)).floor());
        final w = (box.maxWidth - gap * (n - 1)) / n;
        return Wrap(
            spacing: gap,
            runSpacing: 18,
            children: [for (final i in items) SizedBox(width: w, child: i)]);
      });
}
