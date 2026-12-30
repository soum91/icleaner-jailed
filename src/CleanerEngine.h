// CleanerEngine.h
// Shared data-partition cleaning engine for the Terminus/WorseQuery jailed
// environment on iOS 27.x. Used by both the CLI tool and the IPA app.
#import <Foundation/Foundation.h>

typedef NS_OPTIONS(NSUInteger, ICCategory) {
    ICCacheFiles    = 1 << 0,
    ICLogFiles      = 1 << 1,
    ICTempFiles     = 1 << 2,
    ICSafari        = 1 << 3,
    ICAppArchives   = 1 << 4,
    ICBatteryData   = 1 << 5,
    ICMessageAttach = 1 << 6, // destructive, opt-in
    ICSafariPrivate = 1 << 7, // destructive, opt-in
    ICSafeDefault   = ICCacheFiles | ICLogFiles | ICTempFiles | ICSafari |
                      ICAppArchives | ICBatteryData,
};

// Set a sink for progress/output lines. Pass nil to fall back to stdout.
void ICSetLogger(void (^logger)(NSString *line));

// Wire your WorseQuery sandbox escape inside this. Returns YES only when the
// process is root with the sandbox lifted. Fails closed otherwise.
BOOL ICBecomePrivileged(void);

// Toggle per-file path logging (verbose). Default NO.
void ICSetVerbose(BOOL verbose);

// Zero the running totals before a run.
void ICResetStats(void);

// Run the selected categories. arm == NO is a dry run (nothing deleted).
void ICRunCategories(ICCategory cats, BOOL arm);

// Totals from the most recent run.
unsigned long long ICLastBytes(void);
unsigned long long ICLastItems(void);

// Format bytes as a human string (e.g. "12.34 MB").
NSString *ICHuman(unsigned long long bytes);
