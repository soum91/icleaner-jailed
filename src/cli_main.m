// cli_main.m  --  command-line front end (for injection / terminal use)
#import "CleanerEngine.h"

static void usage(const char *p) {
    printf(
"icleaner-jailed  (data-partition cleaner for Terminus/WorseQuery, iOS 27.x)\n"
"usage: %s [--arm] [--verbose] [categories...]\n\n"
"  Dry-run by default. Pass --arm to delete.\n\n"
"categories (default = safe set):\n"
"  cache logs tmp safari archives battery\n"
"  attachments      (DESTRUCTIVE) iMessage/MMS attachments\n"
"  safari-private   (DESTRUCTIVE) Safari cookies + history\n"
"  all-safe         the whole safe set\n", p);
}

int main(int argc, char **argv) {
@autoreleasepool {
    ICCategory cats = 0; BOOL arm = NO; BOOL verbose = NO;
    for (int i = 1; i < argc; i++) {
        NSString *a = @(argv[i]);
        if ([a isEqualToString:@"--arm"]) arm = YES;
        else if ([a isEqualToString:@"--verbose"] || [a isEqualToString:@"-v"]) verbose = YES;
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
    ICSetVerbose(verbose);
    if (!ICBecomePrivileged()) {
        fprintf(stderr, "refusing to run without privilege. nothing touched.\n");
        return 1;
    }
    ICRunCategories(cats, arm);
    if (!arm) printf("re-run with --arm to actually delete.\n");
    return 0;
}
}
