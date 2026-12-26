#import "SelfTest.h"
#import "BloodViewController.h"

@interface BloodFakeTouch : UITouch
@property (nonatomic) CGPoint pt;
@end
@implementation BloodFakeTouch
- (CGPoint)locationInView:(UIView *)view { (void)view; return self.pt; }
@end

static void dump_a11y(UIView *surface) {
    NSArray *els = surface.accessibilityElements;
    NSLog(@"[selftest] a11y elements: %lu", (unsigned long)els.count);
    for (UIAccessibilityElement *e in els) {
        NSLog(@"[selftest]   label=%@ traits=%llu frame=%@", e.accessibilityLabel,
              (unsigned long long)e.accessibilityTraits,
              NSStringFromCGRect(e.accessibilityFrameInContainerSpace));
    }
}

static UIAccessibilityElement *find_named(UIView *surface, NSString *label) {
    for (UIAccessibilityElement *e in surface.accessibilityElements) {
        if ([e.accessibilityLabel isEqualToString:label]) return e;
    }
    return nil;
}

static void tap_named(UIView *surface, NSString *label) {
    UIAccessibilityElement *hit = find_named(surface, label);
    if (!hit) { NSLog(@"[selftest] no a11y element labelled %@", label); return; }
    CGRect r = hit.accessibilityFrameInContainerSpace;
    CGPoint p = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    NSLog(@"[selftest] synthetic tap on %@ at {%.1f, %.1f} frame=%@", label, p.x, p.y, NSStringFromCGRect(r));
    BloodFakeTouch *t = [BloodFakeTouch new];
    t.pt = p;
    NSSet *set = [NSSet setWithObject:t];
    [surface touchesBegan:set withEvent:nil];
    [surface touchesEnded:set withEvent:nil];
}

static void log_editor(UIView *surface) {
    UITextField *input = [surface valueForKey:@"input"];
    NSLog(@"[selftest] editor: input=%@ firstResponder=%d text=%@", input, input.isFirstResponder, input.text);
    NSLog(@"[selftest] surface frame=%@", NSStringFromCGRect(surface.frame));
}

static void after(dispatch_time_t t, dispatch_block_t b) {
    dispatch_after(dispatch_time(t, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}

void blood_spike_install_selftest(UIWindow *window) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    BOOL autotap = [args containsObject:@"--blood-autotap"];
    BOOL fieldtest = [args containsObject:@"--blood-fieldtest"];
    if (!autotap && !fieldtest) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *surface = window.rootViewController.view.subviews.firstObject;
        NSLog(@"[selftest] mode=%@ surface=%@", fieldtest ? @"field" : @"tap", surface);
        dump_a11y(surface);
        if (fieldtest) {
            tap_named(surface, @"Where to?");
            after(DISPATCH_TIME_NOW, ^{
                dump_a11y(surface);
                log_editor(surface);
                UITextField *input = [surface valueForKey:@"input"];
                input.text = @"Alexanderplatz";
                [NSNotificationCenter.defaultCenter postNotificationName:UITextFieldTextDidChangeNotification object:input];
                NSLog(@"[selftest] posted UITextFieldTextDidChangeNotification text=@@Alexanderplatz");
                after(DISPATCH_TIME_NOW, ^{
                    dump_a11y(surface);
                    log_editor(surface);
                    NSLog(@"[selftest] done");
                });
            });
        } else {
            tap_named(surface, @"Tap me");
            after(DISPATCH_TIME_NOW, ^{
                dump_a11y(surface);
                tap_named(surface, @"Tap me");
                after(DISPATCH_TIME_NOW, ^{
                    dump_a11y(surface);
                    NSLog(@"[selftest] done");
                });
            });
        }
    });
}
