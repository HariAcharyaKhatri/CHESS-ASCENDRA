# CHESS ASCENDRA — Implementation Progress

## Phase 2 Root Causes & Fixes
1. **Online 4-move crash / instability (`VoskChessRecognizer.kt` + `online_gameplay_screen.dart`):**
   - **Confirmed real-device native crash (from POCO X6 5G `adb logcat -b crash -d`, `2026-12-24 18:07:46`):**
     - `Fatal signal 6 (SIGABRT)` in `libvosk.so` (`Recognizer::SetGrm(char const*)+768` called via `org.vosk.Recognizer.setGrammar`):
     - `Abort message: 'terminating due to uncaught exception of type kaldi::KaldiFatalError'`.
     - Root cause: `VoskChessRecognizer.updateGrammar()` called `recognizer?.setGrammar(json)` in place after moves while Kaldi/Vosk decoder state was finalized/reused, triggering an uncatchable C++ abort killing the whole Android process!
     - Fix: Removed runtime `recognizer?.setGrammar(json)` completely; `updateGrammar()` now only marks `grammarDirty = true`, and `startListening()` strictly stops any active `SpeechService` before safely closing and recreating `Recognizer(loadedModel, SAMPLE_RATE, grammarJson)` with sanitized `[a-z0-9 ]` grammar phrases + `[unk]`.
   - **Additional Dart/Socket hardening:** Shared Socket.IO client listeners were never removed in `dispose()`, handlers mutated `_game` in place without checking `matchId` or deduplicating repeated plies, and `main.dart` lacked global error recovery.
   - Fix: Bound/unbound every listener via `_bind`/`_unbindAll`, added `try/catch` guards + `(matchId, ply)` deduplication, immutable `_rebuildGameFromPayload`, and global error handlers in `main.dart`.
2. **Missing player names (`online_gameplay_screen.dart`, `socketServer.ts`, `inMemoryStore.ts`):**
   - Root cause: UI hardcoded `'Opponent (Black)'` / `'Opponent (White)'`; backend events omitted participant profile metadata.
   - Fix: Added `getMatchParticipantsMeta()` attached to `matchmaking:matched`, `room:joined`, `match:state`, `match:moved`, `match:ended`, `room:joined`, `friend:challenge_accepted`, and REST match endpoints. Added full top/bottom `_buildPlayerBar` showing flag, name, rating, clock, AI badge, captured pieces, material diff, and reconnecting indicator.
3. **Resignation incomplete termination (`online_gameplay_screen.dart`, `socketServer.ts`):**
   - Root cause: Resign emitted over socket without confirmation, without REST fallback, and `match:ended` only displayed a small banner instead of terminating via `PostGameResultModal`.
   - Fix: Confirmation dialog, idempotent server `match:resign` re-emitting `match:ended`, 1.8s REST fallback (`POST /api/v1/matches/:id/resign`), stops clocks/timers, single reward credit, and opens dismissible/reopenable `PostGameResultModal`.
4. **Private room duplicate route stack (`private_room_screen.dart`, `social_screens.dart`):**
   - Root cause: Each click on Create Room pushed a new `OnlineGameplayScreen(waitingRoomCode: ...)`.
   - Fix: Created single-screen `PrivateRoomScreen` with double-tap guard, Copy/Share ID, in-place **Generate New Room ID**, `DELETE /api/v1/rooms/:code` cleanup for unused open rooms, 30-min TTL, and `pushReplacement` into gameplay when joined.
5. **Username validation & auth credential sync (`authService.ts`, `postgresPersistence.ts`, `username_validator.dart`, `profile_and_settings_screens.dart`):**
   - Root cause: `postgresPersistence.ts` `ON CONFLICT (id) DO UPDATE` on `users` omitted `password_hash` and `token_version`. Frontend lacked shared validation rules, availability check, and change/recovery UX.
   - Fix: Added migration `003_auth_security.sql` (`token_version`, `email_verified`, `password_changed_at`, `password_reset_tokens`), updated `postgresPersistence.ts` to sync credentials & extended profiles/reviews/jobs atomically, added `GET /api/v1/auth/username-availability`, `POST /api/v1/auth/change-password`, `POST /api/v1/auth/forgot-password` (enumeration-safe, no paid SMTP), and `POST /api/v1/auth/reset-password` (SHA-256 hashed, single-use, 30-min expiry).
6. **Country picker, AI/Human profile viewers & review cache sync:**
   - Expanded country catalog to 110 ISO countries (`UN` + 109 countries) on both backend & Flutter.
   - Wired `showCountryPickerSheet` into `ProfileScreen` (synced via `PUT /api/v1/profiles/me`).
   - Added `AiProfileScreen` & `HumanProfileScreen` (real recorded stats only).
   - Wired best-effort `GameReviewScreen` sync to `POST /api/v1/matches/:matchId/review/submit` (preserving existing Review UI & `on_device` / `unverified` provenance).
   - **Honest limitations:** No Maia model file is bundled; AI fallback uses calibrated strength bots/Stockfish Light. No paid SMTP provider is enabled, so automated email delivery for password recovery is disabled. Render Free cannot safely run continuous background Stockfish workers, so durable analysis jobs execute when claimed by an active worker/client and cache permanently in PostgreSQL.
   - **Ads strictly disabled:** `advertisementsEnabled = false`, `reviewAccessMode = FREE`, zero ad SDKs/permissions.
