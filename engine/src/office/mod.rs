//! Office 文档（.docx / .xlsx / .pptx）的解析、编辑与保存。
//!
//! 设计目标：
//! * 读取时尽量保留原文件的版式（样式表、主题、母版、图片等原样保留在 zip 包里）；
//! * 保存时只重写真正被编辑的那一部分（Word 的 document.xml、Excel 的工作表 XML、
//!   PowerPoint 的文本框 XML），其余部件原样复制；
//! * 新建文档使用内置模板，保证生成的文件能被 Office / WPS 正常打开。

pub mod docx;
pub mod pptx;
pub mod xlsx;

use anyhow::{anyhow, bail, Context, Result};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// 新建 Word 文档使用的空白模板（由 python-docx 生成，含完整样式表）。
const BLANK_DOCX: &[u8] = include_bytes!("../../assets/templates/blank.docx");
/// 新建 Excel 工作簿使用的空白模板（由 openpyxl 生成）。
const BLANK_XLSX: &[u8] = include_bytes!("../../assets/templates/blank.xlsx");
/// 新建 PPT 演示文稿使用的空白模板（由 python-pptx 生成，含母版 / 版式 / 主题）。
const BLANK_PPTX: &[u8] = include_bytes!("../../assets/templates/blank.pptx");

/// 允许直接编辑的文档类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum DocKind {
    Docx,
    Xlsx,
    Pptx,
}

impl DocKind {
    pub fn from_name(name: &str) -> Option<Self> {
        let ext = Path::new(name)
            .extension()?
            .to_string_lossy()
            .to_ascii_lowercase();
        match ext.as_str() {
            "docx" | "docm" => Some(Self::Docx),
            "xlsx" | "xlsm" => Some(Self::Xlsx),
            "pptx" | "pptm" => Some(Self::Pptx),
            _ => None,
        }
    }

    pub fn extension(self) -> &'static str {
        match self {
            Self::Docx => "docx",
            Self::Xlsx => "xlsx",
            Self::Pptx => "pptx",
        }
    }

    #[allow(dead_code)]
    pub fn mime(self) -> &'static str {
        match self {
            Self::Docx => {
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            }
            Self::Xlsx => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            Self::Pptx => {
                "application/vnd.openxmlformats-officedocument.presentationml.presentation"
            }
        }
    }

    #[allow(dead_code)]
    pub fn label(self) -> &'static str {
        match self {
            Self::Docx => "Word 文档",
            Self::Xlsx => "Excel 表格",
            Self::Pptx => "PPT 演示文稿",
        }
    }

    pub fn template(self) -> &'static [u8] {
        match self {
            Self::Docx => BLANK_DOCX,
            Self::Xlsx => BLANK_XLSX,
            Self::Pptx => BLANK_PPTX,
        }
    }
}

// ---------------------------------------------------------------------------
// Word 模型
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct DocModel {
    #[serde(default)]
    pub blocks: Vec<Block>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Block {
    Paragraph(Paragraph),
    Table(TableBlock),
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Paragraph {
    /// 段落样式：`""`（正文）/ `Title` / `Heading1`..`Heading4` / `Quote` /
    /// `ListBullet` / `ListNumber`。
    #[serde(default)]
    pub style: String,
    /// 对齐：`""`（默认）/ `left` / `center` / `right` / `justify`。
    #[serde(default)]
    pub align: String,
    #[serde(default)]
    pub runs: Vec<Run>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Run {
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub bold: bool,
    #[serde(default)]
    pub italic: bool,
    #[serde(default)]
    pub underline: bool,
    /// 字号（磅）。
    #[serde(default)]
    pub size: Option<f64>,
    /// 十六进制颜色，例如 `FF0000`。
    #[serde(default)]
    pub color: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct TableBlock {
    #[serde(default)]
    pub rows: Vec<Vec<String>>,
    #[serde(default)]
    pub header: bool,
}

// ---------------------------------------------------------------------------
// Excel 模型
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Workbook {
    #[serde(default)]
    pub sheets: Vec<Sheet>,
    #[serde(default)]
    pub active: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Sheet {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub rows: Vec<Vec<Cell>>,
    /// 每列宽度（字符数），空表示默认。
    #[serde(default)]
    pub cols: Vec<f64>,
    /// 合并单元格区域，例如 `A1:B2`。
    #[serde(default)]
    pub merges: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Cell {
    /// 显示值（数字以文本形式保存，避免精度丢失）。
    #[serde(default)]
    pub text: String,
    /// 公式（不含开头的 `=`）。
    #[serde(default)]
    pub formula: String,
    /// `n` 数字 / `s` 文本 / `b` 布尔 / `e` 错误。
    #[serde(default)]
    pub kind: String,
    /// 原文件里的样式索引，保存时原样写回，以保留格式。
    #[serde(default)]
    pub style: u32,
}

impl Cell {
    pub fn is_empty(&self) -> bool {
        self.text.is_empty() && self.formula.is_empty()
    }
}

// ---------------------------------------------------------------------------
// PowerPoint 模型
// ---------------------------------------------------------------------------

pub const DEFAULT_SLIDE_W: i64 = 12_192_000;
pub const DEFAULT_SLIDE_H: i64 = 6_858_000;

fn default_slide_w() -> i64 {
    DEFAULT_SLIDE_W
}
fn default_slide_h() -> i64 {
    DEFAULT_SLIDE_H
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Deck {
    #[serde(default)]
    pub slides: Vec<Slide>,
    #[serde(default = "default_slide_w")]
    pub width: i64,
    #[serde(default = "default_slide_h")]
    pub height: i64,
}

impl Default for Deck {
    fn default() -> Self {
        Self {
            slides: Vec::new(),
            width: DEFAULT_SLIDE_W,
            height: DEFAULT_SLIDE_H,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Slide {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub shapes: Vec<Shape>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Shape {
    #[serde(default)]
    pub id: u32,
    #[serde(default)]
    pub name: String,
    /// `title` / `subtitle` / `body` / `text`。
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub left: i64,
    #[serde(default)]
    pub top: i64,
    #[serde(default)]
    pub width: i64,
    #[serde(default)]
    pub height: i64,
    #[serde(default)]
    pub paragraphs: Vec<Para>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Para {
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub level: u32,
    #[serde(default)]
    pub bullet: bool,
}

// ---------------------------------------------------------------------------
// 文档内容联合体
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", content = "data", rename_all = "lowercase")]
pub enum DocContent {
    Docx(DocModel),
    Xlsx(Workbook),
    Pptx(Deck),
}

impl DocContent {
    pub fn kind(&self) -> DocKind {
        match self {
            Self::Docx(_) => DocKind::Docx,
            Self::Xlsx(_) => DocKind::Xlsx,
            Self::Pptx(_) => DocKind::Pptx,
        }
    }
}

/// 打开 / 保存后返回给前端的文档快照。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OpenedDoc {
    pub doc_id: String,
    pub kind: DocKind,
    pub name: String,
    pub local_path: String,
    #[serde(default)]
    pub file_id: Option<String>,
    #[serde(default)]
    pub parent: Option<String>,
    pub content: DocContent,
    pub opened_at: i64,
    pub updated_at: i64,
    #[serde(default)]
    pub dirty: bool,
}

/// 最近文档列表项（不含正文，避免列表接口过大）。
#[derive(Debug, Clone, Serialize)]
pub struct DocSummary {
    pub doc_id: String,
    pub kind: DocKind,
    pub name: String,
    pub local_path: String,
    pub file_id: Option<String>,
    pub opened_at: i64,
    pub updated_at: i64,
}

// ---------------------------------------------------------------------------
// ZIP 包读写
// ---------------------------------------------------------------------------

/// 一个 OOXML 文档就是一个 zip 包，这里把全部部件读进内存，便于按需替换。
pub struct ZipPackage {
    entries: Vec<(String, Vec<u8>)>,
}

impl ZipPackage {
    pub fn read(path: &Path) -> Result<Self> {
        let bytes = std::fs::read(path).with_context(|| format!("读取 {} 失败", path.display()))?;
        Self::read_bytes(&bytes)
    }

    pub fn read_bytes(bytes: &[u8]) -> Result<Self> {
        let cursor = std::io::Cursor::new(bytes);
        let mut zip = zip::ZipArchive::new(cursor).context("文件不是有效的 Office 文档（zip 解析失败）")?;
        let mut entries = Vec::with_capacity(zip.len());
        for i in 0..zip.len() {
            let mut file = zip.by_index(i)?;
            if file.is_dir() {
                continue;
            }
            let name = file.name().to_string();
            let mut data = Vec::new();
            file.read_to_end(&mut data)?;
            entries.push((name, data));
        }
        Ok(Self { entries })
    }

    pub fn get(&self, name: &str) -> Option<&[u8]> {
        self.entries
            .iter()
            .find(|(n, _)| n.eq_ignore_ascii_case(name))
            .map(|(_, d)| d.as_slice())
    }

    pub fn get_str(&self, name: &str) -> Option<String> {
        self.get(name)
            .map(|d| String::from_utf8_lossy(d).to_string())
    }

    pub fn set(&mut self, name: &str, data: Vec<u8>) {
        if let Some(slot) = self
            .entries
            .iter_mut()
            .find(|(n, _)| n.eq_ignore_ascii_case(name))
        {
            slot.1 = data;
        } else {
            self.entries.push((name.to_string(), data));
        }
    }

    pub fn remove(&mut self, name: &str) {
        self.entries.retain(|(n, _)| !n.eq_ignore_ascii_case(name));
    }

    pub fn names(&self) -> Vec<String> {
        self.entries.iter().map(|(n, _)| n.clone()).collect()
    }

    pub fn write_to(&self, path: &Path) -> Result<()> {
        let tmp = path.with_extension("cloudlens-tmp");
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).ok();
        }
        {
            let file = std::fs::File::create(&tmp)
                .with_context(|| format!("写入 {} 失败", tmp.display()))?;
            let mut writer = zip::ZipWriter::new(file);
            for (name, data) in &self.entries {
                let options = zip::write::SimpleFileOptions::default()
                    .compression_method(zip::CompressionMethod::Deflated)
                    .unix_permissions(0o644);
                writer.start_file(name.as_str(), options)?;
                writer.write_all(data)?;
            }
            writer.finish()?;
        }
        std::fs::rename(&tmp, path).with_context(|| format!("保存 {} 失败", path.display()))?;
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// 打开 / 新建 / 保存
// ---------------------------------------------------------------------------

fn now_ts() -> i64 {
    chrono::Utc::now().timestamp()
}

fn parse_content(kind: DocKind, pkg: &ZipPackage) -> Result<DocContent> {
    Ok(match kind {
        DocKind::Docx => DocContent::Docx(docx::parse(pkg)?),
        DocKind::Xlsx => DocContent::Xlsx(xlsx::parse(pkg)?),
        DocKind::Pptx => DocContent::Pptx(pptx::parse(pkg)?),
    })
}

fn write_content(kind: DocKind, pkg: &mut ZipPackage, content: &DocContent) -> Result<()> {
    match (kind, content) {
        (DocKind::Docx, DocContent::Docx(model)) => docx::apply(pkg, model),
        (DocKind::Xlsx, DocContent::Xlsx(model)) => xlsx::apply(pkg, model),
        (DocKind::Pptx, DocContent::Pptx(model)) => pptx::apply(pkg, model),
        _ => bail!("文档类型与内容不匹配"),
    }
}

pub fn read_file(path: &Path) -> Result<(DocKind, DocContent)> {
    let name = path
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    let kind = DocKind::from_name(&name)
        .ok_or_else(|| anyhow!("「{name}」不是可编辑的 Office 文档（支持 .docx / .xlsx / .pptx）"))?;
    let pkg = ZipPackage::read(path)?;
    let content = parse_content(kind, &pkg)?;
    Ok((kind, content))
}

pub fn write_new(path: &Path, kind: DocKind, content: &DocContent) -> Result<()> {
    let mut pkg = ZipPackage::read_bytes(kind.template())?;
    write_content(kind, &mut pkg, content)?;
    pkg.write_to(path)?;
    Ok(())
}

pub fn save_existing(path: &Path, kind: DocKind, content: &DocContent) -> Result<()> {
    let mut pkg = ZipPackage::read(path)?;
    write_content(kind, &mut pkg, content)?;
    pkg.write_to(path)?;
    Ok(())
}

// ---------------------------------------------------------------------------
// 文档管理器
// ---------------------------------------------------------------------------

pub struct OfficeDoc {
    pub doc_id: String,
    pub kind: DocKind,
    pub name: String,
    pub local_path: PathBuf,
    pub file_id: Option<String>,
    pub parent: Option<String>,
    pub content: DocContent,
    pub opened_at: i64,
    pub updated_at: i64,
    pub dirty: bool,
}

impl OfficeDoc {
    pub fn snapshot(&self) -> OpenedDoc {
        OpenedDoc {
            doc_id: self.doc_id.clone(),
            kind: self.kind,
            name: self.name.clone(),
            local_path: self.local_path.to_string_lossy().to_string(),
            file_id: self.file_id.clone(),
            parent: self.parent.clone(),
            content: self.content.clone(),
            opened_at: self.opened_at,
            updated_at: self.updated_at,
            dirty: self.dirty,
        }
    }
}

pub struct OfficeManager {
    docs: Mutex<HashMap<String, OfficeDoc>>,
}

impl Default for OfficeManager {
    fn default() -> Self {
        Self::new()
    }
}

impl OfficeManager {
    pub fn new() -> Self {
        Self {
            docs: Mutex::new(HashMap::new()),
        }
    }

    pub fn shared() -> Arc<Self> {
        Arc::new(Self::new())
    }

    pub fn open_local(
        &self,
        path: &Path,
        file_id: Option<String>,
        parent: Option<String>,
    ) -> Result<OpenedDoc> {
        let path = path.to_path_buf();
        if !path.exists() {
            bail!("文件不存在：{}", path.display());
        }
        // 同一个本地文件已经打开时复用同一个 doc_id，避免前端出现两份状态。
        if let Some(existing) = self
            .docs
            .lock()
            .values()
            .find(|d| d.local_path == path)
        {
            return Ok(existing.snapshot());
        }
        let (kind, content) = read_file(&path)?;
        let name = path
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| format!("未命名.{}", kind.extension()));
        let now = now_ts();
        let doc = OfficeDoc {
            doc_id: uuid::Uuid::new_v4().to_string(),
            kind,
            name,
            local_path: path,
            file_id,
            parent,
            content,
            opened_at: now,
            updated_at: now,
            dirty: false,
        };
        let snapshot = doc.snapshot();
        self.docs.lock().insert(doc.doc_id.clone(), doc);
        Ok(snapshot)
    }

    pub fn create(&self, kind: DocKind, name: &str, dir: &Path) -> Result<OpenedDoc> {
        std::fs::create_dir_all(dir).ok();
        let safe = sanitize_file_name(name, kind.extension());
        let path = unique_path(dir, &safe);
        let content = match kind {
            DocKind::Docx => DocContent::Docx(DocModel {
                blocks: vec![Block::Paragraph(Paragraph {
                    style: "Title".into(),
                    align: String::new(),
                    runs: vec![Run {
                        text: path
                            .file_stem()
                            .map(|s| s.to_string_lossy().to_string())
                            .unwrap_or_else(|| "未命名文档".into()),
                        ..Default::default()
                    }],
                })],
            }),
            DocKind::Xlsx => DocContent::Xlsx(xlsx::blank_workbook()),
            DocKind::Pptx => DocContent::Pptx(pptx::blank_deck(
                path.file_stem()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_else(|| "新演示文稿".into())
                    .as_str(),
            )),
        };
        write_new(&path, kind, &content)?;
        let now = now_ts();
        let doc = OfficeDoc {
            doc_id: uuid::Uuid::new_v4().to_string(),
            kind,
            name: path
                .file_name()
                .map(|s| s.to_string_lossy().to_string())
                .unwrap_or(safe),
            local_path: path,
            file_id: None,
            parent: None,
            content,
            opened_at: now,
            updated_at: now,
            dirty: false,
        };
        let snapshot = doc.snapshot();
        self.docs.lock().insert(doc.doc_id.clone(), doc);
        Ok(snapshot)
    }

    pub fn get(&self, doc_id: &str) -> Option<OpenedDoc> {
        self.docs.lock().get(doc_id).map(|d| d.snapshot())
    }

    pub fn find_by_file_id(&self, file_id: &str) -> Option<OpenedDoc> {
        self.docs
            .lock()
            .values()
            .find(|d| d.file_id.as_deref() == Some(file_id))
            .map(|d| d.snapshot())
    }


    pub fn save(&self, doc_id: &str, mut content: DocContent) -> Result<OpenedDoc> {
        let mut docs = self.docs.lock();
        let doc = docs
            .get_mut(doc_id)
            .ok_or_else(|| anyhow!("文档会话已失效，请重新打开"))?;
        if content.kind() != doc.kind {
            bail!("文档类型与内容不匹配");
        }
        if let DocContent::Pptx(deck) = &mut content {
            pptx::refresh_titles(deck);
        }
        save_existing(&doc.local_path, doc.kind, &content)?;
        doc.content = content;
        doc.updated_at = now_ts();
        doc.dirty = false;
        Ok(doc.snapshot())
    }

    pub fn mark_synced(&self, doc_id: &str, file_id: String, parent: Option<String>) -> Result<()> {
        let mut docs = self.docs.lock();
        let doc = docs
            .get_mut(doc_id)
            .ok_or_else(|| anyhow!("文档会话已失效，请重新打开"))?;
        doc.file_id = Some(file_id);
        if parent.is_some() {
            doc.parent = parent;
        }
        Ok(())
    }

    pub fn close(&self, doc_id: &str) {
        self.docs.lock().remove(doc_id);
    }

    pub fn recent(&self) -> Vec<DocSummary> {
        let mut list: Vec<DocSummary> = self
            .docs
            .lock()
            .values()
            .map(|d| DocSummary {
                doc_id: d.doc_id.clone(),
                kind: d.kind,
                name: d.name.clone(),
                local_path: d.local_path.to_string_lossy().to_string(),
                file_id: d.file_id.clone(),
                opened_at: d.opened_at,
                updated_at: d.updated_at,
            })
            .collect();
        list.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        list
    }

    /// 把幻灯片操作应用到磁盘文件，并同步更新内存模型。
    pub fn pptx_mutate<F>(&self, doc_id: &str, f: F) -> Result<OpenedDoc>
    where
        F: FnOnce(&mut ZipPackage, &mut Deck) -> Result<()>,
    {
        let mut docs = self.docs.lock();
        let doc = docs
            .get_mut(doc_id)
            .ok_or_else(|| anyhow!("文档会话已失效，请重新打开"))?;
        if doc.kind != DocKind::Pptx {
            bail!("只有 PPT 文档支持幻灯片操作");
        }
        let mut pkg = ZipPackage::read(&doc.local_path)?;
        let mut deck = match &doc.content {
            DocContent::Pptx(deck) => deck.clone(),
            _ => bail!("文档类型不匹配"),
        };
        f(&mut pkg, &mut deck)?;
        pkg.write_to(&doc.local_path)?;
        doc.content = DocContent::Pptx(deck);
        doc.updated_at = now_ts();
        Ok(doc.snapshot())
    }
}

// ---------------------------------------------------------------------------
// OOXML 包结构（关系 + 内容类型）
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct Relationship {
    pub id: String,
    pub ty: String,
    pub target: String,
}

pub fn parse_relationships(xml: &str) -> Result<Vec<Relationship>> {
    let mut reader = quick_xml::Reader::from_str(xml);
    let mut out = Vec::new();
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Start(e))
            | Ok(quick_xml::events::Event::Empty(e)) => {
                if e.name().as_ref() == b"Relationship" {
                    let mut id = String::new();
                    let mut ty = String::new();
                    let mut target = String::new();
                    for attr in e.attributes().flatten() {
                        let raw = String::from_utf8_lossy(&attr.value).to_string();
                        match attr.key.as_ref() {
                            b"Id" => id = raw,
                            b"Type" => ty = raw,
                            b"Target" => target = raw,
                            _ => {}
                        }
                    }
                    if !id.is_empty() && !target.is_empty() {
                        out.push(Relationship { id, ty, target });
                    }
                }
            }
            Ok(quick_xml::events::Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析关系文件失败：{err}")),
            _ => {}
        }
    }
    Ok(out)
}

pub fn render_relationships(rels: &[Relationship]) -> String {
    let mut out = String::new();
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n");
    out.push_str(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
    );
    for rel in rels {
        out.push_str(&format!(
            "<Relationship Id=\"{}\" Type=\"{}\" Target=\"{}\"/>",
            xml_escape(&rel.id),
            xml_escape(&rel.ty),
            xml_escape(&rel.target)
        ));
    }
    out.push_str("</Relationships>");
    out
}

#[derive(Debug, Clone)]
pub struct ContentTypeOverride {
    pub part: String,
    pub content_type: String,
}

#[derive(Debug, Clone, Default)]
pub struct ContentTypes {
    pub defaults: Vec<(String, String)>,
    pub overrides: Vec<ContentTypeOverride>,
}

pub fn parse_content_types(xml: &str) -> Result<ContentTypes> {
    let mut reader = quick_xml::Reader::from_str(xml);
    let mut out = ContentTypes::default();
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Start(e))
            | Ok(quick_xml::events::Event::Empty(e)) => {
                let mut part = String::new();
                let mut content_type = String::new();
                let mut extension = String::new();
                for attr in e.attributes().flatten() {
                    let raw = String::from_utf8_lossy(&attr.value).to_string();
                    match attr.key.as_ref() {
                        b"PartName" => part = raw,
                        b"ContentType" => content_type = raw,
                        b"Extension" => extension = raw,
                        _ => {}
                    }
                }
                match e.name().as_ref() {
                    b"Default" if !extension.is_empty() => {
                        out.defaults.push((extension, content_type))
                    }
                    b"Override" if !part.is_empty() => out.overrides.push(ContentTypeOverride {
                        part,
                        content_type,
                    }),
                    _ => {}
                }
            }
            Ok(quick_xml::events::Event::Eof) => break,
            Err(err) => return Err(anyhow!("解析 [Content_Types].xml 失败：{err}")),
            _ => {}
        }
    }
    Ok(out)
}

pub fn render_content_types(ct: &ContentTypes) -> String {
    let mut out = String::new();
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n");
    out.push_str(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
    );
    for (extension, content_type) in &ct.defaults {
        out.push_str(&format!(
            "<Default Extension=\"{}\" ContentType=\"{}\"/>",
            xml_escape(extension),
            xml_escape(content_type)
        ));
    }
    for item in &ct.overrides {
        out.push_str(&format!(
            "<Override PartName=\"{}\" ContentType=\"{}\"/>",
            xml_escape(&item.part),
            xml_escape(&item.content_type)
        ));
    }
    out.push_str("</Types>");
    out
}

/// 把关系里的相对目标解析成包内部件路径，例如
/// `resolve_part("xl", "worksheets/sheet1.xml") == "xl/worksheets/sheet1.xml"`。
pub fn resolve_part(base: &str, target: &str) -> String {
    let raw = if target.starts_with('/') {
        target.trim_start_matches('/').to_string()
    } else if base.is_empty() {
        target.to_string()
    } else {
        format!("{base}/{target}")
    };
    let mut parts: Vec<&str> = Vec::new();
    for segment in raw.split('/') {
        match segment {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            other => parts.push(other),
        }
    }
    parts.join("/")
}

// ---------------------------------------------------------------------------
// 工具函数
// ---------------------------------------------------------------------------

/// quick-xml 的 `read_to_end` 返回 `Range<u64>`，这里安全地转成字符串切片。
pub fn slice_span<'a>(text: &'a str, span: std::ops::Range<u64>) -> &'a str {
    let start = (span.start as usize).min(text.len());
    let end = (span.end as usize).min(text.len());
    if start <= end {
        text.get(start..end).unwrap_or("")
    } else {
        ""
    }
}

pub fn xml_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            _ => out.push(ch),
        }
    }
    out
}

pub fn sanitize_file_name(name: &str, ext: &str) -> String {
    let mut base: String = name
        .trim()
        .chars()
        .map(|c| match c {
            '\\' | '/' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => '_',
            _ => c,
        })
        .collect();
    if base.is_empty() {
        base = "未命名".into();
    }
    let lower = base.to_ascii_lowercase();
    if !lower.ends_with(&format!(".{ext}")) {
        base = format!("{base}.{ext}");
    }
    base
}

fn unique_path(dir: &Path, file_name: &str) -> PathBuf {
    let candidate = dir.join(file_name);
    if !candidate.exists() {
        return candidate;
    }
    let path = Path::new(file_name);
    let stem = path
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "未命名".into());
    let ext = path
        .extension()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    for i in 2..999 {
        let name = if ext.is_empty() {
            format!("{stem} {i}")
        } else {
            format!("{stem} {i}.{ext}")
        };
        let candidate = dir.join(name);
        if !candidate.exists() {
            return candidate;
        }
    }
    dir.join(file_name)
}
