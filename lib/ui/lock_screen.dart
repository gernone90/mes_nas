import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/store.dart';
import '../services/app_lock.dart';
import 'theme.dart';

class LockScreen extends StatelessWidget {
  const LockScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lock = AppLock.instance;
    return Material(
      child: Container(
        decoration: BoxDecoration(gradient: AppTheme.brandOf(Store.instance.accent)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                const Spacer(),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(32),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 30, offset: Offset(0, 12)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    child: Image.asset('assets/logo.png', width: 120, height: 120),
                  ),
                ),
                const SizedBox(height: 28),
                const Text('Mes NAS',
                    style: TextStyle(
                        color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Text(
                  Platform.isIOS
                      ? 'Déverrouillez avec Face ID ou le code de l\'iPhone.'
                      : 'Déverrouillez avec votre empreinte ou le code du téléphone.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
                if (lock.lastError != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(lock.lastError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white)),
                  ),
                ],
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  height: 58,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppTheme.accentColor(Store.instance.accent),
                      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    onPressed: lock.busy ? null : lock.unlock,
                    icon: Icon(Platform.isIOS ? Icons.face_rounded : Icons.fingerprint_rounded),
                    label: const Text('Déverrouiller'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
