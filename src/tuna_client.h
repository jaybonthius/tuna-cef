// Browser-process callbacks for Tuna's single browser.

#ifndef TUNA_CLIENT_H_
#define TUNA_CLIENT_H_

#include "include/cef_client.h"

// The page Tuna shows. Navigation away from it (for example to the Authelia
// login) stays in the window; popups and new-tab links open in the default
// browser.
extern const char kTunaURL[];

class TunaClient : public CefClient,
                   public CefDisplayHandler,
                   public CefLifeSpanHandler,
                   public CefLoadHandler,
                   public CefRequestHandler {
 public:
  TunaClient();
  ~TunaClient() override;

  // The single live instance, or nullptr before creation or after shutdown.
  static TunaClient* Get();

  // CefClient methods:
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  // CefDisplayHandler methods:
  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override;

  // CefLifeSpanHandler methods:
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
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
                     bool* no_javascript_access) override;
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  bool DoClose(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefLoadHandler methods:
  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode errorCode,
                   const CefString& errorText,
                   const CefString& failedUrl) override;

  // CefRequestHandler methods:
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target_url,
                        WindowOpenDisposition target_disposition,
                        bool user_gesture) override;

  // The browser, or nullptr until OnAfterCreated and after OnBeforeClose.
  CefRefPtr<CefBrowser> browser() const { return browser_; }

  // True once CEF has approved closing the browser (DoClose was called).
  // The host window may then close.
  bool close_approved() const { return close_approved_; }

  // Starts an orderly shutdown: runs the page's unload handlers, closes the
  // browser and then quits the CEF message loop. Safe to call repeatedly and
  // before the browser exists.
  void RequestQuit();

 private:
  CefRefPtr<CefBrowser> browser_;
  bool quit_requested_ = false;
  bool close_approved_ = false;

  IMPLEMENT_REFCOUNTING(TunaClient);
};

#endif  // TUNA_CLIENT_H_
