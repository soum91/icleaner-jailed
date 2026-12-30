// icleaner_lite.m
//
// A data-partition cleaner for a Terminus/WorseQuery jailed environment on
// iOS 27.x (iPhone 17 / A19). It reproduces the SAFE half of iCleaner Pro's
// clean passes using the exact target paths lifted from iCleaner 7.10.0.
//
// What it does NOT do, on purpose:
//   - It never touches /System, /usr, /Applications, /var/jb, app bundles,
//     photos, SMS database, mail, or anything outside an allowlisted set of
//     data-partition cache/log/tmp roots.
//   - It never writes to the sealed system volume (impossible on iOS 27 SSV
//     anyway), so all of iCleaner's "system trim" categories are omitted.
//
// Model: clear the CONTENTS of a cache/log/tmp directory, keep the directory
// itself (apps expect it to exist). Symlinks are unlinked, never followed out
// of scope. Dry-run is the default; you must pass --arm to actually delete.
//
// Privilege: this assumes it is already running as root with the sandbox
// lifted. Wire ic_become_privileged() to your WorseQuery escape. If the escape
// has not landed, the tool refuses to run rather than half-clean.
//
// Build: see README.md (clang one-liner, or Theos).

#import <Foundation/Foundation.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>

// ---------------------------------------------------------------------------
// Categories
// ---------------------------------------------------------------------------
typedef NS_OPTIONS(NSUInteger, ICCategory) {
    ICCacheFiles      = 1 << 0, // app + system caches, snapshots, icon caches
    ICLogFiles        = 1 << 1, // system + per-app logs, crash reports
    ICTempFiles       = 1 << 2, // tmp dirs
    ICSafari          = 1 << 3, // Safari + WebKit caches (NOT cookies/history)
    ICAppArchives     = 1 << 4, // leftover .ipa archives
    ICBatteryData     = 1 << 5, // BatteryLife archives
    ICMessageAttach   = 1 << 6, // iMessage/MMS attachments  (DESTRUCTIVE, opt-in)
    ICSafariPrivate   = 1 << 7, // Safari cookies + history  (DESTRUCTIVE, opt-in)
    ICSafeDefault     = ICCacheFiles | ICLogFiles | ICTempFiles | ICSafari |
                        ICAppArchives | ICBatteryData,
};

// ---------------------------------------------------------------------------
// Globals / stats
// ---------------------------------------------------------------------------
static BOOL  gArm        = NO;   // actually delete?
static BOOL  gVerbose    = NO;
static unsigned long long gBytes = 0;   // bytes freed / would free
static unsigned long long gItems = 0;   // files removed / would remove

// ---------------------------------------------------------------------------
// Scope guard. A path is in-scope only if it sits under one of these
// data-partition prefixes. Anything else is refused, no matter who asked.
// These are roots we only ever descend INTO; we never delete the root itself.
// ---------------------------------------------------------------------------
static NSArray<NSString *> *allowedPrefixes(void) {
    return @[
        @"/var/mobile/Library/Caches",
        @"/var/mobile/Library/Logs",
        @"/var/mobile/Library/WebKit",
        @"/var/mobile/Library/Safari",
        @"/var/mobile/Library/BatteryLife/Archives",
        @"/var/mobile/Library/SMS/Attachments",
        @"/var/mobile/Library/SMS/Parts",
        @"/var/mobile/Media/ApplicationArchives",
        @"/var/mobile/Containers/Data/Application",
        @"/var/mobile/Containers/Data/PluginKitPlugin",
        @"/var/mobile/Containers/Shared/AppGroup",
        @"/var/root/Library/Caches",
        @"/var/root/Library/Logs",
        @"/var/log",
        @"/var/logs",
        @"/var/tmp",
        @"/var/wireless/Library/Logs",
        @"/tmp",
    ];
}

// Hard deny list: never descend into or remove these even if a prefix matches.
static NSArray<NSString *> *denyContains(void) {
    return @[
        @"/var/jb",                 // the jailbreak itself
        @"/DCIM",                   // photos
        @"/PhotoData",
        @"/Media/DCIM",
        @"/CameraRoll",
        @"sms.db",                  // message database (attachments only)
        @"/Containers/Bundle",      // app binaries
        @"/MobileSoftwareUpdate",
    ];
}

static BOOL pathInScope(NSString *path) {
    NSString *std = [path stringByStandardizingPath];
    for (NSString *bad in denyContains()) {
        if ([std rangeOfString:bad].location != NSNotFound) return NO;
    }
    for (NSString *ok in allowedPrefixes()) {
        if ([std isEqualToString:ok]) return YES;
        if ([std hasPrefix:[ok stringByAppendingString:@"/"]]) return YES;
    }
    return NO;
}

// ---------------------------------------------------------------------------
// Recursive delete of a directory's CONTENTS (keeps dir). POSIX, lstat-based,
// never follows symlinks out of the tree. Returns bytes accounted.
// ---------------------------------------------------------------------------
static void removeEntry(int parentFd, const char *name, NSString *fullPath);

static void clearDirContents(NSString *dirPath) {
    if (!pathInScope(dirPath)) {
        if (gVerbose) fprintf(stderr, "[skip oos] %s\n", dirPath.UTF8String);
        return;
    }
    int dfd = open(dirPath.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (dfd < 0) return;
    DIR *d = fdopendir(dfd);
    if (!d) { close(dfd); return; }
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        NSString *child = [dirPath stringByAppendingPathComponent:@(e->d_name)];
        removeEntry(dfd, e->d_name, child);
    }
    closedir(d); // also closes dfd
}

static void removeEntry(int parentFd, const char *name, NSString *fullPath) {
    struct stat st;
    if (fstatat(parentFd, name, &st, AT_SYMLINK_NOFOLLOW) != 0) return;

    if (S_ISDIR(st.st_mode)) {
        // Recurse, then rmdir the now-empty dir (but never a scope root).
        int cfd = openat(parentFd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
        if (cfd >= 0) {
            DIR *d = fdopendir(cfd);
            if (d) {
                struct dirent *e;
                while ((e = readdir(d)) != NULL) {
                    if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
                    NSString *gc = [fullPath stringByAppendingPathComponent:@(e->d_name)];
                    removeEntry(cfd, e->d_name, gc);
                }
                closedir(d);
            } else {
                close(cfd);
            }
        }
        // Only rmdir if this dir is strictly inside a scope root, not the root.
        BOOL isRoot = NO;
        for (NSString *ok in allowedPrefixes())
            if ([[fullPath stringByStandardizingPath] isEqualToString:ok]) { isRoot = YES; break; }
        if (!isRoot) {
            if (gArm) unlinkat(parentFd, name, AT_REMOVEDIR);
        }
    } else {
        // Regular file, symlink, socket, etc. Count its size, unlink it.
        gBytes += (unsigned long long)st.st_size;
        gItems += 1;
        if (gVerbose) printf("%s %s (%llu b)\n", gArm ? "rm  " : "would rm", fullPath.UTF8String, (unsigned long long)st.st_size);
        if (gArm) {
            if (unlinkat(parentFd, name, 0) != 0 && gVerbose)
                fprintf(stderr, "[fail] %s: %s\n", fullPath.UTF8String, strerror(errno));
        }
    }
}

// Clear each of several absolute roots.
static void clearRoots(NSArray<NSString *> *roots) {
    for (NSString *r in roots) clearDirContents(r);
}

// For every app/plugin/appgroup data container, clear the given relative subpaths.
static void clearPerContainer(NSArray<NSString *> *containerRoots,
                              NSArray<NSString *> *relSubpaths) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *base in containerRoots) {
        NSArray *uuids = [fm contentsOfDirectoryAtPath:base error:nil];
        for (NSString *u in uuids) {
            NSString *container = [base stringByAppendingPathComponent:u];
            for (NSString *rel in relSubpaths) {
                clearDirContents([container stringByAppendingPathComponent:rel]);
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Category runners. Target paths are taken verbatim from iCleaner 7.10.0.
// ---------------------------------------------------------------------------
static NSArray<NSString *> *dataContainers(void) {
    return @[ @"/var/mobile/Containers/Data/Application",
              @"/var/mobile/Containers/Data/PluginKitPlugin",
              @"/var/mobile/Containers/Shared/AppGroup" ];
}

static void runCacheFiles(void) {
    clearRoots(@[ @"/var/mobile/Library/Caches",
                  @"/var/root/Library/Caches" ]);
    clearPerContainer(dataContainers(), @[
        @"Library/Caches",
        @"Library/Caches/Snapshots",
        @"Library/SplashBoard/Snapshots",
    ]);
}

static void runLogFiles(void) {
    clearRoots(@[ @"/var/log",
                  @"/var/logs",
                  @"/var/mobile/Library/Logs",
                  @"/var/mobile/Library/Logs/CrashReporter",
                  @"/var/root/Library/Logs",
                  @"/var/wireless/Library/Logs" ]);
    clearPerContainer(dataContainers(), @[ @"Library/Logs" ]);
}

static void runTempFiles(void) {
    clearRoots(@[ @"/var/tmp", @"/tmp" ]);
    clearPerContainer(dataContainers(), @[ @"tmp" ]);
}

static void runSafari(void) {
    // Caches only. Cookies/history are the private opt-in category.
    clearRoots(@[ @"/var/mobile/Library/Caches/Safari",
                  @"/var/mobile/Library/Caches/com.apple.mobilesafari",
                  @"/var/mobile/Library/Caches/com.apple.WebAppCache",
                  @"/var/mobile/Library/WebKit/Databases",
                  @"/var/mobile/Library/WebKit/LocalStorage" ]);
}

static void runSafariPrivate(void) {
    clearRoots(@[ @"/var/mobile/Library/WebKit/Cookies",
                  @"/var/mobile/Library/Safari/History",
                  @"/var/mobile/Library/Safari/History.db" ]);
}

static void runAppArchives(void) {
    clearRoots(@[ @"/var/mobile/Media/ApplicationArchives" ]);
}

static void runBatteryData(void) {
    clearRoots(@[ @"/var/mobile/Library/BatteryLife/Archives" ]);
}

static void runMessageAttach(void) {
    clearRoots(@[ @"/var/mobile/Library/SMS/Attachments",
                  @"/var/mobile/Library/SMS/Parts" ]);
}

// ---------------------------------------------------------------------------
// Privilege gate. REPLACE the body with your WorseQuery sandbox-escape call.
// Must return YES only once this process can freely stat/unlink under /var as
// root. The default check just verifies uid 0 and a writable probe so the tool
// fails closed if you haven't wired the escape yet.
// ---------------------------------------------------------------------------
static BOOL ic_become_privileged(void) {
    // TODO: call your Terminus kR/W + WorseQuery escape here, e.g.
    //   if (!worsequery_patch_creds_and_unsandbox()) return NO;
    if (geteuid() != 0) {
        fprintf(stderr, "not root (euid=%d). Escape not wired/landed.\n", geteuid());
        return NO;
    }
    // Probe: can we open a protected data-partition dir we don't own?
    int fd = open("/var/mobile/Library/Logs", O_RDONLY | O_DIRECTORY);
    if (fd < 0) {
        fprintf(stderr, "sandbox still active (can't open /var/mobile/Library/Logs: %s).\n",
                strerror(errno));
        return NO;
    }
    close(fd);
    return YES;
}

// ---------------------------------------------------------------------------
// Human-readable size
// ---------------------------------------------------------------------------
static NSString *human(unsigned long long b) {
    const char *u[] = {"B","KB","MB","GB","TB"};
    double v = (double)b; int i = 0;
    while (v >= 1024.0 && i < 4) { v /= 1024.0; i++; }
    return [NSString stringWithFormat:@"%.2f %s", v, u[i]];
}

static void usage(const char *p) {
    printf(
"icleaner_lite  (data-partition cleaner for Terminus/WorseQuery, iOS 27.x)\n"
"usage: %s [--arm] [--verbose] [categories...]\n\n"
"  Dry-run by default: prints what it WOULD free. Pass --arm to delete.\n\n"
"categories (default = safe set):\n"
"  cache      app + system caches, snapshots, icon caches\n"
"  logs       system + per-app logs, crash reports\n"
"  tmp        temporary files\n"
"  safari     Safari / WebKit caches (keeps cookies + history)\n"
"  archives   leftover app .ipa archives\n"
"  battery    battery usage archives\n"
"  --- destructive, never in the default set ---\n"
"  attachments  iMessage/MMS attachments (deletes user data)\n"
"  safari-private  Safari cookies + history\n"
"  all-safe   the whole safe set (same as no args)\n", p);
}

int main(int argc, char **argv) {
@autoreleasepool {
    ICCategory cats = 0;
    for (int i = 1; i < argc; i++) {
        NSString *a = @(argv[i]);
        if ([a isEqualToString:@"--arm"]) gArm = YES;
        else if ([a isEqualToString:@"--verbose"] || [a isEqualToString:@"-v"]) gVerbose = YES;
        else if ([a isEqualToString:@"-h"] || [a isEqualToString:@"--help"]) { usage(argv[0]); return 0; }
        else if ([a isEqualToString:@"cache"]) cats |= ICCacheFiles;
        else if ([a isEqualToString:@"logs"]) cats |= ICLogFiles;
        else if ([a isEqualToString:@"tmp"]) cats |= ICTempFiles;
        else if ([a isEqualToString:@"safari"]) cats |= ICSafari;
        else if ([a isEqualToString:@"archives"]) cats |= ICAppArchives;
        else if ([a isEqualToString:@"battery"]) cats |= ICBatteryData;
        else if ([a isEqualToString:@"attachments"]) cats |= ICMessageAttach;
        else if ([a isEqualToString:@"safari-private"]) cats |= ICSafariPrivate;
        else if ([a isEqualToString:@"all-safe"]) cats |= ICSafeDefault;
        else { fprintf(stderr, "unknown arg: %s\n", argv[i]); usage(argv[0]); return 2; }
    }
    if (cats == 0) cats = ICSafeDefault;

    if (!ic_become_privileged()) {
        fprintf(stderr, "refusing to run without privilege. nothing touched.\n");
        return 1;
    }

    printf("mode: %s\n", gArm ? "ARMED (deleting)" : "DRY RUN (nothing deleted)");

    if (cats & ICCacheFiles)    { printf("== cache\n");       runCacheFiles(); }
    if (cats & ICLogFiles)      { printf("== logs\n");        runLogFiles(); }
    if (cats & ICTempFiles)     { printf("== tmp\n");         runTempFiles(); }
    if (cats & ICSafari)        { printf("== safari\n");      runSafari(); }
    if (cats & ICAppArchives)   { printf("== archives\n");    runAppArchives(); }
    if (cats & ICBatteryData)   { printf("== battery\n");     runBatteryData(); }
    if (cats & ICMessageAttach) { printf("== attachments\n"); runMessageAttach(); }
    if (cats & ICSafariPrivate) { printf("== safari-private\n"); runSafariPrivate(); }

    printf("\n%s %s across %llu items\n",
           gArm ? "freed" : "would free", human(gBytes).UTF8String, gItems);
    if (!gArm) printf("re-run with --arm to actually delete.\n");
    return 0;
}
}
