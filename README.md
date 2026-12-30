# iCleaner Jailed

A data-partition cleaner for a Terminus + WorseQuery jailed environment on iOS 27.x (iPhone 17 / A19). It reproduces the safe half of iCleaner Pro's clean passes, using the exact target paths pulled from iCleaner 7.10.0's binary.

This is not a repack of iCleaner. iCleaner's deb is a closed rootful/rootless app that assumes Substrate, a package manager, and a writable system partition, none of which exist under a jailed Terminus setup. What carries over is iCleaner's vetted list of what is safe to delete. That list is baked into `src/CleanerEngine.m`.

## Why half of iCleaner is gone

iCleaner has two tabs. The Clean tab (caches, logs, temp, Safari, attachments, OTA leftovers, app archives, battery data) lives on the data partition under `/var`. The system-trim tab (languages, keyboards, fonts, voices, dictionaries, wallpapers) writes to `/System`.

On iOS 27 the system volume is a sealed, signed APFS snapshot (SSV). Kernel R/W plus a sandbox escape does not let you modify `/System`, so every system-trim category is impossible on 27.2, the same as it would be for iCleaner itself. Those are also the categories that bootloop people. They are omitted on purpose. Only the data-partition cleaning is implemented, and that is fully doable with WorseQuery's escape.

## Layout

```
src/CleanerEngine.{h,m}   the cleaning engine (shared)
src/cli_main.m            command-line front end (for injection / terminal)
src/app_main.m            IPA entry point (UIApplicationMain)
src/AppDelegate.{h,m}     app delegate
src/ViewController.{h,m}  one screen: Dry Run / Clean + output log
app/Info.plist           bundle metadata (version/build substituted at build)
app/entitlements.plist    get-task-allow + platform-application
scripts/build_ipa.sh     builds + fake-signs + packages the IPA
.github/workflows/build.yml  macOS-runner build + release
Makefile                 Theos build for the CLI front end only
```

## Safety model

- Dry-run by default. Prints what it would free. The app's Clean button needs a confirm; the CLI needs `--arm`.
- Hard scope guard. Every delete target is checked against an allowlist of data-partition cache/log/temp roots in `allowedPrefixes()`. Anything outside is refused. A deny list additionally blocks `/var/jb`, photos, the SMS database, app bundles, and OTA paths.
- Clear-contents, keep-dir. Empties a cache directory but leaves the directory. Never deletes a scope root itself.
- No symlink following out of scope (`lstat` / `O_NOFOLLOW`).
- Fails closed. If the privilege gate does not confirm root + lifted sandbox, nothing runs.

Destructive categories (`attachments`, `safari-private`) are CLI-only and must be named explicitly.

## Wire your escape

Edit `ICBecomePrivileged()` in `src/CleanerEngine.m`. Replace the body with your Terminus kR/W + WorseQuery call so that, on return, the process is uid 0 with the sandbox lifted. The stub checks `euid == 0` and probes `/var/mobile/Library/Logs`, so it refuses rather than half-cleaning if the escape has not landed. If your harness escapes the whole process before launch (jinsb-style inject), the probe passes on its own.

## Build

The IPA is built on a macOS GitHub Actions runner (`.github/workflows/build.yml`). It compiles against the iPhoneOS SDK, fake-signs with `ldid`, zips the `Payload`, and publishes a release. Pushing to `main` (or running the workflow manually) produces `icleaner-jailed_<version>-b<build>.ipa` as both a build artifact and a release asset. The IPA is unsigned; sign it on-device or with your own cert before installing.

CLI front end, locally with Theos:

```
make
```

## Run (CLI)

```
./icleaner-jailed                 # dry run, safe set
./icleaner-jailed --verbose       # list every path
./icleaner-jailed --arm           # delete the safe set
./icleaner-jailed cache logs tmp  # pick categories, still dry run
./icleaner-jailed --arm attachments   # explicit, deletes iMessage/MMS attachments
```

Dry run first, read the total, then arm.
