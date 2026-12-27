import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart';
import '../services/thumbnails.dart';
import 'theme.dart';

/// Icône de fichier sur une tuile arrondie colorée selon le type.
class TypeIcon extends StatelessWidget {
  const TypeIcon({super.key, required this.name, required this.isDir, this.size = 46});
  final String name;
  final bool isDir;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = AppTheme.typeColor(kindOf(name, isDir));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(iconFor(name, isDir), color: c, size: size * 0.55),
    );
  }
}

/// Voyant d'état avec pulsation quand le NAS est en ligne.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.pulse = true, this.size = 10});
  final Color color;
  final bool pulse;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _c.repeat();
  }

  @override
  void didUpdateWidget(PulseDot old) {
    super.didUpdateWidget(old);
    if (widget.pulse && !_c.isAnimating) _c.repeat();
    if (!widget.pulse && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s * 2.4,
      height: s * 2.4,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Stack(
          alignment: Alignment.center,
          children: [
            if (widget.pulse)
              Container(
                width: s + s * 1.4 * _c.value,
                height: s + s * 1.4 * _c.value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: 0.5 * (1 - _c.value)),
                ),
              ),
            Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color,
                boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.6), blurRadius: 6)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// En-tête de section (titre + action éventuelle).
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          ?trailing,
        ]),
      );
}

/// Miniature d'une photo/vidéo distante (grille), avec repli sur l'icône.
class RemoteThumb extends StatefulWidget {
  const RemoteThumb({
    super.key,
    required this.nasId,
    required this.share,
    required this.dir,
    required this.entry,
  });
  final String nasId;
  final String share;
  final String dir;
  final SmbEntry entry;

  @override
  State<RemoteThumb> createState() => _RemoteThumbState();
}

class _RemoteThumbState extends State<RemoteThumb> {
  File? _file;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _load() async {
    final f = await Thumbnails.instance.get(
      nasId: widget.nasId,
      share: widget.share,
      dir: widget.dir,
      entry: widget.entry,
      isCancelled: () => _cancelled,
    );
    if (mounted && f != null) setState(() => _file = f);
  }

  @override
  Widget build(BuildContext context) {
    final icon = Center(child: TypeIcon(name: widget.entry.name, isDir: false, size: 52));
    final f = _file;
    if (f == null) return icon;
    return Stack(fit: StackFit.expand, children: [
      Image.file(
        f,
        fit: BoxFit.cover,
        cacheWidth: 360,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => icon,
      ),
      if (isVideo(widget.entry.name))
        const Center(
          child: CircleAvatar(
            radius: 18,
            backgroundColor: Colors.black45,
            child: Icon(Icons.play_arrow_rounded, color: Colors.white),
          ),
        ),
    ]);
  }
}
