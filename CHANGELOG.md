# ElMUD Changelog

## Version 1.2 (2026-01-14) - Soundpack & Regex Fixes

### Soundpack Integration
- **Fixed Regex Compatibility**: Resolved "Unmatched ( or \(" error during soundpack import. Added `elmud--soundpack-convert-pcre-to-emacs` helper to convert MushClient's PCRE regex syntax (literal `\(`, `\d` classes) to Emacs Lisp regex syntax.
- **Artifact Filtering**: Added an automatic gag trigger to silence soundpack debugging artifacts (lines starting with `e ^A` followed by text like "weather ambience").
- **Ambiance Support**: 
  - Added support for `StartAmbiance()` calls in soundpack Lua code.
  - Mapped `StartAmbiance()` to a wildcard sound template `ambience/%s/*.ogg`.
  - Updated `elmud--msdp-trigger-sound-for-value` to handle wildcard expansion (`*` and `?`) in sound templates, allowing random file selection from directories.

### Changes
- Modified `elmud.el`:
  - Added `elmud--soundpack-convert-pcre-to-emacs`
  - Updated `elmud--soundpack-parse-mushclient-triggers` to use the converter
  - Updated `elmud--msdp-trigger-sound-for-value` for wildcard support
  - Updated `elmud--soundpack-msdp-block-triggers` to detect `StartAmbiance()`
  - Updated `elmud-import-mushclient-soundpack` to add artifact gag trigger

## Version 1.1 (2026-01-14)

### New Features

#### Soundpack Update Management
- Added `elmud-soundpack-list` - View all installed soundpacks with git repository info
- Added `elmud-soundpack-check-updates` - Check for available updates from git remotes
- Added `elmud-soundpack-update` - Update a specific soundpack
- Added `elmud-soundpack-update-all` - Update all installed soundpacks

#### Update System Features
- Git-based update checking (compares local vs remote commits)
- Reports how many commits behind
- Safe updates using `git pull --ff-only` (no merges)
- Automatic trigger re-import after updates
- Displays repository information (branch, commit hash, remote URL)
- Comprehensive error handling for git operations

#### Configuration
- Existing `elmud-soundpack-auto-update` now works with improved system
- Trigger re-import prompt after soundpack updates
- Detection of current MUD's soundpack for smart re-import

### Improvements

#### Soundpack Path Detection
- Fixed crash when `load-file-name` is nil
- Added support for Termux storage paths
- Added current directory relative path checking
- Now checks 7 different path patterns for better auto-detection

#### User Interface
- New `elmud-setup-soundpack` interactive wizard
- Dedicated output buffers for update status
- Clear status reporting with emoji indicators
- View mode for read-only result buffers

### Bug Fixes
- Fixed `elmud--soundpack-guess-root` null pointer crash
- Improved path resolution for symlinked directories
- Better handling of detached HEAD git states

### Internal Changes
- Added 10 new internal functions for git operations
- `elmud--soundpack-git-output` - Execute git and capture output
- `elmud--soundpack-repo-info` - Get repository metadata
- `elmud--soundpack-check-updates` - Check for updates
- `elmud--soundpack-update-repo` - Perform updates
- `elmud--soundpack-list-installed` - List soundpacks

### Documentation
- Added SOUNDPACK_UPDATES.md (381 lines) - Complete update system guide
- Added UPDATE_SYSTEM_SUMMARY.md - Implementation summary
- Updated CLAUDE.md with update commands and configuration
- Updated SOUNDPACK_STATUS.md with latest features

### Statistics
- Code: +275 lines in elmud.el (2,248 → 2,523 lines)
- Documentation: +655 lines across 3 files
- Functions: +10 (4 interactive, 6 internal)
- Test Results: ✓ All features tested and verified

## Version 1.0 (2026-01-13)

### Initial Release

#### Core Features
- Complete MUD client implementation
- Telnet protocol support (IAC, MTTS, GMCP, MSDP, MNES)
- ANSI color support with font-lock
- ASCII art filtering
- Input history with ring buffer
- Password prompt handling

#### Soundpack Integration
- MushClient XML plugin import
- Lua sound expression parsing
- 220+ line triggers
- 181+ MSDP triggers
- 1,246 sound files support
- Automatic soundpack setup

#### Emacspeak Integration
- Full speech output via `emacspeak-elmud.el`
- Voice personalities for ANSI colors
- Auditory icon system
- Speech queuing (non-interrupting)
- ANSI stripping for clean speech

#### Network Features
- TLS support for encrypted connections
- Built-in accessible MUD list
- Custom connection support
- MTTS screen reader announcement (bit 64)
- MSDP data monitoring

#### Trigger System
- Pattern-based text triggers
- MSDP variable triggers
- Gag and sound actions
- Speak modes (none, rest, line)
- Per-MUD trigger persistence

#### Files
- elmud.el (2,248 lines)
- emacspeak-elmud.el (159 lines)
- CLAUDE.md - Project documentation
- SOUNDPACK_STATUS.md - Integration guide