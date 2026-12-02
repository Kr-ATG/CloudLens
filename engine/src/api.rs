use crate::auth::start_auth;
use crate::config::{Account, MountSettings, Settings, SyncSettings, UiSettings};
use crate::google::{FileItem, QuotaInfo, ShareInfo};
use crate::mount::MountStatus;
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
        .route("/api/startup", get(get_startup).put(set_startup))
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
        .route("/api/files/{id}/share", get(get_file_share).post(set_file_share))
        .route("/api/transfers", get(list_transfers))
        .route("/api/transfers/upload", post(upload_file))
        .route("/api/transfers/download", post(download_file))
        .route("/api/transfers/clear", post(clear_transfers))
        .route("/api/transfers/upload-tree", post(upload_tree))
        .route("/api/mount", get(mount_status))
        .route("/api/mount/start", post(mount_start))
        .route("/api/mount/stop", post(mount_stop))
        .route("/api/sync/status", get(sync_status))
        .route("/api/sync/run", post(sync_run))
        .route("/api/sync/reset", post(sync_reset))
        .route("/api/shell/status", get(shell_status))
        .route("/api/shell/menu", post(shell_menu))
        .route("/api/shell/upload", post(shell_upload))
        .route("/api/shell/set-sync", post(shell_set_sync))
        .route("/api/shell/pending", get(shell_pending))
        .route("/api/shell/ack", post(shell_ack))
        .route("/api/tray/poll", get(tray_poll))
        .route("/api/quit", post(quit_app))
        .route("/api/winfsp/install", post(winfsp_install))
        .route("/api/google/create", post(google_create))
        .route("/api/google/convert", post(google_convert))
        .layer(CorsLayer::permissive())
        .with_state(state)
}

async fn health(State(state): State<AppState>) -> ApiResult<serde_json::Value> {
    let winfsp = crate::mount::winfsp_installed();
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
) -> ApiResult<Settings> {    let updated = state.update_settings(|s| {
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

async fn get_startup() -> ApiResult<crate::startup::StartupStatus> {
    Ok(Json(crate::startup::status()))
}

#[derive(Debug, Deserialize)]
struct StartupPatch {
    enabled: bool,
}

async fn set_startup(
    State(state): State<AppState>,
    Json(patch): Json<StartupPatch>,
) -> ApiResult<crate::startup::StartupStatus> {
    let status = blocking(move || crate::startup::set(patch.enabled)).await?;
    let enabled = status.enabled;
    let _ = state.update_settings(|s| s.ui.launch_at_startup = enabled);
    Ok(Json(status))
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

async fn get_file_share(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<ShareInfo> {
    let client = state.drive(None)?;
    let info = blocking(move || client.share_info(&id)).await?;
    Ok(Json(info))
}

#[derive(Debug, Deserialize)]
struct ShareBody {
    enabled: bool,
    #[serde(default)]
    role: Option<String>,
}

async fn set_file_share(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(body): Json<ShareBody>,
) -> ApiResult<ShareInfo> {
    let client = state.drive(None)?;
    let role = body.role.unwrap_or_else(|| "reader".to_string());
    let info = blocking(move || client.set_link_sharing(&id, body.enabled, &role)).await?;
    Ok(Json(info))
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
    shell::ack(&body.uploads, &body.syncs, &body.menus);
    Ok(Json(json!({ "ok": true })))
}

/// 托盘菜单里需要 Flutter 执行的动作（传输中心 / 退出）。
async fn tray_poll(State(_state): State<AppState>) -> ApiResult<serde_json::Value> {
    Ok(Json(json!({ "actions": crate::tray::take_actions() })))
}

/// 优雅退出：先让托盘线程删除图标，再结束进程。
async fn quit_app(State(_state): State<AppState>) -> ApiResult<serde_json::Value> {
    crate::tray::quit();
    Ok(Json(json!({ "ok": true })))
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
// 文件夹上传
// ---------------------------------------------------------------------------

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