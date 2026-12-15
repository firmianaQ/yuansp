// GENERATED FROM design/tokens.json - DO NOT EDIT DIRECTLY.
// Run: node scripts/sync_design_tokens.mjs

import 'dart:ui' show Color;

/// 全平台统一 Design Tokens（与 web/src/tokens.css 源自同一份 design/tokens.json）。
abstract final class YspTokens {
  // --- Brand ---
  static const Color brandAccent = Color(0xFFE50914);
  static const Color brandAccentHover = Color(0xFFF40612);
  static const Color brandAccentSoft = Color(0x29E50914);
  static const Color brandAccentGlow = Color(0x21E50914);
  static const Color brandAccentBorder = Color(0x73E50914);

  // --- Dark (Obsidian Cinema) ---
  static const Color darkCanvas = Color(0xFF141414);
  static const Color darkSurface = Color(0xFF181818);
  static const Color darkSurfaceElevated = Color(0xFF1F1F1F);
  static const Color darkSurfaceMuted = Color(0xFF222222);
  static const Color darkSurfaceHover = Color(0xFF2F2F2F);
  static const Color darkSurfaceLowest = Color(0xFF0F0F0F);
  static const Color darkSurfaceInput = Color(0xFF101010);
  static const Color darkSurfaceCode = Color(0xFF0B0B0B);
  static const Color darkCinemaBlack = Color(0xFF000000);
  static const Color darkTextPrimary = Color(0xFFF5F5F5);
  static const Color darkTextPure = Color(0xFFFFFFFF);
  static const Color darkTextSecondary = Color(0xFFD4D4D4);
  static const Color darkTextMuted = Color(0xFFA3A3A3);
  static const Color darkTextDisabled = Color(0xFF737373);
  static const Color darkTextOnLight = Color(0xFF0A0A0A);
  static const Color darkBorder = Color(0xFF2A2A2A);
  static const Color darkBorderSubtle = Color(0xFF262626);
  static const Color darkBorderStrong = Color(0xFF3A3A3A);
  static const Color darkBorderHover = Color(0x73FFFFFF);
  static const Color darkBorderGlass = Color(0x1FFFFFFF);
  static const Color darkScrimGlass = Color(0xEB141414);
  static const Color darkScrimBadge = Color(0xCC0A0A0A);
  static const Color darkScrimBackdrop = Color(0xE0000000);
  static const Color darkSuccess = Color(0xFF46D369);
  static const Color darkSuccessSoft = Color(0x2446D369);
  static const Color darkWarning = Color(0xFFFBBF24);
  static const Color darkWarningSoft = Color(0x24FBBF24);
  static const Color darkDanger = Color(0xFFF87171);
  static const Color darkDangerSoft = Color(0x24F87171);
  static const Color darkSkeletonBase = Color(0xFF1F1F1F);
  static const Color darkSkeletonHighlight = Color(0xFF2C2C2C);
  static const Color darkWindowCaption = Color(0xFF0B0B0B);
  static const Color darkWindowBorder = Color(0xFF222222);
  static const Color darkWindowText = Color(0xFFD4D4D4);

  // --- Light (Mobile Studio Light) ---
  static const Color lightCanvas = Color(0xFFF7F8FA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceMuted = Color(0xFFF0F2F5);
  static const Color lightPillBackground = Color(0xFFECEEF2);
  static const Color lightBorder = Color(0xFFEAECEF);
  static const Color lightTextPrimary = Color(0xFF111318);
  static const Color lightTextMuted = Color(0xFF6C7280);
  static const Color lightPrimaryInk = Color(0xFF14161D);
  static const Color lightAccent = Color(0xFFFF2E54);
  static const Color lightSuccess = Color(0xFF10B981);
  static const Color lightWarning = Color(0xFFF59E0B);
  static const Color lightDanger = Color(0xFFDC2626);
  static const Color lightSkeletonBase = Color(0xFFECEEF3);
  static const Color lightSkeletonHighlight = Color(0xFFF7F8FB);
  static const Color lightScrimBadge = Color(0xB8111318);
  static const Color lightScrimGlass = Color(0xE0FFFFFF);

  // --- Radius ---
  static const double radiusXs = 4.0;
  static const double radiusSm = 6.0;
  static const double radiusMd = 8.0;
  static const double radiusLg = 10.0;
  static const double radiusPill = 999.0;
  static const double radiusLightControl = 14.0;
  static const double radiusLightCard = 18.0;
  static const double radiusLightDialog = 22.0;

  // --- Layout ---
  static const double layoutPageMaxWidth = 1200.0;
  static const double layoutHubMaxWidth = 1040.0;
  static const double layoutSettingsMaxWidth = 880.0;
  static const double layoutTopbarHeight = 66.0;

  // --- Raw CSS hex / rgba strings for embedded LAN Web Console ---
  static const String hexDarkCanvas = '#141414';
  static const String hexBrandAccent = '#E50914';
  static const String lanCssRootVars = '''
    :root {
      color-scheme: dark;
      --bg: #141414;
      --surface: #181818;
      --surface-2: #222222;
      --surface-input: #101010;
      --surface-hover: #2F2F2F;
      --border: #2A2A2A;
      --border-glass: rgba(255, 255, 255, 0.12);
      --border-hover: rgba(255, 255, 255, 0.45);
      --text: #F5F5F5;
      --text-pure: #FFFFFF;
      --text-on-light: #0A0A0A;
      --muted: #A3A3A3;
      --accent: #E50914;
      --accent-hover: #F40612;
      --accent-soft: rgba(229, 9, 20, 0.16);
      --scrim-glass: rgba(20, 20, 20, 0.92);
      --scrim-badge: rgba(10, 10, 10, 0.80);
      --ok: #46D369;
      --warn: #FBBF24;
      --radius-xs: 4px;
      --radius: 6px;
      --radius-md: 8px;
    }''';
}
