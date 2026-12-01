//! Windows 资源管理器右键菜单集成。
//!
//! Windows 11 的新版右键菜单只接受带包标识（MSIX）的应用扩展，未打包的桌面程序
//! 注册的动词会出现在「显示更多选项」（Shift + 右键）里——这是系统限制，不是
//! CloudLens 的取舍。这里把菜单注册到 HKCU，无需管理员权限，安装 / 卸载即时生效。

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};

use crate::config;

pub const VERB_UPLOAD: &str = "CloudLens.Upload";
pub const VERB_SYNC: &str = "CloudLens.Sync";
/// 旧版本的单入口，升级时清理。
pub const VERB_MENU: &str = "CloudLens.Menu";

pub const VERB_OPEN: &str = "CloudLens.Open";

/// 旧版本为 Office 扩展名注册过「打开并编辑」，升级时清理。
pub const OFFICE_EXTENSIONS: &[&str] = &[
    "docx", "docm", "xlsx", "xlsm", "pptx", "pptm",
];

#[derive(Debug, Clone, Serialize)]
pub struct MenuStatus {
    pub installed: bool,
    pub open_installed: bool,
    pub app_running: bool,
    pub engine_exe: String,
    pub app_exe: String,
    pub win11_note: String,
}

pub fn engine_exe() -> PathBuf {
    std::env::current_exe().unwrap_or_else(|_| PathBuf::from("cloudlens-engine.exe"))
}

pub fn app_exe() -> PathBuf {
    engine_exe().with_file_name("cloudlens.exe")
}

fn command_line(exe: &Path, args: &str) -> String {
    format!("\"{}\" {args}", exe.to_string_lossy())
}

fn set_verb(root: &str, verb: &str, label: &str, command: &str, icon: &Path, multi: &str) -> Result<()> {
    let path = format!(r"Software\Classes\{root}\shell\{verb}");
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    let (key, _) = hkcu
        .create_subkey(&path)
        .with_context(|| format!("写入注册表 {path} 失败"))?;
    key.set_value("", &label.to_string())?;
    key.set_value("Icon", &format!("{},0", icon.to_string_lossy()))?;
    key.set_value("MultiSelectModel", &multi.to_string())?;
    key.set_value("Position", &"top".to_string())?;
    let (cmd, _) = key.create_subkey("command")?;
    cmd.set_value("", &command.to_string())?;
    Ok(())
}

fn delete_verb(root: &str, verb: &str) -> Result<()> {
    let path = format!(r"Software\Classes\{root}\shell\{verb}");
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    match hkcu.delete_subkey_all(&path) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(err) => Err(err).with_context(|| format!("删除注册表 {path} 失败")),
    }
}

pub fn install_menu() -> Result<MenuStatus> {
    let engine = engine_exe();
    let app = app_exe();
    let icon = if app.exists() { app.clone() } else { engine.clone() };
    let upload = command_line(&engine, "--shell-upload \"%1\"");
    let upload_background = command_line(&engine, "--shell-upload \"%V\"");
    let sync = command_line(&engine, "--shell-sync \"%1\"");

    // 两个独立的右键菜单项：上传到云盘 / 设置为自动同步
    for root in ["*", "Directory", "Drive"] {
        set_verb(root, VERB_UPLOAD, "上传到 CloudLens 云盘", &upload, &icon, "Document")?;
    }
    set_verb(
        "Directory\\Background",
        VERB_UPLOAD,
        "上传此文件夹到 CloudLens 云盘",
        &upload_background,
        &icon,
        "Single",
    )?;
    for root in ["*", "Directory", "Directory\\Background", "Drive"] {
        set_verb(root, VERB_SYNC, "设置为自动同步", &sync, &icon, "Document")?;
    }

    // 清理旧版本的单入口 / 打开动词
    for root in ["*", "Directory", "Directory\\Background", "Drive"] {
        let _ = delete_verb(root, VERB_MENU);
    }
    for ext in OFFICE_EXTENSIONS {
        let _ = delete_verb(&format!("SystemFileAssociations\\.{ext}"), VERB_OPEN);
    }
    Ok(status())
}

pub fn uninstall_menu() -> Result<MenuStatus> {
    for root in ["*", "Directory", "Directory\\Background", "Drive"] {
        delete_verb(root, VERB_UPLOAD)?;
        let _ = delete_verb(root, VERB_SYNC);
        let _ = delete_verb(root, VERB_MENU);
    }
    for ext in OFFICE_EXTENSIONS {
        let _ = delete_verb(&format!("SystemFileAssociations\\.{ext}"), VERB_OPEN);
    }
    Ok(status())
}
pub fn status() -> MenuStatus {
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    let upload_key = format!(r"Software\Classes\*\shell\{VERB_UPLOAD}");
    let sync_key = format!(r"Software\Classes\*\shell\{VERB_SYNC}");
    let installed = hkcu.open_subkey(&upload_key).is_ok();
    let sync_installed = hkcu.open_subkey(&sync_key).is_ok();
    MenuStatus {
        installed,
        open_installed: sync_installed,
        app_running: is_app_running(),
        engine_exe: engine_exe().to_string_lossy().to_string(),
        app_exe: app_exe().to_string_lossy().to_string(),
        win11_note: "Windows 11 会把桌面程序的入口放在「显示更多选项」里（Shift + 右键可直接展开）；MSIX 版会直接出现在新版菜单里。点开「CloudLens 云镜」后是我们自绘的操作面板。"
            .to_string(),
    }
}

// ---------------------------------------------------------------------------
// 待处理队列：应用没运行时，右键命令先把请求记下来，等应用启动后处理
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PendingQueue {
    #[serde(default)]
    pub opens: Vec<String>,
    #[serde(default)]
    pub uploads: Vec<String>,
    #[serde(default)]
    pub syncs: Vec<String>,
    /// 应用没运行时积压的「CloudLens 云镜」面板请求（每组是选中的路径）。
    #[serde(default)]
    pub menus: Vec<Vec<String>>,
}

fn queue_path() -> PathBuf {
    config::app_data_dir().join("shell-queue.json")
}

fn load_queue() -> PendingQueue {
    std::fs::read_to_string(queue_path())
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok())
        .unwrap_or_default()
}

fn save_queue(queue: &PendingQueue) {
    if let Ok(text) = serde_json::to_string_pretty(queue) {
        let _ = std::fs::write(queue_path(), text);
    }
}

static QUEUE: LazyLock<Mutex<PendingQueue>> = LazyLock::new(|| Mutex::new(load_queue()));

pub fn pending() -> PendingQueue {
    match QUEUE.lock() {
        Ok(queue) => queue.clone(),
        Err(_) => PendingQueue::default(),
    }
}

pub fn push_open(path: &str) {
    let mut queue = QUEUE.lock().unwrap();
    if !queue.opens.iter().any(|p| p.eq_ignore_ascii_case(path)) {
        queue.opens.push(path.to_string());
    }
    save_queue(&queue);
}

pub fn push_upload(path: &str) {
    let mut queue = QUEUE.lock().unwrap();
    if !queue.uploads.iter().any(|p| p.eq_ignore_ascii_case(path)) {
        queue.uploads.push(path.to_string());
    }
    save_queue(&queue);
}

pub fn push_sync(path: &str) {
    let mut queue = QUEUE.lock().unwrap();
    if !queue.syncs.iter().any(|p| p.eq_ignore_ascii_case(path)) {
        queue.syncs.push(path.to_string());
    }
    save_queue(&queue);
}

pub fn push_menu(paths: Vec<String>) {
    if paths.is_empty() {
        return;
    }
    let mut queue = QUEUE.lock().unwrap();
    if !queue.menus.iter().any(|existing| existing == &paths) {
        queue.menus.push(paths);
    }
    save_queue(&queue);
}

pub fn ack(opens: &[String], uploads: &[String], syncs: &[String], menus: &[Vec<String>]) {
    let mut queue = QUEUE.lock().unwrap();
    queue
        .opens
        .retain(|item| !opens.iter().any(|done| done.eq_ignore_ascii_case(item)));
    queue
        .uploads
        .retain(|item| !uploads.iter().any(|done| done.eq_ignore_ascii_case(item)));
    queue
        .syncs
        .retain(|item| !syncs.iter().any(|done| done.eq_ignore_ascii_case(item)));
    queue.menus.retain(|item| !menus.iter().any(|done| done == item));
    save_queue(&queue);
}

// ---------------------------------------------------------------------------
// 命令行入口（右键菜单直接调用 cloudlens-engine.exe --shell-*）
// ---------------------------------------------------------------------------

fn engine_port() -> Option<u16> {
    let text = std::fs::read_to_string(config::port_path()).ok()?;
    text.trim().parse::<u16>().ok()
}

fn post_to_engine(endpoint: &str, body: serde_json::Value) -> bool {
    let Some(port) = engine_port() else {
        return false;
    };
    let url = format!("http://127.0.0.1:{port}{endpoint}");
    let client = match reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(4))
        .build()
    {
        Ok(client) => client,
        Err(_) => return false,
    };
    match client.post(url).json(&body).send() {
        Ok(resp) => resp.status().is_success(),
        Err(_) => false,
    }
}

fn launch_app() {
    let app = app_exe();
    if app.exists() {
        let mut command = std::process::Command::new(app);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            // DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
            command.creation_flags(0x0000_0008 | 0x0000_0200);
        }
        let _ = command.spawn();
        return;
    }

    // 同步包（KrATG.CloudLens.Sync）里只有 cloudlens-engine.exe，没有主程序；
    // 通过包族名启动主包。PFN 由 Name + Publisher 哈希决定，Publisher 固定为 CN=CloudLens。
    #[cfg(windows)]
    unsafe {
        let operation = wide("open");
        let target = wide("shell:AppsFolder\\KrATG.CloudLens_0j32qfzgxm9sa!App");
        ShellExecuteW(
            0,
            operation.as_ptr(),
            target.as_ptr(),
            std::ptr::null(),
            std::ptr::null(),
            1,
        );
    }
}

pub fn cli_open(path: &str) -> Result<()> {
    if post_to_engine("/api/shell/open", serde_json::json!({ "path": path })) {
        return Ok(());
    }
    push_open(path);
    launch_app();
    Ok(())
}

pub fn cli_upload(paths: &[String]) -> Result<()> {
    let mut launch = false;
    for path in paths {
        if post_to_engine("/api/shell/upload", serde_json::json!({ "path": path })) {
            continue;
        }
        push_upload(path);
        launch = true;
    }
    if launch {
        launch_app();
    }
    Ok(())
}

/// 「设置为自动同步」：把所在文件夹设为同步目录并开启自动同步。
pub fn cli_sync(path: &str) -> Result<()> {
    if post_to_engine("/api/shell/set-sync", serde_json::json!({ "path": path })) {
        return Ok(());
    }
    push_sync(path);
    launch_app();
    Ok(())
}

/// Explorer 的「CloudLens 云镜」入口：让运行中的引擎弹出我们自绘的操作面板。
pub fn cli_menu(paths: &[String]) -> Result<()> {
    if paths.is_empty() {
        return Ok(());
    }
    if post_to_engine(
        "/api/shell/context-menu",
        serde_json::json!({ "paths": paths }),
    ) {
        return Ok(());
    }
    push_menu(paths.to_vec());
    launch_app();
    Ok(())
}

pub fn cli_install_menu() -> Result<()> {
    install_menu()?;
    Ok(())
}

pub fn cli_uninstall_menu() -> Result<()> {
    uninstall_menu()?;
    Ok(())
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

/// 以管理员身份静默安装安装包目录里的 WinFsp MSI（MSIX / 便携版用）。
pub fn install_winfsp() -> Result<()> {
    let exe = std::env::current_exe()?;
    let dir = exe
        .parent()
        .ok_or_else(|| anyhow::anyhow!("无法定位程序目录"))?;
    let installers = dir.join("installers");
    let msi = std::fs::read_dir(&installers)
        .ok()
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .find(|path| {
            path.extension()
                .map(|ext| ext.to_string_lossy().eq_ignore_ascii_case("msi"))
                .unwrap_or(false)
                && path
                    .file_name()
                    .map(|name| name.to_string_lossy().to_lowercase().starts_with("winfsp"))
                    .unwrap_or(false)
        })
        .ok_or_else(|| anyhow::anyhow!("安装目录里没有找到 WinFsp 安装包"))?;

    let operation = wide("runas");
    let file = wide("msiexec");
    let parameters = wide(&format!("/i \"{}\" /qn /norestart", msi.display()));
    let result = unsafe {
        ShellExecuteW(
            0,
            operation.as_ptr(),
            file.as_ptr(),
            parameters.as_ptr(),
            std::ptr::null(),
            1,
        )
    };
    if result as isize <= 32 {
        anyhow::bail!("启动 WinFsp 安装程序失败（可能取消了 UAC 授权）");
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// 窗口聚焦
// ---------------------------------------------------------------------------

#[cfg(windows)]
#[link(name = "user32")]
unsafe extern "system" {
    fn FindWindowW(class: *const u16, title: *const u16) -> isize;
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn IsIconic(hwnd: isize) -> i32;
}

#[cfg(windows)]
#[link(name = "shell32")]
unsafe extern "system" {
    fn ShellExecuteW(
        hwnd: isize,
        operation: *const u16,
        file: *const u16,
        parameters: *const u16,
        directory: *const u16,
        show: i32,
    ) -> isize;
}

#[cfg(windows)]
pub fn is_app_running() -> bool {
    let class: Vec<u16> = "FLUTTER_RUNNER_WIN32_WINDOW\0".encode_utf16().collect();
    unsafe { FindWindowW(class.as_ptr(), std::ptr::null()) != 0 }
}

#[cfg(not(windows))]
pub fn is_app_running() -> bool {
    false
}

#[cfg(windows)]
pub fn focus_app_window() {
    let class: Vec<u16> = "FLUTTER_RUNNER_WIN32_WINDOW\0".encode_utf16().collect();
    unsafe {
        let hwnd = FindWindowW(class.as_ptr(), std::ptr::null());
        if hwnd != 0 {
            if IsIconic(hwnd) != 0 {
                ShowWindow(hwnd, 9); // SW_RESTORE
            }
            SetForegroundWindow(hwnd);
        }
    }
}

#[cfg(not(windows))]
pub fn focus_app_window() {}
