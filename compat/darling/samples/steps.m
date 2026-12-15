#import <Cocoa/Cocoa.h>
// Which AppKit calls work in Darling: each step says when it is done.
#define STEP(name, code) do { fprintf(stderr, "step %s...\n", name); code; fprintf(stderr, "step %s done\n", name); } while (0)
@interface D : NSObject <NSApplicationDelegate> @property (strong) NSWindow *w; @property (strong) NSTextField *t; @end
@implementation D
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    STEP("window", self.w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 360, 160) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO]);
    STEP("title", self.w.title = @"Steps");
    STEP("respondsLabel", fprintf(stderr, "  labelWithString: %d\n", [NSTextField respondsToSelector:@selector(labelWithString:)]));
    STEP("textField", self.t = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 100, 320, 24)]);
    STEP("stringValue", self.t.stringValue = @"Not pressed yet");
    STEP("bezel", { self.t.bezeled = NO; self.t.editable = NO; self.t.drawsBackground = NO; });
    STEP("addLabel", [self.w.contentView addSubview:self.t]);
    NSButton *b;
    STEP("button", b = [[NSButton alloc] initWithFrame:NSMakeRect(20, 40, 100, 32)]);
    STEP("buttonSetup", { b.title = @"Press"; b.bezelStyle = NSBezelStyleRounded; b.target = self; b.action = @selector(press:); });
    STEP("addButton", [self.w.contentView addSubview:b]);
    STEP("show", [self.w makeKeyAndOrderFront:nil]);
}
- (void)press:(id)sender { self.t.stringValue = @"Pressed"; fprintf(stderr, "pressed\n"); }
@end
int main(void) { @autoreleasepool { NSApplication *a = [NSApplication sharedApplication]; D *d = [D new]; a.delegate = d; [a run]; } }
