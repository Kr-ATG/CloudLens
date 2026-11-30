import 'package:cloudlens/models/office.dart';
import 'package:cloudlens/widgets/sheet_editor.dart';
import 'package:cloudlens/widgets/slides_editor.dart';
import 'package:cloudlens/widgets/word_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: child),
    );

void setSurface(WidgetTester tester, {double width = 1400, double height = 1600}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  test('OfficeDoc 解析引擎返回的 JSON', () {
    final doc = OfficeDoc.fromJson({
      'doc_id': 'doc-1',
      'kind': 'docx',
      'name': '测试.docx',
      'local_path': r'C:\tmp\测试.docx',
      'file_id': 'cloud-1',
      'parent': 'root',
      'opened_at': 1,
      'updated_at': 2,
      'content': {
        'kind': 'docx',
        'data': {
          'blocks': [
            {
              'type': 'paragraph',
              'style': 'Heading1',
              'align': 'center',
              'runs': [
                {'text': '标题', 'bold': true, 'italic': false, 'underline': false, 'size': 14.0, 'color': null}
              ]
            },
            {
              'type': 'table',
              'rows': [
                ['A', 'B'],
                ['1', '2']
              ],
              'header': true
            }
          ]
        }
      }
    });
    expect(doc.kind, 'docx');
    expect(doc.isCloud, isTrue);
    expect(doc.word!.blocks.length, 2);
    expect(doc.word!.blocks.first.paragraph!.text, '标题');
    expect(doc.word!.blocks.last.table!.rows.first, ['A', 'B']);
    final json = doc.contentJson();
    expect(json['kind'], 'docx');
    expect((json['data'] as Map)['blocks'], isA<List>());
  });

  test('Excel / PPT JSON 往返', () {
    final workbook = WorkbookModel(sheets: [
      SheetModel(name: 'Sheet1', rows: [
        [SheetCell(text: '产品'), SheetCell(text: '12', kind: 'n')]
      ])
    ]);
    final json = workbook.toJson();
    final parsed = WorkbookModel.fromJson(json);
    expect(parsed.sheets.first.rows.first.first.text, '产品');
    expect(columnName(0), 'A');
    expect(columnName(27), 'AB');

    final deck = DeckModel(slides: [
      SlideModel(title: '标题', shapes: [
        SlideShape(kind: 'title', paragraphs: [SlidePara(text: '标题')])
      ])
    ]);
    final deckJson = deck.toJson();
    final parsedDeck = DeckModel.fromJson(deckJson);
    expect(parsedDeck.slides.first.shapes.first.paragraphs.first.text, '标题');
  });

  testWidgets('Word 编辑器可以渲染并追加段落', (tester) async {
    setSurface(tester);
    final doc = WordDoc(blocks: [
      WordBlock.paragraph(WordParagraph(style: 'Title', runs: [WordRun(text: '季度总结')])),
      WordBlock.paragraph(WordParagraph(runs: [WordRun(text: '正文内容')])),
      WordBlock.table(WordTable(rows: [
        ['项目', '金额'],
        ['收入', '1000']
      ])),
    ]);
    var changed = 0;
    await tester.pumpWidget(wrap(WordEditor(doc: doc, onChanged: () => changed++)));
    expect(find.text('季度总结'), findsOneWidget);
    expect(find.text('正文内容'), findsOneWidget);

    await tester.ensureVisible(find.text('表格'));
    await tester.tap(find.text('表格'));
    await tester.pump();
    expect(doc.blocks.length, 4);
    expect(changed, greaterThan(0));

    await tester.ensureVisible(find.text('项目'));
    expect(find.text('项目'), findsOneWidget);
  });

  testWidgets('Word 编辑器支持修改段落文字', (tester) async {
    setSurface(tester);
    final doc = WordDoc(blocks: [
      WordBlock.paragraph(WordParagraph(runs: [WordRun(text: '原文')])),
    ]);
    await tester.pumpWidget(wrap(WordEditor(doc: doc, onChanged: () {})));
    await tester.enterText(find.byType(TextField).first, '改过的文字');
    await tester.pump();
    expect(doc.blocks.first.paragraph!.text, '改过的文字');
  });

  testWidgets('Excel 编辑器渲染网格并新增工作表', (tester) async {
    setSurface(tester, width: 1200, height: 900);
    final workbook = WorkbookModel(sheets: [
      SheetModel(name: 'Sheet1', rows: [
        [SheetCell(text: '产品'), SheetCell(text: '数量')],
        [SheetCell(text: '苹果'), SheetCell(text: '42', kind: 'n')],
      ])
    ]);
    var changed = 0;
    await tester.pumpWidget(wrap(SheetEditor(workbook: workbook, onChanged: () => changed++)));
    expect(find.text('产品'), findsWidgets);
    expect(find.text('苹果'), findsWidgets);
    expect(find.text('Sheet1'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);

    await tester.tap(find.byTooltip('新建工作表'));
    await tester.pump();
    expect(workbook.sheets.length, 2);
    expect(changed, greaterThan(0));
  });

  testWidgets('PPT 编辑器渲染幻灯片并触发新建', (tester) async {
    setSurface(tester, width: 1400, height: 900);
    final deck = DeckModel(slides: [
      SlideModel(title: '第一页', shapes: [
        SlideShape(id: 2, kind: 'title', left: 0, top: 0, width: 6000000, height: 900000, paragraphs: [
          SlidePara(text: '第一页')
        ]),
        SlideShape(id: 3, kind: 'body', left: 0, top: 1000000, width: 6000000, height: 2000000, paragraphs: [
          SlidePara(text: '正文')
        ]),
      ])
    ]);
    var added = 0;
    await tester.pumpWidget(wrap(SlidesEditor(
      deck: deck,
      onChanged: () {},
      onAddSlide: (after) async {
        added++;
        deck.slides.add(deck.slides.first.clone());
      },
      onDeleteSlide: (index) async {},
      onMoveSlide: (from, to) async {},
    )));
    expect(find.text('第一页'), findsWidgets);
    expect(find.text('正文'), findsWidgets);
    expect(find.text('新建幻灯片'), findsOneWidget);

    await tester.tap(find.text('新建幻灯片'));
    await tester.pumpAndSettle();
    expect(added, 1);
  });
}
