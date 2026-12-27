import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// Verrouillage à l'ouverture : empreinte (Android) / Face ID (iPhone),
/// avec le code du téléphone en secours (biometricOnly: false).
class AppLock extends ChangeNotifier {
  AppLock._();
  static final AppLock instance = AppLock._();

  final _auth = LocalAuthentication();
  bool locked = true;
  bool noDeviceLock = false;
  String? lastError;
  bool _busy = false;
  DateTime? _backgroundSince;

  /// Re-verrouille si l'appli est restée plus de 5 min en arrière-plan.
  static const relockAfter = Duration(minutes: 5);

  bool get busy => _busy;

  Future<void> unlock() async {
    if (_busy || !locked) return;
    _busy = true;
    lastError = null;
    notifyListeners();
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) {
        // Aucun verrouillage configuré sur le téléphone : impossible de protéger l'appli.
        noDeviceLock = true;
        locked = false;
      } else {
        final ok = await _auth.authenticate(
          localizedReason: 'Déverrouillez Mes NAS',
          biometricOnly: false,
          persistAcrossBackgrounding: true,
        );
        locked = !ok;
        if (!ok) lastError = 'Authentification annulée.';
      }
    } catch (e) {
      lastError = 'Authentification impossible. Réessayez.';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void onBackground() {
    if (_busy) return; // le dialogue biométrique lui-même met l'appli en pause
    _backgroundSince ??= DateTime.now();
  }

  void onForeground() {
    final since = _backgroundSince;
    _backgroundSince = null;
    if (since != null && !locked && !noDeviceLock &&
        DateTime.now().difference(since) > relockAfter) {
      locked = true;
      notifyListeners();
    }
  }
}
