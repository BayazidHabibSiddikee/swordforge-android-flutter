class DocumentModel {
  final int schemaVersion;
  final String documentId;
  final String format;
  final DocumentSource source;
  final DocumentMetadata metadata;
  final DocumentContent content;
  final DocumentExtraction extraction;

  DocumentModel({
    required this.schemaVersion,
    required this.documentId,
    required this.format,
    required this.source,
    required this.metadata,
    required this.content,
    required this.extraction,
  });

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'documentId': documentId,
    'format': format,
    'source': source.toJson(),
    'metadata': metadata.toJson(),
    'content': content.toJson(),
    'extraction': extraction.toJson(),
  };

  factory DocumentModel.fromJson(Map<String, dynamic> json) => DocumentModel(
    schemaVersion: json['schemaVersion'] as int,
    documentId: json['documentId'] as String,
    format: json['format'] as String,
    source: DocumentSource.fromJson(json['source'] as Map<String, dynamic>),
    metadata: DocumentMetadata.fromJson(json['metadata'] as Map<String, dynamic>),
    content: DocumentContent.fromJson(json['content'] as Map<String, dynamic>),
    extraction: DocumentExtraction.fromJson(json['extraction'] as Map<String, dynamic>),
  );
}

class DocumentSource {
  final String storageId;
  final String fileId;

  DocumentSource({required this.storageId, required this.fileId});

  Map<String, dynamic> toJson() => {
    'storageId': storageId,
    'fileId': fileId,
  };

  factory DocumentSource.fromJson(Map<String, dynamic> json) => DocumentSource(
    storageId: json['storageId'] as String,
    fileId: json['fileId'] as String,
  );
}

class DocumentMetadata {
  final String? title;
  final String? author;

  DocumentMetadata({this.title, this.author});

  Map<String, dynamic> toJson() => {
    'title': title,
    'author': author,
  };

  factory DocumentMetadata.fromJson(Map<String, dynamic> json) => DocumentMetadata(
    title: json['title'] as String?,
    author: json['author'] as String?,
  );
}

class DocumentContent {
  final List<DocumentBlock> blocks;

  DocumentContent({required this.blocks});

  Map<String, dynamic> toJson() => {
    'blocks': blocks.map((b) => b.toJson()).toList(),
  };

  factory DocumentContent.fromJson(Map<String, dynamic> json) => DocumentContent(
    blocks: (json['blocks'] as List).map((b) => DocumentBlock.fromJson(b as Map<String, dynamic>)).toList(),
  );
}

class DocumentBlock {
  final String type;
  final String text;
  final int? level;

  DocumentBlock({required this.type, required this.text, this.level});

  Map<String, dynamic> toJson() => {
    'type': type,
    'text': text,
    if (level != null) 'level': level,
  };

  factory DocumentBlock.fromJson(Map<String, dynamic> json) => DocumentBlock(
    type: json['type'] as String,
    text: json['text'] as String,
    level: json['level'] as int?,
  );
}

class DocumentExtraction {
  final String status;
  final int parserVersion;

  DocumentExtraction({required this.status, required this.parserVersion});

  Map<String, dynamic> toJson() => {
    'status': status,
    'parserVersion': parserVersion,
  };

  factory DocumentExtraction.fromJson(Map<String, dynamic> json) => DocumentExtraction(
    status: json['status'] as String,
    parserVersion: json['parserVersion'] as int,
  );
}
