enum FileKind { image, video, pdf, other }

class VaultItem {
  VaultItem({
    required this.id,
    required this.name,
    required this.mime,
    required this.isVideo,
    required this.size,
    required this.hash,
    required this.added,
    this.folder,
    this.durMs = 0,
  });

  final String id;
  String name;
  final String mime;
  final bool isVideo;
  final int size;
  final String hash;
  final int added;
  final int durMs;
  String? folder;

  FileKind get kind {
    if (isVideo || mime.startsWith('video/')) return FileKind.video;
    if (mime.startsWith('image/')) return FileKind.image;
    if (mime == 'application/pdf' || name.toLowerCase().endsWith('.pdf')) {
      return FileKind.pdf;
    }
    return FileKind.other;
  }

  bool get isImage => kind == FileKind.image;
  bool get isPdf => kind == FileKind.pdf;
  bool get hasThumb => kind == FileKind.image || kind == FileKind.video;

  /// Upper-case extension for the file-type tile ("PDF", "DOCX"), or an empty string.
  String get ext {
    final i = name.lastIndexOf('.');
    if (i < 0 || i == name.length - 1 || name.length - i > 6) return '';
    return name.substring(i + 1).toUpperCase();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'mime': mime,
        'video': isVideo,
        'size': size,
        'hash': hash,
        'added': added,
        'folder': folder,
        'dur': durMs,
      };

  factory VaultItem.fromJson(Map<String, dynamic> j) => VaultItem(
        id: j['id'] as String,
        name: j['name'] as String,
        mime: j['mime'] as String,
        isVideo: j['video'] as bool,
        size: (j['size'] as num).toInt(),
        hash: j['hash'] as String,
        added: (j['added'] as num).toInt(),
        folder: j['folder'] as String?,
        durMs: (j['dur'] as num?)?.toInt() ?? 0,
      );
}

class VaultFolder {
  VaultFolder({required this.id, required this.name, required this.created});

  final String id;
  String name;
  final int created;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'id': id, 'name': name, 'created': created};

  factory VaultFolder.fromJson(Map<String, dynamic> j) => VaultFolder(
        id: j['id'] as String,
        name: j['name'] as String,
        created: (j['created'] as num?)?.toInt() ?? 0,
      );
}

class ImportReport {
  int imported = 0;
  int duplicates = 0;
  final List<String> errors = <String>[];

  /// Source URIs whose private copy was verified (size + SHA-256 of the decrypted blob).
  final List<String> verifiedSources = <String>[];

  String summary() {
    final parts = <String>[];
    if (imported > 0) parts.add('Imported $imported');
    if (duplicates > 0) parts.add('$duplicates already in vault');
    if (errors.isNotEmpty) parts.add('${errors.length} failed');
    return parts.isEmpty ? 'Nothing imported' : parts.join(' · ');
  }
}

/// Built-in folders. Imports are filed here automatically (photos/GIFs -> Pictures, videos -> Videos).
const String kPicturesFolder = 'pictures';
const String kVideosFolder = 'videos';
const String kFilesFolder = 'files';

bool isBuiltinFolder(String id) =>
    id == kPicturesFolder || id == kVideosFolder || id == kFilesFolder;

/// Default folder for a file by type.
String defaultFolderFor(VaultItem it) => switch (it.kind) {
      FileKind.video => kVideosFolder,
      FileKind.image => kPicturesFolder,
      _ => kFilesFolder,
    };

/// What to do when a file with the same name already exists in the target folder.
enum ClashChoice { replace, keepBoth, skip }

class DupGroup {
  DupGroup(this.hash, this.size, this.items);
  final String hash;
  final int size;
  final List<VaultItem> items;
}

/// "name.ext" -> "name (2).ext", first free number.
String uniqueName(String name, Set<String> taken) {
  final lower = taken.map((e) => e.toLowerCase()).toSet();
  if (!lower.contains(name.toLowerCase())) return name;
  final dot = name.lastIndexOf('.');
  final hasExt = dot > 0 && name.length - dot <= 6;
  final base = hasExt ? name.substring(0, dot) : name;
  final ext = hasExt ? name.substring(dot) : '';
  for (var i = 2;; i++) {
    final c = '$base ($i)$ext';
    if (!lower.contains(c.toLowerCase())) return c;
  }
}
