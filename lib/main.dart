import 'dart:io';

import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import 'core/store.dart';
import 'services/app_lock.dart';
import 'services/nas_status.dart';
import 'services/shared_inbox.dart';
import 'services/transfers.dart';
import 'ui/shell.dart';
import 'ui/lock_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.instance.init();
  await Transfers.instance.init();
  NasStatus.instance.start();
  SharedInbox.instance.init();
  if (Platform.isAndroid) {
    NasSmb.instance.requestNotificationPermission().catchError((_) {});
  }
  runApp(const MesNasApp());
}

class MesNasApp extends StatefulWidget {
  const MesNasApp({super.key});

  @override
  State<MesNasApp> createState() => _MesNasAppState();
}

class _MesNasAppState extends State<MesNasApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLock.instance.unlock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        AppLock.instance.onBackground();
        NasStatus.instance.pause();
      case AppLifecycleState.resumed:
        AppLock.instance.onForeground();
        NasStatus.instance.resume();
        Transfers.instance.resumeInterrupted();
        SharedInbox.instance.fetch();
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Store.instance,
      builder: (context, _) => MaterialApp(
        title: 'Mes NAS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(Brightness.light, accent: Store.instance.accent),
        darkTheme: AppTheme.build(Brightness.dark, accent: Store.instance.accent),
        themeMode: Store.instance.themeMode,
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: const Shell(),
        builder: (context, child) => ListenableBuilder(
          listenable: AppLock.instance,
          builder: (context, _) => Stack(
            children: [
              ?child,
              // L'écran de verrouillage recouvre tout tant que l'utilisateur
              // ne s'est pas authentifié.
              if (AppLock.instance.locked) const LockScreen(),
            ],
          ),
        ),
      ),
    );
  }
}
