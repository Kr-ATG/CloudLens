use crate::auth::{self, TokenSet, TokenStore};
use anyhow::{anyhow, bail, Context, Result};
use parking_lot::Mutex;
use reqwest::blocking::{Client, Response};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Write};
use std::path::Path;
use std::sync::{Arc, OnceLock};
use std::time::Duration;

pub const DRIVE_API: &str = "https://www.googleapis.com/drive/v3";
pub const UPLOAD_API: &str = "https://www.googleapis.com/upload/drive/v3/files";

/// Google 原生文档类型（网页编辑器 + Gemini）。
pub const GOOGLE_DOC: &str = "application/vnd.google-apps.document";
pub const GOOGLE_SHEET: &str = "application/vnd.google-apps.spreadsheet";
pub const GOOGLE_SLIDES: &str = "application/vnd.google-apps.presentation";

pub fn google_web_link(id: &str, mime: &str) -> String {
    match mime {
        GOOGLE_DOC => format!("https://docs.google.com/document/d/{id}/edit"),
        GOOGLE_SHEET => format!("https://docs.google.com/spreadsheets/d/{id}/edit"),
        GOOGLE_SLIDES => format!("https://docs.google.com/presentation/d/{id}/edit"),
        _ => format!("https://drive.google.com/file/d/{id}/view"),
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DriveEntry {
    pub id: String,
    pub name: String,
    pub mime_type: Option<String>,
    pub size: Option<String>,
    pub modified_time: Option<String>,
    pub web_view_link: Option<String>,
    pub icon_link: Option<String>,
}

impl DriveEntry {
    pub fn is_folder(&self) -> bool {
        self.mime_type.as_deref() == Some("application/vnd.google-apps.folder")
    }

    pub fn size_bytes(&self) -> u64 {
        self.size
            .as_deref()
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(0)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct FileList {
    pub files: Vec<DriveEntry>,
    pub next_page_token: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct QuotaInfo {
    pub limit: Option<u64>,
    pub usage: u64,
    pub usage_in_drive: Option<u64>,
    pub usage_in_drive_trash: Option<u64>,
    pub free: Option<u64>,
    pub refreshed_at: i64,
}

#[derive(Debug, Clone, Serialize)]
pub struct FileItem {
    pub id: String,
    pub name: String,
    pub is_folder: bool,
    pub size: u64,
    pub modified_time: Option<String>,
    pub mime_type: Option<String>,
    pub web_view_link: Option<String>,
    pub icon_link: Option<String>,
}

impl From<&DriveEntry> for FileItem {
    fn from(e: &DriveEntry) -> Self {
        Self {
            id: e.id.clone(),
            name: e.name.clone(),
            is_folder: e.is_folder(),
            size: e.size_bytes(),
            modified_time: e.modified_time.clone(),
            mime_type: e.mime_type.clone(),
            web_view_link: e.web_view_link.clone(),
            icon_link: e.icon_link.clone(),
        }
    }
}

/// 一条 Google Drive 权限（用于分享弹窗展示）。
#[derive(Debug, Clone, Serialize, Default)]
pub struct SharePermission {
    pub id: String,
    /// anyone / user / group / domain
    pub kind: String,
    /// reader / commenter / writer
    pub role: String,
    pub email: Option<String>,
    pub name: Option<String>,
    pub domain: Option<String>,
    pub allow_file_discovery: bool,
}

/// 文件 / 文件夹的分享链接与访问状态。
#[derive(Debug, Clone, Serialize)]
pub struct ShareInfo {
    pub id: String,
    pub name: String,
    pub link: String,
    pub is_folder: bool,
    /// 是否已开启「任何拥有链接的人」访问。
    pub anyone: bool,
    /// anyone 权限的角色（reader / commenter / writer）。
    pub role: Option<String>,
    pub can_share: bool,
    pub permissions: Vec<SharePermission>,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct ShareMeta {
    #[serde(default)]
    id: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    mime_type: Option<String>,
    #[serde(default)]
    web_view_link: Option<String>,
    #[serde(default)]
    capabilities: Option<ShareCapabilities>,
    #[serde(default)]
    permissions: Option<Vec<DrivePermission>>,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct ShareCapabilities {
    #[serde(default)]
    can_share: Option<bool>,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct DrivePermission {
    #[serde(default)]
    id: String,
    #[serde(rename = "type", default)]
    kind: String,
    #[serde(default)]
    role: String,
    #[serde(default)]
    email_address: Option<String>,
    #[serde(default)]
    display_name: Option<String>,
    #[serde(default)]
    domain: Option<String>,
    #[serde(default)]
    allow_file_discovery: Option<bool>,
    #[serde(default)]
    deleted: Option<bool>,
}

impl ShareInfo {
    fn from_meta(file_id: &str, meta: ShareMeta) -> Self {
        let mime = meta.mime_type.as_deref().unwrap_or_default();
        let link = meta
            .web_view_link
            .clone()
            .filter(|value| !value.is_empty())
            .unwrap_or_else(|| google_web_link(file_id, mime));
        let permissions: Vec<SharePermission> = meta
            .permissions
            .unwrap_or_default()
            .into_iter()
            .filter(|permission| permission.deleted != Some(true))
            .map(|permission| SharePermission {
                id: permission.id,
                kind: permission.kind,
                role: permission.role,
                email: permission.email_address,
                name: permission.display_name,
                domain: permission.domain,
                allow_file_discovery: permission.allow_file_discovery.unwrap_or(false),
            })
            .collect();
        let anyone = permissions
            .iter()
            .find(|permission| permission.kind == "anyone");
        Self {
            id: if meta.id.is_empty() {
                file_id.to_string()
            } else {
                meta.id
            },
            name: meta.name,
            link,
            is_folder: mime == "application/vnd.google-apps.folder",
            anyone: anyone.is_some(),
            role: anyone.map(|permission| permission.role.clone()),
            can_share: meta
                .capabilities
                .and_then(|capabilities| capabilities.can_share)
                .unwrap_or(true),
            permissions,
        }
    }
}

#[derive(Debug, Clone)]
struct DemoShareState {
    enabled: bool,
    role: String,
}

fn demo_shares() -> &'static Mutex<HashMap<String, DemoShareState>> {
    static SHARES: OnceLock<Mutex<HashMap<String, DemoShareState>>> = OnceLock::new();
    SHARES.get_or_init(|| Mutex::new(HashMap::new()))
}

#[derive(Clone)]
pub struct DriveClient {
    pub email: String,
    pub client_id: String,
    pub client_secret: String,
    pub demo: bool,
    token: Arc<Mutex<TokenSet>>,
    http: Arc<OnceLock<Client>>,
}

fn demo_entry(
    id: &str,
    name: &str,
    mime: &str,
    size: u64,
) -> DriveEntry {
    DriveEntry {
        id: id.to_string(),
        name: name.to_string(),
        mime_type: Some(mime.to_string()),
        size: Some(size.to_string()),
        modified_time: Some("2026-11-20T10:30:00Z".to_string()),
        web_view_link: Some("https://drive.google.com".to_string()),
        icon_link: None,
    }
}

fn demo_children(parent: &str) -> Vec<DriveEntry> {
    let folder = "application/vnd.google-apps.folder";
    match parent {
        "root" => vec![
            demo_entry("d_docs", "文档", folder, 0),
            demo_entry("d_photos", "照片", folder, 0),
            demo_entry("d_videos", "视频", folder, 0),
            demo_entry("f_readme", "Readme.md", "text/markdown", 12_480),
            demo_entry("f_demo", "CloudLens-演示文件.txt", "text/plain", 48_600),
        ],
        "d_docs" => vec![
            demo_entry("f_plan", "产品规划.docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document", 2_480_000),
            demo_entry("f_budget", "预算表.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", 860_000),
        ],
        "d_photos" => vec![
            demo_entry("f_photo1", "旅行照片-01.jpg", "image/jpeg", 8_420_000),
            demo_entry("f_photo2", "旅行照片-02.jpg", "image/jpeg", 7_180_000),
        ],
        "d_videos" => vec![demo_entry("f_video1", "演示视频.mp4", "video/mp4", 128_000_000)],
        _ => vec![],
    }
}

fn demo_all() -> Vec<DriveEntry> {
    let mut out = Vec::new();
    for parent in ["root", "d_docs", "d_photos", "d_videos"] {
        out.extend(demo_children(parent));
    }
    out
}

impl DriveClient {
    pub fn new(email: &str, client_id: &str, client_secret: &str) -> Result<Self> {
        let demo = email == "demo@cloudlens.local";
        let token = if demo {
            TokenSet {
                access_token: "demo".into(),
                refresh_token: None,
                expires_at: i64::MAX / 2,
                token_type: "Bearer".into(),
                scope: "demo".into(),
            }
        } else {
            TokenStore::load(email)?
        };
        let http = Arc::new(OnceLock::new());
        Ok(Self {
            email: email.to_string(),
            client_id: client_id.to_string(),
            client_secret: client_secret.to_string(),
            demo,
            token: Arc::new(Mutex::new(token)),
            http,
        })
    }

    fn http(&self) -> Result<&Client> {
        if let Some(client) = self.http.get() {
            return Ok(client);
        }
        let client = Client::builder()
            .timeout(Duration::from_secs(180))
            .build()?;
        let _ = self.http.set(client);
        self.http
            .get()
            .ok_or_else(|| anyhow!("HTTP 客户端初始化失败"))
    }

    fn ensure_token(&self) -> Result<String> {
        let token = self.token.lock().clone();
        if !token.is_expired() {
            return Ok(token.access_token);
        }
        let refresh = token
            .refresh_token
            .ok_or_else(|| anyhow!("登录已过期，请重新登录 Google 账号"))?;
        let new_token = auth::refresh_token(&self.client_id, &self.client_secret, &refresh)?;
        TokenStore::save(&self.email, &new_token)?;
        *self.token.lock() = new_token.clone();
        Ok(new_token.access_token)
    }

    fn force_refresh(&self) -> Result<String> {
        let token = self.token.lock().clone();
        let refresh = token
            .refresh_token
            .ok_or_else(|| anyhow!("登录已过期，请重新登录 Google 账号"))?;
        let new_token = auth::refresh_token(&self.client_id, &self.client_secret, &refresh)?;
        TokenStore::save(&self.email, &new_token)?;
        *self.token.lock() = new_token.clone();
        Ok(new_token.access_token)
    }

    fn send(&self, req: reqwest::blocking::RequestBuilder) -> Result<Response> {
        let token = self.ensure_token()?;
        let resp = req
            .try_clone()
            .ok_or_else(|| anyhow!("无法重试请求"))?
            .header("Authorization", format!("Bearer {token}"))
            .send()?;
        if resp.status() == reqwest::StatusCode::UNAUTHORIZED {
            let token = self.force_refresh()?;
            let retry = req
                .header("Authorization", format!("Bearer {token}"))
                .send()?;
            return Ok(retry);
        }
        Ok(resp)
    }

    fn json<T: for<'de> Deserialize<'de>>(&self, req: reqwest::blocking::RequestBuilder) -> Result<T> {
        let resp = self.send(req)?;
        let status = resp.status();
        let text = resp.text()?;
        if !status.is_success() {
            bail!("Google Drive 接口错误（{status}）：{text}");
        }
        serde_json::from_str(&text).with_context(|| format!("解析 Google 响应失败: {text}"))
    }

    pub fn about(&self) -> Result<QuotaInfo> {
        if self.demo {
            let limit = 5u64 * 1024 * 1024 * 1024 * 1024;
            let usage = 1_200_000_000_000u64;
            return Ok(QuotaInfo {
                limit: Some(limit),
                usage,
                usage_in_drive: Some(1_150_000_000_000),
                usage_in_drive_trash: Some(50_000_000_000),
                free: Some(limit - usage),
                refreshed_at: chrono::Utc::now().timestamp(),
            });
        }
        let url = format!("{DRIVE_API}/about?fields=storageQuota,user");
        let value: serde_json::Value = self.json(self.http()?.get(url))?;
        let q = value
            .get("storageQuota")
            .ok_or_else(|| anyhow!("Google 没有返回存储配额"))?;
        let num = |v: &serde_json::Value, key: &str| -> Option<u64> {
            v.get(key).and_then(|x| x.as_str()).and_then(|s| s.parse().ok())
        };
        let limit = num(q, "limit");
        let usage = num(q, "usage").unwrap_or(0);
        Ok(QuotaInfo {
            limit,
            usage,
            usage_in_drive: num(q, "usageInDrive"),
            usage_in_drive_trash: num(q, "usageInDriveTrash"),
            free: limit.map(|l| l.saturating_sub(usage)),
            refreshed_at: chrono::Utc::now().timestamp(),
        })
    }

    pub fn list(
        &self,
        parent: &str,
        query: Option<&str>,
        page_token: Option<&str>,
        page_size: u32,
    ) -> Result<FileList> {
        if self.demo {
            let _ = (page_token, page_size);
            let mut files = if query.is_some() {
                demo_all()
            } else {
                demo_children(parent)
            };
            if let Some(q) = query {
                if let Some(term) = q
                    .split("name contains '")
                    .nth(1)
                    .and_then(|s| s.split('\'').next())
                {
                    files.retain(|e| e.name.to_lowercase().contains(&term.to_lowercase()));
                }
            }
            return Ok(FileList {
                files,
                next_page_token: None,
            });
        }
        let q = match query {
            Some(q) => q.to_string(),
            None => format!(
                "'{}' in parents and trashed = false",
                parent.replace('\\', "\\\\").replace('\'', "\\'")
            ),
        };
        let mut params: Vec<(&str, String)> = vec![
            ("q", q),
            ("pageSize", page_size.to_string()),
            (
                "fields",
                "nextPageToken,files(id,name,mimeType,size,modifiedTime,webViewLink,iconLink)"
                    .to_string(),
            ),
            ("orderBy", "folder,name_natural".to_string()),
            ("spaces", "drive".to_string()),
        ];
        if let Some(pt) = page_token {
            if !pt.is_empty() {
                params.push(("pageToken", pt.to_string()));
            }
        }
        let req = self
            .http()?
            .get(format!("{DRIVE_API}/files"))
            .query(&params);
        self.json(req)
    }

    pub fn list_all(&self, parent: &str) -> Result<Vec<DriveEntry>> {
        if self.demo {
            return Ok(demo_children(parent));
        }
        let mut out = Vec::new();
        let mut token: Option<String> = None;
        loop {
            let page = self.list(parent, None, token.as_deref(), 1000)?;
            out.extend(page.files);
            match page.next_page_token {
                Some(t) if !t.is_empty() => token = Some(t),
                _ => break,
            }
            if out.len() > 20000 {
                break;
            }
        }
        Ok(out)
    }

    pub fn get(&self, id: &str) -> Result<DriveEntry> {
        if self.demo {
            return demo_all()
                .into_iter()
                .find(|e| e.id == id)
                .ok_or_else(|| anyhow!("演示文件不存在: {id}"));
        }
        let url = format!(
            "{DRIVE_API}/files/{}?fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink",
            urlencoding::encode(id)
        );
        self.json(self.http()?.get(url))
    }

    /// 读取文件 / 文件夹的分享链接、「任何拥有链接的人」访问状态与权限列表。
    pub fn share_info(&self, file_id: &str) -> Result<ShareInfo> {
        if self.demo {
            let entry = demo_all().into_iter().find(|item| item.id == file_id);
            let name = entry
                .as_ref()
                .map(|item| item.name.clone())
                .unwrap_or_else(|| "演示文件".to_string());
            let mime = entry
                .as_ref()
                .and_then(|item| item.mime_type.clone())
                .unwrap_or_else(|| "application/octet-stream".to_string());
            let state = demo_shares().lock().get(file_id).cloned();
            let (anyone, role) = state
                .map(|state| {
                    (
                        state.enabled,
                        if state.enabled { Some(state.role) } else { None },
                    )
                })
                .unwrap_or((false, None));
            return Ok(ShareInfo {
                id: file_id.to_string(),
                name,
                link: google_web_link(file_id, &mime),
                is_folder: mime == "application/vnd.google-apps.folder",
                anyone,
                role,
                can_share: true,
                permissions: vec![],
            });
        }
        let url = format!(
            "{DRIVE_API}/files/{}?supportsAllDrives=true&fields=id,name,mimeType,webViewLink,capabilities(canShare),permissions(id,type,role,emailAddress,displayName,domain,allowFileDiscovery,deleted)",
            urlencoding::encode(file_id)
        );
        let meta: ShareMeta = self.json(self.http()?.get(url))?;
        Ok(ShareInfo::from_meta(file_id, meta))
    }

    /// 开启 / 关闭「任何拥有链接的人」访问，并返回最新的分享信息。
    ///
    /// `role` 支持 reader（查看）、commenter（评论，仅文件）、writer（编辑）。
    pub fn set_link_sharing(&self, file_id: &str, enabled: bool, role: &str) -> Result<ShareInfo> {
        let role = match role {
            "reader" | "commenter" | "writer" => role,
            _ => "reader",
        };
        if self.demo {
            demo_shares().lock().insert(
                file_id.to_string(),
                DemoShareState {
                    enabled,
                    role: role.to_string(),
                },
            );
            return self.share_info(file_id);
        }

        let current = self.share_info(file_id)?;
        if !current.can_share {
            bail!("当前账号没有修改此文件分享设置的权限");
        }
        let anyone: Vec<&SharePermission> = current
            .permissions
            .iter()
            .filter(|permission| permission.kind == "anyone")
            .collect();

        if enabled {
            if let Some(existing) = anyone.first() {
                if existing.role != role {
                    let url = format!(
                        "{DRIVE_API}/files/{}/permissions/{}?supportsAllDrives=true&fields=id,type,role",
                        urlencoding::encode(file_id),
                        urlencoding::encode(&existing.id)
                    );
                    let resp = self.send(
                        self.http()?
                            .patch(url)
                            .json(&json!({ "role": role })),
                    )?;
                    let status = resp.status();
                    if !status.is_success() {
                        let text = resp.text().unwrap_or_default();
                        bail!("更新分享权限失败（{status}）：{text}");
                    }
                }
                // 理论上只会有一条 anyone 权限；若历史数据里有多条，清掉多余的。
                for extra in anyone.iter().skip(1) {
                    self.delete_permission(file_id, &extra.id)?;
                }
            } else {
                let url = format!(
                    "{DRIVE_API}/files/{}/permissions?supportsAllDrives=true&fields=id,type,role",
                    urlencoding::encode(file_id)
                );
                let resp = self.send(
                    self.http()?
                        .post(url)
                        .json(&json!({
                            "type": "anyone",
                            "role": role,
                            "allowFileDiscovery": false
                        })),
                )?;
                let status = resp.status();
                if !status.is_success() {
                    let text = resp.text().unwrap_or_default();
                    bail!("创建分享链接失败（{status}）：{text}");
                }
            }
        } else {
            for permission in &anyone {
                self.delete_permission(file_id, &permission.id)?;
            }
        }
        self.share_info(file_id)
    }

    fn delete_permission(&self, file_id: &str, permission_id: &str) -> Result<()> {
        let url = format!(
            "{DRIVE_API}/files/{}/permissions/{}?supportsAllDrives=true",
            urlencoding::encode(file_id),
            urlencoding::encode(permission_id)
        );
        let resp = self.send(self.http()?.delete(url))?;
        let status = resp.status();
        if !status.is_success() && status != reqwest::StatusCode::NOT_FOUND {
            let text = resp.text().unwrap_or_default();
            bail!("取消分享链接失败（{status}）：{text}");
        }
        Ok(())
    }

    pub fn find_child(&self, parent: &str, name: &str) -> Result<Option<DriveEntry>> {
        let q = format!(
            "name = '{}' and '{}' in parents and trashed = false",
            name.replace('\\', "\\\\").replace('\'', "\\'"),
            parent.replace('\\', "\\\\").replace('\'', "\\'")
        );
        let page = self.list(parent, Some(&q), None, 10)?;
        Ok(page.files.into_iter().next())
    }

    pub fn create_folder(&self, parent: &str, name: &str) -> Result<DriveEntry> {
        if self.demo {
            let _ = parent;
            return Ok(demo_entry(
                &format!("d_{}", uuid::Uuid::new_v4()),
                name,
                "application/vnd.google-apps.folder",
                0,
            ));
        }
        let body = json!({
            "name": name,
            "mimeType": "application/vnd.google-apps.folder",
            "parents": [parent]
        });
        let url = format!(
            "{DRIVE_API}/files?fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink"
        );
        self.json(self.http()?.post(url).json(&body))
    }

    /// 新建一个 Google 原生文档（文档 / 表格 / 演示文稿），返回带网页编辑器链接的条目。
    pub fn create_google_file(&self, parent: &str, name: &str, mime: &str) -> Result<DriveEntry> {
        if self.demo {
            let id = format!("g_{}", uuid::Uuid::new_v4());
            let mut entry = demo_entry(&id, name, mime, 0);
            entry.web_view_link = Some(google_web_link(&id, mime));
            return Ok(entry);
        }
        let body = json!({
            "name": name,
            "mimeType": mime,
            "parents": [parent]
        });
        let url = format!(
            "{DRIVE_API}/files?fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink"
        );
        self.json(self.http()?.post(url).json(&body))
    }

    /// 把一个已有文件复制并转换成 Google 原生格式（例如 .docx → Google 文档）。
    pub fn copy_as_google(&self, file_id: &str, mime: &str) -> Result<DriveEntry> {
        if self.demo {
            let id = format!("g_{}", uuid::Uuid::new_v4());
            let mut entry = demo_entry(&id, "Google 文档", mime, 0);
            entry.web_view_link = Some(google_web_link(&id, mime));
            return Ok(entry);
        }
        let body = json!({ "mimeType": mime });
        let url = format!(
            "{DRIVE_API}/files/{}/copy?fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink",
            urlencoding::encode(file_id)
        );
        self.json(self.http()?.post(url).json(&body))
    }

    /// 上传本地文件并转换成 Google 原生格式（中间文件会被移到回收站）。
    pub fn convert_local(&self, parent: &str, src: &Path, mime: &str) -> Result<DriveEntry> {
        let uploaded = self.upload_from(parent, src, |_, _| {})?;
        let result = self.copy_as_google(&uploaded.id, mime);
        let _ = self.trash(&uploaded.id);
        result
    }

    pub fn rename(&self, id: &str, name: &str) -> Result<DriveEntry> {        if self.demo {
            let mut entry = self.get(id)?;
            entry.name = name.to_string();
            return Ok(entry);
        }
        let url = format!(
            "{DRIVE_API}/files/{}?fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink",
            urlencoding::encode(id)
        );
        self.json(self.http()?.patch(url).json(&json!({ "name": name })))
    }

    pub fn trash(&self, id: &str) -> Result<()> {
        if self.demo {
            let _ = id;
            return Ok(());
        }
        let url = format!("{DRIVE_API}/files/{}", urlencoding::encode(id));
        let resp = self.send(self.http()?.patch(url).json(&json!({ "trashed": true })))?;
        let status = resp.status();
        if !status.is_success() {
            let text = resp.text().unwrap_or_default();
            bail!("删除失败（{status}）：{text}");
        }
        Ok(())
    }

    pub fn read_range(&self, id: &str, offset: u64, len: usize) -> Result<Vec<u8>> {
        if len == 0 {
            return Ok(Vec::new());
        }
        if self.demo {
            let body = format!(
                "这是 CloudLens 的演示文件。\n它用于在没有 Google 账号时体验虚拟盘与文件浏览。\n\n文件 ID: {id}\n总长度约 48 KB。\n"
            );
            let mut data = body.repeat(120).into_bytes();
            data.resize(48_600, b' ');
            let start = offset as usize;
            if start >= data.len() {
                return Ok(Vec::new());
            }
            let end = (start + len).min(data.len());
            return Ok(data[start..end].to_vec());
        }
        let url = format!("{DRIVE_API}/files/{}?alt=media", urlencoding::encode(id));
        let end = offset.saturating_add(len as u64).saturating_sub(1);
        let resp = self.send(
            self.http()?
                .get(url)
                .header("Range", format!("bytes={offset}-{end}")),
        )?;
        let status = resp.status();
        if !status.is_success() && status != reqwest::StatusCode::PARTIAL_CONTENT {
            let text = resp.text().unwrap_or_default();
            bail!("读取文件失败（{status}）：{text}");
        }
        let bytes = resp.bytes()?;
        if status == reqwest::StatusCode::PARTIAL_CONTENT {
            Ok(bytes.to_vec())
        } else {
            let start = offset as usize;
            if start >= bytes.len() {
                Ok(Vec::new())
            } else {
                let finish = (start + len).min(bytes.len());
                Ok(bytes[start..finish].to_vec())
            }
        }
    }

    pub fn download_to<F>(&self, id: &str, dest: &Path, mut progress: F) -> Result<u64>
    where
        F: FnMut(u64, u64),
    {
        if self.demo {
            let data = self.read_range(id, 0, 48_600)?;
            std::fs::write(dest, &data)?;
            progress(data.len() as u64, data.len() as u64);
            return Ok(data.len() as u64);
        }
        let url = format!("{DRIVE_API}/files/{}?alt=media", urlencoding::encode(id));
        let resp = self.send(self.http()?.get(url))?;
        let status = resp.status();
        if !status.is_success() {
            let text = resp.text().unwrap_or_default();
            bail!("下载失败（{status}）：{text}");
        }
        let total = resp.content_length().unwrap_or(0);
        let mut reader = ProgressReader::new(resp, |done| progress(done, total));
        let mut file = File::create(dest).with_context(|| format!("创建文件 {}", dest.display()))?;
        let n = std::io::copy(&mut reader, &mut file)?;
        progress(n, n.max(total));
        Ok(n)
    }

    pub fn upload_from<F>(&self, parent: &str, src: &Path, mut progress: F) -> Result<DriveEntry>
    where
        F: FnMut(u64, u64) + Send + 'static,
    {
        if self.demo {
            let size = std::fs::metadata(src)?.len();
            progress(size, size);
            let name = src
                .file_name()
                .map(|s| s.to_string_lossy().to_string())
                .unwrap_or_else(|| "上传文件".into());
            let _ = parent;
            return Ok(demo_entry(
                &format!("f_{}", uuid::Uuid::new_v4()),
                &name,
                "application/octet-stream",
                size,
            ));
        }
        let name = src
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .ok_or_else(|| anyhow!("无法读取文件名"))?;
        let size = std::fs::metadata(src)?.len();
        let mime = mime_guess::from_path(src)
            .first_or_octet_stream()
            .to_string();
        let token = self.ensure_token()?;
        let metadata = json!({ "name": name, "parents": [parent] });
        let init = self
            .http()?
            .post(format!(
                "{UPLOAD_API}?uploadType=resumable&fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink"
            ))
            .header("Authorization", format!("Bearer {token}"))
            .header("X-Upload-Content-Type", &mime)
            .header("X-Upload-Content-Length", size.to_string())
            .json(&metadata)
            .send()
            .context("初始化上传失败")?;
        let status = init.status();
        if !status.is_success() {
            let text = init.text().unwrap_or_default();
            bail!("初始化上传失败（{status}）：{text}");
        }
        let location = init
            .headers()
            .get("Location")
            .and_then(|v| v.to_str().ok())
            .ok_or_else(|| anyhow!("Google 没有返回上传地址"))?
            .to_string();
        let file = File::open(src)?;
        let reader = ProgressReader::new(file, move |done| progress(done, size));
        let resp = self
            .http()?
            .put(&location)
            .header("Content-Type", &mime)
            .header("Content-Length", size.to_string())
            .body(reqwest::blocking::Body::new(reader))
            .send()
            .context("上传文件失败")?;
        let status = resp.status();
        let text = resp.text()?;
        if !status.is_success() {
            bail!("上传失败（{status}）：{text}");
        }
        serde_json::from_str(&text).with_context(|| format!("解析上传结果失败: {text}"))
    }

    /// 覆盖已有文件的二进制内容，保留文件 ID（自动同步、文档保存都用它）。
    pub fn upload_replace<F>(&self, file_id: &str, src: &Path, mut progress: F) -> Result<DriveEntry>
    where
        F: FnMut(u64, u64) + Send + 'static,
    {
        let size = std::fs::metadata(src)?.len();
        if self.demo {
            progress(size, size);
            let name = src
                .file_name()
                .map(|s| s.to_string_lossy().to_string())
                .unwrap_or_else(|| "文件".into());
            return Ok(demo_entry(file_id, &name, "application/octet-stream", size));
        }
        let mime = mime_guess::from_path(src)
            .first_or_octet_stream()
            .to_string();
        let token = self.ensure_token()?;
        let init = self
            .http()?
            .post(format!(
                "{UPLOAD_API}/{}?uploadType=resumable&fields=id,name,mimeType,size,modifiedTime,webViewLink,iconLink",
                urlencoding::encode(file_id)
            ))
            .header("Authorization", format!("Bearer {token}"))
            .header("X-Upload-Content-Type", &mime)
            .header("X-Upload-Content-Length", size.to_string())
            .header("Content-Length", "0")
            .body(Vec::new())
            .send()
            .context("初始化覆盖上传失败")?;
        let status = init.status();
        if !status.is_success() {
            let text = init.text().unwrap_or_default();
            bail!("初始化覆盖上传失败（{status}）：{text}");
        }
        let location = init
            .headers()
            .get("Location")
            .and_then(|v| v.to_str().ok())
            .ok_or_else(|| anyhow!("Google 没有返回上传地址"))?
            .to_string();
        let file = File::open(src)?;
        let reader = ProgressReader::new(file, move |done| progress(done, size));
        let resp = self
            .http()?
            .put(&location)
            .header("Content-Type", &mime)
            .header("Content-Length", size.to_string())
            .body(reqwest::blocking::Body::new(reader))
            .send()
            .context("覆盖上传失败")?;
        let status = resp.status();
        let text = resp.text()?;
        if !status.is_success() {
            bail!("覆盖上传失败（{status}）：{text}");
        }
        serde_json::from_str(&text).with_context(|| format!("解析上传结果失败: {text}"))
    }

    /// 找到（或创建）某个父目录下的同名文件夹。
    pub fn ensure_folder(&self, parent: &str, name: &str) -> Result<DriveEntry> {
        if let Some(entry) = self.find_child(parent, name)? {
            if entry.is_folder() {
                return Ok(entry);
            }
        }
        self.create_folder(parent, name)
    }
}

struct ProgressReader<R, F> {
    inner: R,
    callback: F,
    done: u64,
}

impl<R, F> ProgressReader<R, F>
where
    F: FnMut(u64),
{
    fn new(inner: R, callback: F) -> Self {
        Self {
            inner,
            callback,
            done: 0,
        }
    }
}

impl<R: Read, F: FnMut(u64)> Read for ProgressReader<R, F> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = self.inner.read(buf)?;
        if n > 0 {
            self.done += n as u64;
            (self.callback)(self.done);
        }
        Ok(n)
    }
}

#[allow(dead_code)]
fn write_all(mut w: impl Write, data: &[u8]) -> std::io::Result<()> {
    w.write_all(data)
}
