//! Office 读写自检：解析内置模板 → 修改 → 另存 → 再解析，输出结果供人工 / 脚本核对。
//!
//! 运行：cargo run --example office_probe

#[path = "../src/office/mod.rs"]
mod office;

use office::{Block, Cell, DocContent, DocKind, Paragraph, Run, Sheet, ZipPackage};
use std::path::{Path, PathBuf};

fn out_dir() -> PathBuf {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .join("_tmp")
        .join("office-probe");
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn main() -> anyhow::Result<()> {
    let dir = out_dir();

    // ---------- Word ----------
    let docx = dir.join("probe.docx");
    let (_, mut content) = office::read_file(Path::new(&format!(
        "{}/assets/templates/blank.docx",
        env!("CARGO_MANIFEST_DIR")
    )))?;
    if let DocContent::Docx(model) = &mut content {
        model.blocks.push(Block::Paragraph(Paragraph {
            style: "Heading1".into(),
            align: String::new(),
            runs: vec![Run {
                text: "季度总结".into(),
                bold: true,
                ..Default::default()
            }],
        }));
        model.blocks.push(Block::Paragraph(Paragraph {
            style: String::new(),
            align: "center".into(),
            runs: vec![
                Run {
                    text: "加粗".into(),
                    bold: true,
                    ..Default::default()
                },
                Run {
                    text: " + 斜体 + 换行\n第二行".into(),
                    italic: true,
                    size: Some(14.0),
                    color: Some("336699".into()),
                    ..Default::default()
                },
            ],
        }));
        model.blocks.push(Block::Paragraph(Paragraph {
            style: "ListBullet".into(),
            align: String::new(),
            runs: vec![Run {
                text: "第一条要点".into(),
                ..Default::default()
            }],
        }));
        model.blocks.push(Block::Table(office::TableBlock {
            rows: vec![
                vec!["项目".into(), "金额".into()],
                vec!["收入".into(), "1000".into()],
            ],
            header: true,
        }));
    }
    office::write_new(&docx, DocKind::Docx, &content)?;
    let (_, again) = office::read_file(&docx)?;
    if let DocContent::Docx(model) = &again {
        println!("docx blocks = {}", model.blocks.len());
        for block in &model.blocks {
            match block {
                Block::Paragraph(p) => println!(
                    "  [{}|{}] {}",
                    p.style,
                    p.align,
                    p.runs.iter().map(|r| r.text.as_str()).collect::<String>()
                ),
                Block::Table(t) => println!("  [table] {:?}", t.rows),
            }
        }
    }

    // ---------- Excel ----------
    let xlsx = dir.join("probe.xlsx");
    let mut workbook = office::xlsx::blank_workbook();
    {
        let sheet: &mut Sheet = &mut workbook.sheets[0];
        while sheet.rows.len() <= 3 {
            sheet.rows.push(vec![Cell::default(); 12]);
        }
        sheet.rows[0][0] = Cell { text: "产品".into(), ..Default::default() };
        sheet.rows[0][1] = Cell { text: "数量".into(), ..Default::default() };
        sheet.rows[1][0] = Cell { text: "苹果".into(), ..Default::default() };
        sheet.rows[1][1] = Cell { text: "12".into(), ..Default::default() };
        sheet.rows[2][0] = Cell { text: "合计".into(), ..Default::default() };
        sheet.rows[2][1] = Cell {
            text: "12".into(),
            formula: "SUM(B2:B2)".into(),
            ..Default::default()
        };
        sheet.name = "销售数据".into();
        sheet.cols[0] = 18.0;
    }
    office::write_new(&xlsx, DocKind::Xlsx, &DocContent::Xlsx(workbook.clone()))?;
    let (_, sheet_again) = office::read_file(&xlsx)?;
    if let DocContent::Xlsx(wb) = &sheet_again {
        for sheet in &wb.sheets {
            println!("xlsx sheet '{}' rows={}", sheet.name, sheet.rows.len());
            for row in sheet.rows.iter().take(4) {
                let values: Vec<String> = row
                    .iter()
                    .take(3)
                    .map(|c| format!("{}{}", c.text, if c.formula.is_empty() { String::new() } else { format!("[={}]", c.formula) }))
                    .collect();
                println!("  {:?}", values);
            }
        }
    }

    // ---------- PowerPoint ----------
    let pptx = dir.join("probe.pptx");

    let mut deck = office::pptx::blank_deck("2026 年度规划");
    if let Some(slide) = deck.slides.first_mut() {
        if let Some(shape) = slide.shapes.iter_mut().find(|s| s.kind == "subtitle") {
            shape.paragraphs = vec![office::Para {
                text: "第一行\n第二行".into(),
                ..Default::default()
            }];
        }
    }
    office::write_new(&pptx, DocKind::Pptx, &DocContent::Pptx(deck))?;
    let (_, deck_again) = office::read_file(&pptx)?;
    if let DocContent::Pptx(d) = &deck_again {
        println!("pptx slides = {}", d.slides.len());
        for slide in &d.slides {
            println!("  title = {:?}", slide.title);
            for shape in &slide.shapes {
                println!(
                    "    shape {} '{}' kind={} paras={:?}",
                    shape.id,
                    shape.name,
                    shape.kind,
                    shape.paragraphs.iter().map(|p| p.text.as_str()).collect::<Vec<_>>()
                );
            }
        }
    }

    // 复制一张幻灯片
    {
        let mut pkg = ZipPackage::read(&pptx)?;
        let mut d = match &deck_again {
            DocContent::Pptx(d) => d.clone(),
            _ => unreachable!(),
        };
        office::pptx::add_slide(&mut pkg, &mut d, 0)?;
        pkg.write_to(&pptx)?;
        let (_, after) = office::read_file(&pptx)?;
        if let DocContent::Pptx(d) = after {
            println!("pptx slides after add = {}", d.slides.len());
        }
    }

    println!("output dir: {}", dir.display());
    Ok(())
}
