import 'dart:math' as math;

/// 与 Rust 引擎 `office` 模块一一对应的数据模型。
/// JSON 里 `content` 的形状是 `{"kind": "docx", "data": {...}}`。

// ---------------------------------------------------------------------------
// Word
// ---------------------------------------------------------------------------

class WordRun {
  WordRun({
    this.text = '',
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.size,
    this.color,
  });

  String text;
  bool bold;
  bool italic;
  bool underline;
  double? size;
  String? color;

  factory WordRun.fromJson(Map<String, dynamic> json) => WordRun(
        text: json['text'] as String? ?? '',
        bold: json['bold'] as bool? ?? false,
        italic: json['italic'] as bool? ?? false,
        underline: json['underline'] as bool? ?? false,
        size: (json['size'] as num?)?.toDouble(),
        color: json['color'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'bold': bold,
        'italic': italic,
        'underline': underline,
        'size': size,
        'color': color,
      };

  WordRun clone() => WordRun(
        text: text,
        bold: bold,
        italic: italic,
        underline: underline,
        size: size,
        color: color,
      );
}

class WordParagraph {
  WordParagraph({this.style = '', this.align = '', List<WordRun>? runs})
      : runs = runs ?? [];

  /// '' / Title / Heading1..4 / Quote / ListBullet / ListNumber
  String style;

  /// '' / left / center / right / justify
  String align;
  List<WordRun> runs;

  String get text => runs.map((r) => r.text).join();

  factory WordParagraph.fromJson(Map<String, dynamic> json) => WordParagraph(
        style: json['style'] as String? ?? '',
        align: json['align'] as String? ?? '',
        runs: (json['runs'] as List<dynamic>? ?? [])
            .map((e) => WordRun.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'style': style,
        'align': align,
        'runs': runs.map((e) => e.toJson()).toList(),
      };

  /// 段落级格式化：把样式应用到所有 run。
  void applyFormat({bool? bold, bool? italic, bool? underline, double? size, String? color, bool clearColor = false}) {
    for (final run in runs) {
      if (bold != null) run.bold = bold;
      if (italic != null) run.italic = italic;
      if (underline != null) run.underline = underline;
      if (size != null) run.size = size;
      if (clearColor) {
        run.color = null;
      } else if (color != null) {
        run.color = color;
      }
    }
  }

  /// 文本被整体改写时，保留第一个 run 的格式（段落级编辑）。
  void setText(String value) {
    if (runs.isEmpty) {
      runs.add(WordRun(text: value));
      return;
    }
    runs.first.text = value;
    if (runs.length > 1) {
      runs.removeRange(1, runs.length);
    }
  }

  WordParagraph clone() => WordParagraph(
        style: style,
        align: align,
        runs: runs.map((r) => r.clone()).toList(),
      );
}

class WordTable {
  WordTable({List<List<String>>? rows, this.header = true}) : rows = rows ?? [];

  List<List<String>> rows;
  bool header;

  factory WordTable.fromJson(Map<String, dynamic> json) => WordTable(
        rows: (json['rows'] as List<dynamic>? ?? [])
            .map((row) => (row as List<dynamic>).map((c) => c.toString()).toList())
            .toList(),
        header: json['header'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {'rows': rows, 'header': header};

  int get columns => rows.fold(0, (m, r) => math.max(m, r.length));

  WordTable clone() => WordTable(
        rows: rows.map((r) => List<String>.from(r)).toList(),
        header: header,
      );
}

class WordBlock {
  WordBlock.paragraph(this.paragraph) : table = null;
  WordBlock.table(this.table) : paragraph = null;

  WordParagraph? paragraph;
  WordTable? table;

  bool get isParagraph => paragraph != null;

  factory WordBlock.fromJson(Map<String, dynamic> json) {
    if (json['type'] == 'table') {
      return WordBlock.table(WordTable.fromJson(json));
    }
    return WordBlock.paragraph(WordParagraph.fromJson(json));
  }

  Map<String, dynamic> toJson() {
    if (table != null) {
      return {'type': 'table', ...table!.toJson()};
    }
    return {'type': 'paragraph', ...paragraph!.toJson()};
  }

  WordBlock clone() => table != null ? WordBlock.table(table!.clone()) : WordBlock.paragraph(paragraph!.clone());
}

class WordDoc {
  WordDoc({List<WordBlock>? blocks}) : blocks = blocks ?? [];

  List<WordBlock> blocks;

  factory WordDoc.fromJson(Map<String, dynamic> json) => WordDoc(
        blocks: (json['blocks'] as List<dynamic>? ?? [])
            .map((e) => WordBlock.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {'blocks': blocks.map((b) => b.toJson()).toList()};
}

// ---------------------------------------------------------------------------
// Excel
// ---------------------------------------------------------------------------

class SheetCell {
  SheetCell({this.text = '', this.formula = '', this.kind = 'n', this.style = 0});

  String text;
  String formula;
  String kind;
  int style;

  bool get isEmpty => text.isEmpty && formula.isEmpty;

  /// 网格里显示的内容：有缓存值就显示值，否则显示公式。
  String get display {
    if (text.isNotEmpty) return text;
    if (formula.isNotEmpty) return '=$formula';
    return '';
  }

  /// 公式栏内容。
  String get editingValue => formula.isNotEmpty ? '=$formula' : text;

  factory SheetCell.fromJson(Map<String, dynamic> json) => SheetCell(
        text: json['text'] as String? ?? '',
        formula: json['formula'] as String? ?? '',
        kind: json['kind'] as String? ?? 'n',
        style: (json['style'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'text': text, 'formula': formula, 'kind': kind, 'style': style};

  SheetCell clone() => SheetCell(text: text, formula: formula, kind: kind, style: style);

  /// 把用户输入拆成公式 / 文本。
  void setInput(String value) {
    if (value.startsWith('=') && value.length > 1) {
      formula = value.substring(1);
      text = '';
    } else {
      formula = '';
      text = value;
    }
  }
}

class SheetModel {
  SheetModel({required this.name, List<List<SheetCell>>? rows, List<double>? cols, List<String>? merges})
      : rows = rows ?? [],
        cols = cols ?? [],
        merges = merges ?? [];

  String name;
  List<List<SheetCell>> rows;
  List<double> cols;
  List<String> merges;

  factory SheetModel.fromJson(Map<String, dynamic> json) => SheetModel(
        name: json['name'] as String? ?? 'Sheet1',
        rows: (json['rows'] as List<dynamic>? ?? [])
            .map((row) => (row as List<dynamic>)
                .map((c) => SheetCell.fromJson(c as Map<String, dynamic>))
                .toList())
            .toList(),
        cols: (json['cols'] as List<dynamic>? ?? []).map((e) => (e as num).toDouble()).toList(),
        merges: (json['merges'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'rows': rows.map((row) => row.map((c) => c.toJson()).toList()).toList(),
        'cols': cols,
        'merges': merges,
      };

  int get rowCount => rows.length;
  int get colCount => rows.fold(0, (m, r) => math.max(m, r.length));

  SheetCell cell(int row, int col) {
    if (row < 0 || row >= rows.length) return SheetCell();
    final r = rows[row];
    if (col < 0 || col >= r.length) return SheetCell();
    return r[col];
  }

  void ensureSize(int row, int col) {
    while (rows.length <= row) {
      rows.add(List.generate(math.max(colCount, col) + 1, (_) => SheetCell()));
    }
    for (var i = 0; i < rows.length; i++) {
      while (rows[i].length <= col) {
        rows[i].add(SheetCell());
      }
    }
  }
}

class WorkbookModel {
  WorkbookModel({List<SheetModel>? sheets, this.active = 0}) : sheets = sheets ?? [];

  List<SheetModel> sheets;
  int active;

  factory WorkbookModel.fromJson(Map<String, dynamic> json) => WorkbookModel(
        sheets: (json['sheets'] as List<dynamic>? ?? [])
            .map((e) => SheetModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        active: (json['active'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'sheets': sheets.map((s) => s.toJson()).toList(),
        'active': active,
      };

  SheetModel get current {
    if (sheets.isEmpty) {
      sheets.add(SheetModel(name: 'Sheet1'));
    }
    final index = active.clamp(0, sheets.length - 1);
    return sheets[index];
  }
}

String columnName(int index) {
  var value = index + 1;
  final buffer = StringBuffer();
  while (value > 0) {
    final remainder = (value - 1) % 26;
    buffer.write(String.fromCharCode(65 + remainder));
    value = (value - 1) ~/ 26;
  }
  return buffer.toString().split('').reversed.join();
}

// ---------------------------------------------------------------------------
// PowerPoint
// ---------------------------------------------------------------------------

class SlidePara {
  SlidePara({this.text = '', this.level = 0, this.bullet = false});

  String text;
  int level;
  bool bullet;

  factory SlidePara.fromJson(Map<String, dynamic> json) => SlidePara(
        text: json['text'] as String? ?? '',
        level: (json['level'] as num?)?.toInt() ?? 0,
        bullet: json['bullet'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {'text': text, 'level': level, 'bullet': bullet};

  SlidePara clone() => SlidePara(text: text, level: level, bullet: bullet);
}

class SlideShape {
  SlideShape({
    this.id = 0,
    this.name = '',
    this.kind = 'body',
    this.left = 0,
    this.top = 0,
    this.width = 0,
    this.height = 0,
    List<SlidePara>? paragraphs,
  }) : paragraphs = paragraphs ?? [];

  int id;
  String name;
  String kind;
  int left;
  int top;
  int width;
  int height;
  List<SlidePara> paragraphs;

  String get text => paragraphs.map((p) => p.text).join('\n');

  factory SlideShape.fromJson(Map<String, dynamic> json) => SlideShape(
        id: (json['id'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        kind: json['kind'] as String? ?? 'body',
        left: (json['left'] as num?)?.toInt() ?? 0,
        top: (json['top'] as num?)?.toInt() ?? 0,
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
        paragraphs: (json['paragraphs'] as List<dynamic>? ?? [])
            .map((e) => SlidePara.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'left': left,
        'top': top,
        'width': width,
        'height': height,
        'paragraphs': paragraphs.map((p) => p.toJson()).toList(),
      };

  SlideShape clone() => SlideShape(
        id: id,
        name: name,
        kind: kind,
        left: left,
        top: top,
        width: width,
        height: height,
        paragraphs: paragraphs.map((p) => p.clone()).toList(),
      );
}

class SlideModel {
  SlideModel({this.title = '', List<SlideShape>? shapes}) : shapes = shapes ?? [];

  String title;
  List<SlideShape> shapes;

  factory SlideModel.fromJson(Map<String, dynamic> json) => SlideModel(
        title: json['title'] as String? ?? '',
        shapes: (json['shapes'] as List<dynamic>? ?? [])
            .map((e) => SlideShape.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'shapes': shapes.map((s) => s.toJson()).toList(),
      };

  String get previewTitle {
    if (title.trim().isNotEmpty) return title.trim();
    for (final shape in shapes) {
      final text = shape.text.trim();
      if (text.isNotEmpty) return text.split('\n').first;
    }
    return '空白幻灯片';
  }

  SlideModel clone() => SlideModel(title: title, shapes: shapes.map((s) => s.clone()).toList());
}

class DeckModel {
  DeckModel({List<SlideModel>? slides, this.width = 12192000, this.height = 6858000})
      : slides = slides ?? [];

  List<SlideModel> slides;
  int width;
  int height;

  factory DeckModel.fromJson(Map<String, dynamic> json) => DeckModel(
        slides: (json['slides'] as List<dynamic>? ?? [])
            .map((e) => SlideModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        width: (json['width'] as num?)?.toInt() ?? 12192000,
        height: (json['height'] as num?)?.toInt() ?? 6858000,
      );

  Map<String, dynamic> toJson() => {
        'slides': slides.map((s) => s.toJson()).toList(),
        'width': width,
        'height': height,
      };
}

// ---------------------------------------------------------------------------
// 文档会话
// ---------------------------------------------------------------------------

class OfficeDoc {
  OfficeDoc({
    required this.docId,
    required this.kind,
    required this.name,
    required this.localPath,
    this.fileId,
    this.parent,
    this.word,
    this.sheet,
    this.deck,
    this.openedAt = 0,
    this.updatedAt = 0,
  });

  final String docId;

  /// docx / xlsx / pptx
  final String kind;
  final String name;
  final String localPath;
  String? fileId;
  String? parent;
  final WordDoc? word;
  final WorkbookModel? sheet;
  final DeckModel? deck;
  final int openedAt;
  final int updatedAt;

  bool get isCloud => fileId != null;

  factory OfficeDoc.fromJson(Map<String, dynamic> json) {
    final content = (json['content'] as Map<String, dynamic>?) ?? const {};
    final data = (content['data'] as Map<String, dynamic>?) ?? const {};
    final kind = json['kind'] as String? ?? content['kind'] as String? ?? 'docx';
    return OfficeDoc(
      docId: json['doc_id'] as String? ?? '',
      kind: kind,
      name: json['name'] as String? ?? '未命名',
      localPath: json['local_path'] as String? ?? '',
      fileId: json['file_id'] as String?,
      parent: json['parent'] as String?,
      word: kind == 'docx' ? WordDoc.fromJson(data) : null,
      sheet: kind == 'xlsx' ? WorkbookModel.fromJson(data) : null,
      deck: kind == 'pptx' ? DeckModel.fromJson(data) : null,
      openedAt: (json['opened_at'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> contentJson() {
    switch (kind) {
      case 'xlsx':
        return {'kind': 'xlsx', 'data': sheet!.toJson()};
      case 'pptx':
        return {'kind': 'pptx', 'data': deck!.toJson()};
      default:
        return {'kind': 'docx', 'data': word!.toJson()};
    }
  }
}

class DocSummary {
  DocSummary({
    required this.docId,
    required this.kind,
    required this.name,
    required this.localPath,
    this.fileId,
    this.openedAt = 0,
    this.updatedAt = 0,
  });

  final String docId;
  final String kind;
  final String name;
  final String localPath;
  final String? fileId;
  final int openedAt;
  final int updatedAt;

  factory DocSummary.fromJson(Map<String, dynamic> json) => DocSummary(
        docId: json['doc_id'] as String? ?? '',
        kind: json['kind'] as String? ?? 'docx',
        name: json['name'] as String? ?? '',
        localPath: json['local_path'] as String? ?? '',
        fileId: json['file_id'] as String?,
        openedAt: (json['opened_at'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updated_at'] as num?)?.toInt() ?? 0,
      );
}

class LocalDoc {
  LocalDoc({
    required this.name,
    required this.path,
    required this.kind,
    required this.size,
    required this.modified,
  });

  final String name;
  final String path;
  final String kind;
  final int size;
  final int modified;

  factory LocalDoc.fromJson(Map<String, dynamic> json) => LocalDoc(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        kind: json['kind'] as String? ?? 'docx',
        size: (json['size'] as num?)?.toInt() ?? 0,
        modified: (json['modified'] as num?)?.toInt() ?? 0,
      );
}
