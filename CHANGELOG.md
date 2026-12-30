# iCleaner Jailed

Data-partition cleaner for a Terminus + WorseQuery jailed environment on iOS 27.x (iPhone 17 / A19). The safe half of iCleaner Pro's clean passes, built from iCleaner 7.10.0's own target paths.

## Unreleased / 0.1.0

First build.

- UIKit app (Dry Run / Clean) plus a CLI front end for injection use.
- Safe categories: app + system caches, per-container caches and snapshots, system and per-app logs, crash reports, temp dirs, Safari/WebKit caches, leftover app archives, battery archives.
- Dry-run by default; Clean requires a confirm. Hard scope guard limits every delete to an allowlist of data-partition cache/log/temp roots.
- Destructive categories (iMessage attachments, Safari cookies/history) are CLI-only and opt-in.
- System-partition trimming (languages, keyboards, fonts, voices) is omitted: the iOS 27 system volume is a sealed read-only snapshot, so it is not writable even with kernel R/W.
- You must wire your sandbox escape into ICBecomePrivileged(); the app refuses to run until it reports root + lifted sandbox.

Note: the IPA is unsigned (ldid pseudo-signed). Sign it on-device or with your own cert before installing.
