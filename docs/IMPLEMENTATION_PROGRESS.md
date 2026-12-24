# CHESS ASCENDRA — Implementation Progress

## Phase 3 Root Causes & Fixes
1. **Unwanted microphone activation & speaking (`voice_preferences.dart`, `voice_session_controller.dart`, `gameplay_screen.dart`, `online_gameplay_screen.dart`):**
   - Root causes: `VoicePreferences` defaulted `announceOpponentMoves`, `announceChecks`, and `announceCaptures` to `true`, and persisted `mode != off` caused both gameplay screens to auto-instantiate `VoiceSessionController` inside `initState()`.
   - Fix: All speech/auto-listen flags default to `false` with one-time migration (`autoListenVersion: 3`, `voiceSpeechDefaultsVersion: 3`). Added strictly ephemeral per-game `_sessionConsentActive` flag (never persisted across games, rematches, restarts, navigation, or background resume). Both gameplay screens never auto-start Voice Chess on open or resume. Tapping the mic button activates Hands-Free (`activateHandsFreeSession()`); tapping again or backgrounding calls `deactivateSession()`, immediately stopping recording/recognition/TTS and hiding the strip.
2. **Time-control eligibility (`voice_preferences.dart`, `gameplay_screen.dart`, `online_gameplay_screen.dart`):**
   - Added `isVoiceEligibleTimeControl(tc)` enforcing `initialSeconds <= 0 || initialSeconds > 600`. All games with base time `<= 10m` (`1+0`, `1+1`, `2+1`, `3+0`, `3+2`, `5+0`, `5+5`, `10+0`, `10+5`) completely hide the mic button and never allocate speech resources. Remaining time falling below 10 min mid-game never disables an eligible session.
3. **`1 · G2`, `2 · D2` disambiguation & explicit piece mismatch (`chess_voice_command_parser.dart`, `voice_move_resolver.dart`, `voice_session_controller.dart`):**
   - Root causes: `_handleFinalTranscript` merged legal matches from unrelated noisy destination alternatives (e.g. `["g4", "d4"]`) into one `"Which pawn? G2 or D2?"` prompt; explicit piece mismatches (`"Knight H4"`) were skipped on `notFound` allowing bare-square alternative `"h4"` to silently move a pawn; saying `"pawn"` alone returned `ParsedUnrecognized`.
   - Fix: Never merge distinct destination squares across different alternatives; reject primary `tier 3` explicit piece/castle/en-passant mismatches immediately with an illegal-move error; added piece-only command listing **all 8** legal pawns at start; added `"pon"`, `"zero zero"`, `"oh oh"`, `"o o"`, `"zero zero zero"`, `"oh oh oh"`, `"o o o"`, bare `"castle"` (`"Kingside or Queenside?"`), `"en passant"`, `"cancel move"`, `"clear selection"`, `"start again"`, trailing check/mate stripping, and `"option 1"` / `"number 2"` / `"left"` / `"right"` / `"kingside"` / `"queenside"` spoken clarification.
4. **Ascendra Graphite & Sage design system & compact Voice strip (`design_tokens.dart`, `app_theme.dart`, `voice_bar_widget.dart`):**
   - Applied exact Graphite & Sage palette (`#1C2024`, `#282E34`, `#343B41`, `#779E8C`, `#426C59`, `#E9ECEF`, `#A5AEB5`, `#3A4248`, `#DCE3D5`, `#789587`, `#C8AB72`, `#69A97B`, `#E06C75`, `#D5A657`). Preserved user-chosen themes and Light/High-Contrast modes.
   - Replaced the oversized `112dp` panel / `72dp` circle with a sleek compact status strip (`<= 64dp`, 0px when OFF, Wrap chips for `>2` clarification candidates).
5. **Preserved & honest status:**
   - Native Vosk `SIGABRT` crash fix (`4ab57c1`, zero runtime `setGrammar()`) preserved intact.
   - No Maia model bundled; no paid SMTP provider configured; Render Free cannot continuously run background Stockfish workers.
   - Advertisements remain strictly OFF (`advertisementsEnabled = false`, `reviewAccessMode = FREE`).
   - Existing `GameReviewScreen` layout and all 27 Kings/Armies/progression rules preserved.
