#import "AMLoginViewControllers.h"

static AMRow *AMLogoRow(UIViewController *vc, NSArray<UILabel *> *(^labels)(AMTheme *t), CGFloat height) {
    return [AMRow reuse:@"AMLogoCell" height:height configure:^(UITableViewCell *c) {
        c.backgroundColor = [UIColor clearColor];
        for (UIView *v in c.contentView.subviews.copy) [v removeFromSuperview];
        AMTheme *t = [AMAppModel shared].theme;
        CGFloat y = 12, w = vc.view.bounds.size.width - 40;
        for (UIView *v in labels(t)) {
            CGSize s = [v isKindOfClass:[UILabel class]] ? CGSizeMake(w, AMTextHeight(((UILabel *)v).text, ((UILabel *)v).font, w)) : v.bounds.size;
            v.frame = CGRectMake(20 + (w - s.width) / 2, y, s.width, s.height);
            v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
            [c.contentView addSubview:v];
            y += s.height + 8;
        }
    } select:nil];
}

static UILabel *AMCentered(NSString *text, UIFont *font, UIColor *color) {
    UILabel *l = AMMakeLabel(font, color, 0);
    l.text = text;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

#pragma mark - Server setup

@interface AMServerSetupViewController () <UITextFieldDelegate>
@end

@implementation AMServerSetupViewController {
    NSString *_url;
}

- (instancetype)init {
    if ((self = [super initGrouped:YES])) _url = [AMAppModel shared].serverUrl;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AMTr(@"app_name");
}

- (void)connect {
    if (!AMTrim(_url).length) return;
    [self.view endEditing:YES];
    [[AMAppModel shared] saveServer:_url];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField { [self connect]; return NO; }

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    __weak AMServerSetupViewController *weakSelf = self;
    NSMutableArray *sections = [NSMutableArray array];

    AMSection *logo = [AMSection title:nil];
    [logo.rows addObject:AMLogoRow(self, ^NSArray *(AMTheme *t) {
        UIImageView *icon = [[UIImageView alloc] initWithImage:AMIcon(@"server")];
        icon.tintColor = t.accent;
        return @[icon, AMCentered(AMTr(@"app_name"), AMFont(32, AMWeightHeavy), t.accent),
                 AMCentered(AMTr(@"connect_server"), AMFont(15, AMWeightRegular), t.textMuted)];
    }, 190)];
    [sections addObject:logo];

    AMSection *field = [AMSection title:AMTr(@"server_url")];
    field.headerStyle = AMHeaderGrouped;
    field.footer = [@"Ex. " stringByAppendingString:AMTr(@"server_example")];
    [field.rows addObject:[AMRow reuse:@"AMTextFieldCell" height:48 configure:^(AMTextFieldCell *c) {
        AMServerSetupViewController *s = weakSelf;
        AMTheme *t = m.theme;
        c.field.text = s->_url;
        c.field.placeholder = AMTr(@"server_example");
        c.field.textColor = t.text;
        c.field.keyboardType = UIKeyboardTypeURL;
        c.field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        c.field.autocorrectionType = UITextAutocorrectionTypeNo;
        c.field.returnKeyType = UIReturnKeyGo;
        c.field.keyboardAppearance = t.isLight ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
        c.field.delegate = s;
        [c.field removeTarget:nil action:NULL forControlEvents:UIControlEventEditingChanged];
        [c.field addTarget:s action:@selector(urlTyped:) forControlEvents:UIControlEventEditingChanged];
    } select:nil]];
    [sections addObject:field];

    if (m.loginError) {
        AMSection *err = [AMSection title:nil];
        [err.rows addObject:[AMRow reuse:@"Default" height:MAX(48, AMTextHeight(m.loginError, AMFont(15, AMWeightRegular), self.view.bounds.size.width - 64) + 24) configure:^(UITableViewCell *c) {
            c.textLabel.text = m.loginError;
            c.textLabel.numberOfLines = 0;
            c.textLabel.font = AMFont(15, AMWeightRegular);
            c.textLabel.textColor = [UIColor colorWithRed:1 green:0.28 blue:0.34 alpha:1];
        } select:nil]];
        [sections addObject:err];
    }

    AMSection *connect = [AMSection title:nil];
    BOOL enabled = AMTrim(_url).length > 0 && !m.isLoading;
    [connect.rows addObject:[AMRow reuse:@"AMCenterButtonCell" height:48 configure:^(UITableViewCell *c) {
        AMTheme *t = m.theme;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.font = AMFont(17, AMWeightBold);
        c.textLabel.text = m.isLoading ? @"" : AMTr(@"connect");
        c.textLabel.textColor = enabled ? t.accent : t.textMuted;
        if (m.isLoading) {
            UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
            spin.color = t.textMuted;
            [spin startAnimating];
            c.accessoryView = spin;
        }
    } select:^{ [weakSelf connect]; }]];
    [sections addObject:connect];

    AMSection *link = [AMSection title:nil];
    [link.rows addObject:[AMRow reuse:@"AMCenterButtonCell" height:44 configure:^(UITableViewCell *c) {
        c.backgroundColor = [UIColor clearColor];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.font = AMFont(13, AMWeightRegular);
        c.textLabel.numberOfLines = 2;
        c.textLabel.text = AMTr(@"no_server_create_own");
        c.textLabel.textColor = m.theme.accent;
    } select:^{
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://github.com/qcom-toolbox/Amethyst-Music"]];
    }]];
    [sections addObject:link];
    return sections;
}

- (void)urlTyped:(UITextField *)f {
    BOOL wasEmpty = AMTrim(_url).length == 0;
    _url = f.text;
    if (wasEmpty != (AMTrim(_url).length == 0)) {
        // Only refresh the Connect button (keeps the keyboard up).
        [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:self.sections.count - 2]]
                              withRowAnimation:UITableViewRowAnimationNone];
    }
}

@end

#pragma mark - Login

@interface AMLoginViewController () <UITextFieldDelegate>
@end

@implementation AMLoginViewController {
    NSString *_username, *_password;
    BOOL _submitted;
}

- (instancetype)init {
    if ((self = [super initGrouped:YES])) {
        _username = [AMAppModel shared].prefs.savedUsername ?: @"";
        // Prefilled so a failed automatic login (no network at launch) is one tap away.
        _password = [AMAppModel shared].prefs.savedPassword ?: @"";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [AMAppModel shared].siteName;
}

- (BOOL)canSubmit { return !AMAppModel.shared.isLoading && _username.length && _password.length; }

- (void)login {
    if (![self canSubmit]) return;
    [self.view endEditing:YES];
    _submitted = YES;
    [[AMAppModel shared] login:_username password:_password];
}

- (void)registerUser {
    if (![self canSubmit]) return;
    [self.view endEditing:YES];
    _submitted = YES;
    [[AMAppModel shared] registerUser:_username password:_password];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField.tag == 1) {
        UITableViewCell *next = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:1]];
        [((AMTextFieldCell *)next).field becomeFirstResponder];
    } else {
        [self login];
    }
    return NO;
}

- (void)typed:(UITextField *)f {
    BOOL before = [self canSubmit];
    if (f.tag == 1) _username = f.text; else _password = f.text;
    if (before != [self canSubmit]) {
        [UIView performWithoutAnimation:^{
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:self.sections.count - 2] withRowAnimation:UITableViewRowAnimationNone];
        }];
    }
}

- (AMRow *)fieldRow:(NSInteger)tag placeholder:(NSString *)placeholder secure:(BOOL)secure {
    __weak AMLoginViewController *weakSelf = self;
    return [AMRow reuse:@"AMTextFieldCell" height:48 configure:^(AMTextFieldCell *c) {
        AMLoginViewController *s = weakSelf;
        AMTheme *t = [AMAppModel shared].theme;
        c.field.tag = tag;
        c.field.text = tag == 1 ? s->_username : s->_password;
        c.field.placeholder = placeholder;
        c.field.textColor = t.text;
        c.field.secureTextEntry = secure;
        c.field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        c.field.autocorrectionType = UITextAutocorrectionTypeNo;
        c.field.returnKeyType = tag == 1 ? UIReturnKeyNext : UIReturnKeyGo;
        c.field.keyboardAppearance = t.isLight ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
        c.field.delegate = s;
        [c.field removeTarget:nil action:NULL forControlEvents:UIControlEventEditingChanged];
        [c.field addTarget:s action:@selector(typed:) forControlEvents:UIControlEventEditingChanged];
    } select:nil];
}

- (AMRow *)buttonRow:(NSString *)title bold:(BOOL)bold enabled:(BOOL)enabled icon:(NSString *)icon action:(void (^)(void))action {
    return [AMRow reuse:@"AMCenterButtonCell" height:48 configure:^(UITableViewCell *c) {
        AMTheme *t = [AMAppModel shared].theme;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.font = AMFont(17, bold ? AMWeightBold : AMWeightRegular);
        c.textLabel.text = title;
        c.textLabel.textColor = enabled ? t.accent : t.textMuted;
        c.imageView.image = icon ? AMIcon(icon) : nil;
    } select:enabled ? action : nil];
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    __weak AMLoginViewController *weakSelf = self;
    NSMutableArray *sections = [NSMutableArray array];
    BOOL autoLogin = m.isLoading && !_submitted;

    AMSection *head = [AMSection title:nil];
    [head.rows addObject:AMLogoRow(self, ^NSArray *(AMTheme *t) {
        NSMutableArray *views = [NSMutableArray arrayWithObjects:AMCentered(m.siteName, AMFont(32, AMWeightHeavy), t.accent),
                                 AMCentered(m.serverUrl, AMFont(13, AMWeightRegular), t.textMuted), nil];
        if (m.isLoading) [views addObject:AMCentered(autoLogin ? AMTr(@"auto_login") : AMTr(@"logging_in"), AMFont(13, AMWeightRegular), t.textMuted)];
        return views;
    }, m.isLoading ? 130 : 104)];
    [sections addObject:head];

    AMSection *fields = [AMSection title:AMTr(@"login_required")];
    fields.headerStyle = AMHeaderGrouped;
    [fields.rows addObject:[self fieldRow:1 placeholder:AMTr(@"username") secure:NO]];
    [fields.rows addObject:[self fieldRow:2 placeholder:AMTr(@"password") secure:YES]];
    [sections addObject:fields];

    if (m.loginError) {
        AMSection *err = [AMSection title:nil];
        NSString *msg = m.loginError;
        [err.rows addObject:[AMRow reuse:@"Default" height:MAX(48, AMTextHeight(msg, AMFont(15, AMWeightRegular), self.view.bounds.size.width - 64) + 24) configure:^(UITableViewCell *c) {
            c.textLabel.text = msg;
            c.textLabel.numberOfLines = 0;
            c.textLabel.font = AMFont(15, AMWeightRegular);
            c.textLabel.textColor = [UIColor colorWithRed:1 green:0.28 blue:0.34 alpha:1];
        } select:nil]];
        [sections addObject:err];
    }

    AMSection *actions = [AMSection title:nil];
    BOOL ok = [self canSubmit];
    [actions.rows addObject:[self buttonRow:AMTr(@"login") bold:YES enabled:ok icon:nil action:^{ [weakSelf login]; }]];
    [actions.rows addObject:[self buttonRow:AMTr(@"create_account") bold:NO enabled:ok icon:nil action:^{ [weakSelf registerUser]; }]];
    if (m.hasOfflineLibrary) {
        [actions.rows addObject:[self buttonRow:AMTr(@"listen_offline") bold:NO enabled:YES icon:@"download" action:^{ [m openOfflineLibrary]; }]];
    }
    [sections addObject:actions];

    AMSection *footer = [AMSection title:nil];
    [footer.rows addObject:[AMRow reuse:@"AMCenterButtonCell" height:44 configure:^(UITableViewCell *c) {
        c.backgroundColor = [UIColor clearColor];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.text = AMTr(@"change_server");
        c.textLabel.textColor = m.theme.textMuted;
    } select:^{ [m changeServer]; }]];
    [footer.rows addObject:[AMRow reuse:@"AMCenterButtonCell" height:40 configure:^(UITableViewCell *c) {
        c.backgroundColor = [UIColor clearColor];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.font = AMFont(13, AMWeightRegular);
        c.textLabel.text = AMTr(@"rgpd_link_label");
        c.textLabel.textColor = m.theme.textMuted;
    } select:^{
        NSString *file = [m.currentLangCode isEqualToString:@"en"] ? @"PRIVACY.md" : @"RGPD.md";
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://github.com/qcom-toolbox/Amethyst-Music/blob/main/" stringByAppendingString:file]]];
    }]];
    [sections addObject:footer];
    return sections;
}

@end
