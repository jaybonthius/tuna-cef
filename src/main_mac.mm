// Tuna: one borderless window showing https://tuna.tungo.org.
//
// Structure follows CEF's tests/cefsimple/cefsimple_mac.mm and the native
// (non-Views) window code of tests/cefclient: the app owns the NSWindow and
// hosts an Alloy-style CEF browser view inside it.

#import <Cocoa/Cocoa.h>
#include <IOKit/hidsystem/IOLLEvent.h>

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_input_event_utils.h"
#include "include/wrapper/cef_helpers.h"
#include "include/wrapper/cef_library_loader.h"
#include "tuna_client.h"

namespace {

// Invisible strips along the window edges that resize the window.
constexpr CGFloat kResizeEdgeThickness = 5;
constexpr CGFloat kResizeCornerSize = 12;
constexpr NSSize kMinimumWindowSize = {400, 300};

constexpr NSEventModifierFlags kShortcutModifiers =
    NSEventModifierFlagShift | NSEventModifierFlagControl |
    NSEventModifierFlagOption | NSEventModifierFlagCommand;

// Hold these and drag anywhere in the window to move it...
constexpr NSEventModifierFlags kMoveWindowModifiers =
    NSEventModifierFlagControl | NSEventModifierFlagCommand;
// ...or these to resize it from the nearest corner.
constexpr NSEventModifierFlags kResizeWindowModifiers =
    NSEventModifierFlagControl | NSEventModifierFlagCommand |
    NSEventModifierFlagOption;

}  // namespace

typedef NS_OPTIONS(NSUInteger, TunaResizeEdges) {
  TunaResizeEdgeLeft = 1 << 0,
  TunaResizeEdgeRight = 1 << 1,
  TunaResizeEdgeBottom = 1 << 2,
  TunaResizeEdgeTop = 1 << 3,
};

namespace {

// Resizes |window| by moving |edges| with the mouse until the button is
// released. Runs its own event-tracking loop, like AppKit's window resizing.
void TrackWindowResize(NSWindow* window, TunaResizeEdges edges) {
  const NSRect start_frame = window.frame;
  const NSPoint start_mouse = [NSEvent mouseLocation];
  const NSSize min_size = window.minSize;
  while (true) {
    NSEvent* event = [NSApp
        nextEventMatchingMask:NSEventMaskLeftMouseDragged |
                              NSEventMaskLeftMouseUp
                    untilDate:[NSDate distantFuture]
                       inMode:NSEventTrackingRunLoopMode
                      dequeue:YES];
    if (event == nil || event.type == NSEventTypeLeftMouseUp) {
      return;
    }
    const NSPoint mouse = [NSEvent mouseLocation];
    const CGFloat dx = mouse.x - start_mouse.x;
    const CGFloat dy = mouse.y - start_mouse.y;
    NSRect frame = start_frame;
    if (edges & TunaResizeEdgeRight) {
      frame.size.width = MAX(min_size.width, start_frame.size.width + dx);
    } else if (edges & TunaResizeEdgeLeft) {
      frame.size.width = MAX(min_size.width, start_frame.size.width - dx);
      frame.origin.x = NSMaxX(start_frame) - frame.size.width;
    }
    // Cocoa screen coordinates grow upwards: the frame origin is its bottom.
    if (edges & TunaResizeEdgeTop) {
      frame.size.height = MAX(min_size.height, start_frame.size.height + dy);
    } else if (edges & TunaResizeEdgeBottom) {
      frame.size.height = MAX(min_size.height, start_frame.size.height - dy);
      frame.origin.y = NSMaxY(start_frame) - frame.size.height;
    }
    [window setFrame:frame display:YES];
  }
}

TunaResizeEdges NearestCornerEdges(NSWindow* window, NSPoint screen_point) {
  const NSRect frame = window.frame;
  return (screen_point.x < NSMidX(frame) ? TunaResizeEdgeLeft
                                         : TunaResizeEdgeRight) |
         (screen_point.y < NSMidY(frame) ? TunaResizeEdgeBottom
                                         : TunaResizeEdgeTop);
}

NSCursor* CursorForEdges(TunaResizeEdges edges) {
  const bool horizontal = edges & (TunaResizeEdgeLeft | TunaResizeEdgeRight);
  const bool vertical = edges & (TunaResizeEdgeTop | TunaResizeEdgeBottom);
  if (@available(macOS 15.0, *)) {
    NSCursorFrameResizePosition position;
    if (edges == (TunaResizeEdgeTop | TunaResizeEdgeLeft)) {
      position = NSCursorFrameResizePositionTopLeft;
    } else if (edges == (TunaResizeEdgeTop | TunaResizeEdgeRight)) {
      position = NSCursorFrameResizePositionTopRight;
    } else if (edges == (TunaResizeEdgeBottom | TunaResizeEdgeLeft)) {
      position = NSCursorFrameResizePositionBottomLeft;
    } else if (edges == (TunaResizeEdgeBottom | TunaResizeEdgeRight)) {
      position = NSCursorFrameResizePositionBottomRight;
    } else if (edges == TunaResizeEdgeTop) {
      position = NSCursorFrameResizePositionTop;
    } else if (edges == TunaResizeEdgeBottom) {
      position = NSCursorFrameResizePositionBottom;
    } else if (edges == TunaResizeEdgeLeft) {
      position = NSCursorFrameResizePositionLeft;
    } else {
      position = NSCursorFrameResizePositionRight;
    }
    return [NSCursor
        frameResizeCursorFromPosition:position
                         inDirections:NSCursorFrameResizeDirectionsAll];
  }
  if (horizontal && vertical) {
    return NSCursor.crosshairCursor;
  }
  return horizontal ? NSCursor.resizeLeftRightCursor
                    : NSCursor.resizeUpDownCursor;
}

}  // namespace

// An invisible strip on top of the browser view that resizes the window.
@interface TunaResizeEdgeView : NSView
- (instancetype)initWithFrame:(NSRect)frame edges:(TunaResizeEdges)edges;
@end

@implementation TunaResizeEdgeView {
  TunaResizeEdges _edges;
}

- (instancetype)initWithFrame:(NSRect)frame edges:(TunaResizeEdges)edges {
  if (self = [super initWithFrame:frame]) {
    _edges = edges;
  }
  return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (void)mouseDown:(NSEvent*)event {
  TrackWindowResize(self.window, _edges);
}

- (void)resetCursorRects {
  [self addCursorRect:self.bounds cursor:CursorForEdges(_edges)];
}

@end

// Borderless, so it has square corners and no title bar or buttons. AppKit
// does not let borderless windows become key by default, and performClose:
// would just beep because there is no close button.
@interface TunaWindow : NSWindow
@end

@implementation TunaWindow

- (BOOL)canBecomeKeyWindow {
  return YES;
}

- (BOOL)canBecomeMainWindow {
  return YES;
}

- (void)performClose:(id)sender {
  id<NSWindowDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(windowShouldClose:)] &&
      ![delegate windowShouldClose:self]) {
    return;
  }
  [self close];
}

- (void)performMiniaturize:(id)sender {
  [self miniaturize:sender];
}

@end

@interface TunaAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic, readonly) TunaWindow* window;
- (void)createWindowAndBrowser;
- (void)requestQuit;
// Menu actions.
- (void)reloadPage:(id)sender;
- (void)toggleFullScreenWindow:(id)sender;
- (void)toggleFillScreen:(id)sender;
- (void)centerWindow:(id)sender;
@end

namespace {

TunaAppDelegate* TunaDelegate() {
  return static_cast<TunaAppDelegate*>(NSApp.delegate);
}

CefRefPtr<CefBrowser> TunaBrowser() {
  TunaClient* client = TunaClient::Get();
  if (client == nullptr) {
    return nullptr;
  }
  return client->browser();
}

bool IsQuitShortcut(NSEvent* event) {
  return event.type == NSEventTypeKeyDown &&
         (event.modifierFlags & kShortcutModifiers) ==
             NSEventModifierFlagCommand &&
         [event.charactersIgnoringModifiers isEqualToString:@"q"];
}

// Left Option acts as Meta: the page gets the unmodified character with
// altKey set (Option-d arrives as key "d", not "∂"), and no dead-key
// composition starts. The event goes straight to the renderer, bypassing
// AppKit's text input system. Right Option keeps the normal macOS behaviour
// for typing special characters.
bool SendLeftOptionKeyAsMeta(NSEvent* event) {
  if (!(event.modifierFlags & NX_DEVICELALTKEYMASK) ||
      (event.modifierFlags & NSEventModifierFlagCommand)) {
    return false;
  }
  TunaWindow* window = TunaDelegate().window;
  if (window == nil || event.window != window || !window.isKeyWindow) {
    return false;
  }
  CefRefPtr<CefBrowser> browser = TunaBrowser();
  if (!browser) {
    return false;
  }
  NSString* plain = event.charactersIgnoringModifiers;
  if (plain.length != 1) {
    return false;
  }
  const unichar character = [plain characterAtIndex:0];
  // Return, Tab, Escape, Delete, arrows and function keys already reach the
  // page with their names and altKey set; keep them on the native path so
  // AppKit text editing (Option-Delete, Option-arrows) still works in forms.
  const bool is_control = character < 0x20 || character == 0x7f;
  const bool is_function_key = character >= 0xF700 && character <= 0xF8FF;
  if (is_control || is_function_key) {
    return false;
  }

  CefKeyboardInputEvent key_event;
  if (!CefKeyboardInputEventFromMacEvent(
          CAST_NSEVENT_TO_CEF_EVENT_HANDLE(event), key_event)) {
    return false;
  }
  if (event.type == NSEventTypeKeyDown) {
    key_event.type = CEF_KEY_EVENT_RAWKEYDOWN;
  }
  key_event.dom_key = CEF_DOM_KEY_UNICODE_FLAG | character;
  key_event.text[0] = character;
  key_event.text[1] = 0;
  key_event.text[2] = 0;
  key_event.text[3] = 0;
  const int windows_key_code =
      CefWindowsKeyCodeFromDomCodeAndKey(key_event.dom_code, key_event.dom_key);
  if (windows_key_code != 0) {
    key_event.windows_key_code = windows_key_code;
  }
  browser->GetHost()->SendKeyboardEvent(key_event);
  return true;
}

// Control-Command-drag moves the window; Control-Option-Command-drag resizes
// it from the nearest corner.
bool HandleWindowDragShortcut(NSEvent* event) {
  TunaWindow* window = TunaDelegate().window;
  if (window == nil || event.window != window) {
    return false;
  }
  const NSEventModifierFlags modifiers =
      event.modifierFlags & kShortcutModifiers;
  if (modifiers == kMoveWindowModifiers) {
    [window performWindowDragWithEvent:event];
    return true;
  }
  if (modifiers == kResizeWindowModifiers) {
    TrackWindowResize(window,
                      NearestCornerEdges(window, [NSEvent mouseLocation]));
    return true;
  }
  return false;
}

NSMenuItem* AddMenuItem(NSMenu* menu,
                        NSString* title,
                        SEL action,
                        NSString* key,
                        id target) {
  NSMenuItem* item = [menu addItemWithTitle:title
                                     action:action
                              keyEquivalent:key];
  item.target = target;
  return item;
}

NSMenu* AddSubmenu(NSMenu* main_menu, NSString* title) {
  NSMenuItem* item = [main_menu addItemWithTitle:title
                                          action:nil
                                   keyEquivalent:@""];
  NSMenu* submenu = [[NSMenu alloc] initWithTitle:title];
  item.submenu = submenu;
  return submenu;
}

// The global menu bar keeps only what copy/paste, undo and quit need, plus
// window commands that have no title bar to live on. Every key equivalent
// except Command-Q reaches the page first (CEF offers unhandled keys to the
// menu afterwards), and Hide, Minimize and Close have no shortcut so Command-H,
// Command-M and Command-W belong to the page.
NSMenu* BuildMainMenu(TunaAppDelegate* delegate) {
  NSMenu* main_menu = [[NSMenu alloc] initWithTitle:@""];

  NSMenu* app_menu = AddSubmenu(main_menu, @"Tuna");
  AddMenuItem(app_menu, @"About Tuna",
              @selector(orderFrontStandardAboutPanel:), @"", nil);
  [app_menu addItem:[NSMenuItem separatorItem]];
  AddMenuItem(app_menu, @"Hide Tuna", @selector(hide:), @"", nil);
  AddMenuItem(app_menu, @"Hide Others", @selector(hideOtherApplications:),
              @"", nil);
  AddMenuItem(app_menu, @"Show All", @selector(unhideAllApplications:), @"",
              nil);
  [app_menu addItem:[NSMenuItem separatorItem]];
  AddMenuItem(app_menu, @"Quit Tuna", @selector(terminate:), @"q", nil);

  // Nil targets go to the first responder, which is Chromium's web view.
  NSMenu* edit_menu = AddSubmenu(main_menu, @"Edit");
  AddMenuItem(edit_menu, @"Undo", @selector(undo:), @"z", nil);
  AddMenuItem(edit_menu, @"Redo", @selector(redo:), @"Z", nil);
  [edit_menu addItem:[NSMenuItem separatorItem]];
  AddMenuItem(edit_menu, @"Cut", @selector(cut:), @"x", nil);
  AddMenuItem(edit_menu, @"Copy", @selector(copy:), @"c", nil);
  AddMenuItem(edit_menu, @"Paste", @selector(paste:), @"v", nil);
  AddMenuItem(edit_menu, @"Select All", @selector(selectAll:), @"a", nil);

  NSMenu* view_menu = AddSubmenu(main_menu, @"View");
  AddMenuItem(view_menu, @"Reload", @selector(reloadPage:), @"", delegate);
  NSMenuItem* full_screen_item =
      AddMenuItem(view_menu, @"Toggle Full Screen",
                  @selector(toggleFullScreenWindow:), @"f", delegate);
  full_screen_item.keyEquivalentModifierMask =
      NSEventModifierFlagControl | NSEventModifierFlagCommand;

  NSMenu* window_menu = AddSubmenu(main_menu, @"Window");
  AddMenuItem(window_menu, @"Minimize", @selector(miniaturize:), @"", nil);
  AddMenuItem(window_menu, @"Fill Screen", @selector(toggleFillScreen:), @"",
              delegate);
  AddMenuItem(window_menu, @"Center", @selector(centerWindow:), @"", delegate);

  return main_menu;
}

}  // namespace

// Provides the CefAppProtocol implementation required by CEF and routes the
// few events Tuna handles itself before AppKit sees them.
@interface TunaApplication : NSApplication <CefAppProtocol>
@end

@implementation TunaApplication {
  BOOL _handlingSendEvent;
}

- (BOOL)isHandlingSendEvent {
  return _handlingSendEvent;
}

- (void)setHandlingSendEvent:(BOOL)handlingSendEvent {
  _handlingSendEvent = handlingSendEvent;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEventScoper;
  switch (event.type) {
    case NSEventTypeKeyDown:
      // Command-Q always quits, even if the page handles the key.
      if (IsQuitShortcut(event)) {
        [self terminate:self];
        return;
      }
      if (SendLeftOptionKeyAsMeta(event)) {
        return;
      }
      break;
    case NSEventTypeKeyUp:
      if (SendLeftOptionKeyAsMeta(event)) {
        return;
      }
      break;
    case NSEventTypeLeftMouseDown:
      if (HandleWindowDragShortcut(event)) {
        return;
      }
      break;
    default:
      break;
  }
  [super sendEvent:event];
}

// Chromium must leave the run loop to shut down cleanly, so quitting closes
// the browser first; TunaClient::OnBeforeClose then ends the message loop.
// See the comment on -terminate: in cefsimple_mac.mm.
- (void)terminate:(id)sender {
  [TunaDelegate() requestQuit];
}

@end

@implementation TunaAppDelegate {
  TunaWindow* _window;
  CefRefPtr<TunaClient> _client;
  NSArray<NSView*>* _resizeEdgeViews;
  BOOL _isFullScreen;
  NSRect _frameBeforeFullScreen;
  BOOL _isFillingScreen;
  NSRect _frameBeforeFillScreen;
}

- (TunaWindow*)window {
  return _window;
}

- (void)createWindowAndBrowser {
  NSApp.mainMenu = BuildMainMenu(self);

  const NSRect visible = NSScreen.mainScreen.visibleFrame;
  const NSRect initial_frame = NSInsetRect(visible, visible.size.width * 0.1,
                                           visible.size.height * 0.1);
  _window = [[TunaWindow alloc]
      initWithContentRect:initial_frame
                styleMask:NSWindowStyleMaskBorderless |
                          NSWindowStyleMaskResizable |
                          NSWindowStyleMaskMiniaturizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  _window.title = @"Tuna";
  _window.releasedWhenClosed = NO;
  _window.delegate = self;
  _window.hasShadow = YES;
  _window.minSize = kMinimumWindowSize;
  _window.backgroundColor = NSColor.whiteColor;
  _window.tabbingMode = NSWindowTabbingModeDisallowed;
  _window.collectionBehavior = NSWindowCollectionBehaviorManaged |
                               NSWindowCollectionBehaviorParticipatesInCycle |
                               NSWindowCollectionBehaviorFullScreenNone;
  // Restores the previous launch's frame, if any, and saves changes.
  [_window setFrameUsingName:@"TunaMainWindow"];
  [_window setFrameAutosaveName:@"TunaMainWindow"];

  NSView* content = _window.contentView;
  // Layer-backed so the browser's layers and the resize strips stack
  // correctly (as in cefclient).
  content.wantsLayer = YES;

  // CEF adds its view to this container; the resize strips stay above it.
  NSView* browser_container = [[NSView alloc] initWithFrame:content.bounds];
  browser_container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [content addSubview:browser_container];
  _resizeEdgeViews = [self addResizeEdgeViewsTo:content];

  CefWindowInfo window_info;
  const NSRect bounds = browser_container.bounds;
  window_info.SetAsChild(
      CAST_NSVIEW_TO_CEF_WINDOW_HANDLE(browser_container),
      CefRect(0, 0, static_cast<int>(bounds.size.width),
              static_cast<int>(bounds.size.height)));
  window_info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;

  _client = new TunaClient();
  CefBrowserSettings browser_settings;
  CefBrowserHost::CreateBrowser(window_info, _client.get(), kTunaURL,
                                browser_settings, nullptr, nullptr);

  [_window makeKeyAndOrderFront:nil];
  if (@available(macOS 14.0, *)) {
    [NSApp activate];
  } else {
    [NSApp activateIgnoringOtherApps:YES];
  }
}

- (NSArray<NSView*>*)addResizeEdgeViewsTo:(NSView*)content {
  const CGFloat w = content.bounds.size.width;
  const CGFloat h = content.bounds.size.height;
  const CGFloat t = kResizeEdgeThickness;
  const CGFloat c = kResizeCornerSize;
  struct EdgeSpec {
    TunaResizeEdges edges;
    NSRect frame;
    NSAutoresizingMaskOptions autoresizing;
  };
  // Corners come last so they sit above the edge strips.
  const EdgeSpec specs[] = {
      {TunaResizeEdgeLeft, NSMakeRect(0, 0, t, h),
       NSViewHeightSizable | NSViewMaxXMargin},
      {TunaResizeEdgeRight, NSMakeRect(w - t, 0, t, h),
       NSViewHeightSizable | NSViewMinXMargin},
      {TunaResizeEdgeBottom, NSMakeRect(0, 0, w, t),
       NSViewWidthSizable | NSViewMaxYMargin},
      {TunaResizeEdgeTop, NSMakeRect(0, h - t, w, t),
       NSViewWidthSizable | NSViewMinYMargin},
      {TunaResizeEdgeBottom | TunaResizeEdgeLeft, NSMakeRect(0, 0, c, c),
       NSViewMaxXMargin | NSViewMaxYMargin},
      {TunaResizeEdgeBottom | TunaResizeEdgeRight, NSMakeRect(w - c, 0, c, c),
       NSViewMinXMargin | NSViewMaxYMargin},
      {TunaResizeEdgeTop | TunaResizeEdgeLeft, NSMakeRect(0, h - c, c, c),
       NSViewMaxXMargin | NSViewMinYMargin},
      {TunaResizeEdgeTop | TunaResizeEdgeRight, NSMakeRect(w - c, h - c, c, c),
       NSViewMinXMargin | NSViewMinYMargin},
  };
  NSMutableArray<NSView*>* views = [NSMutableArray array];
  for (const EdgeSpec& spec : specs) {
    TunaResizeEdgeView* view =
        [[TunaResizeEdgeView alloc] initWithFrame:spec.frame edges:spec.edges];
    view.autoresizingMask = spec.autoresizing;
    [content addSubview:view];
    [views addObject:view];
  }
  return views;
}

- (void)requestQuit {
  if (_client) {
    _client->RequestQuit();
  } else {
    CefQuitMessageLoop();
  }
}

- (void)reloadPage:(id)sender {
  CefRefPtr<CefBrowser> browser = TunaBrowser();
  if (!browser) {
    return;
  }
  // After a load error the page is a data: URL; reload Tuna instead.
  CefRefPtr<CefFrame> frame = browser->GetMainFrame();
  if (frame->GetURL().ToString().rfind("data:", 0) == 0) {
    frame->LoadURL(kTunaURL);
  } else {
    browser->Reload();
  }
}

// Native macOS full screen needs a titled window, so Tuna fills the screen
// itself and auto-hides the menu bar and Dock (both reappear at the screen
// edges). The window stays in the current Space.
- (void)toggleFullScreenWindow:(id)sender {
  if (_isFullScreen) {
    [self leaveFullScreen];
    return;
  }
  NSScreen* screen = _window.screen ?: NSScreen.mainScreen;
  _frameBeforeFullScreen = _window.frame;
  _isFullScreen = YES;
  NSApp.presentationOptions = NSApplicationPresentationAutoHideMenuBar |
                              NSApplicationPresentationAutoHideDock;
  [self setResizeEdgesHidden:YES];
  [_window setFrame:screen.frame display:YES];
}

- (void)leaveFullScreen {
  if (!_isFullScreen) {
    return;
  }
  _isFullScreen = NO;
  NSApp.presentationOptions = NSApplicationPresentationDefault;
  [self setResizeEdgesHidden:NO];
  [_window setFrame:_frameBeforeFullScreen display:YES];
}

- (void)toggleFillScreen:(id)sender {
  if (_isFullScreen) {
    [self leaveFullScreen];
  }
  NSScreen* screen = _window.screen ?: NSScreen.mainScreen;
  if (_isFillingScreen && NSEqualRects(_window.frame, screen.visibleFrame)) {
    _isFillingScreen = NO;
    [_window setFrame:_frameBeforeFillScreen display:YES animate:YES];
    return;
  }
  _frameBeforeFillScreen = _window.frame;
  _isFillingScreen = YES;
  [_window setFrame:screen.visibleFrame display:YES animate:YES];
}

- (void)centerWindow:(id)sender {
  [_window center];
}

- (void)setResizeEdgesHidden:(BOOL)hidden {
  for (NSView* view in _resizeEdgeViews) {
    view.hidden = hidden;
  }
}

// NSWindowDelegate

- (void)windowDidBecomeKey:(NSNotification*)notification {
  if (CefRefPtr<CefBrowser> browser = TunaBrowser()) {
    browser->GetHost()->SetFocus(true);
  }
}

- (void)windowDidResignKey:(NSNotification*)notification {
  if (CefRefPtr<CefBrowser> browser = TunaBrowser()) {
    browser->GetHost()->SetFocus(false);
  }
}

// The window only closes as part of quitting. CEF calls performClose: once the
// page's unload handlers have run (TunaClient::DoClose).
- (BOOL)windowShouldClose:(NSWindow*)window {
  if (_client && _client->browser() && !_client->close_approved()) {
    _client->RequestQuit();
    return NO;
  }
  [self leaveFullScreen];
  // Releasing the old content view releases CEF's browser view, which
  // destroys the browser; TunaClient::OnBeforeClose then ends the message
  // loop. Same approach as cefclient's RootWindowDelegate.
  _window.delegate = nil;
  _window.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
  _resizeEdgeViews = nil;
  return YES;
}

// NSApplicationDelegate

- (NSApplicationTerminateReply)applicationShouldTerminate:
    (NSApplication*)sender {
  return NSTerminateNow;
}

// Clicking the Dock icon brings the window back.
- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender
                    hasVisibleWindows:(BOOL)hasVisibleWindows {
  if (_window.isMiniaturized) {
    [_window deminiaturize:nil];
  }
  [_window makeKeyAndOrderFront:nil];
  return NO;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication*)app {
  return YES;
}

@end

int main(int argc, char* argv[]) {
  // Load the CEF framework at runtime, as the macOS sandbox requires.
  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInMain()) {
    return 1;
  }

  CefMainArgs main_args(argc, argv);

  @autoreleasepool {
    [TunaApplication sharedApplication];
    CHECK([NSApp isKindOfClass:[TunaApplication class]]);

    // Keep AppKit from adding menu items whose shortcuts would take keys from
    // the page (Emoji & Symbols is Control-Command-Space).
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
      @"NSDisabledCharacterPaletteMenuItem" : @YES,
      @"NSDisabledDictationMenuItem" : @YES,
      @"NSFullScreenMenuItemEverywhere" : @NO,
    }];
    NSWindow.allowsAutomaticWindowTabbing = NO;

    CefSettings settings;
#if !defined(CEF_USE_SANDBOX)
    settings.no_sandbox = true;
#endif

    // Cookies, localStorage and the HTTP cache live here, so the Authelia
    // login survives restarts. Session cookies are kept too.
    NSString* data_dir = [NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"tuna-cef"];
    CefString(&settings.root_cache_path) = data_dir.UTF8String;
    CefString(&settings.cache_path) =
        [data_dir stringByAppendingPathComponent:@"Default"].UTF8String;
    settings.persist_session_cookies = true;
    // Chromium encrypts cookies with a key kept in the login Keychain. Use a
    // Tuna-specific item rather than the shared "Chromium Safe Storage".
    CefString(&settings.keychain_service_name) = "Tuna Safe Storage";
    CefString(&settings.keychain_account_name) = "Tuna";

    if (!CefInitialize(main_args, settings, nullptr, nullptr)) {
      return CefGetExitCode();
    }

    TunaAppDelegate* delegate = [[TunaAppDelegate alloc] init];
    NSApp.delegate = delegate;
    [delegate performSelectorOnMainThread:@selector(createWindowAndBrowser)
                               withObject:nil
                            waitUntilDone:NO];

    // Blocks until TunaClient::OnBeforeClose calls CefQuitMessageLoop().
    CefRunMessageLoop();
    CefShutdown();
    delegate = nil;
  }

  return 0;
}
