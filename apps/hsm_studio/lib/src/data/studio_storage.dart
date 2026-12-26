import 'studio_storage_stub.dart'
    if (dart.library.js_interop) 'studio_storage_web.dart'
    as platform;

/// LocalStorage key used to persist live editor drafts across reloads.
const studioDraftStorageKey = 'hsm_studio.draft';

/// Platform-abstracted persistence and URL hash service for HSM Studio.
abstract interface class StudioStorage {
  /// Reads the saved `.hsm.yaml` draft from local storage, or `null` if absent.
  String? readDraft();

  /// Writes [yamlText] to local storage.
  void writeDraft(String yamlText);

  /// Reads the current URL hash (including leading `#`), or `null` when empty.
  String? readUrlHash();

  /// Constructs a full shareable URL for [fragment] (`code=...`) without
  /// triggering a page navigation.
  String buildShareUrl(String fragment);
}

/// Creates the platform-appropriate [StudioStorage] implementation.
StudioStorage createStudioStorage() => platform.createStudioStorage();
