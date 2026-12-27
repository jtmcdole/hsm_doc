import 'package:web/web.dart' as web;

/// Opens [url] in a new browser tab with `noopener,noreferrer`.
void openExternalUrlImpl(String url) {
  web.window.open(url, '_blank', 'noopener,noreferrer');
}
