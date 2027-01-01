# vyse_browser

One short-lived page in the device's own browser engine, hidden or shown. VyseTV uses it for CloudStream extensions whose sites need a browser (`lib/data/sources/cloudstream/cs_browser.dart`).

| Platform | Engine |
|---|---|
| Android | System WebView |
| iPhone, iPad, macOS 12+ | WKWebView |
| Windows 10+ | WebView2 |
| Linux | WebKitGTK 4.1, when the system has it |

- A page exists only between `create` and `dispose`. Nothing runs before or after.
- The browser's own user agent, cookies and network. Nothing here clicks or types for a person: there is no call for it.
- It is a copy of SkyStream's `challenge_browser` (GPL-3.0, `LICENSE`), without its check sheet and without its synthetic clicks. On Linux WebKitGTK is loaded only when a page is wanted, so VyseTV starts on systems without it.

After a change of `pigeons/messages.dart`, run pigeon 29.0.4 on it.
