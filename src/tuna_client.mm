#include "tuna_client.h"

#import <Cocoa/Cocoa.h>

#include <string>

#include "include/cef_app.h"
#include "include/cef_parser.h"
#include "include/wrapper/cef_helpers.h"

const char kTunaURL[] = "https://tuna.tungo.org";

namespace {

TunaClient* g_tuna_client = nullptr;

NSWindow* WindowForBrowser(CefRefPtr<CefBrowser> browser) {
  NSView* view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(
      browser->GetHost()->GetWindowHandle());
  return view.window;
}

void OpenInDefaultBrowser(const CefString& url) {
  const std::string url_string = url;
  NSString* url_text = [NSString stringWithUTF8String:url_string.c_str()];
  NSURL* ns_url = url_text ? [NSURL URLWithString:url_text] : nil;
  NSString* scheme = ns_url.scheme.lowercaseString;
  if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
      [scheme isEqualToString:@"mailto"]) {
    [[NSWorkspace sharedWorkspace] openURL:ns_url];
  }
}

std::string EscapeHTML(const std::string& text) {
  std::string escaped;
  for (char c : text) {
    switch (c) {
      case '&':
        escaped += "&amp;";
        break;
      case '<':
        escaped += "&lt;";
        break;
      case '>':
        escaped += "&gt;";
        break;
      case '"':
        escaped += "&quot;";
        break;
      case '\'':
        escaped += "&#39;";
        break;
      default:
        escaped += c;
    }
  }
  return escaped;
}

}  // namespace

TunaClient::TunaClient() {
  g_tuna_client = this;
}

TunaClient::~TunaClient() {
  if (g_tuna_client == this) {
    g_tuna_client = nullptr;
  }
}

// static
TunaClient* TunaClient::Get() {
  return g_tuna_client;
}

void TunaClient::OnTitleChange(CefRefPtr<CefBrowser> browser,
                               const CefString& title) {
  CEF_REQUIRE_UI_THREAD();
  const std::string title_string = title;
  NSString* window_title = [NSString stringWithUTF8String:title_string.c_str()];
  WindowForBrowser(browser).title =
      window_title.length > 0 ? window_title : @"Tuna";
}

bool TunaClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
                               CefRefPtr<CefFrame> frame,
                               int popup_id,
                               const CefString& target_url,
                               const CefString& target_frame_name,
                               WindowOpenDisposition target_disposition,
                               bool user_gesture,
                               const CefPopupFeatures& popupFeatures,
                               CefWindowInfo& windowInfo,
                               CefRefPtr<CefClient>& client,
                               CefBrowserSettings& settings,
                               CefRefPtr<CefDictionaryValue>& extra_info,
                               bool* no_javascript_access) {
  CEF_REQUIRE_UI_THREAD();
  // Tuna has exactly one window; popups go to the default browser.
  OpenInDefaultBrowser(target_url);
  return true;
}

void TunaClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  browser_ = browser;
  if (quit_requested_) {
    browser_->GetHost()->CloseBrowser(false);
    return;
  }
  if (WindowForBrowser(browser).isKeyWindow) {
    browser_->GetHost()->SetFocus(true);
  }
}

bool TunaClient::DoClose(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  // The page's unload handlers have run. Returning false makes CEF send
  // performClose: to the window, which now allows the close; tearing down the
  // window's views destroys the browser and leads to OnBeforeClose.
  close_approved_ = true;
  return false;
}

void TunaClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  browser_ = nullptr;
  CefQuitMessageLoop();
}

void TunaClient::OnLoadError(CefRefPtr<CefBrowser> browser,
                             CefRefPtr<CefFrame> frame,
                             ErrorCode errorCode,
                             const CefString& errorText,
                             const CefString& failedUrl) {
  CEF_REQUIRE_UI_THREAD();
  if (errorCode == ERR_ABORTED || !frame->IsMain()) {
    return;
  }
  const std::string html =
      "<!doctype html><html><head><meta charset=\"utf-8\"><title>Tuna"
      "</title></head><body style=\"font: 14px -apple-system, sans-serif; "
      "margin: 3em\"><h2>Could not load " +
      EscapeHTML(failedUrl.ToString()) + "</h2><p>" +
      EscapeHTML(errorText.ToString()) + " (" + std::to_string(errorCode) +
      ")</p><p><a href=\"" + kTunaURL + "\">Try again</a></p></body></html>";
  frame->LoadURL("data:text/html;base64," +
                 CefURIEncode(CefBase64Encode(html.data(), html.size()), false)
                     .ToString());
}

bool TunaClient::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                                  CefRefPtr<CefFrame> frame,
                                  const CefString& target_url,
                                  WindowOpenDisposition target_disposition,
                                  bool user_gesture) {
  CEF_REQUIRE_UI_THREAD();
  if (target_disposition == CEF_WOD_CURRENT_TAB) {
    return false;
  }
  OpenInDefaultBrowser(target_url);
  return true;
}

void TunaClient::RequestQuit() {
  CEF_REQUIRE_UI_THREAD();
  quit_requested_ = true;
  if (browser_) {
    browser_->GetHost()->CloseBrowser(false);
  }
}
