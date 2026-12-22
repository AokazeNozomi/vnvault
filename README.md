# VNVault

Self-hosted Visual Novel library server and cross-platform gamepad-first launcher for Steam Deck and desktop.

## Planned Highlights

- **Full VNDB Metadata:** VNDB API v2 (Kana) + nightly tag & trait dumps — characters, portraits, traits, spoiler-filtered tags (`Content` / `Technical` / `Sexual`), per-image sexuality/violence filters, releases, patches, and relations.
- **Unpacked Library Native:** Indexes unpacked Visual Novel directories, multi-episode structures, and restoration/translation patches directly without requiring re-archiving.
- **On-Demand Delivery & Save Sync:** Resumable HTTP downloads with integrity checks and automatic cross-device save sync (Steam Deck & Windows).
- **Steam Deck Gaming Mode First:** Standalone gamepad-first Flutter desktop app launching Windows VNs via `umu-run` / GE-Proton with Japanese locale and per-engine presets.
- **Plausible-Deniability Vault Privacy:** Dual-tier SFW / Restricted server separation, hidden unlock trigger + PIN, SteamOS `gocryptfs` encrypted local storage, auto-lock on sleep/exit, and zero Steam `steamapps/` footprint for shared-device family privacy.

> Status: Architecture & planning in progress.
