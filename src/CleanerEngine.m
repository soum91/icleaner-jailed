// CleanerEngine.m
#import "CleanerEngine.h"
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>

static BOOL gArm = NO;
static BOOL gVerbose = NO;
static unsigned long long gBytes = 0;
static unsigned long long gItems = 0;
static void (^gLogger)(NSString *) = nil;

static void ICLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (gLogger) gLogger(s);
    else { printf("%s\n", s.UTF8String); }
}

void ICSetLogger(void (^logger)(NSString *)) { gLogger = [logger copy]; }
void ICSetVerbose(BOOL verbose) { gVerbose = verbose; }
void ICResetStats(void) { gBytes = 0; gItems = 0; }
unsigned long long ICLastBytes(void) { return gBytes; }
unsigned long long ICLastItems(void) { return gItems; }

NSString *ICHuman(unsigned long long b) {
    const char *u[] = {"B","KB","MB","GB","TB"};
    double v = (double)b; int i = 0;
    while (v >= 1024.0 && i < 4) { v /= 1024.0; i++; }
    return [NSString stringWithFormat:@"%.2f %s", v, u[i]];
}

// --- scope + deny ---------------------------------------------------------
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

static NSArray<NSString *> *denyContains(void) {
    return @[ @"/var/jb", @"/DCIM", @"/PhotoData", @"/Media/DCIM",
              @"/CameraRoll", @"sms.db", @"/Containers/Bundle",
              @"/MobileSoftwareUpdate" ];
}

static BOOL pathInScope(NSString *path) {
    NSString *std = [path stringByStandardizingPath];
    for (NSString *bad in denyContains())
        if ([std rangeOfString:bad].location != NSNotFound) return NO;
    for (NSString *ok in allowedPrefixes()) {
        if ([std isEqualToString:ok]) return YES;
        if ([std hasPrefix:[ok stringByAppendingString:@"/"]]) return YES;
    }
    return NO;
}

static BOOL isScopeRoot(NSString *path) {
    NSString *std = [path stringByStandardizingPath];
    for (NSString *ok in allowedPrefixes())
        if ([std isEqualToString:ok]) return YES;
    return NO;
}

// --- recursive delete of a directory's CONTENTS (keeps the dir) -----------
static void removeEntry(int parentFd, const char *name, NSString *fullPath);

static void clearDirContents(NSString *dirPath) {
    if (!pathInScope(dirPath)) {
        if (gVerbose) ICLog(@"[skip oos] %@", dirPath);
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
    closedir(d);
}

static void removeEntry(int parentFd, const char *name, NSString *fullPath) {
    struct stat st;
    if (fstatat(parentFd, name, &st, AT_SYMLINK_NOFOLLOW) != 0) return;

    if (S_ISDIR(st.st_mode)) {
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
        if (!isScopeRoot(fullPath) && gArm)
            unlinkat(parentFd, name, AT_REMOVEDIR);
    } else {
        gBytes += (unsigned long long)st.st_size;
        gItems += 1;
        if (gVerbose)
            ICLog(@"%@ %@ (%llu b)", gArm ? @"rm" : @"would rm",
                  fullPath, (unsigned long long)st.st_size);
        if (gArm && unlinkat(parentFd, name, 0) != 0 && gVerbose)
            ICLog(@"[fail] %@: %s", fullPath, strerror(errno));
    }
}

static void clearRoots(NSArray<NSString *> *roots) {
    for (NSString *r in roots) clearDirContents(r);
}

static NSArray<NSString *> *dataContainers(void) {
    return @[ @"/var/mobile/Containers/Data/Application",
              @"/var/mobile/Containers/Data/PluginKitPlugin",
              @"/var/mobile/Containers/Shared/AppGroup" ];
}

static void clearPerContainer(NSArray<NSString *> *relSubpaths) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *base in dataContainers()) {
        NSArray *uuids = [fm contentsOfDirectoryAtPath:base error:nil];
        for (NSString *u in uuids) {
            NSString *c = [base stringByAppendingPathComponent:u];
            for (NSString *rel in relSubpaths)
                clearDirContents([c stringByAppendingPathComponent:rel]);
        }
    }
}

// --- category runners (paths from iCleaner 7.10.0) ------------------------
static void runCacheFiles(void) {
    clearRoots(@[ @"/var/mobile/Library/Caches", @"/var/root/Library/Caches" ]);
    clearPerContainer(@[ @"Library/Caches", @"Library/Caches/Snapshots",
                         @"Library/SplashBoard/Snapshots" ]);
}
static void runLogFiles(void) {
    clearRoots(@[ @"/var/log", @"/var/logs", @"/var/mobile/Library/Logs",
                  @"/var/mobile/Library/Logs/CrashReporter",
                  @"/var/root/Library/Logs", @"/var/wireless/Library/Logs" ]);
    clearPerContainer(@[ @"Library/Logs" ]);
}
static void runTempFiles(void) {
    clearRoots(@[ @"/var/tmp", @"/tmp" ]);
    clearPerContainer(@[ @"tmp" ]);
}
static void runSafari(void) {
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

BOOL ICBecomePrivileged(void) {
    // TODO: call your Terminus kR/W + WorseQuery escape here, e.g.
    //   if (!worsequery_patch_creds_and_unsandbox()) return NO;
    if (geteuid() != 0) {
        ICLog(@"not root (euid=%d). Escape not wired/landed.", geteuid());
        return NO;
    }
    int fd = open("/var/mobile/Library/Logs", O_RDONLY | O_DIRECTORY);
    if (fd < 0) {
        ICLog(@"sandbox still active (can't open /var/mobile/Library/Logs: %s).",
              strerror(errno));
        return NO;
    }
    close(fd);
    return YES;
}

void ICRunCategories(ICCategory cats, BOOL arm) {
    gArm = arm;
    ICLog(@"mode: %@", arm ? @"ARMED (deleting)" : @"DRY RUN (nothing deleted)");

    struct { ICCategory bit; NSString *name; void (*fn)(void); } table[] = {
        { ICCacheFiles,    @"cache",          runCacheFiles },
        { ICLogFiles,      @"logs",           runLogFiles },
        { ICTempFiles,     @"tmp",            runTempFiles },
        { ICSafari,        @"safari",         runSafari },
        { ICAppArchives,   @"archives",       runAppArchives },
        { ICBatteryData,   @"battery",        runBatteryData },
        { ICMessageAttach, @"attachments",    runMessageAttach },
        { ICSafariPrivate, @"safari-private", runSafariPrivate },
    };
    for (unsigned i = 0; i < sizeof(table)/sizeof(table[0]); i++) {
        if (!(cats & table[i].bit)) continue;
        unsigned long long b0 = gBytes, n0 = gItems;
        table[i].fn();
        ICLog(@"== %@: %@ %@ (%llu items)", table[i].name,
              arm ? @"freed" : @"would free",
              ICHuman(gBytes - b0), gItems - n0);
    }
    ICLog(@"\n%@ %@ across %llu items", arm ? @"freed" : @"would free",
          ICHuman(gBytes), gItems);
}
