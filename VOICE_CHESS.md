# Chess Ascendra — Hands-Free Voice Chess & Blindfold Mode

## Architecture

Voice Chess uses Android platform `SpeechRecognizer` and `TextToSpeech` via native Kotlin channels (`com.haryx.chessascendra/voice` and `com.haryx.chessascendra/voice_events`) in [MainActivity.kt](file:///d:/HARI%20KHATRI/CHESS%20ASCENDRA/app/android/app/src/main/kotlin/com/haryx/chessascendra/MainActivity.kt). No paid APIs and no large offline speech models are bundled.

### Runtime Dictionary Pack
Only the three compact runtime JSON files from `Ascendra-Voice-Moves-v2.zip` are bundled in `app/assets/voice/`:
- `commands.json` (434 case-sensitive short keys → 4,084 `ROLE:uci` candidates, 73.9 KB)
- `capture_commands.json` (516 capture keys → 3,920 role-specific capture paths, 59.6 KB)
- `vocabulary.json` (English, Hindi, Hinglish, NATO phonetic, and Devanagari aliases, 2.3 KB)

All 4 CSV reference files stay strictly outside the repository/APK. The 23 FEN fixture tests live strictly in `app/test/fixtures/positions.json` (excluded from `app/assets/` and APKs).

### Modular Services (`app/lib/domain/voice/`)
- `voice_preferences.dart` — Persisted settings (`VoiceMode`, `VoiceConfirmPolicy`, `VoiceAnnouncementStyle`, `BlindfoldHideMode`, language, voice, speed, pitch, volume, announce flags, auto-listen, prefer on-device).
- `voice_dictionary.dart` — Lazy asset loader and lookup wrapper.
- `chess_voice_command_parser.dart` — Case-sensitive SAN, spoken English/Hindi/Hinglish/NATO/Devanagari parsing, `to` vs `two` separation, mandatory capture flags (`takes`, `x`, `kills`, `मारो`, `ले लो` — using literal Hindi replacement since Dart `\b` is ASCII-only), dual interpretation for `"B takes C four"` (`Bxc4` vs `bxc4`), castling, promotions, source clarification, and 19 utility commands.
- `voice_move_resolver.dart` — Strict intersection with `dartchess` legal moves (normalizing castling to `e1g1`/`e1c1`/`e8g8`/`e8c8`), role + source + target + mandatory `isCapture` (including en passant), missing-promotion clarification (never auto-promotes), zero king captures, zero engine move guessing.
- `voice_announcement_service.dart` — Pronounceable phrases in `shortNotation`, `standard`, `detailed`, and `hindi`. Never sends raw SAN (`Nf3`, `Bxf4+`, `O-O-O`) directly to TTS.
- `voice_permission_manager.dart` — `RECORD_AUDIO` permission, SpeechRecognizer availability, on-device availability, and headset detection.
- `speech_recognition_service.dart` — Injectable `VoicePlatformBridge` interface + Android `MethodChannel`/`EventChannel` implementation.
- `voice_session_controller.dart` — 11-state machine (`idle`, `listening`, `recognizing`, `resolving`, `awaitingClarification`, `awaitingConfirmation`, `submittingMove`, `waitingForOpponent`, `speaking`, `recovering`, `stopped`), board snapshot guard (`gameId`, `fen`, `ply`, `turn`), duplicate callback suppression, partial result rejection, TTS echo prevention (`tts_start`/`tts_done`), bounded retries with backoff, and explicit confirmation for irreversible commands (`resign`, `acceptDraw`, `restart`).

## Modes & Privacy
1. **Tap to Speak** — Turn-scoped single utterance capture.
2. **Hands-Free Chess** — Auto-listens on player turn, pauses during opponent turn and TTS output, resumes after `tts_done` (restoring `awaitingConfirmation`/`awaitingClarification` when a reply is pending).
3. **Blindfold Chess** — Supports hiding pieces only or hiding the entire board with an instant `Reveal Board` toggle and full legal chess enforcement.

Privacy: Chess Ascendra does not record or permanently store raw microphone audio. When on-device recognition packs are unavailable, Android `SpeechRecognizer` may fall back to network speech recognition. Touch controls remain active at all times, and voice recognition never pauses competitive clocks.

## Real-Device Microphone Status
- Automated parser & resolver tests: `>= 150` parser cases + all 23 `positions.json` fixtures + mock bridge session tests (see test suite).
- Live POCO X6 5G microphone recognition accuracy: **Not yet measured** on this build because local Windows WDAC blocks `impellerc.exe`/`gen_snapshot.exe` and the GitHub repository is currently `PUBLIC` (blocking private CI push of official fantasy artwork). Do not treat simulated text tests as live microphone accuracy.
