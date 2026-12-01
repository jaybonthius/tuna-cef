#import <Cocoa/Cocoa.h>

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/wrapper/cef_library_loader.h"

static NSWindow* g_window = nil;

class Client : public CefClient, public CefLifeSpanHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    if (!browser_) browser_ = browser;
  }
  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!browser->IsSame(browser_)) return false;
    dispatch_async(dispatch_get_main_queue(), ^{
      // Releasing CEF's view destroys the browser.
      g_window.contentView = [[NSView alloc] init];
      [g_window close];
    });
    return true;
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (browser->IsSame(browser_)) {
      browser_ = nullptr;
      CefQuitMessageLoop();
    }
  }
  CefRefPtr<CefBrowser> browser_;
  IMPLEMENT_REFCOUNTING(Client);
};

static CefRefPtr<Client> g_client;

static NSString* const kInstances = @"instances";
static NSString* const kCurrent = @"current";

static NSArray<NSString*>* Instances() {
  return [NSUserDefaults.standardUserDefaults stringArrayForKey:kInstances] ?: @[];
}

@interface App : NSApplication <CefAppProtocol, NSWindowDelegate, NSMenuDelegate> {
  BOOL handlingSendEvent_;
}
@end

@implementation App
- (BOOL)isHandlingSendEvent {
  return handlingSendEvent_;
}
- (void)setHandlingSendEvent:(BOOL)value {
  handlingSendEvent_ = value;
}
- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent scoper;
  [super sendEvent:event];
}
// CEF must close the browser before the run loop exits.
- (void)terminate:(id)sender {
  if (g_client->browser_) g_client->browser_->GetHost()->CloseBrowser(false);
}
- (BOOL)windowShouldClose:(NSWindow*)window {
  [self terminate:nil];
  return NO;
}
- (void)reload:(id)sender {
  g_client->browser_->Reload();
}
- (void)zoomIn:(id)sender {
  auto host = g_client->browser_->GetHost();
  host->SetZoomLevel(host->GetZoomLevel() + 0.5);
}
- (void)zoomOut:(id)sender {
  auto host = g_client->browser_->GetHost();
  host->SetZoomLevel(host->GetZoomLevel() - 0.5);
}
- (void)openInstance:(NSString*)url {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  if (url) {
    [defaults setObject:url forKey:kCurrent];
  } else {
    [defaults removeObjectForKey:kCurrent];
  }
  if (g_client->browser_) {
    g_client->browser_->GetMainFrame()->LoadURL((url ?: @"about:blank").UTF8String);
  }
}
- (void)switchInstance:(NSMenuItem*)item {
  [self openInstance:item.representedObject];
}
- (void)addInstance:(id)sender {
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Add Instance";
  alert.informativeText = @"URL of a Tuna instance:";
  [alert addButtonWithTitle:@"Open"];
  [alert addButtonWithTitle:@"Cancel"];
  NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
  field.placeholderString = @"https://tuna.example.org";
  alert.accessoryView = field;
  alert.window.initialFirstResponder = field;
  [alert beginSheetModalForWindow:g_window
                completionHandler:^(NSModalResponse response) {
                  if (response != NSAlertFirstButtonReturn) return;
                  NSString* url = [field.stringValue
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                  if (url.length == 0) return;
                  if (![url containsString:@"://"]) {
                    url = [@"https://" stringByAppendingString:url];
                  }
                  NSArray* list = Instances();
                  if (![list containsObject:url]) {
                    [NSUserDefaults.standardUserDefaults
                        setObject:[list arrayByAddingObject:url]
                           forKey:kInstances];
                  }
                  [self openInstance:url];
                }];
}
- (void)removeInstance:(id)sender {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  NSMutableArray* list = [Instances() mutableCopy];
  [list removeObject:[defaults stringForKey:kCurrent]];
  [defaults setObject:list forKey:kInstances];
  [self openInstance:list.firstObject];
}
- (void)menuNeedsUpdate:(NSMenu*)menu {
  [menu removeAllItems];
  NSString* current = [NSUserDefaults.standardUserDefaults stringForKey:kCurrent];
  for (NSString* url in Instances()) {
    NSMenuItem* item = [menu addItemWithTitle:url
                                       action:@selector(switchInstance:)
                                keyEquivalent:@""];
    item.representedObject = url;
    item.state = [url isEqualToString:current] ? NSControlStateValueOn : NSControlStateValueOff;
  }
  if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Add Instance…" action:@selector(addInstance:) keyEquivalent:@""];
  if (current) {
    [menu addItemWithTitle:@"Remove Current Instance"
                    action:@selector(removeInstance:)
             keyEquivalent:@""];
  }
}
- (void)start {
  NSMenu* bar = [[NSMenu alloc] init];
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"View"];
  [menu addItemWithTitle:@"Reload" action:@selector(reload:) keyEquivalent:@""];
  [menu addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@""];
  [menu addItemWithTitle:@"Zoom Out" action:@selector(zoomOut:) keyEquivalent:@""];
  NSMenu* app = [[NSMenu alloc] initWithTitle:@"Tuna"];
  [app addItemWithTitle:@"Quit Tuna" action:@selector(terminate:) keyEquivalent:@"q"];
  NSMenu* edit = [[NSMenu alloc] initWithTitle:@"Edit"];
  [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
  [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
  [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
  [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
  [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
  [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
  [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = app;
  [bar addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = edit;
  [bar addItemWithTitle:@"View" action:nil keyEquivalent:@""].submenu = menu;
  NSMenu* instances = [[NSMenu alloc] initWithTitle:@"Instances"];
  instances.delegate = self;
  [bar addItemWithTitle:@"Instances" action:nil keyEquivalent:@""].submenu = instances;
  self.mainMenu = bar;

  g_window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1200, 800)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:NO];
  g_window.titleVisibility = NSWindowTitleHidden;
  g_window.titlebarAppearsTransparent = YES;
  for (NSWindowButton b : {NSWindowCloseButton, NSWindowMiniaturizeButton,
                           NSWindowZoomButton}) {
    [g_window standardWindowButton:b].hidden = YES;
  }
  g_window.releasedWhenClosed = NO;
  g_window.delegate = self;
  [g_window center];

  NSView* view = g_window.contentView;
  CefWindowInfo info;
  info.SetAsChild(CAST_NSVIEW_TO_CEF_WINDOW_HANDLE(view),
                  CefRect(0, 0, view.bounds.size.width, view.bounds.size.height));
  info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
  g_client = new Client();
  NSString* url = [NSUserDefaults.standardUserDefaults stringForKey:kCurrent];
  CefBrowserHost::CreateBrowser(info, g_client, (url ?: @"about:blank").UTF8String,
                                CefBrowserSettings(), nullptr, nullptr);
  [g_window makeKeyAndOrderFront:nil];
  if (!url) [self addInstance:nil];
}
@end

int main(int argc, char* argv[]) {
  CefScopedLibraryLoader loader;
  if (!loader.LoadInMain()) return 1;
  CefMainArgs args(argc, argv);
  @autoreleasepool {
    [App sharedApplication];
    CefSettings settings;
    // Keep cookies and storage (the Authelia login) between launches.
    NSString* dir = [NSHomeDirectory()
        stringByAppendingPathComponent:@"Library/Application Support/Tuna"];
    CefString(&settings.root_cache_path) = dir.UTF8String;
    CefString(&settings.cache_path) = dir.UTF8String;
    settings.persist_session_cookies = true;
    if (!CefInitialize(args, settings, nullptr, nullptr)) return CefGetExitCode();
    [NSApp performSelector:@selector(start) withObject:nil afterDelay:0];
    CefRunMessageLoop();
    g_client = nullptr;
    CefShutdown();
  }
  return 0;
}
