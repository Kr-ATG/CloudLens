use crate::auth::start_auth;
use crate::config::{Account, MountSettings, Settings, SyncSettings, UiSettings};
use crate::google::{FileItem, QuotaInfo};
use crate::mount::MountStatus;
use crate::office::{self, DocContent, DocKind, OpenedDoc};
use crate::shell;
use crate::state::AppState;
use crate::transfers::Transfer;
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::path::PathBuf;
use tower_http::cors::CorsLayer;

pub struct ApiError(anyhow::Error);

impl<E> From<E> for ApiError
where
    E: Into<anyhow::Error>,
{
    fn from(err: E) -> Self {
        Self(err.into())
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let message = format!("{:#}", self.0);
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "error": message })),
        )
            .into_response()
    }
}

type ApiResult<T> = Result<Json<T>, ApiError>;

async fn blocking<T, F>(f: F) -> Result<T, ApiError>
where
    T: Send + 'static,
    F: FnOnce() -> anyhow::Result<T> + Send + 'static,
{
    let (tx, rx) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let _ = tx.send(f());
    });
    match rx.await {
        Ok(Ok(value)) => Ok(value),
        Ok(Err(err)) => Err(ApiError(err)),
        Err(err) => Err(ApiError(anyhow::anyhow!("后台任务失败：{err}"))),
    }
}

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/api/health", get(health))
        .route("/api/settings", get(get_settings).put(update_settings))
        .route("/api/accounts", get(list_accounts))
        .route("/api/accounts/{id}/activate", post(activate_account))
        .route("/api/accounts/{id}", axum::routing::delete(remove_account))
        .route("/api/auth/start", post(start_login))
        .route("/api/auth/status", get(auth_status))
        .route("/api/client/import", post(import_client))
        .route("/api/quota", get(quota))
        .route("/api/files", get(list_files))
        .route("/api/files/folder", post(create_folder))
        .route("/api/files/{id}", get(get_file))
        .route("/api/files/{id}/rename", post(rename_file))
        .route("/api/files/{id}/trash", post(trash_file))
        .route("/api/transfers", get(list_transfers))
        .route("/api/transfers/upload", post(upload_file))
        .route("/api/transfers/download", post(download_file))
        .route("/api/transfers/clear", post(clear_transfers))
        .route("/api/transfers/upload-tree", post(upload_tree))
        .route("/api/mount", get(mount_status))
        .route("/api/mount/start", post(mount_start))
        .route("/api/mount/stop", post(mount_stop))
        .route("/api/office/open", post(office_open))
        .route("/api/office/create", post(office_create))
        .route("/api/office/save", post(office_save))
        .route("/api/office/recent", get(office_recent))
        .route("/api/office/local", get(office_local))
        .route("/api/office/close", post(office_close))
        .route("/api/office/slides/add", post(office_slide_add))
        .route("/api/office/slides/delete", post(office_slide_delete))
        .route("/api/office/slides/move", post(office_slide_move))
        .route("/api/sync/status", get(sync_status))
        .route("/api/sync/run", post(sync_run))
        .route("/api/sync/reset", post(sync_reset))
        .route("/api/shell/status", get(shell_status))
        .route("/api/shell/menu", post(shell_menu))
        .route("/api/shell/open", post(shell_open))
        .route("/api/shell/upload", post(shell_upload))
        .route("/api/shell/set-sync", post(shell_set_sync))
        .route("/api/shell/pending", get(shell_pending))
        .route("/api/shell/ack", post(shell_ack))
        .route("/api/tray/poll", get(tray_poll))
        .route("/api/winfsp/install", post(winfsp_install))
        .route("/api/google/create", post(google_create))
        .route("/api/google/convert", post(google_convert))
        .layer(CorsLayer::permissive())
        .with_state(state)
}

async fn health(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    let winfsp = std::path::Path::new(r"C:\Program Files (x86)\WinFsp\bin\winfsp-x64.dll")
        .exists()
        || std::path::Path::new(r"C:\Program Files\WinFsp\bin\winfsp-x64.dll").exists();
    let settings = state.settings();
    Ok(Json(json!({
        "ok": true,
        "version": env!("CARGO_PKG_VERSION"),
        "winfsp_installed": winfsp,
        "has_account": !settings.accounts.is_empty(),
        "time": chrono::Utc::now().timestamp(),
    })))
}

async fn get_settings(State(state): State<AppState>) -> ApiResult<Settings> {
    Ok(Json(state.settings()))
}

#[derive(Debug, Deserialize)]
struct SettingsPatch {
    client_id: Option<String>,
    client_secret: Option<String>,
    refresh_interval_secs: Option<u64>,
    mount: Option<MountSettings>,
    ui: Option<UiSettings>,
    sync: Option<SyncSettings>,
    proxy: Option<String>,
}

async fn update_settings(
    State(state): State<AppState>,
    Json(patch): Json<SettingsPatch>,
) -> ApiResult<Settings> {
    let updated = state.update_settings(|s| {
        if let Some(v) = patch.client_id {
            s.client_id = v.trim().to_string();
        }
        if let Some(v) = patch.client_secret {
            s.client_secret = v.trim().to_string();
        }
        if let Some(v) = patch.refresh_interval_secs {
            s.refresh_interval_secs = v.max(30);
        }
        if let Some(v) = patch.mount {
            s.mount = v;
        }
        if let Some(v) = patch.ui {
            s.ui = v;
        }
        if let Some(v) = patch.sync {
            s.sync = v;
        }
        if let Some(v) = patch.proxy {
            s.proxy = v;
        }
    })?;
    if updated.sync.enabled {
        state.sync().restart(state.clone());
    } else {
        state.sync().stop();
    }
    Ok(Json(updated))
}

#[derive(Serialize)]
struct AccountsResponse {
    accounts: Vec<Account>,
    active: Option<String>,
}

async fn list_accounts(State(state): State<AppState>) -> ApiResult<AccountsResponse> {
    let s = state.settings();
    Ok(Json(AccountsResponse {
        accounts: s.accounts,
        active: s.active_account,
    }))
}

async fn activate_account(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<serde_json::Value> {
    state.activate(&id)?;
    Ok(Json(json!({ "ok": true })))
}

async fn remove_account(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<serde_json::Value> {
    state.remove_account(&id)?;
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct StartLoginBody {
    client_id: Option<String>,
    client_secret: Option<String>,
}

async fn start_login(
    State(state): State<AppState>,
    Json(body): Json<StartLoginBody>,
) -> ApiResult<serde_json::Value> {
    let settings = state.settings();
    let (default_id, default_secret) = crate::config::effective_google_client(&settings);
    let client_id = body
        .client_id
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(default_id);
    let client_secret = body.client_secret.unwrap_or(default_secret);
    if client_id.trim().is_empty() || client_secret.trim().is_empty() {
        return Err(ApiError(anyhow::anyhow!(
            "还没有配置 OAuth 客户端。请先打开「OAuth 配置教程」，创建并导入 client_secret.json。"
        )));
    }
    let url = start_auth(state.clone(), client_id, client_secret)?;
    Ok(Json(json!({ "auth_url": url })))
}

async fn auth_status(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    Ok(Json(json!(state.auth_status())))
}

#[derive(Debug, Deserialize)]
struct ClientImportBody {
    client_id: String,
    client_secret: String,
}

async fn import_client(
    State(state): State<AppState>,
    Json(body): Json<ClientImportBody>,
) -> ApiResult<serde_json::Value> {
    if body.client_id.trim().is_empty() || body.client_secret.trim().is_empty() {
        return Err(ApiError(anyhow::anyhow!(
            "client_secret.json 里缺少 client_id 或 client_secret"
        )));
    }
    state.update_settings(|s| {
        s.client_id = body.client_id.trim().to_string();
        s.client_secret = body.client_secret.trim().to_string();
    })?;
    Ok(Json(json!({ "ok": true })))
}

async fn quota(State(state): State<AppState>) -> ApiResult<QuotaInfo> {
    let client = state.drive(None)?;
    let q = blocking(move || client.about()).await?;
    Ok(Json(q))
}

#[derive(Debug, Deserialize)]
struct FilesQuery {
    parent: Option<String>,
    page_token: Option<String>,
    q: Option<String>,
}

#[derive(Serialize)]
struct FilesResponse {
    items: Vec<FileItem>,
    next_page_token: Option<String>,
}

async fn list_files(
    State(state): State<AppState>,
    Query(query): Query<FilesQuery>,
) -> ApiResult<FilesResponse> {
    let client = state.drive(None)?;
    let parent = query.parent.unwrap_or_else(|| "root".to_string());
    let page_token = query.page_token;
    let drive_query = query.q.map(|q| {
        format!(
            "name contains '{}' and trashed = false",
            q.replace('\\', "\\\\").replace('\'', "\\'")
        )
    });
    let page = blocking(move || {
        client.list(&parent, drive_query.as_deref(), page_token.as_deref(), 200)
    })
    .await?;
    Ok(Json(FilesResponse {
        items: page.files.iter().map(FileItem::from).collect(),
        next_page_token: page.next_page_token,
    }))
}

async fn get_file(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<FileItem> {
    let client = state.drive(None)?;
    let entry = blocking(move || client.get(&id)).await?;
    Ok(Json(FileItem::from(&entry)))
}

#[derive(Debug, Deserialize)]
struct FolderBody {
    parent: String,
    name: String,
}

async fn create_folder(
    State(state): State<AppState>,
    Json(body): Json<FolderBody>,
) -> ApiResult<FileItem> {
    let client = state.drive(None)?;
    let entry = blocking(move || client.create_folder(&body.parent, &body.name)).await?;
    Ok(Json(FileItem::from(&entry)))
}

#[derive(Debug, Deserialize)]
struct RenameBody {
    name: String,
}

async fn rename_file(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(body): Json<RenameBody>,
) -> ApiResult<FileItem> {
    let client = state.drive(None)?;
    let entry = blocking(move || client.rename(&id, &body.name)).await?;
    Ok(Json(FileItem::from(&entry)))
}

async fn trash_file(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<serde_json::Value> {
    let client = state.drive(None)?;
    blocking(move || client.trash(&id)).await?;
    Ok(Json(json!({ "ok": true })))
}

async fn list_transfers(State(state): State<AppState>) -> ApiResult<Vec<Transfer>> {
    Ok(Json(state.transfers().list()))
}

async fn clear_transfers(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    state.transfers().clear_finished();
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct UploadBody {
    parent: String,
    path: String,
}

async fn upload_file(
    State(state): State<AppState>,
    Json(body): Json<UploadBody>,
) -> ApiResult<serde_json::Value> {
    let client = state.drive(None)?;
    let id = state
        .transfers()
        .start_upload(client, body.parent, PathBuf::from(body.path));
    Ok(Json(json!({ "id": id })))
}

#[derive(Debug, Deserialize)]
struct DownloadBody {
    file_id: String,
    file_name: String,
    path: String,
    #[serde(default)]
    size: u64,
}

async fn download_file(
    State(state): State<AppState>,
    Json(body): Json<DownloadBody>,
) -> ApiResult<serde_json::Value> {
    let client = state.drive(None)?;
    let id = state.transfers().start_download(
        client,
        body.file_id,
        body.file_name,
        PathBuf::from(body.path),
        body.size,
    );
    Ok(Json(json!({ "id": id })))
}

async fn mount_status(State(state): State<AppState>) -> ApiResult<MountStatus> {
    Ok(Json(state.mounts().lock().status()))
}

#[derive(Debug, Deserialize, Default)]
struct MountBody {
    drive_letter: Option<String>,
}

async fn mount_start(
    State(state): State<AppState>,
    Json(body): Json<MountBody>,
) -> ApiResult<MountStatus> {
    let settings = state.settings();
    let account = settings
        .active_account
        .clone()
        .ok_or_else(|| anyhow::anyhow!("还没有登录 Google 账号"))?;
    let drive = body
        .drive_letter
        .unwrap_or_else(|| settings.mount.drive_letter.clone());
    let (client_id, client_secret) = crate::config::effective_google_client(&settings);
    let status = blocking(move || {
        state
            .mounts()
            .lock()
            .start(&account, &client_id, &client_secret, &drive)
    })
    .await?;
    Ok(Json(status))
}

async fn mount_stop(State(state): State<AppState>) -> ApiResult<MountStatus> {
    let status = state.mounts().lock().stop()?;
    Ok(Json(status))
}

// ---------------------------------------------------------------------------
// Office 文档
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize)]
struct OfficeOpenBody {
    path: Option<String>,
    file_id: Option<String>,
    name: Option<String>,
    parent: Option<String>,
}

async fn office_open(
    State(state): State<AppState>,
    Json(body): Json<OfficeOpenBody>,
) -> ApiResult<OpenedDoc> {
    let local = body
        .path
        .as_ref()
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty());
    if let Some(path) = local {
        let office = state.office().clone();
        let doc = blocking(move || office.open_local(std::path::Path::new(&path), None, None)).await?;
        return Ok(Json(doc));
    }

    let file_id = body
        .file_id
        .ok_or_else(|| anyhow::anyhow!("缺少 path 或 file_id"))?;
    // 同一个云端文件已经打开时直接复用会话，避免覆盖未保存的修改。
    if let Some(existing) = state.office().find_by_file_id(&file_id) {
        return Ok(Json(existing));
    }
    let name = body
        .name
        .filter(|n| !n.trim().is_empty())
        .unwrap_or_else(|| "未命名.docx".to_string());
    let kind = DocKind::from_name(&name)
        .ok_or_else(|| anyhow::anyhow!("只支持 .docx / .xlsx / .pptx 文档，当前文件：{name}"))?;
    let safe_name = office::sanitize_file_name(&name, kind.extension());
    let dest = crate::config::office_cache_dir()
        .join(&file_id)
        .join(&safe_name);

    let client = state.drive(None)?;
    let dest_for_download = dest.clone();
    let fid = file_id.clone();
    blocking(move || -> anyhow::Result<()> {
        if let Some(parent) = dest_for_download.parent() {
            std::fs::create_dir_all(parent)?;
        }
        // 每次打开都从云端取最新版本；已经打开的会话在上面直接复用了。
        client.download_to(&fid, &dest_for_download, |_, _| {})?;
        Ok(())
    })
    .await?;

    let office = state.office().clone();
    let parent = body.parent.clone();
    let doc = blocking(move || office.open_local(&dest, Some(file_id), parent)).await?;
    Ok(Json(doc))
}

#[derive(Debug, Deserialize)]
struct OfficeCreateBody {
    kind: DocKind,
    name: String,
    parent: Option<String>,
    #[serde(default)]
    upload: bool,
}

async fn office_create(
    State(state): State<AppState>,
    Json(body): Json<OfficeCreateBody>,
) -> ApiResult<serde_json::Value> {
    let office = state.office().clone();
    let dir = crate::config::documents_dir();
    let kind = body.kind;
    let name = body.name;
    let doc = blocking(move || office.create(kind, &name, &dir)).await?;

    if !body.upload {
        return Ok(Json(json!({ "doc": doc, "uploaded": false })));
    }
    let state_for_upload = state.clone();
    let mut doc_for_upload = doc.clone();
    doc_for_upload.parent = body.parent.clone();
    let result = blocking(move || upload_document(&state_for_upload, &doc_for_upload)).await;
    match result {
        Ok(remote_id) => {
            let latest = state.office().get(&doc.doc_id).unwrap_or(doc);
            Ok(Json(json!({ "doc": latest, "uploaded": true, "remote_id": remote_id })))
        }
        Err(err) => Ok(Json(json!({
            "doc": doc,
            "uploaded": false,
            "upload_error": format!("{:#}", err.0),
        }))),
    }
}

#[derive(Debug, Deserialize)]
struct OfficeSaveBody {
    doc_id: String,
    content: DocContent,
    #[serde(default)]
    upload: bool,
}

async fn office_save(
    State(state): State<AppState>,
    Json(body): Json<OfficeSaveBody>,
) -> ApiResult<serde_json::Value> {
    let office = state.office().clone();
    let doc_id = body.doc_id;
    let content = body.content;
    let doc = blocking(move || office.save(&doc_id, content)).await?;

    if !body.upload {
        return Ok(Json(json!({ "doc": doc, "uploaded": false })));
    }
    let state_for_upload = state.clone();
    let doc_for_upload = doc.clone();
    let result = blocking(move || upload_document(&state_for_upload, &doc_for_upload)).await;
    match result {
        Ok(remote_id) => {
            let latest = state.office().get(&doc.doc_id).unwrap_or(doc);
            Ok(Json(json!({ "doc": latest, "uploaded": true, "remote_id": remote_id })))
        }
        Err(err) => Ok(Json(json!({
            "doc": doc,
            "uploaded": false,
            "upload_error": format!("{:#}", err.0),
        }))),
    }
}

fn upload_document(state: &AppState, doc: &OpenedDoc) -> anyhow::Result<String> {
    let client = state.drive(None)?;
    let path = PathBuf::from(&doc.local_path);
    let parent = doc.parent.clone().unwrap_or_else(|| "root".to_string());
    let entry = match doc.file_id.clone() {
        Some(file_id) => match client.upload_replace(&file_id, &path, |_, _| {}) {
            Ok(entry) => entry,
            Err(_) => client.upload_from(&parent, &path, |_, _| {})?,
        },
        None => client.upload_from(&parent, &path, |_, _| {})?,
    };
    state
        .office()
        .mark_synced(&doc.doc_id, entry.id.clone(), Some(parent))?;
    Ok(entry.id)
}

async fn office_recent(State(state): State<AppState>) -> ApiResult<Vec<office::DocSummary>> {
    Ok(Json(state.office().recent()))
}

#[derive(Debug, Deserialize)]
struct DocIdBody {
    doc_id: String,
}

async fn office_close(
    State(state): State<AppState>,
    Json(body): Json<DocIdBody>,
) -> ApiResult<serde_json::Value> {
    state.office().close(&body.doc_id);
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct SlideAddBody {
    doc_id: String,
    #[serde(default)]
    after: Option<usize>,
}

async fn office_slide_add(
    State(state): State<AppState>,
    Json(body): Json<SlideAddBody>,
) -> ApiResult<OpenedDoc> {
    let office = state.office().clone();
    let doc_id = body.doc_id;
    let after = body.after.unwrap_or(0);
    let doc = blocking(move || {
        office.pptx_mutate(&doc_id, |pkg, deck| {
            crate::office::pptx::add_slide(pkg, deck, after)
        })
    })
    .await?;
    Ok(Json(doc))
}

#[derive(Debug, Deserialize)]
struct SlideDeleteBody {
    doc_id: String,
    index: usize,
}

async fn office_slide_delete(
    State(state): State<AppState>,
    Json(body): Json<SlideDeleteBody>,
) -> ApiResult<OpenedDoc> {
    let office = state.office().clone();
    let doc_id = body.doc_id;
    let index = body.index;
    let doc = blocking(move || {
        office.pptx_mutate(&doc_id, |pkg, deck| {
            crate::office::pptx::delete_slide(pkg, deck, index)
        })
    })
    .await?;
    Ok(Json(doc))
}

#[derive(Debug, Deserialize)]
struct SlideMoveBody {
    doc_id: String,
    from: usize,
    to: usize,
}

async fn office_slide_move(
    State(state): State<AppState>,
    Json(body): Json<SlideMoveBody>,
) -> ApiResult<OpenedDoc> {
    let office = state.office().clone();
    let doc_id = body.doc_id;
    let from = body.from;
    let to = body.to;
    let doc = blocking(move || {
        office.pptx_mutate(&doc_id, |pkg, deck| {
            crate::office::pptx::move_slide(pkg, deck, from, to)
        })
    })
    .await?;
    Ok(Json(doc))
}

// ---------------------------------------------------------------------------
// 自动同步
// ---------------------------------------------------------------------------

async fn sync_status(State(state): State<AppState>) -> ApiResult<crate::sync::SyncStatus> {
    Ok(Json(state.sync().status()))
}

async fn sync_run(State(state): State<AppState>) -> ApiResult<crate::sync::SyncStatus> {
    let state_for_task = state.clone();
    let status = blocking(move || state_for_task.sync().run_now(state_for_task.clone())).await?;
    Ok(Json(status))
}

async fn sync_reset(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    state.sync().reset_history();
    Ok(Json(json!({ "ok": true })))
}

// ---------------------------------------------------------------------------
// 资源管理器右键菜单
// ---------------------------------------------------------------------------

async fn shell_status(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    Ok(Json(json!({
        "menu": shell::status(),
        "sync": state.sync().status(),
        "pending": shell::pending(),
    })))
}

#[derive(Debug, Deserialize)]
struct ShellMenuBody {
    install: bool,
}

async fn shell_menu(
    State(_state): State<AppState>,
    Json(body): Json<ShellMenuBody>,
) -> ApiResult<shell::MenuStatus> {
    let status = if body.install {
        shell::install_menu()?
    } else {
        shell::uninstall_menu()?
    };
    Ok(Json(status))
}

#[derive(Debug, Deserialize)]
struct ShellPathBody {
    path: String,
}

async fn shell_open(
    State(_state): State<AppState>,
    Json(body): Json<ShellPathBody>,
) -> ApiResult<serde_json::Value> {
    shell::push_open(&body.path);
    shell::focus_app_window();
    Ok(Json(json!({ "ok": true })))
}

async fn shell_upload(
    State(state): State<AppState>,
    Json(body): Json<ShellPathBody>,
) -> ApiResult<serde_json::Value> {
    let client = state.drive(None)?;
    let path = PathBuf::from(&body.path);
    if !path.exists() {
        return Err(ApiError(anyhow::anyhow!("路径不存在：{}", body.path)));
    }
    let id = state
        .transfers()
        .start_upload_tree(client, "root".to_string(), path);
    Ok(Json(json!({ "id": id })))
}

async fn shell_pending(State(_state): State<AppState>) -> ApiResult<shell::PendingQueue> {
    Ok(Json(shell::pending()))
}

/// 「设置为自动同步」：把所在文件夹设为同步目录并开启自动同步。
#[derive(Debug, Deserialize)]
struct ShellSyncBody {
    path: String,
}

async fn shell_set_sync(
    State(state): State<AppState>,
    Json(body): Json<ShellSyncBody>,
) -> ApiResult<serde_json::Value> {
    let path = std::path::PathBuf::from(&body.path);
    let dir = if path.is_dir() {
        path
    } else {
        path.parent()
            .map(|parent| parent.to_path_buf())
            .unwrap_or_default()
    };
    if dir.as_os_str().is_empty() || !dir.exists() {
        return Err(ApiError(anyhow::anyhow!("找不到要同步的文件夹：{}", body.path)));
    }
    let dir_text = dir.to_string_lossy().to_string();
    state.update_settings(|settings| {
        settings.sync.local_dir = dir_text.clone();
        settings.sync.enabled = true;
    })?;
    state.sync().restart(state.clone());
    crate::tray::push_action("sync_changed");
    Ok(Json(json!({ "ok": true, "dir": dir_text })))
}

#[derive(Debug, Deserialize)]
struct ShellAckBody {
    #[serde(default)]
    opens: Vec<String>,
    #[serde(default)]
    uploads: Vec<String>,
    #[serde(default)]
    syncs: Vec<String>,
    #[serde(default)]
    menus: Vec<Vec<String>>,
}

async fn shell_ack(
    State(_state): State<AppState>,
    Json(body): Json<ShellAckBody>,
) -> ApiResult<serde_json::Value> {
    shell::ack(&body.opens, &body.uploads, &body.syncs, &body.menus);
    Ok(Json(json!({ "ok": true })))
}

/// 托盘菜单里需要 Flutter 执行的动作（打开文档 / 传输中心 / 退出）。
async fn tray_poll(State(_state): State<AppState>) -> ApiResult<serde_json::Value> {
    Ok(Json(json!({ "actions": crate::tray::take_actions() })))
}

/// 以管理员身份静默安装安装目录里的 WinFsp MSI。
async fn winfsp_install(State(_state): State<AppState>) -> ApiResult<serde_json::Value> {
    if crate::config::is_store_build() {
        return Err(ApiError(anyhow::anyhow!(
            "Microsoft Store 版不支持自动安装 WinFsp，请从 winfsp.dev 手动安装"
        )));
    }
    shell::install_winfsp()?;
    Ok(Json(json!({ "ok": true })))
}

// ---------------------------------------------------------------------------
// Google 原生文档（网页编辑器 + Gemini）
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize)]
struct GoogleCreateBody {
    kind: String,
    name: String,
    parent: Option<String>,
}

fn google_mime(kind: &str) -> anyhow::Result<&'static str> {
    match kind {
        "doc" | "document" | "docx" => Ok(crate::google::GOOGLE_DOC),
        "sheet" | "spreadsheet" | "xlsx" => Ok(crate::google::GOOGLE_SHEET),
        "slides" | "presentation" | "pptx" => Ok(crate::google::GOOGLE_SLIDES),
        other => Err(anyhow::anyhow!("不支持的 Google 文档类型：{other}")),
    }
}

async fn google_create(
    State(state): State<AppState>,
    Json(body): Json<GoogleCreateBody>,
) -> ApiResult<FileItem> {
    let mime = google_mime(&body.kind)?;
    let client = state.drive(None)?;
    let parent = body.parent.unwrap_or_else(|| "root".to_string());
    let name = body.name;
    let entry = blocking(move || client.create_google_file(&parent, &name, mime)).await?;
    Ok(Json(FileItem::from(&entry)))
}

#[derive(Debug, Deserialize)]
struct GoogleConvertBody {
    file_id: Option<String>,
    path: Option<String>,
    kind: Option<String>,
}

async fn google_convert(
    State(state): State<AppState>,
    Json(body): Json<GoogleConvertBody>,
) -> ApiResult<FileItem> {
    let kind = body.kind.as_deref().unwrap_or("doc");
    let mime = google_mime(kind)?;
    let client = state.drive(None)?;
    if let Some(file_id) = body.file_id {
        let entry = blocking(move || client.copy_as_google(&file_id, mime)).await?;
        return Ok(Json(FileItem::from(&entry)));
    }
    if let Some(path) = body.path {
        let entry = blocking(move || {
            client.convert_local("root", std::path::Path::new(&path), mime)
        })
        .await?;
        return Ok(Json(FileItem::from(&entry)));
    }
    Err(ApiError(anyhow::anyhow!("缺少 file_id 或 path")))
}

// ---------------------------------------------------------------------------
// 本地文档目录 / 文件夹上传
// ---------------------------------------------------------------------------

#[derive(Debug, Serialize)]
struct LocalDocsResponse {
    dir: String,
    items: Vec<LocalDocItem>,
}

#[derive(Debug, Serialize)]
struct LocalDocItem {
    name: String,
    path: String,
    kind: DocKind,
    size: u64,
    modified: i64,
}

async fn office_local() -> ApiResult<LocalDocsResponse> {
    let dir = crate::config::documents_dir();
    let mut out = Vec::new();
    if let Ok(entries) = std::fs::read_dir(&dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_file() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().to_string();
            let Some(kind) = DocKind::from_name(&name) else {
                continue;
            };
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            let modified = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            out.push(LocalDocItem {
                name,
                path: path.to_string_lossy().to_string(),
                kind,
                size: meta.len(),
                modified,
            });
        }
    }
    out.sort_by(|a, b| b.modified.cmp(&a.modified));
    Ok(Json(LocalDocsResponse {
        dir: dir.to_string_lossy().to_string(),
        items: out,
    }))
}

#[derive(Debug, Deserialize)]
struct UploadTreeBody {
    parent: Option<String>,
    path: String,
}

async fn upload_tree(
    State(state): State<AppState>,
    Json(body): Json<UploadTreeBody>,
) -> ApiResult<serde_json::Value> {
    let client = state.drive(None)?;
    let path = PathBuf::from(&body.path);
    if !path.exists() {
        return Err(ApiError(anyhow::anyhow!("路径不存在：{}", body.path)));
    }
    let parent = body.parent.unwrap_or_else(|| "root".to_string());
    let id = state.transfers().start_upload_tree(client, parent, path);
    Ok(Json(json!({ "id": id })))
}