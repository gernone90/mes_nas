import 'package:material_ui/material_ui.dart';

import '../core/store.dart';

/// Identité visuelle de Mes NAS : Material 3, coins généreux, dégradés par NAS.
class AppTheme {
  static const seed = Color(0xFF4F5BD5);

  /// Couleurs proposées dans les réglages (nom, couleur).
  static const accents = <(String, Color)>[
    ('Indigo', Color(0xFF4F5BD5)),
    ('Océan', Color(0xFF0E8BD8)),
    ('Émeraude', Color(0xFF10A36F)),
    ('Corail', Color(0xFFE8615A)),
    ('Violet', Color(0xFF8E4EC6)),
    ('Ambre', Color(0xFFE09B12)),
  ];

  static Color accentColor(int i) => accents[i.clamp(0, accents.length - 1)].$2;

  /// Dégradé de l'en-tête, dérivé de la couleur choisie.
  static LinearGradient brandOf(int accent) {
    final h = HSLColor.fromColor(accentColor(accent));
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        h.withLightness((h.lightness + 0.08).clamp(0, 1)).toColor(),
        h.withLightness((h.lightness - 0.22).clamp(0, 1)).toColor(),
      ],
    );
  }

  static ThemeData build(Brightness b, {int accent = 0}) {
    final scheme = ColorScheme.fromSeed(seedColor: accentColor(accent), brightness: b);
    final dark = b == Brightness.dark;
    final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: b);
    return base.copyWith(
      scaffoldBackgroundColor: dark ? const Color(0xFF0F1117) : const Color(0xFFF5F6FB),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: dark ? const Color(0xFF1A1D27) : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        margin: EdgeInsets.zero,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 70,
        backgroundColor: dark ? const Color(0xFF151822) : Colors.white,
        indicatorColor: scheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: ListTileThemeData(
        minVerticalPadding: 10,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1A1D27) : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      ),
    );
  }

  /// Dégradés proposés pour les cartes des NAS.
  static const nasGradients = <List<Color>>[
    [Color(0xFF2F6BFF), Color(0xFF22C1C3)], // bleu → turquoise
    [Color(0xFF7B3FE4), Color(0xFF4F5BD5)], // violet → indigo
    [Color(0xFF11998E), Color(0xFF38D39F)], // vert
    [Color(0xFFF7743B), Color(0xFFF2416B)], // orange → rose
    [Color(0xFFDA44BB), Color(0xFF8921C2)], // magenta → violet
    [Color(0xFF485563), Color(0xFF29323C)], // ardoise
  ];

  static LinearGradient gradientAt(int i) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: nasGradients[i.clamp(0, nasGradients.length - 1)],
      );

  /// Dégradé de la carte d'un NAS (couleur choisie dans ses réglages).
  static LinearGradient nasGradient(String nasId) => gradientAt(nasDef(nasId).colorIndex);

  /// Couleur associée à un type de fichier (tuiles d'icônes).
  static Color typeColor(String kind) => switch (kind) {
        'folder' => const Color(0xFFF5A524),
        'image' => const Color(0xFF17A673),
        'video' => const Color(0xFFE5484D),
        'pdf' => const Color(0xFFD6336C),
        'audio' => const Color(0xFF8E4EC6),
        'archive' => const Color(0xFF8D6E63),
        'doc' => const Color(0xFF2F6BFF),
        _ => const Color(0xFF6B7280),
      };
}
