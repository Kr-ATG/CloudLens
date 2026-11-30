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
    pub proxy: String,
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
            proxy: String::new(),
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
            auto_mount: false,
            read_only: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct UiSettings {
    pub theme: String,
    pub language: String,
    pub minimize_to_tray: bool,
    pub launch_at_startup: bool,
}

impl Default for UiSettings {
    fn default() -> Self {
        Self {
            theme: "system".into(),
            language: "zh".into(),
            minimize_to_tray: true,
            launch_at_startup: false,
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

pub fn app_data_dir() -> PathBuf {
    let dir = dirs::data_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("CloudLens");
    let _ = fs::create_dir_all(&dir);
    dir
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
    match fs::read_to_string(&path) {
        Ok(text) => serde_json::from_str(&text).unwrap_or_default(),
        Err(_) => Settings::default(),
    }
}

pub fn save_settings(settings: &Settings) -> Result<()> {
    let path = settings_path();
    let tmp = path.with_extension("json.tmp");
    let text = serde_json::to_string_pretty(settings)?;
    fs::write(&tmp, text).with_context(|| format!("write {}", tmp.display()))?;
    fs::rename(&tmp, &path).with_context(|| format!("rename {}", path.display()))?;
    Ok(())
}
