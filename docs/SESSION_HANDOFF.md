# CHESS ASCENDRA — Session Handoff

## Active State
- **Production Backend:** `https://chess-ascendra.onrender.com` (Render Free, Neon PostgreSQL, Upstash Redis TLS)
- **Download Website:** `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/`
- **Previous Published Release:** `v1.0.38` (commit `d02664d`, CI `51586313149`)
- **Signing Key:** Preserved at `C:\Users\harik\.android\chess-ascendra-release.jks` + GitHub Secrets (`ANDROID_KEYSTORE_*`). Never regenerate or print passwords.
- **Ads Policy:** Strictly OFF (`advertisementsEnabled = false`, `reviewAccessMode = FREE`, `allowFreeReviewWhenAdUnavailable = true`).
- **Owner Login:** Intentionally untouched — no manual credential reset performed.

## Next Steps After Phase 2 Release
1. Connect POCO X6 5G via USB and run two-account manual smoke test on the new production-signed Universal & ARM64 APKs (after backing up local data via **Settings → Export Local Backup (JSON)** and confirming before replacing the debug-signed APK).
2. Verify live Render auto-migration `003_auth_security.sql` and test `GET /api/v1/auth/username-availability`.
3. Optional future work: bundle a verified Maia model only when licensing/size permit, or connect a free-tier transactional email provider for automated password reset delivery.
