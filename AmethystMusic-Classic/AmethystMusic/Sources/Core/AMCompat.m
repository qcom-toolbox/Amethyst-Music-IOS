#import "AMCompat.h"
#import <objc/runtime.h>

BOOL AMSystemAtLeast(NSInteger major, NSInteger minor) {
    static NSInteger sysMajor = -1, sysMinor = 0;
    if (sysMajor < 0) {
        NSArray *parts = [[UIDevice currentDevice].systemVersion componentsSeparatedByString:@"."];
        sysMajor = parts.count > 0 ? [parts[0] integerValue] : 7;
        sysMinor = parts.count > 1 ? [parts[1] integerValue] : 0;
    }
    return sysMajor > major || (sysMajor == major && sysMinor >= minor);
}

void AMOnMain(dispatch_block_t block) {
    if ([NSThread isMainThread]) block(); else dispatch_async(dispatch_get_main_queue(), block);
}

UIImage *AMIcon(NSString *name) {
    static AMCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [AMCache new]; });
    UIImage *img = [cache objectForKey:name];
    if (!img) {
        img = [[UIImage imageNamed:name] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        if (img) [cache setObject:img forKey:name];
    }
    return img;
}

NSString *AMTrim(NSString *s) {
    return s ? [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}

NSString *AMNonBlank(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return nil;
    return AMTrim(s).length ? s : nil;
}

double AMRandom01(void) {
    return (double)arc4random() / ((double)UINT32_MAX + 1.0);
}

NSArray *AMShuffled(NSArray *array) {
    NSMutableArray *m = [array mutableCopy];
    for (NSUInteger i = m.count; i > 1; i--) {
        [m exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    }
    return m;
}

@implementation AMAlertButton
+ (instancetype)make:(NSString *)t handler:(AMAlertAction)h {
    AMAlertButton *b = [self new];
    b.title = t ?: @"";
    b.handler = h;
    return b;
}
+ (instancetype)title:(NSString *)title handler:(AMAlertAction)handler { return [self make:title handler:handler]; }
+ (instancetype)cancel:(NSString *)title handler:(AMAlertAction)handler {
    AMAlertButton *b = [self make:title handler:handler]; b.cancel = YES; return b;
}
+ (instancetype)destructive:(NSString *)title handler:(AMAlertAction)handler {
    AMAlertButton *b = [self make:title handler:handler]; b.destructive = YES; return b;
}
@end

// iOS 7 fallback: UIAlertView / UIActionSheet with a block-based delegate kept alive by the view.
@interface AMLegacyAlertDelegate : NSObject <UIAlertViewDelegate, UIActionSheetDelegate>
@property (nonatomic, strong) NSArray<AMAlertButton *> *buttons; // in button-index order
@property (nonatomic, copy) void (^textDone)(NSString *);
@property (nonatomic, strong) UITextField *field; // iOS 2–4: hand-added text field
@end

static char kDelegateKey;

@implementation AMLegacyAlertDelegate
- (void)fire:(NSInteger)index text:(NSString *)text {
    if (index < 0 || index >= (NSInteger)self.buttons.count) return;
    AMAlertButton *b = self.buttons[index];
    if (self.textDone && !b.cancel) { self.textDone(text ?: @""); return; }
    if (b.handler) b.handler();
}
- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex {
    NSString *text = self.field.text;
    if (!self.field && [alertView respondsToSelector:@selector(alertViewStyle)] && alertView.alertViewStyle == UIAlertViewStylePlainTextInput) {
        text = [alertView textFieldAtIndex:0].text;
    }
    [self fire:buttonIndex text:text];
}
- (void)actionSheet:(UIActionSheet *)actionSheet didDismissWithButtonIndex:(NSInteger)buttonIndex {
    [self fire:buttonIndex text:nil];
}
@end

@implementation AMAlert

+ (BOOL)modern { return NSClassFromString(@"UIAlertController") != nil; }

+ (void)present:(UIViewController *)ac from:(UIViewController *)vc {
    UIViewController *host = vc;
    while (host.presentedViewController && !host.presentedViewController.isBeingDismissed) host = host.presentedViewController;
    [host presentViewController:ac animated:YES completion:nil];
}

+ (UIAlertController *)controllerWithTitle:(NSString *)title message:(NSString *)message
                                   buttons:(NSArray<AMAlertButton *> *)buttons style:(UIAlertControllerStyle)style {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:style];
    for (AMAlertButton *b in buttons) {
        UIAlertActionStyle s = b.cancel ? UIAlertActionStyleCancel : (b.destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault);
        AMAlertAction h = b.handler;
        [ac addAction:[UIAlertAction actionWithTitle:b.title style:s handler:^(UIAlertAction *a) { if (h) h(); }]];
    }
    return ac;
}

+ (void)showAlertFrom:(UIViewController *)vc title:(NSString *)title message:(NSString *)message buttons:(NSArray<AMAlertButton *> *)buttons {
    if ([self modern]) {
        [self present:[self controllerWithTitle:title message:message buttons:buttons style:UIAlertControllerStyleAlert] from:vc];
        return;
    }
    AMLegacyAlertDelegate *d = [AMLegacyAlertDelegate new];
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title message:message delegate:d cancelButtonTitle:nil otherButtonTitles:nil];
    NSMutableArray *ordered = [NSMutableArray array];
    for (AMAlertButton *b in buttons) { [av addButtonWithTitle:b.title]; [ordered addObject:b]; }
    for (NSUInteger i = 0; i < ordered.count; i++) if (((AMAlertButton *)ordered[i]).cancel) av.cancelButtonIndex = i;
    d.buttons = ordered;
    objc_setAssociatedObject(av, &kDelegateKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [av show];
}

+ (void)showSheetFrom:(UIViewController *)vc title:(NSString *)title message:(NSString *)message
              buttons:(NSArray<AMAlertButton *> *)buttons sourceView:(UIView *)sourceView {
    if ([self modern]) {
        UIAlertController *ac = [self controllerWithTitle:title message:message buttons:buttons style:UIAlertControllerStyleActionSheet];
        UIPopoverPresentationController *pop = ac.popoverPresentationController;
        if (pop) {
            UIView *anchor = sourceView ?: vc.view;
            pop.sourceView = anchor;
            pop.sourceRect = sourceView ? sourceView.bounds : CGRectMake(CGRectGetMidX(anchor.bounds), CGRectGetMidY(anchor.bounds), 1, 1);
        }
        [self present:ac from:vc];
        return;
    }
    AMLegacyAlertDelegate *d = [AMLegacyAlertDelegate new];
    NSString *t = title ?: message;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:t delegate:d cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    NSMutableArray *ordered = [NSMutableArray array];
    AMAlertButton *cancel = nil;
    for (AMAlertButton *b in buttons) {
        if (b.cancel) { cancel = b; continue; }
        [sheet addButtonWithTitle:b.title];
        [ordered addObject:b];
        if (b.destructive) sheet.destructiveButtonIndex = ordered.count - 1;
    }
    if (cancel) { [sheet addButtonWithTitle:cancel.title]; [ordered addObject:cancel]; sheet.cancelButtonIndex = ordered.count - 1; }
    d.buttons = ordered;
    objc_setAssociatedObject(sheet, &kDelegateKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (sourceView && [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        [sheet showFromRect:sourceView.bounds inView:sourceView animated:YES];
    } else {
        UIView *host = vc.tabBarController.view ?: vc.view;
        [sheet showInView:host];
    }
}

+ (void)promptFrom:(UIViewController *)vc title:(NSString *)title text:(NSString *)text placeholder:(NSString *)placeholder
           okTitle:(NSString *)ok cancelTitle:(NSString *)cancel done:(void (^)(NSString *))done {
    if ([self modern]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = text; tf.placeholder = placeholder; }];
        __weak UIAlertController *weakAc = ac;
        [ac addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:ok style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            done(weakAc.textFields.firstObject.text ?: @"");
        }]];
        [self present:ac from:vc];
        return;
    }
    AMLegacyAlertDelegate *d = [AMLegacyAlertDelegate new];
    BOOL hasStyle = [UIAlertView instancesRespondToSelector:@selector(setAlertViewStyle:)]; // iOS 5+
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title message:hasStyle ? nil : @"\n\n" delegate:d
                                       cancelButtonTitle:cancel otherButtonTitles:ok, nil];
    if (hasStyle) {
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        [av textFieldAtIndex:0].text = text;
        [av textFieldAtIndex:0].placeholder = placeholder;
    } else {
        // The classic trick: a text field over the blank message lines.
        UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(16, 50, 252, 28)];
        f.borderStyle = UITextBorderStyleRoundedRect;
        f.backgroundColor = [UIColor whiteColor];
        f.text = text;
        f.placeholder = placeholder;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        [av addSubview:f];
        d.field = f;
        if (AMSystemVersion() < 4) av.transform = CGAffineTransformMakeTranslation(0, -60); // stay above the keyboard
        [f performSelector:@selector(becomeFirstResponder) withObject:nil afterDelay:0.4];
    }
    d.buttons = @[[AMAlertButton cancel:cancel handler:nil], [AMAlertButton title:ok handler:nil]];
    d.textDone = done;
    objc_setAssociatedObject(av, &kDelegateKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [av show];
}

@end

UIViewController *AMTopViewController(void) {
    UIViewController *vc = [UIApplication sharedApplication].delegate.window.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}
