import 'package:flutter/material.dart';

/// Central colour tokens for Smart Campus Navigator.
///
/// Visual identity (from the splash / login / search references + the logo):
///   • Neutral light-gray surface sampled from the floor-plan maps is the main
///     background for the WHOLE app (and the backdrop behind every map image).
///   • Forest/campus green from the logo is the PRIMARY brand colour (CTAs,
///     icons, selected states).
///   • Warm amber is kept strictly as a SECONDARY highlight (nav indicator,
///     route line, small accents) — never the primary action colour.
///
/// All token *names* are stable; only their values evolve so the new identity
/// cascades to every screen that already reads these tokens.
class AppColors {
  AppColors._();

  // ─────────────────────────────────────────────────────────
  // Brand greens (from the Smart Campus Navigator logo)
  // ─────────────────────────────────────────────────────────
  static const Color primary = Color(0xFF00450D); // campus green — CTAs / icons
  static const Color primaryLight = Color(0xFFD9E6DA); // pale green tint
  static const Color primaryDark = Color(0xFF002203); // deep forest

  // ─────────────────────────────────────────────────────────
  // Warm accent — SECONDARY highlight ONLY (kept from the prototype)
  // ─────────────────────────────────────────────────────────
  static const Color accent = Color(0xFFFFA536);
  static const Color accentDark = Color(0xFFE88918);

  // ─────────────────────────────────────────────────────────
  // Neutral gray identity — this is the EXACT warm light-gray baked into the
  // floor-plan PNG backgrounds (sampled ≈ #EAE8E7). Using it app-wide AND as
  // the map backdrop means the plan dissolves into the background instead of
  // looking like a separate image placed on a card.
  // ─────────────────────────────────────────────────────────
  static const Color background = Color(0xFFF9F9F9);
  static const Color cardBg = Colors.white;
  static const Color searchBg = Color(0xFFF1F2F3);
  static const Color white = Colors.white;

  // Text
  static const Color textPrimary = Color(0xFF1A1C1C);
  static const Color textSecondary = Color(0xFF41493E);
  static const Color textLight = Color(0xFF717A6D);

  // Status
  static const Color success = Color(0xFF3FA06A);
  static const Color error = Color(0xFFE5484D);
  static const Color warning = Color(0xFFE88918);
  static const Color info = Color(0xFF2563EB);

  // Borders / hairlines — neutral & subtle so they read cleanly on gray
  static const Color border = Color(0xFFC0C9BB);
  static const Color hairline = Color(0xFFE2E2E2);

  // ─────────────────────────────────────────────────────────
  // Surfaces & depth
  // ─────────────────────────────────────────────────────────

  // Deeper heading ink for stronger contrast / hierarchy
  static const Color ink = Color(0xFF1A1C1C);

  static const Color surface = Colors.white;
  static const Color surfaceAlt = Color(0xFFF3F3F3);
  static const Color cardMint = Color(0xFFD9E6DA);
  static const Color floorMapBackground = Color(0xFFEAE8E7);

  // Brand gradients
  static const List<Color> headerGradient = [
    Color(0xFF00450D),
    Color(0xFF005312),
  ];
  // Primary CTA is now GREEN (amber demoted to secondary).
  static const List<Color> ctaGradient = [Color(0xFF00450D), Color(0xFF005312)];
  // Amber gradient kept for the rare SECONDARY highlight button.
  static const List<Color> accentGradient = [
    Color(0xFFFFB54D),
    Color(0xFFF2941C),
  ];
  // Map backdrop is the SAME flat gray as the plan paper (and the app
  // background) so the floor plan blends seamlessly — no gradient, no seam.
  static const List<Color> mapBackdrop = [
    floorMapBackground,
    floorMapBackground,
  ];

  // Map / navigation markers + route line
  static const Color routeLine = Color(0xFFFFA536); // amber core (secondary)
  static const Color routeCasing = Colors.white; // outer casing
  static const Color sourceMarker = Color(0xFF00450D); // start (forest)
  static const Color destMarker = Color(0xFFE5484D); // destination (red)
  static const Color userMarker = Color(0xFFFFA536); // live user (amber)
  static const Color navIndicator = accent; // bottom-nav selected underline

  // Soft NEUTRAL elevation presets (use as BoxDecoration.boxShadow)
  static const List<BoxShadow> e1 = [
    BoxShadow(color: Color(0x0D000000), blurRadius: 6, offset: Offset(0, 2)),
  ];
  static const List<BoxShadow> e2 = [
    BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4)),
  ];
  static const List<BoxShadow> e3 = [
    BoxShadow(color: Color(0x1F000000), blurRadius: 30, offset: Offset(0, 14)),
  ];
}
