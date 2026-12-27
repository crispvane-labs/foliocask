import AppKit
import SwiftUI
import WebKit
import FoliocaskCore

@MainActor
public final class GoogleNotebookWebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published public var currentURLString: String = "https://notebook.google.com/"
    @Published public var isLoading: Bool = false
    @Published public var statusMessage: String = "Sign in with Password / 2FA (click 'Try another way' if Passkey appears — macOS WebView cannot use Passkeys), then click Sync Visible Notebooks."

    public let webView: WKWebView

    public override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // macOS WKWebView cannot complete cross-domain Google Passkey / WebAuthn prompts.
        // Report platform/conditional Passkey authenticators as unavailable so Google Sign-In
        // cleanly offers Password + 2-Step Verification instead of failing on Passkey.
        let passkeyFallbackScript = WKUserScript(
            source: """
            (() => {
              if (typeof window.PublicKeyCredential !== 'undefined') {
                try {
                  window.PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable = () => Promise.resolve(false);
                  window.PublicKeyCredential.isConditionalMediationAvailable = () => Promise.resolve(false);
                } catch (_) {}
              }
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(passkeyFallbackScript)

        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
        self.webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        load(urlString: "https://notebook.google.com/")
    }

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    public func load(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        currentURLString = urlString
        webView.load(URLRequest(url: url))
    }

    public func reload() {
        webView.reload()
    }

    public func syncVisibleNotebooks(completion: @escaping ([NotebookItem]) -> Void) {
        statusMessage = "Reading visible notebooks from current page..."
        webView.evaluateJavaScript(GoogleNotebookSyncParser.domExtractionScript) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.statusMessage = "Sync error: \(error.localizedDescription)"
                    return
                }
                guard let jsonStr = result as? String else {
                    self.statusMessage = "No notebooks detected on this page yet. Make sure you are signed in and viewing your notebooks list."
                    return
                }
                do {
                    let parsed = try GoogleNotebookSyncParser.parse(jsonString: jsonStr)
                    if parsed.isEmpty {
                        self.statusMessage = "0 notebooks found on this view. Scroll or switch between notebook.google.com / notebooklm.google.com and try again."
                    } else {
                        self.statusMessage = "Synced \(parsed.count) notebook(s) into Foliocask offline library."
                        completion(parsed)
                    }
                } catch {
                    self.statusMessage = "Could not parse notebook list: \(error.localizedDescription)"
                }
            }
        }
    }

    public func signOutAndClearSession() {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { records in
            let googleRecords = records.filter { rec in
                let name = rec.displayName.lowercased()
                return name.contains("google") || name.contains("notebook") || name.contains("gstatic")
            }
            store.removeData(ofTypes: types, for: googleRecords) {
                Task { @MainActor in
                    self.statusMessage = "Signed out and cleared local Google WebKit session."
                    self.load(urlString: "https://notebook.google.com/")
                }
            }
        }
    }

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        if let url = webView.url?.absoluteString {
            currentURLString = url
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        if let url = webView.url?.absoluteString {
            currentURLString = url
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        statusMessage = "Navigation failed: \(error.localizedDescription)"
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

public struct GoogleNotebookLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var controller: GoogleNotebookWebController
    public let onSynced: ([NotebookItem]) -> Void

    public init(controller: GoogleNotebookWebController, onSynced: @escaping ([NotebookItem]) -> Void) {
        self.controller = controller
        self.onSynced = onSynced
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let isNotebookLM = controller.currentURLString.contains("notebooklm.google.com")

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button("notebook.google.com") {
                        controller.load(urlString: "https://notebook.google.com/")
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: !isNotebookLM))

                    Button("notebooklm.google.com") {
                        controller.load(urlString: "https://notebooklm.google.com/")
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: isNotebookLM))

                    Button("Reload") {
                        controller.reload()
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))

                    Spacer()

                    Button("Sync Visible Notebooks") {
                        controller.syncVisibleNotebooks { items in
                            onSynced(items)
                        }
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))

                    Button("Sign Out") {
                        controller.signOutAndClearSession()
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: false))
                }

                HStack {
                    Text(controller.isLoading ? "Loading: \(controller.currentURLString)" : controller.statusMessage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .padding(12)
            .background(palette.background)
            .overlay(Rectangle().frame(height: 2).foregroundStyle(palette.foreground), alignment: .bottom)

            WebViewHost(webView: controller.webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.background)
        .frame(minWidth: 880, minHeight: 620)
    }
}
