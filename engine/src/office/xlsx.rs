//! Excel（.xlsx）读写：解析工作表与共享字符串，保存时重写 workbook / worksheet 部件。

use super::{
    parse_content_types, parse_relationships, render_content_types, render_relationships,
    resolve_part, slice_span, xml_escape, Cell, ContentTypeOverride, Relationship, Sheet, Workbook, ZipPackage,
};
use anyhow::{anyhow, Result};
use quick_xml::escape::unescape;
use quick_xml::events::{BytesStart, Event};
use quick_xml::Reader;
use std::collections::BTreeMap;

const WORKBOOK_PART: &str = "xl/workbook.xml";
const WORKBOOK_RELS: &str = "xl/_rels/workbook.xml.rels";
const CONTENT_TYPES: &str = "[Content_Types].xml";
const MAX_ROWS: usize = 3000;
const MAX_COLS: usize = 128;

// ---------------------------------------------------------------------------
// 读取
// ---------------------------------------------------------------------------

pub fn parse(pkg: &ZipPackage) -> Result<Workbook> {
    let workbook_xml = pkg
        .get_str(WORKBOOK_PART)
        .ok_or_else(|| anyhow!("这个 .xlsx 里没有 xl/workbook.xml，文件可能已损坏"))?;
    let rels = pkg
        .get_str(WORKBOOK_RELS)
        .map(|xml| parse_relationships(&xml).unwrap_or_default())
        .unwrap_or_default();
    let shared = parse_shared_strings(pkg);
    let mut workbook = Workbook::default();

    let mut reader = Reader::from_str(&workbook_xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"sheets" => {
                // 继续向下读 <sheet .../>
            }
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) if e.name().as_ref() == b"sheet" => {
                let name = attr(&e, b"name").unwrap_or_else(|| "Sheet".into());
                let rid = attr(&e, b"r:id").unwrap_or_default();
                let target = rels
                    .iter()
                    .find(|r| r.id == rid)
                    .map(|r| resolve_part("xl", &r.target));
                if let Some(part) = target {
                    if let Some(xml) = pkg.get_str(&part) {
                        workbook.sheets.push(parse_sheet(&name, &xml, &shared)?);
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析 Excel 工作簿失败：{err}")),
            _ => {}
        }
    }

    if workbook.sheets.is_empty() {
        workbook.sheets.push(blank_sheet("Sheet1"));
    }
    Ok(workbook)
}

fn parse_shared_strings(pkg: &ZipPackage) -> Vec<String> {
    let Some(xml) = pkg.get_str("xl/sharedStrings.xml") else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut reader = Reader::from_str(&xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"si" => {
                let Ok(span) = reader.read_to_end(e.name()) else {
                    break;
                };
                out.push(collect_text(slice_span(&xml, span)));
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    out
}

fn collect_text(xml: &str) -> String {
    let mut out = String::new();
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"t" => {
                if let Ok(raw) = reader.read_text(e.name()) {
                    out.push_str(&decode(&raw));
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    out
}

fn parse_sheet(name: &str, xml: &str, shared: &[String]) -> Result<Sheet> {
    let mut cells: BTreeMap<usize, BTreeMap<usize, Cell>> = BTreeMap::new();
    let mut widths: BTreeMap<usize, f64> = BTreeMap::new();
    let mut merges: Vec<String> = Vec::new();
    let mut max_row = 0usize;
    let mut max_col = 0usize;
    let mut row_cursor = 0usize;

    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name_bytes = e.name().as_ref().to_vec();
                match name_bytes.as_slice() {
                    b"cols" => {
                        let Ok(span) = reader.read_to_end(e.name()) else {
                            break;
                        };
                        parse_cols(slice_span(&xml, span), &mut widths);
                    }
                    b"mergeCells" => {
                        let Ok(span) = reader.read_to_end(e.name()) else {
                            break;
                        };
                        parse_merges(slice_span(&xml, span), &mut merges);
                    }
                    b"row" => {
                        let index = attr(&e, b"r")
                            .and_then(|v| v.parse::<usize>().ok())
                            .unwrap_or(row_cursor + 1);
                        row_cursor = index;
                        let Ok(span) = reader.read_to_end(e.name()) else {
                            break;
                        };
                        let mut row_cells: BTreeMap<usize, Cell> = BTreeMap::new();
                        parse_row_cells(slice_span(&xml, span), shared, &mut row_cells);
                        if !row_cells.is_empty() {
                            let row_idx = index.saturating_sub(1);
                            max_row = max_row.max(row_idx + 1);
                            for col in row_cells.keys() {
                                max_col = max_col.max(col + 1);
                            }
                            cells.insert(row_idx, row_cells);
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析工作表「{name}」失败：{err}")),
            _ => {}
        }
    }

    // 限制尺寸，避免超大表格把前端拖垮；同时去掉尾部空白行列。
    max_row = max_row.min(MAX_ROWS);
    max_col = max_col.min(MAX_COLS);

    let mut rows: Vec<Vec<Cell>> = Vec::with_capacity(max_row);
    for r in 0..max_row {
        let mut row = vec![Cell::default(); max_col];
        if let Some(source) = cells.get(&r) {
            for (c, cell) in source {
                if *c < max_col {
                    row[*c] = cell.clone();
                }
            }
        }
        rows.push(row);
    }
    // 去掉末尾整行空白
    while rows.len() > 1 && rows.last().is_some_and(|r| r.iter().all(Cell::is_empty)) {
        rows.pop();
    }
    if rows.is_empty() {
        rows.push(Vec::new());
    }

    let cols = (0..max_col).map(|i| *widths.get(&i).unwrap_or(&0.0)).collect();
    Ok(Sheet {
        name: name.to_string(),
        rows,
        cols,
        merges,
    })
}

fn parse_cols(xml: &str, widths: &mut BTreeMap<usize, f64>) {
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) if e.name().as_ref() == b"col" => {
                let min = attr(&e, b"min").and_then(|v| v.parse::<usize>().ok());
                let max = attr(&e, b"max").and_then(|v| v.parse::<usize>().ok());
                let width = attr(&e, b"width").and_then(|v| v.parse::<f64>().ok());
                if let (Some(min), Some(max), Some(width)) = (min, max, width) {
                    for idx in min..=max.min(min + MAX_COLS) {
                        widths.insert(idx - 1, width);
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
}

fn parse_merges(xml: &str, merges: &mut Vec<String>) {
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) if e.name().as_ref() == b"mergeCell" => {
                if let Some(reference) = attr(&e, b"ref") {
                    merges.push(reference);
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
}

fn parse_row_cells(xml: &str, shared: &[String], out: &mut BTreeMap<usize, Cell>) {
    let mut reader = Reader::from_str(xml);
    let mut cursor = 0usize;
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) if e.name().as_ref() == b"c" => {
                let reference = attr(&e, b"r").unwrap_or_default();
                let col = col_index(&reference).unwrap_or(cursor);
                cursor = col + 1;
                let style = attr(&e, b"s").and_then(|v| v.parse::<u32>().ok()).unwrap_or(0);
                let kind = attr(&e, b"t").unwrap_or_default();
                let mut formula = String::new();
                let mut value = String::new();
                let mut inline = String::new();
                if e.name().as_ref() == b"c" {
                    let Ok(span) = reader.read_to_end(e.name()) else {
                        break;
                    };
                    let inner = slice_span(&xml, span);
                    (formula, value, inline) = parse_cell_inner(inner);
                }
                let text = match kind.as_str() {
                    "s" => value
                        .trim()
                        .parse::<usize>()
                        .ok()
                        .and_then(|idx| shared.get(idx).cloned())
                        .unwrap_or_default(),
                    "inlineStr" => inline,
                    "b" => {
                        if value.trim() == "1" {
                            "TRUE".into()
                        } else {
                            "FALSE".into()
                        }
                    }
                    "str" | "e" => value,
                    _ => value,
                };
                let cell = Cell {
                    text,
                    formula,
                    kind: if kind.is_empty() { "n".into() } else { kind },
                    style,
                };
                if !cell.is_empty() || cell.style != 0 {
                    out.insert(col, cell);
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
}

fn parse_cell_inner(inner: &str) -> (String, String, String) {
    let mut formula = String::new();
    let mut value = String::new();
    let mut inline = String::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => match e.name().as_ref() {
                b"f" => {
                    if let Ok(raw) = reader.read_text(e.name()) {
                        formula = decode(&raw);
                    }
                }
                b"v" => {
                    if let Ok(raw) = reader.read_text(e.name()) {
                        value = decode(&raw);
                    }
                }
                b"is" => {
                    let Ok(span) = reader.read_to_end(e.name()) else {
                        break;
                    };
                    inline = collect_text(slice_span(&inner, span));
                }
                _ => {}
            },
            Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"f" => formula = String::new(),
                _ => {}
            },
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    (formula, value, inline)
}

// ---------------------------------------------------------------------------
// 保存
// ---------------------------------------------------------------------------

pub fn apply(pkg: &mut ZipPackage, workbook: &Workbook) -> Result<()> {
    let mut sheets: Vec<Sheet> = workbook.sheets.clone();
    if sheets.is_empty() {
        sheets.push(blank_sheet("Sheet1"));
    }
    dedupe_sheet_names(&mut sheets);

    // 1. 工作表部件
    let mut rels: Vec<Relationship> = Vec::new();
    for (index, sheet) in sheets.iter().enumerate() {
        let part = format!("xl/worksheets/sheet{}.xml", index + 1);
        pkg.set(&part, render_sheet(sheet).into_bytes());
        rels.push(Relationship {
            id: format!("rId{}", index + 1),
            ty: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"
                .into(),
            target: format!("worksheets/sheet{}.xml", index + 1),
        });
    }

    // 2. 保留原有的非工作表关系（样式 / 主题 / 共享字符串等）
    if let Some(xml) = pkg.get_str(WORKBOOK_RELS) {
        if let Ok(existing) = parse_relationships(&xml) {
            for rel in existing {
                if rel.ty.ends_with("/worksheet") {
                    continue;
                }
                if rels.iter().any(|r| r.target == rel.target) {
                    continue;
                }
                let id = format!("rId{}", rels.len() + 1);
                rels.push(Relationship { id, ..rel });
            }
        }
    }
    if !rels.iter().any(|r| r.ty.ends_with("/styles")) {
        rels.push(Relationship {
            id: format!("rId{}", rels.len() + 1),
            ty: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles".into(),
            target: "styles.xml".into(),
        });
    }
    pkg.set(WORKBOOK_RELS, render_relationships(&rels).into_bytes());

    // 3. workbook.xml
    pkg.set(WORKBOOK_PART, render_workbook(&sheets).into_bytes());

    // 4. 删除多余的工作表部件
    let mut stale = Vec::new();
    for name in pkg.names() {
        if let Some(rest) = name.strip_prefix("xl/worksheets/sheet") {
            if let Some(num) = rest.strip_suffix(".xml").and_then(|n| n.parse::<usize>().ok()) {
                if num > sheets.len() {
                    stale.push(name.clone());
                }
            }
        }
    }
    for name in stale {
        pkg.remove(&name);
    }

    // 5. 内容类型：重建 worksheet 的 Override
    let ct_xml = pkg
        .get_str(CONTENT_TYPES)
        .ok_or_else(|| anyhow!("缺少 [Content_Types].xml"))?;
    let mut ct = parse_content_types(&ct_xml)?;
    ct.overrides
        .retain(|o| !o.part.starts_with("/xl/worksheets/sheet"));
    for index in 0..sheets.len() {
        ct.overrides.push(ContentTypeOverride {
            part: format!("/xl/worksheets/sheet{}.xml", index + 1),
            content_type:
                "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml".into(),
        });
    }
    pkg.set(CONTENT_TYPES, render_content_types(&ct).into_bytes());

    Ok(())
}

fn render_workbook(sheets: &[Sheet]) -> String {
    let mut out = String::new();
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n");
    out.push_str(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" \
         xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">\
         <bookViews><workbookView activeTab=\"0\"/></bookViews><sheets>",
    );
    for (index, sheet) in sheets.iter().enumerate() {
        out.push_str(&format!(
            "<sheet name=\"{}\" sheetId=\"{}\" r:id=\"rId{}\"/>",
            xml_escape(&sheet.name),
            index + 1,
            index + 1
        ));
    }
    out.push_str("</sheets><calcPr calcId=\"191029\"/></workbook>");
    out
}

fn render_sheet(sheet: &Sheet) -> String {
    let rows = sheet.rows.len().max(1);
    let cols = sheet.rows.iter().map(|r| r.len()).max().unwrap_or(1).max(1);
    let dimension = format!(
        "A1:{}{}",
        col_name(cols.saturating_sub(1)),
        rows.max(1)
    );
    let mut out = String::new();
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n");
    out.push_str(
        "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" \
         xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">",
    );
    out.push_str(&format!("<dimension ref=\"{dimension}\"/>"));
    out.push_str("<sheetViews><sheetView workbookViewId=\"0\"/></sheetViews>");
    out.push_str("<sheetFormatPr defaultRowHeight=\"15\"/>");
    if sheet.cols.iter().any(|w| *w > 0.0) {
        out.push_str("<cols>");
        for (index, width) in sheet.cols.iter().enumerate() {
            if *width > 0.0 {
                out.push_str(&format!(
                    "<col min=\"{}\" max=\"{}\" width=\"{:.2}\" customWidth=\"1\"/>",
                    index + 1,
                    index + 1,
                    width
                ));
            }
        }
        out.push_str("</cols>");
    }
    out.push_str("<sheetData>");
    for (r, row) in sheet.rows.iter().enumerate() {
        if row.iter().all(Cell::is_empty) {
            continue;
        }
        out.push_str(&format!("<row r=\"{}\">", r + 1));
        for (c, cell) in row.iter().enumerate() {
            if cell.is_empty() && cell.style == 0 {
                continue;
            }
            render_cell(&mut out, r + 1, c, cell);
        }
        out.push_str("</row>");
    }
    out.push_str("</sheetData>");
    if !sheet.merges.is_empty() {
        out.push_str(&format!("<mergeCells count=\"{}\">", sheet.merges.len()));
        for reference in &sheet.merges {
            out.push_str(&format!("<mergeCell ref=\"{}\"/>", xml_escape(reference)));
        }
        out.push_str("</mergeCells>");
    }
    out.push_str("<pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/>");
    out.push_str("</worksheet>");
    out
}

fn render_cell(out: &mut String, row: usize, col: usize, cell: &Cell) {
    let reference = format!("{}{}", col_name(col), row);
    let style = if cell.style > 0 {
        format!(" s=\"{}\"", cell.style)
    } else {
        String::new()
    };
    if !cell.formula.is_empty() {
        let formula = xml_escape(cell.formula.trim_start_matches('='));
        if is_number(&cell.text) || cell.text.eq_ignore_ascii_case("true") || cell.text.eq_ignore_ascii_case("false") {
            out.push_str(&format!(
                "<c r=\"{reference}\"{style}><f>{formula}</f><v>{}</v></c>",
                xml_escape(&cell.text)
            ));
        } else if cell.text.is_empty() {
            out.push_str(&format!("<c r=\"{reference}\"{style}><f>{formula}</f></c>"));
        } else {
            out.push_str(&format!(
                "<c r=\"{reference}\"{style} t=\"str\"><f>{formula}</f><v>{}</v></c>",
                xml_escape(&cell.text)
            ));
        }
        return;
    }
    if cell.text.is_empty() {
        out.push_str(&format!("<c r=\"{reference}\"{style}/>"));
        return;
    }
    if is_number(&cell.text) {
        out.push_str(&format!(
            "<c r=\"{reference}\"{style}><v>{}</v></c>",
            xml_escape(&cell.text)
        ));
    } else if cell.text.eq_ignore_ascii_case("true") || cell.text.eq_ignore_ascii_case("false") {
        let value = if cell.text.eq_ignore_ascii_case("true") { "1" } else { "0" };
        out.push_str(&format!(
            "<c r=\"{reference}\"{style} t=\"b\"><v>{value}</v></c>"
        ));
    } else {
        out.push_str(&format!(
            "<c r=\"{reference}\"{style} t=\"inlineStr\"><is><t xml:space=\"preserve\">{}</t></is></c>",
            xml_escape(&cell.text)
        ));
    }
}

fn dedupe_sheet_names(sheets: &mut [Sheet]) {
    let mut seen: Vec<String> = Vec::new();
    for sheet in sheets.iter_mut() {
        let mut name = sheet.name.trim().to_string();
        if name.is_empty() {
            name = "Sheet".into();
        }
        name = name
            .chars()
            .map(|c| match c {
                '\\' | '/' | '*' | '?' | ':' | '[' | ']' => '_',
                _ => c,
            })
            .collect();
        if name.chars().count() > 31 {
            name = name.chars().take(31).collect();
        }
        let mut candidate = name.clone();
        let mut i = 2;
        while seen.iter().any(|s| s.eq_ignore_ascii_case(&candidate)) {
            candidate = format!("{name}{i}");
            i += 1;
        }
        seen.push(candidate.clone());
        sheet.name = candidate;
    }
}

pub fn blank_workbook() -> Workbook {
    Workbook {
        sheets: vec![blank_sheet("Sheet1")],
        active: 0,
    }
}

fn blank_sheet(name: &str) -> Sheet {
    Sheet {
        name: name.to_string(),
        rows: vec![vec![Cell::default(); 12]; 40],
        cols: vec![0.0; 12],
        merges: Vec::new(),
    }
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

fn is_number(text: &str) -> bool {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return false;
    }
    // 保留 "007" 这类前导零文本
    let unsigned = trimmed.trim_start_matches(['-', '+']);
    if unsigned.len() > 1 && unsigned.starts_with('0') && !unsigned.starts_with("0.") {
        return false;
    }
    trimmed.parse::<f64>().is_ok()
}

pub fn col_index(reference: &str) -> Option<usize> {
    let mut value = 0usize;
    let mut found = false;
    for ch in reference.chars() {
        if ch.is_ascii_alphabetic() {
            value = value * 26 + (ch.to_ascii_uppercase() as usize - 'A' as usize + 1);
            found = true;
        } else {
            break;
        }
    }
    if found { Some(value - 1) } else { None }
}

pub fn col_name(mut index: usize) -> String {
    let mut out = String::new();
    loop {
        out.insert(0, (b'A' + (index % 26) as u8) as char);
        if index < 26 {
            break;
        }
        index = index / 26 - 1;
    }
    out
}
