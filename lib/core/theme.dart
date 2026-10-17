import 'package:flutter/material.dart';

/// The app's colours. Due/settled always come with a text label too, never colour alone.
class AppColors {
  AppColors._();

  static const plum = Color(0xFF5B2157); // Primary: buttons, selected states
  static const plumDark = Color(0xFF3F143C);
  static const plumTint = Color(0xFFF1E4EF);
  static const plumOnDark = Color(0xFFEAD7E7); // Secondary text on plum
  static const gold = Color(0xFFE3B65C); // Small accents only (not text on white)
  static const goldDeep = Color(0xFFB98A2E);

  static const ground = Color(0xFFF6F5F8); // Screen background
  static const surface = Colors.white; // Cards, sheets, bars
  static const ink = Color(0xFF1C1A22); // Main text
  static const inkSoft = Color(0xFF3D3944);
  static const muted = Color(0xFF5E5A66); // Secondary text
  static const line = Color(0xFFE6E3EA); // Borders
  static const lineSoft = Color(0xFFEFEDF2); // Row dividers
  static const field = Color(0xFFD6D2DB); // Input borders
  static const segment = Color(0xFFF1EFF4); // Segmented control track

  static const due = Color(0xFFA3201A);
  static const dueTint = Color(0xFFFBE9E7);
  static const settled = Color(0xFF13612F);
  static const settledTint = Color(0xFFE3F1E8);
}

const String appFontFamily = 'PlusJakartaSans';

/// Numbers line up in columns (balances, amounts).
const tabularFigures = [FontFeature.tabularFigures()];

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.plum,
    primary: AppColors.plum,
    onPrimary: Colors.white,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    error: AppColors.due,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: appFontFamily);
  final fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: AppColors.field),
  );

  return base.copyWith(
    scaffoldBackgroundColor: AppColors.ground,
    textTheme: base.textTheme.apply(bodyColor: AppColors.ink, displayColor: AppColors.ink),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.ground,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: AppColors.plum, width: 1.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: const TextStyle(color: AppColors.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontFamily: appFontFamily, fontSize: 15.5, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.field),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontFamily: appFontFamily, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.plum,
      foregroundColor: Colors.white,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      extendedTextStyle: const TextStyle(fontFamily: appFontFamily, fontSize: 15, fontWeight: FontWeight.w600),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.plumTint,
      elevation: 0,
      height: 72,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: appFontFamily,
          fontSize: 12.5,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600,
          color: states.contains(WidgetState.selected) ? AppColors.plum : AppColors.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(color: states.contains(WidgetState.selected) ? AppColors.plum : AppColors.muted),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: AppColors.plum,
        selectedForegroundColor: Colors.white,
        foregroundColor: AppColors.inkSoft,
        side: const BorderSide(color: AppColors.line),
        textStyle: const TextStyle(fontFamily: appFontFamily, fontSize: 15, fontWeight: FontWeight.w600),
        minimumSize: const Size(0, 46),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.plum,
      side: const BorderSide(color: AppColors.line),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(fontFamily: appFontFamily, fontSize: 13.5, fontWeight: FontWeight.w600),
      showCheckmark: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.lineSoft, thickness: 1, space: 1),
    listTileTheme: const ListTileThemeData(iconColor: AppColors.inkSoft),
  );
}
