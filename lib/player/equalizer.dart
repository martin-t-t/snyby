import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../data/repo/library_repository.dart';
import 'audio_engine.dart';

/// The 10 bands (Hz), one octave apart (D2).
const eqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// ±12 dB per band.
const eqMaxGain = 12.0;

/// A named EQ curve: one gain (dB) per band.
class EqPreset {
  const EqPreset(this.name, this.gains);
  final String name;
  final List<double> gains;

  Map<String, Object> toJson() => {'name': name, 'gains': gains};

  static EqPreset fromJson(Map<String, dynamic> j) => EqPreset(
      j['name'] as String,
      _clean((j['gains'] as List<dynamic>).map((g) => (g as num).toDouble())));
}

const flat = 'Flat';

/// The built-in presets (D2).
const builtInPresets = [
  EqPreset(flat, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPreset('Bass boost', [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
  EqPreset('Bass reducer', [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
  EqPreset('Treble boost', [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
  EqPreset('Vocal', [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
  EqPreset('Rock', [5, 4, 2, -1, -2, -1, 1, 3, 4, 5]),
  EqPreset('Pop', [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
  EqPreset('Electronic', [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
  EqPreset('Jazz', [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
  EqPreset('Classical', [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
  EqPreset('Acoustic', [4, 3, 2, 1, 1, 1, 2, 3, 2, 1]),
  EqPreset('Late night', [-4, -3, -2, 0, 0, 0, 0, 1, 2, 2]),
];

List<double> _clean(Iterable<double> gains) {
  final g = gains.map((x) => x.clamp(-eqMaxGain, eqMaxGain).toDouble()).toList();
  if (g.length != eqBands.length) {
    throw const FormatException('an EQ curve has 10 bands');
  }
  return List.unmodifiable(g);
}

String _num(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toString();
}

/// The lavfi chain for [gains], or null when flat (no filter at all).
/// The preamp is lowered by the largest boost so the EQ never clips.
String? lavfiFor(List<double> gains) {
  if (gains.every((g) => g.abs() < 0.05)) return null;
  final boost = gains.fold<double>(0, math.max);
  return [
    if (boost >= 0.05) 'volume=-${_num(boost)}dB',
    for (final (i, g) in gains.indexed)
      if (g.abs() >= 0.05) 'equalizer=f=${eqBands[i]}:t=o:w=1:g=${_num(g)}',
  ].join(',');
}

/// The EQ state of this device.
class EqState {
  const EqState({
    this.enabled = false,
    this.preset = flat,
    this.gains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.custom = const [],
  });

  final bool enabled;

  /// The preset the curve came from; null once a band is moved by hand.
  final String? preset;
  final List<double> gains;
  final List<EqPreset> custom;

  /// What the engine plays: nothing when off.
  String? get lavfi => enabled ? lavfiFor(gains) : null;

  List<EqPreset> get presets => [...builtInPresets, ...custom];

  EqState copyWith(
          {bool? enabled,
          String? Function()? preset,
          List<double>? gains,
          List<EqPreset>? custom}) =>
      EqState(
          enabled: enabled ?? this.enabled,
          preset: preset == null ? this.preset : preset(),
          gains: gains ?? this.gains,
          custom: custom ?? this.custom);
}

class EqNameException implements Exception {
  const EqNameException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The equalizer (M4 Task 7, D2): per device, kept in `device_prefs`, never
/// synced. Applied to the engine at start and on every change; mpv keeps a
/// filter across tracks.
class EqualizerService {
  EqualizerService(this.repo, this.engine);

  final LibraryRepository repo;
  final AudioEngine engine;

  static const stateKey = 'eq_state';
  static const customKey = 'eq_custom';

  final _changes = StreamController<EqState>.broadcast();
  EqState _state = const EqState();
  String? _applied;
  bool _loaded = false;

  EqState get state => _state;
  Stream<EqState> get changes => _changes.stream;

  /// Reads the saved state and applies it.
  Future<void> load() async {
    var s = const EqState();
    try {
      final raw = await repo.pref(stateKey);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        s = EqState(
          enabled: j['enabled'] as bool? ?? false,
          preset: j['preset'] as String?,
          gains: _clean(
              (j['gains'] as List<dynamic>).map((g) => (g as num).toDouble())),
        );
      }
      final c = await repo.pref(customKey);
      if (c != null) {
        s = s.copyWith(custom: [
          for (final e in jsonDecode(c) as List<dynamic>)
            EqPreset.fromJson(e as Map<String, dynamic>),
        ]);
      }
    } on Object catch (_) {
      // A broken pref is not worth a broken player: start flat.
    }
    _loaded = true;
    await _set(s, force: true);
  }

  Future<void> setEnabled(bool on) => _set(_state.copyWith(enabled: on));

  /// Moves one band by hand: the curve is no longer a preset.
  Future<void> setGain(int band, double db) {
    final g = [..._state.gains]..[band] = db;
    return _set(_state.copyWith(gains: _clean(g), preset: () => null));
  }

  /// Picks a preset (built-in or custom) and turns the EQ on.
  Future<void> choose(String name) {
    final p = _state.presets.firstWhere((x) => x.name == name);
    return _set(_state.copyWith(
        enabled: true, gains: p.gains, preset: () => p.name));
  }

  /// Saves the current curve as a custom preset (replacing one of the same
  /// name).
  Future<void> saveCustom(String name) {
    final n = _checkName(name, allowCustom: true);
    final custom = [
      for (final c in _state.custom)
        if (c.name.toLowerCase() != n.toLowerCase()) c,
      EqPreset(n, _state.gains),
    ];
    return _set(_state.copyWith(custom: custom, preset: () => n));
  }

  Future<void> renameCustom(String from, String to) {
    final n = _checkName(to, allowCustom: false, except: from);
    return _set(_state.copyWith(
      custom: [
        for (final c in _state.custom)
          c.name == from ? EqPreset(n, c.gains) : c,
      ],
      preset: () => _state.preset == from ? n : _state.preset,
    ));
  }

  /// Deletes a custom preset; the curve stays as it is.
  Future<void> deleteCustom(String name) => _set(_state.copyWith(
        custom: [for (final c in _state.custom) if (c.name != name) c],
        preset: () => _state.preset == name ? null : _state.preset,
      ));

  String _checkName(String name, {required bool allowCustom, String? except}) {
    final n = name.trim();
    if (n.isEmpty) throw const EqNameException('Give the preset a name.');
    if (builtInPresets.any((p) => p.name.toLowerCase() == n.toLowerCase())) {
      throw EqNameException('"$n" is a built-in preset.');
    }
    if (!allowCustom &&
        _state.custom.any((c) =>
            c.name != except && c.name.toLowerCase() == n.toLowerCase())) {
      throw EqNameException('There is already a preset called "$n".');
    }
    return n;
  }

  Future<void> _set(EqState s, {bool force = false}) async {
    _state = s;
    _changes.add(s);
    if (!_loaded) return;
    await repo.setPref(
        stateKey,
        jsonEncode(
            {'enabled': s.enabled, 'preset': s.preset, 'gains': s.gains}));
    await repo.setPref(
        customKey, jsonEncode([for (final c in s.custom) c.toJson()]));
    final lavfi = s.lavfi;
    if (force || lavfi != _applied) {
      _applied = lavfi;
      await engine.setAudioFilter(lavfi);
    }
  }

  Future<void> dispose() => _changes.close();
}
