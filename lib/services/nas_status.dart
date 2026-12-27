import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/store.dart';

enum NasState { notConfigured, checking, online, offline }

/// Surveille la joignabilité des NAS (port SMB 445) et gère la reconnexion
/// après une coupure ou un changement Wi-Fi / 4G / 5G.
class NasStatus extends ChangeNotifier {
  NasStatus._();
  static final NasStatus instance = NasStatus._();

  final Map<String, NasState> _state = {};
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _timer;
  List<ConnectivityResult>? _lastNet;

  NasState stateOf(String nasId) {
    if (!Store.instance.isConfigured(nasId)) return NasState.notConfigured;
    return _state[nasId] ?? NasState.checking;
  }

  /// Vrai si au moins un NAS est configuré et qu'aucun ne répond.
  bool get noneReachable {
    final configured = nasDefs.where((n) => Store.instance.isConfigured(n.id)).toList();
    return configured.isNotEmpty &&
        configured.every((n) => stateOf(n.id) == NasState.offline);
  }

  void start() {
    _connSub ??= Connectivity().onConnectivityChanged.listen((net) async {
      if (_lastNet != null && !listEquals(_lastNet, net)) {
        // Le réseau a changé : les sockets SMB existantes sont mortes.
        await NasSmb.instance.resetConnections();
      }
      _lastNet = net;
      checkAll();
    });
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => checkAll());
    checkAll();
  }

  void pause() {
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => checkAll());
    checkAll();
  }

  Future<void> checkAll() => Future.wait(nasDefs.map((n) => check(n.id)));

  Future<void> check(String nasId) async {
    final host = Store.instance.host(nasId);
    if (host == null || host.isEmpty) {
      notifyListeners();
      return;
    }
    if (_state[nasId] == null) {
      _state[nasId] = NasState.checking;
      notifyListeners();
    }
    final ms = await _probe(host);
    final newState = ms != null ? NasState.online : NasState.offline;
    _latency[nasId] = ms;
    _state[nasId] = newState;
    notifyListeners();
  }

  final Map<String, int?> _latency = {};

  /// Temps de réponse du dernier test (ms), null si hors ligne.
  int? latencyOf(String nasId) => _latency[nasId];

  /// "Tailscale" si l'adresse est une adresse Tailscale (100.64.0.0/10 ou *.ts.net).
  static String routeOf(String host) {
    final h = host.trim().toLowerCase();
    if (h.endsWith('.ts.net')) return 'Tailscale';
    final parts = h.split('.');
    if (parts.length == 4) {
      final a = int.tryParse(parts[0]), b = int.tryParse(parts[1]);
      if (a == 100 && b != null && b >= 64 && b <= 127) return 'Tailscale';
      if (a != null) return 'Réseau local';
    }
    return h.contains('.') ? 'Internet' : 'Tailscale';
  }

  /// Test TCP du port 445 (deux essais, la 1re résolution MagicDNS peut être lente).
  /// Renvoie le temps de connexion en ms, ou null si injoignable.
  static Future<int?> _probe(String host) async {
    for (var i = 0; i < 2; i++) {
      try {
        final sw = Stopwatch()..start();
        final s = await Socket.connect(host, 445, timeout: const Duration(seconds: 4));
        sw.stop();
        s.destroy();
        return sw.elapsedMilliseconds;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    return null;
  }

  void markOffline(String nasId) {
    _state[nasId] = NasState.offline;
    notifyListeners();
  }
}
