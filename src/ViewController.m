#import "ViewController.h"
#import "CleanerEngine.h"

@interface ViewController ()
@property (strong, nonatomic) UITextView *output;
@property (strong, nonatomic) UIButton *dryButton;
@property (strong, nonatomic) UIButton *cleanButton;
@end

@implementation ViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"iCleaner Jailed";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UIButton *dry = [UIButton buttonWithType:UIButtonTypeSystem];
    [dry setTitle:@"Dry Run" forState:UIControlStateNormal];
    dry.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [dry addTarget:self action:@selector(dryRun) forControlEvents:UIControlEventTouchUpInside];
    dry.translatesAutoresizingMaskIntoConstraints = NO;
    self.dryButton = dry;

    UIButton *clean = [UIButton buttonWithType:UIButtonTypeSystem];
    [clean setTitle:@"Clean (arm)" forState:UIControlStateNormal];
    clean.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [clean setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    [clean addTarget:self action:@selector(confirmClean) forControlEvents:UIControlEventTouchUpInside];
    clean.translatesAutoresizingMaskIntoConstraints = NO;
    self.cleanButton = clean;

    UITextView *tv = [UITextView new];
    tv.editable = NO;
    tv.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont systemFontOfSize:12];
    tv.backgroundColor = [UIColor secondarySystemBackgroundColor];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    self.output = tv;

    [self.view addSubview:dry];
    [self.view addSubview:clean];
    [self.view addSubview:tv];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [dry.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [dry.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [clean.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [clean.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [tv.topAnchor constraintEqualToAnchor:dry.bottomAnchor constant:12],
        [tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:8],
        [tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-8],
        [tv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-8],
    ]];

    [self append:@"iCleaner Jailed. Dry Run first, read the total, then Clean.\n"
                  "Only runs if the Terminus/WorseQuery escape has landed.\n"];
}

- (void)append:(NSString *)s {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.output.text = [self.output.text stringByAppendingString:s];
        NSRange end = NSMakeRange(self.output.text.length, 0);
        [self.output scrollRangeToVisible:end];
    });
}

- (void)setButtonsEnabled:(BOOL)on {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.dryButton.enabled = on;
        self.cleanButton.enabled = on;
    });
}

- (void)dryRun { [self runArmed:NO]; }

- (void)confirmClean {
    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:@"Clean now?"
        message:@"This deletes the safe cache/log/temp set for real. Did you read the dry-run total?"
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Clean"
        style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *x){ [self runArmed:YES]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)runArmed:(BOOL)arm {
    self.output.text = @"";
    [self setButtonsEnabled:NO];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        __weak typeof(self) ws = self;
        ICSetLogger(^(NSString *line){ [ws append:[line stringByAppendingString:@"\n"]]; });
        if (!ICBecomePrivileged()) {
            [self append:@"\nRefusing to run: not privileged. Wire WorseQuery into ICBecomePrivileged().\n"];
            [self setButtonsEnabled:YES];
            return;
        }
        ICResetStats();
        ICRunCategories(ICSafeDefault, arm);
        [self setButtonsEnabled:YES];
    });
}

@end
