use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;

/// CloudLens 不再内置公共 OAuth 客户端。用户通过「OAuth 配置教程」创建自己的
/// Google Cloud 桌面应用 OAuth 客户端，并导入 client_secret.json。
pub const DEFAULT_GOOGLE_CLIENT_ID: &str = "";
pub const DEFAULT_GOOGLE_CLIENT_SECRET: &str = "";

pub fn effective_google_client(settings: &Settings) -> (String, String) {
    let client_id = if settings.client_id.trim().is_empty() {
        std::env::var("CLOUDLENS_GOOGLE_CLIENT_ID")
            .unwrap_or_else(|_| DEFAULT_GOOGLE_CLIENT_ID.to_string())
    } else {
        settings.client_id.trim().to_string()
    };
    let client_secret = if settings.client_secret.trim().is_empty() {
        std::env::var("CLOUDLENS_GOOGLE_CLIENT_SECRET")
            .unwrap_or_else(|_| DEFAULT_GOOGLE_CLIENT_SECRET.to_string())
    } else {
        settings.client_secret.trim().to_string()
    };
    (client_id, client_secret)
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub client_id: String,
    pub client_secret: String,
    pub accounts: Vec<Account>,
    pub active_account: Option<String>,
    pub refresh_interval_secs: u64,
    pub mount: MountSettings,
    pub ui: UiSettings,
    pub sync: SyncSettings,
    pub proxy: String,
    /// 配置结构版本。旧版本没有这个字段时按 0 处理，用来做一次性迁移。
    pub schema_version: Option<u32>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            client_id: String::new(),
            client_secret: String::new(),
            accounts: Vec::new(),
            active_account: None,
            refresh_interval_secs: 300,
            mount: MountSettings::default(),
            ui: UiSettings::default(),
            sync: SyncSettings::default(),
            proxy: String::new(),
            schema_version: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct MountSettings {
    pub drive_letter: String,
    pub auto_mount: bool,
    pub read_only: bool,
}

impl Default for MountSettings {
    fn default() -> Self {
        Self {
            drive_letter: "X:".into(),
            auto_mount: true,
            read_only: true,
        }
    }
}

/// 当前配置结构版本。
pub const SETTINGS_SCHEMA_VERSION: u32 = 2;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct UiSettings {
    pub theme: String,
    pub language: String,
    pub minimize_to_tray: bool,
    pub launch_at_startup: bool,
    /// 上传完成后弹出自绘桌面通知。
    pub notify_upload_done: bool,
    /// 通知出现时播放提示音。
    pub notify_sound: bool,
}

impl Default for UiSettings {
    fn default() -> Self {
        Self {
            theme: "system".into(),
            language: "zh".into(),
            minimize_to_tray: true,
            launch_at_startup: false,
            notify_upload_done: true,
            notify_sound: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Account {
    pub id: String,
    pub email: String,
    pub name: String,
    pub picture: Option<String>,
    pub added_at: i64,
}

/// 本地 → 云端的自动同步设置。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct SyncSettings {
    pub enabled: bool,
    /// 要同步的本地目录。
    pub local_dir: String,
    /// 云端目标文件夹名称（不存在会自动创建）。
    pub remote_folder: String,
    /// 扫描间隔（秒）。
    pub interval_secs: u64,
}

impl Default for SyncSettings {
    fn default() -> Self {
        Self {
            enabled: false,
            local_dir: default_sync_dir().to_string_lossy().to_string(),
            remote_folder: "CloudLens 同步".into(),
            interval_secs: 60,
        }
    }
}

/// Microsoft Store 版：安装目录里有 store.marker。
/// Store 政策不允许应用自带/自动安装内核驱动（WinFsp），Store 版只引导用户手动安装。
pub fn is_store_build() -> bool {
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|dir| dir.join("store.marker").exists()))
        .unwrap_or(false)
}

pub fn app_data_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("CLOUDLENS_DATA_DIR") {
        if !dir.trim().is_empty() {
            let path = PathBuf::from(dir);
            let _ = fs::create_dir_all(&path);
            return path;
        }
    }
    let dir = dirs::data_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("CloudLens");
    let _ = fs::create_dir_all(&dir);
    dir
}

/// 用户可见的工作区目录（默认同步目录），例如 `C:\Users\你\CloudLens`。
pub fn workspace_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("CLOUDLENS_WORKSPACE_DIR") {
        if !dir.trim().is_empty() {
            let path = PathBuf::from(dir);
            let _ = fs::create_dir_all(&path);
            return path;
        }
    }
    let dir = dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("CloudLens");
    let _ = fs::create_dir_all(&dir);
    dir
}

fn default_sync_dir() -> PathBuf {
    workspace_dir()
}

pub fn sync_state_path() -> PathBuf {
    app_data_dir().join("sync-state.json")
}

pub fn settings_path() -> PathBuf {
    app_data_dir().join("settings.json")
}

pub fn port_path() -> PathBuf {
    app_data_dir().join("engine.port")
}

pub fn log_path() -> PathBuf {
    app_data_dir().join("engine.log")
}

pub fn load_settings() -> Settings {
    let path = settings_path();
    let mut settings = match fs::read_to_string(&path) {
        Ok(text) => serde_json::from_str(&text).unwrap_or_default(),
        Err(_) => Settings::default(),
    };

    // v1 → v2：旧版本从来没有提供过「自动挂载」开关，配置里的 false 只是
    // 默认值而不是用户选择。升级后统一开启，之后用户再手动关掉就会保留。
    if settings.schema_version.unwrap_or(0) < SETTINGS_SCHEMA_VERSION {
        settings.mount.auto_mount = true;
        settings.schema_version = Some(SETTINGS_SCHEMA_VERSION);
        let _ = save_settings(&settings);
    }
    settings
}

pub fn save_settings(settings: &Settings) -> Result<()> {
    let path = settings_path();
    let tmp = path.with_extension("json.tmp");
    let text = serde_json::to_string_pretty(settings)?;
    fs::write(&tmp, text).with_context(|| format!("write {}", tmp.display()))?;
    fs::rename(&tmp, &path).with_context(|| format!("rename {}", path.display()))?;
    Ok(())
}
