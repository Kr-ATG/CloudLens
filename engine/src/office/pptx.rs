//! PowerPoint（.pptx）读写：解析幻灯片里的文本框，保存时只替换 `a:txBody`，
//! 其余版式、母版、图片原样保留。

use super::{
    parse_content_types, parse_relationships, render_content_types, render_relationships,
    resolve_part, slice_span, xml_escape, ContentTypeOverride, Deck, DocKind, Para, Shape, Slide, ZipPackage,
    DEFAULT_SLIDE_H, DEFAULT_SLIDE_W,
};
use anyhow::{anyhow, bail, Result};
use quick_xml::events::{BytesStart, Event};
use quick_xml::Reader;
use std::collections::BTreeMap;

const PRES_PART: &str = "ppt/presentation.xml";
const PRES_RELS: &str = "ppt/_rels/presentation.xml.rels";
const CONTENT_TYPES: &str = "[Content_Types].xml";

const EMU_INCH: i64 = 914_400;

// ---------------------------------------------------------------------------
// 读取
// ---------------------------------------------------------------------------

pub fn parse(pkg: &ZipPackage) -> Result<Deck> {
    let pres_xml = pkg
        .get_str(PRES_PART)
        .ok_or_else(|| anyhow!("这个 .pptx 里没有 ppt/presentation.xml，文件可能已损坏"))?;
    let rels = pkg
        .get_str(PRES_RELS)
        .map(|xml| parse_relationships(&xml).unwrap_or_default())
        .unwrap_or_default();
    let (rids, width, height) = parse_presentation(&pres_xml)?;

    let mut slides = Vec::new();
    for rid in rids {
        let Some(rel) = rels.iter().find(|r| r.id == rid) else {
            continue;
        };
        let part = resolve_part("ppt", &rel.target);
        if let Some(xml) = pkg.get_str(&part) {
            slides.push(parse_slide(&xml, width, height)?);
        }
    }
    Ok(Deck {
        slides,
        width,
        height,
    })
}

fn parse_presentation(xml: &str) -> Result<(Vec<String>, i64, i64)> {
    let mut reader = Reader::from_str(xml);
    let mut rids = Vec::new();
    let mut width = DEFAULT_SLIDE_W;
    let mut height = DEFAULT_SLIDE_H;
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"p:sldId" => {
                    if let Some(rid) = attr(&e, b"r:id") {
                        rids.push(rid);
                    }
                }
                b"p:sldSz" => {
                    if let Some(cx) = attr(&e, b"cx").and_then(|v| v.parse::<i64>().ok()) {
                        width = cx;
                    }
                    if let Some(cy) = attr(&e, b"cy").and_then(|v| v.parse::<i64>().ok()) {
                        height = cy;
                    }
                }
                _ => {}
            },
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析 presentation.xml 失败：{err}")),
            _ => {}
        }
    }
    Ok((rids, width, height))
}

fn parse_slide(xml: &str, slide_w: i64, slide_h: i64) -> Result<Slide> {
    let mut shapes = Vec::new();
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"p:sp" => {
                let Ok(span) = reader.read_to_end(e.name()) else {
                    break;
                };
                if let Some(shape) = parse_shape(slice_span(&xml, span), slide_w, slide_h)? {
                    shapes.push(shape);
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析幻灯片失败：{err}")),
            _ => {}
        }
    }
    let title = shapes
        .iter()
        .find(|s| s.kind == "title")
        .map(|s| {
            s.paragraphs
                .iter()
                .map(|p| p.text.as_str())
                .collect::<Vec<_>>()
                .join(" ")
                .trim()
                .to_string()
        })
        .filter(|t| !t.is_empty())
        .or_else(|| {
            shapes
                .iter()
                .flat_map(|s| s.paragraphs.iter())
                .map(|p| p.text.trim().to_string())
                .find(|t| !t.is_empty())
        })
        .unwrap_or_default();
    Ok(Slide { title, shapes })
}

fn parse_shape(inner: &str, slide_w: i64, slide_h: i64) -> Result<Option<Shape>> {
    let mut shape = Shape::default();
    let mut has_text_body = false;
    let mut paragraphs: Vec<Para> = Vec::new();
    let mut placeholder = String::new();
    let mut off = (0i64, 0i64);
    let mut ext = (0i64, 0i64);
    let mut has_xfrm = false;

    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                if e.name().as_ref() == b"p:txBody" {
                    let Ok(span) = reader.read_to_end(e.name()) else {
                        break;
                    };
                    has_text_body = true;
                    paragraphs = parse_txbody(slice_span(&inner, span))?;
                }
            }
            Ok(Event::Empty(e)) => {
                match e.name().as_ref() {
                    b"p:cNvPr" => {
                        shape.id = attr(&e, b"id")
                            .and_then(|v| v.parse::<u32>().ok())
                            .unwrap_or(0);
                        shape.name = attr(&e, b"name").unwrap_or_default();
                    }
                    b"p:ph" => {
                        placeholder = attr(&e, b"type").unwrap_or_else(|| "body".into());
                    }
                    b"a:off" => {
                        has_xfrm = true;
                        off = (
                            attr(&e, b"x").and_then(|v| v.parse().ok()).unwrap_or(0),
                            attr(&e, b"y").and_then(|v| v.parse().ok()).unwrap_or(0),
                        );
                    }
                    b"a:ext" => {
                        ext = (
                            attr(&e, b"cx").and_then(|v| v.parse().ok()).unwrap_or(0),
                            attr(&e, b"cy").and_then(|v| v.parse().ok()).unwrap_or(0),
                        );
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }

    shape.kind = match placeholder.as_str() {
        "title" | "ctrTitle" => "title".into(),
        "subTitle" => "subtitle".into(),
        "body" | "" => "body".into(),
        _ => "text".into(),
    };
    if !has_text_body {
        // 图片、线条等没有文本框的形状不参与编辑
        return Ok(None);
    }
    let text_total: usize = paragraphs.iter().map(|p| p.text.len()).sum();
    if text_total == 0 && placeholder.is_empty() {
        return Ok(None);
    }

    if has_xfrm && ext.0 > 0 && ext.1 > 0 {
        shape.left = off.0;
        shape.top = off.1;
        shape.width = ext.0;
        shape.height = ext.1;
    } else {
        // 占位符的坐标来自版式，这里给一个合理的默认位置用于预览。
        let margin = EMU_INCH / 2;
        match shape.kind.as_str() {
            "title" => {
                shape.left = margin;
                shape.top = EMU_INCH / 2;
                shape.width = slide_w - margin * 2;
                shape.height = EMU_INCH;
            }
            "subtitle" => {
                shape.left = margin;
                shape.top = slide_h / 2 - EMU_INCH / 2;
                shape.width = slide_w - margin * 2;
                shape.height = EMU_INCH;
            }
            _ => {
                shape.left = margin;
                shape.top = EMU_INCH * 3 / 2;
                shape.width = slide_w - margin * 2;
                shape.height = (slide_h - EMU_INCH * 2).max(EMU_INCH);
            }
        }
    }
    if paragraphs.is_empty() {
        paragraphs.push(Para::default());
    }
    shape.paragraphs = paragraphs;
    Ok(Some(shape))
}

fn parse_txbody(inner: &str) -> Result<Vec<Para>> {
    let mut out = Vec::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"a:p" => {
                let Ok(span) = reader.read_to_end(e.name()) else {
                    break;
                };
                out.push(parse_paragraph(slice_span(&inner, span)));
            }
            Ok(Event::Empty(e)) if e.name().as_ref() == b"a:p" => out.push(Para::default()),
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析文本框失败：{err}")),
            _ => {}
        }
    }
    // 去掉尾部多余的空段落，但至少保留一个
    while out.len() > 1 && out.last().is_some_and(|p| p.text.trim().is_empty()) {
        out.pop();
    }
    if out.is_empty() {
        out.push(Para::default());
    }
    Ok(out)
}

fn parse_paragraph(inner: &str) -> Para {
    let mut para = Para::default();
    let mut text = String::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => match e.name().as_ref() {
                b"a:pPr" => {
                    if let Some(level) = attr(&e, b"lvl").and_then(|v| v.parse::<u32>().ok()) {
                        para.level = level;
                    }
                }
                b"a:buChar" | b"a:buAutoNum" => para.bullet = true,
                b"a:buNone" => para.bullet = false,
                b"a:t" => {
                    if let Ok(raw) = reader.read_text(e.name()) {
                        text.push_str(&decode(&raw));
                    }
                }
                b"a:br" => text.push('\n'),
                _ => {}
            },
            Ok(Event::Empty(e)) => match e.name().as_ref() {
                b"a:buChar" | b"a:buAutoNum" => para.bullet = true,
                b"a:buNone" => para.bullet = false,
                b"a:br" => text.push('\n'),
                _ => {}
            },
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    para.text = text;
    para
}

// ---------------------------------------------------------------------------
// 保存（只改文本框）
// ---------------------------------------------------------------------------

pub fn apply(pkg: &mut ZipPackage, deck: &Deck) -> Result<()> {
    let pres_xml = pkg
        .get_str(PRES_PART)
        .ok_or_else(|| anyhow!("缺少 ppt/presentation.xml"))?;
    let (rids, _, _) = parse_presentation(&pres_xml)?;
    if rids.len() != deck.slides.len() {
        bail!("幻灯片数量已变化，请先调用幻灯片操作接口再保存");
    }
    let rels = pkg
        .get_str(PRES_RELS)
        .map(|xml| parse_relationships(&xml).unwrap_or_default())
        .unwrap_or_default();
    for (index, rid) in rids.iter().enumerate() {
        let Some(rel) = rels.iter().find(|r| r.id == *rid) else {
            continue;
        };
        let part = resolve_part("ppt", &rel.target);
        let Some(xml) = pkg.get_str(&part) else {
            continue;
        };
        let updated = apply_slide_text(&xml, &deck.slides[index].shapes)?;
        pkg.set(&part, updated.into_bytes());
    }
    Ok(())
}

struct ShapeTextSpan {
    id: u32,
    /// txBody 内部内容在整份 XML 里的字节区间，以及原始内容。
    tx: Option<(usize, usize, String)>,
}

fn collect_shape_spans(xml: &str) -> Result<Vec<ShapeTextSpan>> {
    let mut out = Vec::new();
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"p:sp" => {
                let Ok(span) = reader.read_to_end(e.name()) else {
                    break;
                };
                let inner = slice_span(xml, span.clone());
                let id = shape_id(inner).unwrap_or(0);
                let base = span.start as usize;
                let tx = txbody_span(inner).map(|(s, en)| {
                    (
                        base + s,
                        base + en,
                        inner[s..en].to_string(),
                    )
                });
                out.push(ShapeTextSpan { id, tx });
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析幻灯片失败：{err}")),
            _ => {}
        }
    }
    Ok(out)
}

fn shape_id(inner: &str) -> Option<u32> {
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                if e.name().as_ref() == b"p:cNvPr" {
                    return attr(&e, b"id").and_then(|v| v.parse::<u32>().ok());
                }
            }
            Ok(Event::Eof) => return None,
            Err(_) => return None,
            _ => {}
        }
    }
}

fn txbody_span(inner: &str) -> Option<(usize, usize)> {
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"p:txBody" => {
                let span = reader.read_to_end(e.name()).ok()?;
                return Some((span.start as usize, span.end as usize));
            }
            Ok(Event::Empty(e)) if e.name().as_ref() == b"p:txBody" => {
                let pos = reader.buffer_position() as usize;
                return Some((pos, pos));
            }
            Ok(Event::Eof) => return None,
            Err(_) => return None,
            _ => {}
        }
    }
}

fn apply_slide_text(xml: &str, shapes: &[Shape]) -> Result<String> {
    let spans = collect_shape_spans(xml)?;
    let mut replacements: Vec<(usize, usize, String)> = Vec::new();
    for item in &spans {
        let Some((start, end, original)) = &item.tx else {
            continue;
        };
        let Some(shape) = shapes.iter().find(|s| s.id == item.id) else {
            continue;
        };
        let rebuilt = rebuild_txbody(original, &shape.paragraphs)?;
        if &rebuilt != original {
            replacements.push((*start, *end, rebuilt));
        }
    }
    // 从后往前替换，避免偏移失效
    let mut result = xml.to_string();
    for (start, end, text) in replacements.into_iter().rev() {
        if start <= end && end <= result.len() {
            result.replace_range(start..end, &text);
        }
    }
    Ok(result)
}

fn rebuild_txbody(original: &str, paragraphs: &[Para]) -> Result<String> {
    let prefix_end = find_paragraph_start(original).unwrap_or(original.len());
    let prefix = &original[..prefix_end];
    let templates = collect_paragraph_templates(&original[prefix_end..]);

    let mut out = String::new();
    out.push_str(prefix);
    let mut emitted = 0usize;
    for (index, para) in paragraphs.iter().enumerate() {
        let template = templates.get(index).or_else(|| templates.first());
        for line in split_lines(&para.text) {
            let ppr = match template {
                Some((ppr, _)) if !ppr.is_empty() => with_attr(ppr, "lvl", &para.level.to_string()),
                _ => format!("<a:pPr lvl=\"{}\"/>", para.level),
            };
            let rpr = match template {
                Some((_, rpr)) if !rpr.is_empty() => rpr.clone(),
                _ => "<a:rPr lang=\"zh-CN\" altLang=\"en-US\" dirty=\"0\"/>".to_string(),
            };
            out.push_str("<a:p>");
            out.push_str(&ppr);
            if !line.is_empty() {
                out.push_str("<a:r>");
                out.push_str(&rpr);
                out.push_str("<a:t>");
                out.push_str(&xml_escape(&line));
                out.push_str("</a:t></a:r>");
            }
            out.push_str("</a:p>");
            emitted += 1;
        }
    }
    if emitted == 0 {
        out.push_str("<a:p/>");
    }
    Ok(out)
}

fn split_lines(text: &str) -> Vec<String> {
    let mut lines: Vec<String> = text.split('\n').map(|s| s.to_string()).collect();
    if lines.is_empty() {
        lines.push(String::new());
    }
    lines
}

fn find_paragraph_start(xml: &str) -> Option<usize> {
    let bytes = xml.as_bytes();
    let mut i = 0;
    while i + 3 < bytes.len() {
        if &bytes[i..i + 4] == b"<a:p" {
            match bytes.get(i + 4) {
                Some(b'>') | Some(b' ') | Some(b'\t') | Some(b'\r') | Some(b'\n') => {
                    return Some(i);
                }
                _ => {}
            }
        }
        i += 1;
    }
    None
}

fn collect_paragraph_templates(xml: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"a:p" => {
                let Ok(span) = reader.read_to_end(e.name()) else {
                    break;
                };
                let inner = slice_span(&xml, span);
                let ppr = element_raw(inner, "a:pPr").unwrap_or_default();
                let rpr = element_raw(inner, "a:rPr")
                    .or_else(|| element_raw(inner, "a:endParaRPr"))
                    .unwrap_or_default();
                out.push((ppr, rpr));
            }
            Ok(Event::Empty(e)) if e.name().as_ref() == b"a:p" => out.push((String::new(), String::new())),
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    out
}

fn element_raw(xml: &str, name: &str) -> Option<String> {
    let open = format!("<{name}");
    let start = xml.find(&open)?;
    let rest = &xml[start..];
    if let Some(self_close) = rest.find("/>") {
        let gt = rest.find('>')?;
        if self_close < gt {
            return Some(rest[..gt + 1].to_string());
        }
    }
    let close = format!("</{name}>");
    let end = rest.find(&close)? + close.len();
    Some(rest[..end].to_string())
}

/// 在标签里设置属性值：已有则替换，没有则插入。
fn with_attr(tag: &str, name: &str, value: &str) -> String {
    let needle = format!("{name}=\"");
    if let Some(pos) = tag.find(&needle) {
        let value_start = pos + needle.len();
        if let Some(end) = tag[value_start..].find('"') {
            let mut out = String::with_capacity(tag.len() + value.len());
            out.push_str(&tag[..value_start]);
            out.push_str(value);
            out.push_str(&tag[value_start + end..]);
            return out;
        }
    }
    let insert_at = tag.find('>').unwrap_or(tag.len());
    let mut out = String::with_capacity(tag.len() + name.len() + value.len() + 4);
    out.push_str(&tag[..insert_at]);
    out.push(' ');
    out.push_str(name);
    out.push_str("=\"");
    out.push_str(value);
    out.push('"');
    out.push_str(&tag[insert_at..]);
    out
}

// ---------------------------------------------------------------------------
// 幻灯片操作
// ---------------------------------------------------------------------------

pub fn add_slide(pkg: &mut ZipPackage, deck: &mut Deck, after: usize) -> Result<()> {
    let pres_xml = pkg
        .get_str(PRES_PART)
        .ok_or_else(|| anyhow!("缺少 ppt/presentation.xml"))?;
    let mut rels = pkg
        .get_str(PRES_RELS)
        .map(|xml| parse_relationships(&xml).unwrap_or_default())
        .unwrap_or_default();
    let (rids, _, _) = parse_presentation(&pres_xml)?;

    let source_index = after.min(deck.slides.len().saturating_sub(1));
    let source_rid = rids.get(source_index).cloned();
    let source_part = source_rid.as_ref().and_then(|rid| {
        rels.iter()
            .find(|r| r.id == *rid)
            .map(|r| resolve_part("ppt", &r.target))
    });

    let (source_xml, source_rels) = match &source_part {
        Some(part) => (pkg.get_str(part), pkg.get_str(&slide_rels_part(part))),
        None => (None, None),
    };
    let source_xml = source_xml.ok_or_else(|| anyhow!("找不到可复制的幻灯片"))?;

    let next = next_slide_number(pkg);
    let new_part = format!("ppt/slides/slide{next}.xml");
    pkg.set(&new_part, source_xml.into_bytes());
    if let Some(rels_xml) = source_rels {
        pkg.set(&slide_rels_part(&new_part), rels_xml.into_bytes());
    }

    let new_rid = format!("rId{}", next_rid_number(&rels));
    rels.push(super::Relationship {
        id: new_rid.clone(),
        ty: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide".into(),
        target: format!("slides/slide{next}.xml"),
    });
    pkg.set(PRES_RELS, render_relationships(&rels).into_bytes());

    let new_id = next_slide_id(&pres_xml);
    let updated = insert_slide_id(&pres_xml, &new_rid, new_id, source_index)?;
    pkg.set(PRES_PART, updated.into_bytes());

    // 内容类型
    if let Some(ct_xml) = pkg.get_str(CONTENT_TYPES) {
        let mut ct = parse_content_types(&ct_xml)?;
        ct.overrides.push(ContentTypeOverride {
            part: format!("/{new_part}"),
            content_type:
                "application/vnd.openxmlformats-officedocument.presentationml.slide+xml".into(),
        });
        pkg.set(CONTENT_TYPES, render_content_types(&ct).into_bytes());
    }

    let copy = deck
        .slides
        .get(source_index)
        .cloned()
        .unwrap_or_else(|| Slide {
            title: "新幻灯片".into(),
            shapes: Vec::new(),
        });
    let insert_at = (source_index + 1).min(deck.slides.len());
    deck.slides.insert(insert_at, copy);
    Ok(())
}

pub fn delete_slide(pkg: &mut ZipPackage, deck: &mut Deck, index: usize) -> Result<()> {
    if deck.slides.len() <= 1 {
        bail!("至少保留一张幻灯片");
    }
    if index >= deck.slides.len() {
        bail!("幻灯片索引超出范围");
    }
    let pres_xml = pkg
        .get_str(PRES_PART)
        .ok_or_else(|| anyhow!("缺少 ppt/presentation.xml"))?;
    let mut rels = pkg
        .get_str(PRES_RELS)
        .map(|xml| parse_relationships(&xml).unwrap_or_default())
        .unwrap_or_default();
    let (rids, _, _) = parse_presentation(&pres_xml)?;
    let rid = rids
        .get(index)
        .cloned()
        .ok_or_else(|| anyhow!("找不到要删除的幻灯片"))?;
    let part = rels
        .iter()
        .find(|r| r.id == rid)
        .map(|r| resolve_part("ppt", &r.target));

    let updated = remove_slide_id(&pres_xml, &rid)?;
    pkg.set(PRES_PART, updated.into_bytes());
    rels.retain(|r| r.id != rid);
    pkg.set(PRES_RELS, render_relationships(&rels).into_bytes());

    if let Some(part) = part {
        pkg.remove(&part);
        pkg.remove(&slide_rels_part(&part));
        if let Some(ct_xml) = pkg.get_str(CONTENT_TYPES) {
            if let Ok(mut ct) = parse_content_types(&ct_xml) {
                ct.overrides.retain(|o| o.part != format!("/{part}"));
                pkg.set(CONTENT_TYPES, render_content_types(&ct).into_bytes());
            }
        }
    }
    deck.slides.remove(index);
    Ok(())
}

pub fn move_slide(pkg: &mut ZipPackage, deck: &mut Deck, from: usize, to: usize) -> Result<()> {
    if from >= deck.slides.len() || to >= deck.slides.len() {
        bail!("幻灯片索引超出范围");
    }
    if from == to {
        return Ok(());
    }
    let pres_xml = pkg
        .get_str(PRES_PART)
        .ok_or_else(|| anyhow!("缺少 ppt/presentation.xml"))?;
    let (rids, _, _) = parse_presentation(&pres_xml)?;
    let mut order = rids.clone();
    let item = order.remove(from);
    order.insert(to, item);
    let updated = set_slide_order(&pres_xml, &order)?;
    pkg.set(PRES_PART, updated.into_bytes());

    let slide = deck.slides.remove(from);
    deck.slides.insert(to, slide);
    Ok(())
}

/// 保存前用文本框内容刷新每页的标题摘要（前端缩略图用）。
pub fn refresh_titles(deck: &mut Deck) {
    for slide in &mut deck.slides {
        slide.title = slide
            .shapes
            .iter()
            .find(|s| s.kind == "title")
            .map(|s| {
                s.paragraphs
                    .iter()
                    .map(|p| p.text.as_str())
                    .collect::<Vec<_>>()
                    .join(" ")
                    .trim()
                    .to_string()
            })
            .filter(|t| !t.is_empty())
            .or_else(|| {
                slide
                    .shapes
                    .iter()
                    .flat_map(|s| s.paragraphs.iter())
                    .map(|p| p.text.trim().to_string())
                    .find(|t| !t.is_empty())
            })
            .unwrap_or_default();
    }
}

pub fn blank_deck(title: &str) -> Deck {    let mut deck = ZipPackage::read_bytes(DocKind::Pptx.template())
        .ok()
        .and_then(|pkg| parse(&pkg).ok())
        .unwrap_or_default();
    if deck.slides.is_empty() {
        deck.slides.push(Slide::default());
    }
    if let Some(slide) = deck.slides.first_mut() {
        if let Some(shape) = slide.shapes.iter_mut().find(|s| s.kind == "title") {
            if let Some(para) = shape.paragraphs.first_mut() {
                para.text = title.to_string();
            }
        }
        slide.title = title.to_string();
    }
    deck
}

// ---------------------------------------------------------------------------
// presentation.xml 结构操作
// ---------------------------------------------------------------------------

fn slide_id_list_inner(xml: &str) -> Result<Option<String>> {
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"p:sldIdLst" => {
                let span = reader.read_to_end(e.name())?;
                return Ok(Some(slice_span(xml, span).to_string()));
            }
            Ok(Event::Empty(e)) if e.name().as_ref() == b"p:sldIdLst" => return Ok(Some(String::new())),
            Ok(Event::Eof) => return Ok(None),
            Err(err) => return Err(anyhow!("解析幻灯片列表失败：{err}")),
            _ => {}
        }
    }
}

fn replace_slide_id_list(xml: &str, inner: &str) -> Result<String> {
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) if e.name().as_ref() == b"p:sldIdLst" => {
                let span = reader.read_to_end(e.name())?;
                let start = span.start as usize;
                let end = span.end as usize;
                let mut out = String::with_capacity(xml.len() + inner.len());
                out.push_str(&xml[..start]);
                out.push_str(inner);
                out.push_str(&xml[end..]);
                return Ok(out);
            }
            Ok(Event::Empty(e)) if e.name().as_ref() == b"p:sldIdLst" => {
                let pos = reader.buffer_position() as usize;
                // <p:sldIdLst/> 自闭合：替换成带内容的标签
                let tag_start = xml[..pos].rfind("<p:sldIdLst").unwrap_or(pos);
                let mut out = String::with_capacity(xml.len() + inner.len());
                out.push_str(&xml[..tag_start]);
                out.push_str("<p:sldIdLst>");
                out.push_str(inner);
                out.push_str("</p:sldIdLst>");
                out.push_str(&xml[pos..]);
                return Ok(out);
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析幻灯片列表失败：{err}")),
            _ => {}
        }
    }
    // 没有 sldIdLst，插到 sldMasterIdLst 之后
    let anchor = xml.find("</p:sldMasterIdLst>");
    if let Some(pos) = anchor {
        let insert = pos + "</p:sldMasterIdLst>".len();
        let mut out = String::with_capacity(xml.len() + inner.len());
        out.push_str(&xml[..insert]);
        out.push_str("<p:sldIdLst>");
        out.push_str(inner);
        out.push_str("</p:sldIdLst>");
        out.push_str(&xml[insert..]);
        return Ok(out);
    }
    bail!("presentation.xml 里找不到幻灯片列表")
}

fn slide_id_entries(inner: &str) -> Result<Vec<(String, String)>> {
    // 返回 (原始 XML, r:id)
    let mut out = Vec::new();
    let mut reader = Reader::from_str(inner);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) if e.name().as_ref() == b"p:sldId" => {
                let rid = attr(&e, b"r:id").unwrap_or_default();
                let raw = if e.name().as_ref() == b"p:sldId" {
                    // 只处理自闭合写法；成对写法也按属性重建
                    format!("<p:sldId id=\"{}\" r:id=\"{}\"/>", attr(&e, b"id").unwrap_or_default(), rid)
                } else {
                    String::new()
                };
                out.push((raw, rid));
            }
            Ok(Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析幻灯片 ID 失败：{err}")),
            _ => {}
        }
    }
    Ok(out)
}

fn set_slide_order(xml: &str, order: &[String]) -> Result<String> {
    let inner = slide_id_list_inner(xml)?.unwrap_or_default();
    let entries = slide_id_entries(&inner)?;
    let mut map: BTreeMap<String, String> = BTreeMap::new();
    for (raw, rid) in entries {
        map.insert(rid, raw);
    }
    let mut rebuilt = String::new();
    for rid in order {
        if let Some(raw) = map.get(rid) {
            rebuilt.push_str(raw);
        }
    }
    replace_slide_id_list(xml, &rebuilt)
}

fn insert_slide_id(xml: &str, rid: &str, id: u32, after: usize) -> Result<String> {
    let inner = slide_id_list_inner(xml)?.unwrap_or_default();
    let entries = slide_id_entries(&inner)?;
    let mut rebuilt = String::new();
    let new_entry = format!("<p:sldId id=\"{id}\" r:id=\"{rid}\"/>");
    let mut inserted = false;
    for (index, (raw, _)) in entries.iter().enumerate() {
        rebuilt.push_str(raw);
        if index == after {
            rebuilt.push_str(&new_entry);
            inserted = true;
        }
    }
    if !inserted {
        rebuilt.push_str(&new_entry);
    }
    replace_slide_id_list(xml, &rebuilt)
}

fn remove_slide_id(xml: &str, rid: &str) -> Result<String> {
    let inner = slide_id_list_inner(xml)?.unwrap_or_default();
    let entries = slide_id_entries(&inner)?;
    let mut rebuilt = String::new();
    for (raw, item_rid) in entries {
        if item_rid != rid {
            rebuilt.push_str(&raw);
        }
    }
    replace_slide_id_list(xml, &rebuilt)
}

fn next_slide_id(xml: &str) -> u32 {
    let mut max = 255u32;
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                if e.name().as_ref() == b"p:sldId" {
                    if let Some(id) = attr(&e, b"id").and_then(|v| v.parse::<u32>().ok()) {
                        max = max.max(id);
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    max + 1
}

fn next_slide_number(pkg: &ZipPackage) -> usize {
    let mut max = 0usize;
    for name in pkg.names() {
        if let Some(rest) = name.strip_prefix("ppt/slides/slide") {
            if let Some(num) = rest
                .strip_suffix(".xml")
                .and_then(|v| v.parse::<usize>().ok())
            {
                max = max.max(num);
            }
        }
    }
    max + 1
}

fn next_rid_number(rels: &[super::Relationship]) -> usize {
    let mut max = 0usize;
    for rel in rels {
        if let Some(num) = rel.id.strip_prefix("rId").and_then(|v| v.parse::<usize>().ok()) {
            max = max.max(num);
        }
    }
    max + 1
}

fn slide_rels_part(part: &str) -> String {
    match part.rsplit_once('/') {
        Some((dir, file)) => format!("{dir}/_rels/{file}.rels"),
        None => format!("_rels/{part}.rels"),
    }
}

// ---------------------------------------------------------------------------
// 小工具
// ---------------------------------------------------------------------------

fn decode(raw: &str) -> String {
    quick_xml::escape::unescape(raw)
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
