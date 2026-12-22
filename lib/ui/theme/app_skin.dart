import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum SkinId { ytm, spotify }

@immutable
class AppSkin {
  const AppSkin._({
    required this.id,
    required this.background,
    required this.surface,
    required this.elevated,
    required this.navBar,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.chip,
    required this.chipSelected,
    required this.progressTrack,
    required this.pagePadding,
    required this.cardRadius,
    required this.chipRadius,
    required this.miniPlayerHeight,
    required this.navBarHeight,
    required this.listThumb,
    required this.carouselCard,
    required this.fontFamily,
  });

  final SkinId id;

  // Colors
  final Color background;
  final Color surface;
  final Color elevated;
  final Color navBar;
  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color chip;
  final Color chipSelected;
  final Color progressTrack;

  // Sizes
  final double pagePadding;
  final double cardRadius;
  final double chipRadius;
  final double miniPlayerHeight;
  final double navBarHeight;
  final double listThumb;
  final double carouselCard;

  // Typography
  final String fontFamily;

  static const ytm = AppSkin._(
    id: SkinId.ytm,
    background: Color(0xFF030303),
    surface: Color(0xFF212121),
    elevated: Color(0xFF2A2A2A),
    navBar: Color(0xFF0F0F0F),
    divider: Color(0x1AFFFFFF),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFAAAAAA),
    accent: Color(0xFFFF0000),
    chip: Color(0x1AFFFFFF),
    chipSelected: Color(0xFFFFFFFF),
    progressTrack: Color(0x33FFFFFF),
    pagePadding: 16.0,
    cardRadius: 4.0,
    chipRadius: 8.0,
    miniPlayerHeight: 64.0,
    navBarHeight: 64.0,
    listThumb: 48.0,
    carouselCard: 160.0,
    fontFamily: 'Roboto',
  );

  static const spotify = AppSkin._(
    id: SkinId.spotify,
    background: Color(0xFF121212),
    surface: Color(0xFF1E1E1E),
    elevated: Color(0xFF282828),
    navBar: Color(0xFF121212),
    divider: Color(0x1AFFFFFF),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFB3B3B3),
    accent: Color(0xFF1DB954),
    chip: Color(0x1AFFFFFF),
    chipSelected: Color(0xFFFFFFFF),
    progressTrack: Color(0x4DFFFFFF),
    pagePadding: 16.0,
    cardRadius: 8.0,
    chipRadius: 20.0,
    miniPlayerHeight: 64.0,
    navBarHeight: 64.0,
    listThumb: 48.0,
    carouselCard: 160.0,
    fontFamily: 'Roboto',
  );

  static AppSkin of(BuildContext context) => _SkinScope.of(context);

  ThemeData buildTheme() {
    final scheme = ColorScheme.dark(
      primary: textPrimary,
      onPrimary: Colors.black,
      secondary: accent,
      surface: background,
      onSurface: textPrimary,
      surfaceContainer: surface,
      surfaceContainerHigh: elevated,
      outlineVariant: divider,
    );
    final base = TextTheme(
      headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.2),
      headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
      titleLarge: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
      titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      bodyLarge: TextStyle(fontSize: 16),
      bodyMedium: TextStyle(fontSize: 14, color: textSecondary),
      bodySmall: TextStyle(fontSize: 12, color: textSecondary),
      labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamily: fontFamily,
      textTheme: base
          .apply(bodyColor: textPrimary, displayColor: textPrimary)
          .copyWith(bodyMedium: base.bodyMedium, bodySmall: base.bodySmall),
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarColor: navBar,
        ),
      ),
      dividerTheme: DividerThemeData(color: divider, space: 1, thickness: 1),
      iconTheme: IconThemeData(color: textPrimary),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: const Color(0x66FFFFFF),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: elevated,
        contentTextStyle: TextStyle(color: textPrimary, fontSize: 14),
        actionTextColor: textPrimary,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 8),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: textPrimary,
        inactiveTrackColor: progressTrack,
        thumbColor: textPrimary,
        trackHeight: 2,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: textPrimary),
      inputDecorationTheme: InputDecorationTheme(
        border: InputBorder.none,
        hintStyle: TextStyle(color: textSecondary),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: accent),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {TargetPlatform.android: FadeForwardsPageTransitionsBuilder(backgroundColor: background)},
      ),
    );
  }
}

class SkinScope extends StatelessWidget {
  const SkinScope({super.key, required this.skin, required this.child});

  final AppSkin skin;
  final Widget child;

  @override
  Widget build(BuildContext context) => _SkinScope(skin: skin, child: child);
}

class _SkinScope extends InheritedWidget {
  const _SkinScope({required this.skin, required super.child});

  final AppSkin skin;

  static AppSkin of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SkinScope>()!.skin;

  @override
  bool updateShouldNotify(_SkinScope old) => skin.id != old.skin.id;
}
