#import "AMLoginViewControllers.h"
#import "AMNative.h"
#import "AMForms.h"

static void AMOpenPrivacyPolicy(void) {
    NSString *file = [[AMAppModel shared].currentLangCode isEqualToString:@"en"] ? @"PRIVACY.md" : @"RGPD.md";
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://github.com/qcom-toolbox/Amethyst-Music/blob/main/" stringByAppendingString:file]]];
}

#pragma mark - Server setup

@interface AMServerSetupViewController () <UITextFieldDelegate>
@end

@implementation AMServerSetupViewController {
    UITextField *_url;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = AMTr(@"app_name");
    _url = AMMakeFormField(AMTr(@"server_example"));
    _url.keyboardType = UIKeyboardTypeURL;
    _url.returnKeyType = UIReturnKeyGo;
    _url.delegate = self;
    _url.text = [AMAppModel shared].serverUrl;
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:AMModelDidChangeNotification object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self.tableView]; }

- (BOOL)textFieldShouldReturn:(UITextField *)textField { [self connect]; return NO; }

- (void)connect {
    NSString *url = AMTrim(_url.text);
    if (!url.length || [AMAppModel shared].isLoading) return;
    [_url resignFirstResponder];
    [[AMAppModel shared] saveServer:url];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? AMTr(@"connect_server") : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? [AMAppModel shared].loginError : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMAppModel *m = [AMAppModel shared];
    if (indexPath.section == 0) return AMFormFieldCell(tableView, AMTr(@"server_url"), _url);
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"button"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"button"];
    c.textLabel.textAlignment = NSTextAlignmentCenter;
    c.accessoryView = nil;
    if (indexPath.section == 1) {
        c.textLabel.text = m.isLoading ? AMTr(@"logging_in") : AMTr(@"connect");
        c.textLabel.textColor = m.isLoading ? [UIColor grayColor] : AMNativeTint();
        c.textLabel.font = [UIFont boldSystemFontOfSize:17];
        if (m.isLoading) {
            UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
            [spin startAnimating];
            c.accessoryView = spin;
        }
    } else {
        c.textLabel.text = AMTr(@"no_server_create_own");
        c.textLabel.textColor = AMNativeTint();
        c.textLabel.font = [UIFont systemFontOfSize:15];
        c.textLabel.numberOfLines = 2;
        c.textLabel.adjustsFontSizeToFitWidth = YES;
    }
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) [_url becomeFirstResponder];
    else if (indexPath.section == 1) [self connect];
    else [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://github.com/qcom-toolbox/Amethyst-Music"]];
}

@end

#pragma mark - Login

@interface AMLoginViewController () <UITextFieldDelegate>
@end

typedef NS_ENUM(NSInteger, AMLoginSection) { AMLoginFields, AMLoginActions, AMLoginOffline, AMLoginFooter };

@implementation AMLoginViewController {
    UITextField *_user, *_pass;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    AMAppModel *m = [AMAppModel shared];
    self.title = AMNonBlank(m.siteName) ?: AMTr(@"app_name");
    _user = AMMakeFormField(AMTr(@"username"));
    _user.returnKeyType = UIReturnKeyNext;
    AMSetContentType(_user, @"username");
    _user.delegate = self;
    _user.text = m.prefs.savedUsername;
    _pass = AMMakeFormField(AMTr(@"password"));
    _pass.secureTextEntry = YES;
    _pass.returnKeyType = UIReturnKeyGo;
    AMSetContentType(_pass, @"password");
    _pass.delegate = self;
    _pass.text = m.prefs.savedPassword;
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:AMModelDidChangeNotification object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self.tableView]; }

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _user) [_pass becomeFirstResponder];
    else [self login];
    return NO;
}

- (BOOL)fieldsReady { return AMTrim(_user.text).length > 0 && _pass.text.length > 0 && ![AMAppModel shared].isLoading; }

- (void)login {
    if (![self fieldsReady]) return;
    [self.view endEditing:YES];
    [[AMAppModel shared] login:AMTrim(_user.text) password:_pass.text];
}

- (void)registerUser {
    if (![self fieldsReady]) return;
    [self.view endEditing:YES];
    [[AMAppModel shared] registerUser:AMTrim(_user.text) password:_pass.text];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case AMLoginFields: return 2;
        case AMLoginActions: return 2;
        case AMLoginOffline: return [AMAppModel shared].hasOfflineLibrary ? 1 : 0;
        default: return 2;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == AMLoginFields) return [AMAppModel shared].serverUrl;
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == AMLoginFields) return [AMAppModel shared].loginError;
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMAppModel *m = [AMAppModel shared];
    if (indexPath.section == AMLoginFields) {
        return indexPath.row == 0 ? AMFormFieldCell(tableView, AMTr(@"username"), _user) : AMFormFieldCell(tableView, AMTr(@"password"), _pass);
    }
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"button"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"button"];
    c.textLabel.textAlignment = NSTextAlignmentCenter;
    c.textLabel.font = [UIFont systemFontOfSize:17];
    c.textLabel.textColor = AMNativeTint();
    c.accessoryView = nil;
    switch (indexPath.section) {
        case AMLoginActions:
            if (indexPath.row == 0) {
                c.textLabel.text = m.isLoading ? AMTr(@"logging_in") : AMTr(@"login");
                c.textLabel.font = [UIFont boldSystemFontOfSize:17];
                if (m.isLoading) {
                    c.textLabel.textColor = [UIColor grayColor];
                    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
                    [spin startAnimating];
                    c.accessoryView = spin;
                }
            } else {
                c.textLabel.text = AMTr(@"create_account");
            }
            break;
        case AMLoginOffline:
            c.textLabel.text = AMTr(@"listen_offline");
            break;
        default:
            c.textLabel.font = [UIFont systemFontOfSize:15];
            c.textLabel.text = indexPath.row == 0 ? AMTr(@"change_server") : AMTr(@"rgpd_link_label");
            c.textLabel.textColor = indexPath.row == 0 ? AMNativeTint() : [UIColor grayColor];
            break;
    }
    return c;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AMAppModel *m = [AMAppModel shared];
    switch (indexPath.section) {
        case AMLoginFields: [(indexPath.row == 0 ? _user : _pass) becomeFirstResponder]; break;
        case AMLoginActions: if (indexPath.row == 0) [self login]; else [self registerUser]; break;
        case AMLoginOffline: [m openOfflineLibrary]; break;
        default: if (indexPath.row == 0) [m changeServer]; else AMOpenPrivacyPolicy(); break;
    }
}

@end
