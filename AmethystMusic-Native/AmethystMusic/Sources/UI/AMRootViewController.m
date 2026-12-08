#import "AMRootViewController.h"
#import "AMNative.h"
#import "AMLoginViewControllers.h"
#import "AMMainTabController.h"

@implementation AMRootViewController {
    UIViewController *_current;
    UILabel *_toast;
    NSInteger _toastToken;
    AMScreen _shownScreen;
    BOOL _shownOffline;
    NSString *_shownLanguage;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor whiteColor];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(screenChanged) name:AMScreenDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(toast:) name:AMToastNotification object:nil];
    [nc addObserver:self selector:@selector(error:) name:AMErrorNotification object:nil];
    [nc addObserver:self selector:@selector(offlinePrompt) name:AMOfflinePromptNotification object:nil];
    _toast = [UILabel new];
    _toast.font = [UIFont boldSystemFontOfSize:14];
    _toast.textColor = [UIColor whiteColor];
    _toast.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.85];
    _toast.numberOfLines = 2;
    _toast.textAlignment = NSTextAlignmentCenter;
    _toast.layer.cornerRadius = 8;
    _toast.clipsToBounds = YES;
    _toast.alpha = 0;
    _toast.userInteractionEnabled = NO;
    [self show:YES];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (UIViewController *)childViewControllerForStatusBarStyle { return _current; }

- (void)screenChanged { [self show:NO]; }

- (void)show:(BOOL)force {
    AMAppModel *m = [AMAppModel shared];
    if (!force && _current && m.screen == _shownScreen && m.offlineOnlyMode == _shownOffline && [m.language isEqualToString:_shownLanguage]) return;
    NSInteger keepTab = [_current isKindOfClass:[AMMainTabController class]] ? [(AMMainTabController *)_current currentTab] : -1;
    BOOL offlineChanged = m.offlineOnlyMode != _shownOffline;
    _shownScreen = m.screen;
    _shownOffline = m.offlineOnlyMode;
    _shownLanguage = m.language;
    UIViewController *next;
    switch (m.screen) {
        case AMScreenSetup: next = [[UINavigationController alloc] initWithRootViewController:[AMServerSetupViewController new]]; break;
        case AMScreenLogin: next = [[UINavigationController alloc] initWithRootViewController:[AMLoginViewController new]]; break;
        case AMScreenMain: {
            AMMainTabController *tabs = [AMMainTabController new];
            if (m.offlineOnlyMode && (offlineChanged || keepTab < 0)) [tabs selectTab:AMTabOffline];
            else if (keepTab >= 0) [tabs selectTab:(AMTab)keepTab];
            next = tabs;
            break;
        }
    }
    UIViewController *old = _current;
    [old willMoveToParentViewController:nil];
    [self addChildViewController:next];
    next.view.frame = self.view.bounds;
    next.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view insertSubview:next.view atIndex:0];
    [next didMoveToParentViewController:self];
    _current = next;
    [old.view removeFromSuperview];
    [old removeFromParentViewController];
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat maxW = MIN(self.view.bounds.size.width - 40, 340);
    CGSize s = [_toast sizeThatFits:CGSizeMake(maxW - 24, 80)];
    CGFloat w = MIN(maxW, s.width + 24), h = MAX(34, s.height + 14);
    // Above the tab bar, where it doesn't cover the navigation bar's buttons.
    _toast.frame = CGRectMake((self.view.bounds.size.width - w) / 2, self.view.bounds.size.height - 49 - h - 16, w, h);
}

- (void)toast:(NSNotification *)note {
    _toast.text = note.userInfo[@"message"];
    if (!_toast.superview) [self.view addSubview:_toast];
    [self.view bringSubviewToFront:_toast];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    NSInteger token = ++_toastToken;
    [UIView animateWithDuration:0.2 animations:^{ self->_toast.alpha = 1; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token != self->_toastToken) return;
        [UIView animateWithDuration:0.3 animations:^{ self->_toast.alpha = 0; }];
    });
}

- (void)error:(NSNotification *)note {
    UIViewController *host = AMTopViewController() ?: self;
    [AMAlert showAlertFrom:host title:AMTr(@"app_name") message:note.userInfo[@"message"]
                   buttons:@[[AMAlertButton cancel:AMTr(@"close") handler:nil]]];
}

- (void)offlinePrompt {
    AMAppModel *m = [AMAppModel shared];
    UIViewController *host = AMTopViewController() ?: self;
    [AMAlert showAlertFrom:host title:AMTr(@"connection_lost") message:nil buttons:@[
        [AMAlertButton title:AMTr(@"switch_offline") handler:^{ [m confirmOfflineMode]; }],
        [AMAlertButton cancel:AMTr(@"stay_here") handler:^{ [m dismissOfflineConfirmation]; }]]];
}

@end
