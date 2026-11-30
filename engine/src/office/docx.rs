//! Word（.docx）读写：解析 `word/document.xml`，保存时只重写这一个部件。

use super::{slice_span, xml_escape, Block, DocModel, Paragraph, Run, TableBlock, ZipPackage};
use anyhow::{anyhow, Result};
use quick_xml::escape::unescape;
use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, Writer};
use std::io::Cursor;

const DOC_PART: &str = "word/document.xml";

// ---------------------------------------------------------------------------
// 读取
// ---------------------------------------------------------------------------

pub fn parse(pkg: &ZipPackage) -> Result<DocModel> {
    let xml = pkg
        .get_str(DOC_PART)
        .ok_or_else(|| anyhow!("这个 .docx 里没有 word/document.xml，文件可能已损坏"))?;
    parse_document(&xml)
}

fn parse_document(xml: &str) -> Result<DocModel> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);
    let mut model = DocModel::default();
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                if e.name().as_ref() == b"w:body" {
                    model.blocks = parse_blocks(&mut reader, xml)?;
                    break;
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析 Word 文档失败：{err}")),
            _ => {}
        }
    }
    Ok(model)
}

fn parse_blocks(reader: &mut Reader<&[u8]>, xml: &str) -> Result<Vec<Block>> {
    let mut blocks = Vec::new();
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_vec();
                match name.as_slice() {
                    b"w:p" => {
                        let span = reader.read_to_end(e.name())?;
                        let inner = slice_span(xml, span);
                        blocks.push(Block::Paragraph(parse_paragraph(inner)?));
                    }
                    b"w:tbl" => {
                        let span = reader.read_to_end(e.name())?;
                        let inner = slice_span(xml, span);
                        let table = parse_table(inner)?;
                        if !table.rows.is_empty() {
                            blocks.push(Block::Table(table));
                        }
                    }
                    b"w:sectPr" | b"w:bookmarkStart" | b"w:bookmarkEnd" => {
                        let _ = reader.read_to_end(e.name())?;
                    }
                    _ => {}
                }
            }
            Ok(Event::End(e)) if e.name().as_ref() == b"w:body" => break,
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析 Word 正文失败：{err}")),
            _ => {}
        }
    }
    Ok(blocks)
}

fn parse_paragraph(inner: &str) -> Result<Paragraph> {
    let mut para = Paragraph::default();
    let mut runs: Vec<Run> = Vec::new();
    let mut reader = Reader::from_str(inner);
    reader.config_mut().trim_text(false);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_vec();
                match name.as_slice() {
                    b"w:pPr" => {
                        let span = reader.read_to_end(e.name())?;
                        apply_paragraph_props(slice_span(inner, span), &mut para)?;
                    }
                    b"w:r" => {
                        let span = reader.read_to_end(e.name())?;
                        runs.extend(parse_run(slice_span(inner, span))?);
                    }
                    b"w:hyperlink" | b"w:ins" | b"w:smartTag" | b"w:sdt" | b"w:sdtContent"
                    | b"w:fldSimple" | b"w:customXml" => {
                        let span = reader.read_to_end(e.name())?;
                        runs.extend(parse_runs(slice_span(inner, span))?);
                    }
                    _ => {}
                }
            }
            Ok(Event::End(e)) if e.name().as_ref() == b"w:p" => break,
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析段落失败：{err}")),
            _ => {}
        }
    }

    // 我们保存列表时用字面量圆点 / 序号，读回来时还原成列表样式。
    if para.style.is_empty() {
        let text: String = runs.iter().map(|r| r.text.as_str()).collect();
        if text.starts_with("• ") || text.starts_with("- ") || text.starts_with("· ") {
            para.style = "ListBullet".into();
            strip_prefix(&mut runs, 2);
        } else if let Some(len) = numbered_prefix_len(&text) {
            para.style = "ListNumber".into();
            strip_prefix(&mut runs, len);
        }
    }
    if para.style.starts_with("Heading ") {
        para.style = para.style.replace(' ', "");
    }
    para.runs = normalize_runs(runs);
    Ok(para)
}

fn parse_runs(inner: &str) -> Result<Vec<Run>> {
    let mut runs = Vec::new();
    let mut reader = Reader::from_str(inner);
    reader.config_mut().trim_text(false);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_vec();
                match name.as_slice() {
                    b"w:r" => {
                        let span = reader.read_to_end(e.name())?;
                        runs.extend(parse_run(slice_span(inner, span))?);
                    }
                    b"w:hyperlink" | b"w:ins" | b"w:smartTag" | b"w:sdt" | b"w:sdtContent"
                    | b"w:fldSimple" | b"w:customXml" => {
                        let span = reader.read_to_end(e.name())?;
                        runs.extend(parse_runs(slice_span(inner, span))?);
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析文本片段失败：{err}")),
            _ => {}
        }
    }
    Ok(runs)
}

fn parse_run(inner: &str) -> Result<Vec<Run>> {
    let mut run = Run::default();
    let mut text = String::new();
    let mut has_text = false;
    let mut reader = Reader::from_str(inner);
    reader.config_mut().trim_text(false);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_vec();
                match name.as_slice() {
                    b"w:rPr" => {
                        let span = reader.read_to_end(e.name())?;
                        apply_run_props(slice_span(inner, span), &mut run)?;
                    }
                    b"w:t" => {
                        let raw = reader.read_text(e.name())?;
                        text.push_str(&decode(&raw));
                        has_text = true;
                    }
                    b"w:tab" => text.push('\t'),
                    b"w:br" | b"w:cr" => text.push('\n'),
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"w:tab" => text.push('\t'),
                b"w:br" | b"w:cr" => text.push('\n'),
                _ => {}
            },
            Ok(Event::End(e)) if e.name().as_ref() == b"w:r" => break,
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析文字失败：{err}")),
            _ => {}
        }
    }
    if !has_text && text.is_empty() {
        return Ok(Vec::new());
    }
    run.text = text;
    Ok(vec![run])
}

fn apply_paragraph_props(inner: &str, para: &mut Paragraph) -> Result<()> {
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"w:pStyle" => {
                    if let Some(v) = attr(&e, b"w:val") {
                        para.style = v;
                    }
                }
                b"w:jc" => {
                    if let Some(v) = attr(&e, b"w:val") {
                        para.align = match v.as_str() {
                            "both" => "justify".into(),
                            other => other.to_string(),
                        };
                    }
                }
                _ => {}
            },
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    Ok(())
}

fn apply_run_props(inner: &str, run: &mut Run) -> Result<()> {
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"w:b" => run.bold = flag(&e),
                b"w:i" => run.italic = flag(&e),
                b"w:u" => {
                    let v = attr(&e, b"w:val").unwrap_or_else(|| "single".into());
                    run.underline = v != "none";
                }
                b"w:sz" => {
                    if let Some(v) = attr(&e, b"w:val").and_then(|v| v.parse::<f64>().ok()) {
                        run.size = Some(v / 2.0);
                    }
                }
                b"w:color" => {
                    if let Some(v) = attr(&e, b"w:val") {
                        if v != "auto" {
                            run.color = Some(v);
                        }
                    }
                }
                _ => {}
            },
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    Ok(())
}

fn parse_table(inner: &str) -> Result<TableBlock> {
    let mut rows: Vec<Vec<String>> = Vec::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"w:tr" => {
                let span = reader.read_to_end(e.name())?;
                rows.push(parse_table_row(slice_span(inner, span))?);
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析表格失败：{err}")),
            _ => {}
        }
    }
    Ok(TableBlock { rows, header: true })
}

fn parse_table_row(inner: &str) -> Result<Vec<String>> {
    let mut cells = Vec::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"w:tc" => {
                let span = reader.read_to_end(e.name())?;
                cells.push(cell_text(slice_span(inner, span)));
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析表格行失败：{err}")),
            _ => {}
        }
    }
    Ok(cells)
}

fn cell_text(inner: &str) -> String {
    let mut parts: Vec<String> = Vec::new();
    let mut reader = Reader::from_str(inner);
    let mut current = String::new();
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                if e.name().as_ref() == b"w:t" {
                    if let Ok(raw) = reader.read_text(e.name()) {
                        current.push_str(&decode(&raw));
                    }
                }
            }
            Ok(Event::End(e)) if e.name().as_ref() == b"w:p" => {
                parts.push(std::mem::take(&mut current));
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    if !current.is_empty() {
        parts.push(current);
    }
    parts
        .into_iter()
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
}

// ---------------------------------------------------------------------------
// 保存
// ---------------------------------------------------------------------------

pub fn apply(pkg: &mut ZipPackage, model: &DocModel) -> Result<()> {
    let xml = render(model);
    pkg.set(DOC_PART, xml.into_bytes());
    Ok(())
}

pub fn render(model: &DocModel) -> String {
    let mut out = String::with_capacity(4096);
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n");
    out.push_str(
        "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" \
         xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" \
         xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" \
         xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" \
         xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" \
         mc:Ignorable=\"w14\"><w:body>",
    );
    let mut list_index = 0usize;
    for block in &model.blocks {
        match block {
            Block::Paragraph(p) => {
                if p.style == "ListNumber" {
                    list_index += 1;
                } else if p.style != "ListBullet" {
                    list_index = 0;
                }
                render_paragraph(&mut out, p, list_index);
            }
            Block::Table(t) => {
                list_index = 0;
                render_table(&mut out, t);
            }
        }
    }
    out.push_str(
        "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" \
         w:bottom=\"1440\" w:left=\"1440\" w:header=\"851\" w:footer=\"992\" w:gutter=\"0\"/></w:sectPr>",
    );
    out.push_str("</w:body></w:document>");
    out
}

fn render_paragraph(out: &mut String, p: &Paragraph, list_index: usize) {
    out.push_str("<w:p>");
    let mut props = String::new();
    match p.style.as_str() {
        "Title" => props.push_str("<w:pStyle w:val=\"Title\"/>"),
        "Heading1" | "Heading2" | "Heading3" | "Heading4" | "Heading5" => {
            props.push_str(&format!("<w:pStyle w:val=\"{}\"/>", p.style));
        }
        "Quote" => props.push_str("<w:pStyle w:val=\"Quote\"/>"),
        "ListBullet" | "ListNumber" => {
            props.push_str("<w:ind w:left=\"420\" w:hanging=\"420\"/>");
        }
        _ => {}
    }
    if !p.align.is_empty() {
        let jc = if p.align == "justify" { "both" } else { p.align.as_str() };
        props.push_str(&format!("<w:jc w:val=\"{jc}\"/>"));
    }
    if !props.is_empty() {
        out.push_str("<w:pPr>");
        out.push_str(&props);
        out.push_str("</w:pPr>");
    }

    let mut runs: Vec<Run> = p.runs.clone();
    if runs.is_empty() {
        runs.push(Run::default());
    }
    let prefix = match p.style.as_str() {
        "ListBullet" => Some("• ".to_string()),
        "ListNumber" => Some(format!("{}. ", list_index.max(1))),
        _ => None,
    };
    let mut first = true;
    for run in &runs {
        let text = if first {
            first = false;
            match &prefix {
                Some(prefix) => format!("{prefix}{}", run.text),
                None => run.text.clone(),
            }
        } else {
            run.text.clone()
        };
        if text.is_empty() && !run.bold && !run.italic && !run.underline && run.size.is_none() {
            continue;
        }
        out.push_str("<w:r>");
        let mut rpr = String::new();
        if run.bold {
            rpr.push_str("<w:b/>");
        }
        if run.italic {
            rpr.push_str("<w:i/>");
        }
        if run.underline {
            rpr.push_str("<w:u w:val=\"single\"/>");
        }
        if let Some(size) = run.size {
            let half = (size * 2.0).round().clamp(2.0, 400.0) as i64;
            rpr.push_str(&format!("<w:sz w:val=\"{half}\"/><w:szCs w:val=\"{half}\"/>"));
        }
        if let Some(color) = &run.color {
            let clean: String = color.chars().filter(|c| c.is_ascii_hexdigit()).collect();
            if clean.len() == 6 {
                rpr.push_str(&format!("<w:color w:val=\"{clean}\"/>"));
            }
        }
        if !rpr.is_empty() {
            out.push_str("<w:rPr>");
            out.push_str(&rpr);
            out.push_str("</w:rPr>");
        }
        render_run_text(out, &text);
        out.push_str("</w:r>");
    }
    out.push_str("</w:p>");
}

/// 把含换行 / 制表符的文本写成 `w:t` + `w:br` + `w:tab`。
fn render_run_text(out: &mut String, text: &str) {
    let mut first = true;
    for piece in text.split_inclusive(['\n', '\t']) {
        let (body, tail) = match piece.chars().last() {
            Some('\n') => (&piece[..piece.len() - 1], Some('\n')),
            Some('\t') => (&piece[..piece.len() - 1], Some('\t')),
            _ => (piece, None),
        };
        if !body.is_empty() || (first && tail.is_none()) {
            out.push_str("<w:t xml:space=\"preserve\">");
            out.push_str(&xml_escape(body));
            out.push_str("</w:t>");
        }
        if let Some(tail) = tail {
            out.push_str(if tail == '\n' { "<w:br/>" } else { "<w:tab/>" });
        }
        first = false;
    }
    if first {
        out.push_str("<w:t xml:space=\"preserve\"></w:t>");
    }
}

fn render_table(out: &mut String, table: &TableBlock) {
    let cols = table.rows.iter().map(|r| r.len()).max().unwrap_or(0).max(1);
    let width = 9000 / cols as i64;
    out.push_str(
        "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblBorders>\
         <w:top w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         <w:left w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         <w:bottom w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         <w:right w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         <w:insideH w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         <w:insideV w:val=\"single\" w:sz=\"4\" w:color=\"BFBFBF\"/>\
         </w:tblBorders></w:tblPr><w:tblGrid>",
    );
    for _ in 0..cols {
        out.push_str(&format!("<w:gridCol w:w=\"{width}\"/>"));
    }
    out.push_str("</w:tblGrid>");
    for (row_index, row) in table.rows.iter().enumerate() {
        out.push_str("<w:tr>");
        for col in 0..cols {
            let text = row.get(col).cloned().unwrap_or_default();
            out.push_str("<w:tc><w:tcPr>");
            out.push_str(&format!("<w:tcW w:w=\"{width}\" w:type=\"dxa\"/>"));
            if table.header && row_index == 0 {
                out.push_str("<w:shd w:val=\"clear\" w:fill=\"F2F2F2\"/>");
            }
            out.push_str("</w:tcPr><w:p>");
            if table.header && row_index == 0 {
                out.push_str("<w:r><w:rPr><w:b/></w:rPr>");
            } else {
                out.push_str("<w:r>");
            }
            out.push_str("<w:t xml:space=\"preserve\">");
            out.push_str(&xml_escape(&text));
            out.push_str("</w:t></w:r></w:p></w:tc>");
        }
        out.push_str("</w:tr>");
    }
    out.push_str("</w:tbl><w:p/>");
}

// ---------------------------------------------------------------------------
// 小工具
// ---------------------------------------------------------------------------

fn decode(raw: &str) -> String {
    unescape(raw)
        .map(|v| v.into_owned())
        .unwrap_or_else(|_| raw.to_string())
}

fn attr(e: &BytesStart, key: &[u8]) -> Option<String> {
    for a in e.attributes().flatten() {
        if a.key.as_ref() == key {
            let raw = String::from_utf8_lossy(&a.value).to_string();
            return Some(decode(&raw));
        }
    }
    None
}

fn flag(e: &BytesStart) -> bool {
    match attr(e, b"w:val") {
        None => true,
        Some(v) => !matches!(v.as_str(), "0" | "false" | "off" | "none"),
    }
}

fn numbered_prefix_len(text: &str) -> Option<usize> {
    let digits: String = text.chars().take_while(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        return None;
    }
    let rest = &text[digits.len()..];
    if rest.starts_with(". ") || rest.starts_with(") ") {
        Some(digits.len() + 2)
    } else {
        None
    }
}

fn strip_prefix(runs: &mut Vec<Run>, chars: usize) {
    let mut left = chars;
    for run in runs.iter_mut() {
        if left == 0 {
            break;
        }
        let count = run.text.chars().count().min(left);
        let byte_end = run
            .text
            .char_indices()
            .nth(count)
            .map(|(i, _)| i)
            .unwrap_or(run.text.len());
        run.text = run.text[byte_end..].to_string();
        left -= count;
    }
    runs.retain(|r| !r.text.is_empty());
}

/// 去掉空 run，并把相邻同样式的 run 合并，减少前端渲染负担。
fn normalize_runs(runs: Vec<Run>) -> Vec<Run> {
    let mut out: Vec<Run> = Vec::new();
    for run in runs {
        if run.text.is_empty() {
            continue;
        }
        if let Some(last) = out.last_mut() {
            if last.bold == run.bold
                && last.italic == run.italic
                && last.underline == run.underline
                && last.size == run.size
                && last.color == run.color
            {
                last.text.push_str(&run.text);
                continue;
            }
        }
        out.push(run);
    }
    out
}

/// 把纯文本包成一个 run（供 API 便捷使用）。
#[allow(dead_code)]
pub fn plain_run(text: &str) -> Run {
    Run {
        text: text.to_string(),
        ..Default::default()
    }
}

#[allow(dead_code)]
fn rewrite_xml(xml: &str) -> Result<String> {
    let mut reader = Reader::from_str(xml);
    let mut writer = Writer::new(Cursor::new(Vec::new()));
    loop {
        match reader.read_event() {
            Ok(Event::Eof) => break,
            Ok(event) => writer.write_event(event)?,
            Err(err) => return Err(anyhow!("{err}")),
        }
    }
    Ok(String::from_utf8_lossy(&writer.into_inner().into_inner()).to_string())
}
