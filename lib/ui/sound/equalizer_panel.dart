import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../player/equalizer.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// Opens the EQ as a sheet (Now Playing, D3).
Future<void> showEqSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: SingleChildScrollView(child: EqualizerPanel(title: true)),
        ),
      ),
    );

String _db(double g) {
  final r = g.round();
  return r > 0 ? '+$r' : '$r';
}

String _hz(int f) => f >= 1000 ? '${f ~/ 1000}k' : '$f';

/// The EQ (D2): on/off, preset menu, 10 bands, custom presets.
class EqualizerPanel extends ConsumerStatefulWidget {
  const EqualizerPanel({super.key, this.title = false});

  /// Shows "Equalizer" above (the sheet; Settings has its section title).
  final bool title;

  @override
  ConsumerState<EqualizerPanel> createState() => _EqualizerPanelState();
}

class _EqualizerPanelState extends ConsumerState<EqualizerPanel> {
  /// A band being dragged: shown at once, applied when let go.
  final _drag = <int, double>{};

  Future<void> _saveAs(EqualizerService eq) async {
    final name = await _askName(context, 'Save preset', eq.state.preset ?? '');
    if (name == null) return;
    await _guard(() => eq.saveCustom(name));
  }

  Future<void> _manage(EqualizerService eq, EqPreset p) async {
    final action = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(title: Text(p.name), children: [
        SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'rename'),
            child: const Text('Rename…')),
        SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'delete'),
            child: const Text('Delete')),
      ]),
    );
    if (!mounted) return;
    if (action == 'rename') {
      final name = await _askName(context, 'Rename preset', p.name);
      if (name != null) await _guard(() => eq.renameCustom(p.name, name));
    } else if (action == 'delete') {
      await eq.deleteCustom(p.name);
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } on EqNameException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final eq = ref.watch(servicesProvider).eq;
    if (eq == null) return const SizedBox();
    final s = ref.watch(eqStateProvider).value ?? eq.state;
    final on = s.enabled;

    final presetMenu = PopupMenuButton<String>(
      tooltip: 'Presets',
      onSelected: (v) => v == '__save__' ? _saveAs(eq) : eq.choose(v),
      itemBuilder: (_) => [
        for (final p in builtInPresets)
          PopupMenuItem(value: p.name, child: Text(p.name)),
        if (s.custom.isNotEmpty) const PopupMenuDivider(),
        for (final p in s.custom)
          PopupMenuItem(
            value: p.name,
            child: Row(children: [
              Expanded(child: Text(p.name)),
              IconButton(
                tooltip: 'Rename or delete',
                iconSize: 18,
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: () {
                  Navigator.pop(context);
                  _manage(eq, p);
                },
              ),
            ]),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
            value: '__save__', child: Text('Save current as preset…')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Uv.border),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          // A long custom name is cut, not pushed off a phone screen.
          Flexible(
            child: Text(s.preset ?? 'Custom',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14)),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more_rounded, size: 18, color: Uv.muted),
        ]),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          widget.title
              ? const Text('Equalizer',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))
              : const Text('Equalizer',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: presetMenu),
          ),
          const SizedBox(width: 8),
          Switch(value: on, onChanged: eq.setEnabled),
        ]),
        const SizedBox(height: 12),
        Opacity(
          opacity: on ? 1 : 0.45,
          child: SizedBox(
            height: 200,
            child: Row(children: [
              for (final (i, f) in eqBands.indexed)
                Expanded(
                  child: Column(children: [
                    MutedText(_db(_drag[i] ?? s.gains[i]), size: 11),
                    Expanded(
                      child: RotatedBox(
                        quarterTurns: 3,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              overlayShape: SliderComponentShape.noOverlay,
                              thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7)),
                          child: Slider(
                            min: -eqMaxGain,
                            max: eqMaxGain,
                            divisions: 24,
                            value: _drag[i] ?? s.gains[i],
                            semanticFormatterCallback: (v) =>
                                '${_hz(f)} Hz ${_db(v)} dB',
                            onChanged: on
                                ? (v) => setState(() => _drag[i] = v)
                                : null,
                            onChangeEnd: (v) async {
                              await eq.setGain(i, v);
                              if (mounted) setState(() => _drag.remove(i));
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    MutedText(_hz(f), size: 11),
                  ]),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        MutedText(
            on
                ? 'Saved on this device only: headphones and speakers differ. '
                    'The volume is lowered by the largest boost so it never '
                    'distorts.'
                : 'Off. Your curve is kept for when you turn it back on.',
            size: 12),
      ],
    );
  }
}

Future<String?> _askName(BuildContext context, String title, String initial) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Name'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Save')),
      ],
    ),
  );
}
