/// One short-lived page in the platform's own browser engine, hidden or shown: for clearing
/// checks and resolving pages. See [VyseBrowser] and [VyseBrowserView].
library;

export 'src/browser.dart'
    show BrowserCapabilities, BrowserCookie, VyseBrowser, InPageFetchException, InPageRequest, InPageResponse;
export 'src/events.dart';
export 'src/messages.g.dart' show DialogKind, FocusDirection;
export 'src/view.dart' show VyseBrowserView;
