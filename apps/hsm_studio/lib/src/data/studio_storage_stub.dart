import 'studio_storage.dart';

/// In-memory [StudioStorage] used on non-web platforms and unit tests.
final class MemoryStudioStorage implements StudioStorage {
  String? _draft;
  String? _hash;

  /// Creates a [MemoryStudioStorage] with optional initial [draft] and [hash].
  MemoryStudioStorage({String? draft, String? hash})
    : _draft = draft,
      _hash = hash;

  @override
  String? readDraft() => _draft;

  @override
  void writeDraft(String yamlText) {
    _draft = yamlText;
  }

  @override
  String? readUrlHash() => _hash;

  @override
  String buildShareUrl(String fragment) {
    _hash = '#$fragment';
    return 'https://hsm.studio/#$fragment';
  }
}

/// Instantiates the non-web in-memory storage service.
StudioStorage createStudioStorage() => MemoryStudioStorage();
