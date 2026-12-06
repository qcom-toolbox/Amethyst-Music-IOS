#import "AMRootViewController.h"
#import "AMUI.h"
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
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(screenChanged) name:AMScreenDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:AMThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(toast:) name:AMToastNotification object:nil];
    [nc addObserver:self selector:@selector(error:) name:AMErrorNotification object:nil];
    [nc addObserver:self selector:@selector(offlinePrompt) name:AMOfflinePromptNotification object:nil];
    _toast = AMMakeLabel(AMFont(15, AMWeightSemibold), [UIColor whiteColor], 2);
    _toast.textAlignment = NSTextAlignmentCenter;
    _toast.layer.cornerRadius = 18;
    _toast.clipsToBounds = YES;
    _toast.alpha = 0;
    [self themeChanged];
    [self show:YES];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (UIViewController *)childViewControllerForStatusBarStyle { return _current; }

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [AMAppModel shared].theme.isLight ? UIStatusBarStyleDefault : UIStatusBarStyleLightContent;
}

- (void)themeChanged {
    AMTheme *t = [AMAppModel shared].theme;
    self.view.backgroundColor = t.background;
    AMApplyWindowStyle(self.view.window ?: [UIApplication sharedApplication].delegate.window, t);
    _toast.backgroundColor = [t.panel colorWithAlphaComponent:0.95];
    _toast.textColor = t.text;
    [self setNeedsStatusBarAppearanceUpdate];
    if (AMSystemVersion() < 7) {
        // No per-controller status bar style before iOS 7.
        UIStatusBarStyle style = t.isLight ? UIStatusBarStyleDefault : UIStatusBarStyleBlackOpaque;
        [[UIApplication sharedApplication] setStatusBarStyle:style animated:NO];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    AMApplyWindowStyle(self.view.window, [AMAppModel shared].theme);
}

- (void)screenChanged { [self show:NO]; }

/// Rebuilds the visible screen when the screen, offline mode or language changes.
- (void)show:(BOOL)force {
    AMAppModel *m = [AMAppModel shared];
    if (!force && _current && m.screen == _shownScreen && m.offlineOnlyMode == _shownOffline && [m.language isEqualToString:_shownLanguage]) return;
    NSInteger keepTab = -1;
    if ([_current isKindOfClass:[AMMainTabController class]] && m.screen == AMScreenMain && [m.language isEqualToString:_shownLanguage ?: @""] == NO) {
        keepTab = [(AMMainTabController *)_current currentTab];
    } else if ([_current isKindOfClass:[AMMainTabController class]] && m.screen == AMScreenMain) {
        keepTab = [(AMMainTabController *)_current currentTab];
    }
    _shownScreen = m.screen;
    _shownOffline = m.offlineOnlyMode;
    _shownLanguage = m.language;
    UIViewController *next;
    switch (m.screen) {
        case AMScreenSetup: next = [[UINavigationController alloc] initWithRootViewController:[AMServerSetupViewController new]]; break;
        case AMScreenLogin: next = [[UINavigationController alloc] initWithRootViewController:[AMLoginViewController new]]; break;
        case AMScreenMain: {
            AMMainTabController *tabs = [AMMainTabController new];
            if (keepTab >= 0) [tabs selectTab:(AMTab)keepTab];
            else if (m.offlineOnlyMode) [tabs selectTab:AMTabOffline];
            next = tabs;
            break;
        }
    }
    UIViewController *old = _current;
    // Before iOS 5 there is no containment: forward the appearance callbacks by hand.
    BOOL manual = AMSystemVersion() < 5;
    [old willMoveToParentViewController:nil];
    [self addChildViewController:next];
    next.view.frame = self.view.bounds;
    next.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (manual) { [next viewWillAppear:NO]; [old viewWillDisappear:NO]; }
    if (_toast.superview) [self.view insertSubview:next.view belowSubview:_toast];
    else { [self.view addSubview:next.view]; [self.view addSubview:_toast]; }
    if (manual) [next viewDidAppear:NO];
    [next didMoveToParentViewController:self];
    _current = next;
    if (old) {
        next.view.alpha = 0;
        [UIView animateWithDuration:0.25 animations:^{ next.view.alpha = 1; } completion:^(BOOL f) {
            [old.view removeFromSuperview];
            if (manual) [old viewDidDisappear:NO];
            [old removeFromParentViewController];
        }];
    }
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = MIN(self.view.bounds.size.width - 40, 360);
    CGSize s = [_toast sizeThatFits:CGSizeMake(w - 32, 100)];
    CGFloat tw = MIN(w, s.width + 32), th = MAX(36, s.height + 16);
    _toast.frame = CGRectMake((self.view.bounds.size.width - tw) / 2, self.topLayoutGuide.length + 52, tw, th);
}

- (void)toast:(NSNotification *)note {
    _toast.text = note.userInfo[@"message"];
    [self.view bringSubviewToFront:_toast];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    NSInteger token = ++_toastToken;
    [UIView animateWithDuration:0.25 animations:^{ self->_toast.alpha = 1; }];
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
