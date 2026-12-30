# icleaner-lite

A data-partition cleaner for a Terminus + WorseQuery jailed environment on iOS 27.x (iPhone 17 / A19). It reproduces the safe half of iCleaner Pro's clean passes, using the exact target paths pulled from iCleaner 7.10.0's binary.

This is not a repack of iCleaner. iCleaner's deb is a closed rootful/rootless app that assumes Substrate, a package manager, and a writable system partition, none of which exist under a jailed Terminus setup. What carries over is iCleaner's vetted list of what is safe to delete. That list is baked into `src/icleaner_lite.m`.

## Why half of iCleaner is gone

iCleaner has two tabs. The Clean tab (caches, logs, temp, Safari, attachments, OTA leftovers, app archives, battery data, orphaned prefs) lives on the data partition under `/var`. The system-trim tab (languages, keyboards, fonts, voices, dictionaries, wallpapers, retina/iPad images) writes to `/System`.

On iOS 27 the system volume is a sealed, signed APFS snapshot (SSV). Kernel R/W plus a sandbox escape does not let you modify `/System`, so every system-trim category is impossible on 27.2, the same way it would be impossible for iCleaner itself. Those are also the categories that bootloop people. They are omitted on purpose. Only the data-partition cleaning is implemented, and that is fully doable with WorseQuery's escape.

## Safety model

- Dry-run by default. It prints what it would free and the item count. Nothing is deleted until you pass `--arm`.
- Hard scope guard. Every delete target is checked against an allowlist of data-partition cache/log/tmp roots in `allowedPrefixes()`. Anything outside is refused, regardless of args. A deny list (`denyContains()`) additionally blocks `/var/jb`, photos, the SMS database, app bundles, and OTA paths.
- Clear-contents, keep-dir. It empties a cache directory but leaves the directory, which is what apps expect. It never deletes a scope root itself.
- No symlink following out of scope. It uses `lstat`/`O_NOFOLLOW` and unlinks symlinks rather than walking through them.
- Fails closed. If the privilege gate does not confirm root + lifted sandbox, it runs nothing.

The destructive categories (`attachments`, `safari-private`) are never in the default set and must be named explicitly.

## Wire your escape

The one thing you must edit is `ic_become_privileged()` in `src/icleaner_lite.m`. Replace the body with your Terminus kR/W + WorseQuery call so that, on return, this process is uid 0 with the sandbox lifted. The stub currently just checks `euid == 0` and probes `/var/mobile/Library/Logs`, so if you run it unescaped it refuses rather than half-cleaning.

If your harness escapes the whole process before `main` (common with a jinsb-style inject), you can leave the stub as is, since the probe will already pass.

## Build

Standalone with clang (SDK + ldid):

```
xcrun -sdk iphoneos clang -arch arm64 -framework Foundation src/icleaner_lite.m -o icleaner_lite ; ldid -S icleaner_lite
```

Or with Theos, using the included `Makefile`:

```
make
```

Then push `icleaner_lite` to the device and run it under your escaped context.

## Run

```
./icleaner_lite                 # dry run, safe set, prints what it would free
./icleaner_lite --verbose       # same, lists every path
./icleaner_lite --arm           # delete the safe set
./icleaner_lite cache logs tmp  # pick categories, still dry run
./icleaner_lite --arm attachments   # explicit, deletes iMessage/MMS attachments
```

Always do a dry run first and read the total. If the number or the verbose list looks wrong, do not arm it.

## Categories

Safe set (default): `cache`, `logs`, `tmp`, `safari`, `archives`, `battery`.
Destructive (opt-in only): `attachments`, `safari-private`.
