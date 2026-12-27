import 'external_link_stub.dart'
    if (dart.library.js_interop) 'external_link_web.dart'
    as platform;

/// Opens an external [url] in a new browser tab when running on Flutter Web.
void openExternalUrl(String url) => platform.openExternalUrlImpl(url);
