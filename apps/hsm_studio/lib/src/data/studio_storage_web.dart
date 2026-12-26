import 'package:web/web.dart' as web;

import 'studio_storage.dart';

/// Browser [StudioStorage] backed by `window.localStorage` and `window.location`.
final class _WebStudioStorage implements StudioStorage {
  const _WebStudioStorage();

  @override
  String? readDraft() {
    try {
      return web.window.localStorage.getItem(studioDraftStorageKey);
    } on Object {
      return null;
    }
  }

  @override
  void writeDraft(String yamlText) {
    try {
      web.window.localStorage.setItem(studioDraftStorageKey, yamlText);
    } on Object {
      // Ignore storage quota or private-mode access errors.
    }
  }

  @override
  String? readUrlHash() {
    final hash = web.window.location.hash;
    return hash.isEmpty ? null : hash;
  }

  @override
  String buildShareUrl(String fragment) {
    final loc = web.window.location;
    final clean = fragment.startsWith('#') ? fragment : '#$fragment';
    try {
      web.window.history.replaceState(null, '', clean);
    } on Object {
      // Ignore history API restrictions (e.g. file:// origins).
    }
    return '${loc.origin}${loc.pathname}${loc.search}$clean';
  }
}

/// Instantiates the browser [StudioStorage] implementation.
StudioStorage createStudioStorage() => const _WebStudioStorage();
