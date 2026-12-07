//! 开机自启动。
//!
//! - 打包版（MSIX）走 Windows 的 StartupTask：清单里声明 `windows.startupTask`，
//!   由系统启动，用户可以在任务管理器 / 设置里随时关掉，符合 Store 要求。
//! - 便携版 / 开发版没有包身份，退回 HKCU\...\Run 注册表项。

use anyhow::{Context, Result};
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct StartupStatus {
    pub enabled: bool,
    /// enabled / disabled / disabled_by_user / disabled_by_policy / enabled_by_policy / unsupported
    pub state: String,
    /// startup_task / registry
    pub method: String,
    pub supported: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
}

const TASK_ID: &str = "CloudLensStartup";
const RUN_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
const RUN_VALUE: &str = "CloudLens";

/// 安装目录里带 package.marker / store.marker 说明是 MSIX 打包运行。
fn packaged() -> bool {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .map(|d| d.join("package.marker").exists() || d.join("store.marker").exists())
        .unwrap_or(false)
}

fn app_exe() -> std::path::PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let app = dir.join("cloudlens.exe");
            if app.exists() {
                return app;
            }
        }
        return exe;
    }
    std::path::PathBuf::from("cloudlens.exe")
}

pub fn status() -> StartupStatus {
    if packaged() {
        if let Ok(status) = task_status() {
            return status;
        }
    }
    registry_status().unwrap_or_else(|err| StartupStatus {
        enabled: false,
        state: "unsupported".into(),
        method: "registry".into(),
        supported: false,
        message: Some(format!("{err:#}")),
    })
}

/// MSIX 版启动时调用：清掉旧便携版/开发版留下的 HKCU Run 项。
///
/// 旧版没有包身份，只能把自启动写进注册表；装成 MSIX 后如果这个值没被清掉，
/// 开机时 StartupTask 和注册表会各拉起一份 CloudLens（表现为两个窗口）。
pub fn cleanup_legacy() {
    if !packaged() {
        return;
    }
    cleanup_registry_entries();
}

/// 清理旧版注册表启动项，返回是否真的删掉了内容。
fn cleanup_registry_entries() -> bool {
    let mut removed = false;
    match remove_registry_value() {
        Ok(true) => removed = true,
        Ok(false) => {}
        Err(err) => tracing::warn!("清理旧版开机启动注册表项失败：{err:#}"),
    }
    // MSIX 打包进程对 HKCU 的写入会被注册表虚拟化：进程内 API 报告删除成功，
    // 真实的 HKCU\...\Run 值却还在。用 reg.exe 子进程再删一次真实位置。
    match remove_registry_value_with_reg_exe() {
        Ok(true) => removed = true,
        Ok(false) => {}
        Err(err) => tracing::warn!("用 reg.exe 清理旧版开机启动注册表项失败：{err:#}"),
    }
    if removed {
        tracing::info!("已清理旧版开机启动注册表项（HKCU Run\\{RUN_VALUE}）");
    }
    removed
}

pub fn set(enabled: bool) -> Result<StartupStatus> {
    if packaged() {
        match set_task(enabled) {
            Ok(status) => {
                // MSIX 版只走 StartupTask。无论开启还是关闭，都同步清掉旧的注册表入口，
                // 否则会出现「设置里已关闭但仍然开机启动」或「两个实例」的问题。
                cleanup_registry_entries();
                return Ok(status);
            }
            Err(err) => {
                // 清单没有声明 startupTask（或系统太旧）时退回注册表，至少开发版可用。
                tracing::warn!("StartupTask 设置失败，退回注册表：{err:#}");
            }
        }
    }
    set_registry(enabled)
}

fn registry_status() -> Result<StartupStatus> {
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    let enabled = match hkcu.open_subkey(RUN_KEY) {
        Ok(key) => key
            .get_value::<String, _>(RUN_VALUE)
            .map(|value| !value.trim().is_empty())
            .unwrap_or(false),
        Err(_) => false,
    };
    Ok(StartupStatus {
        enabled,
        state: if enabled { "enabled" } else { "disabled" }.into(),
        method: "registry".into(),
        supported: true,
        message: None,
    })
}

fn set_registry(enabled: bool) -> Result<StartupStatus> {
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    if enabled {
        let exe = app_exe();
        let command = format!("\"{}\" --autostart", exe.to_string_lossy());
        let (key, _) = hkcu
            .create_subkey(RUN_KEY)
            .context("写入开机启动注册表失败")?;
        key.set_value(RUN_VALUE, &command)
            .context("写入开机启动注册表失败")?;
    } else {
        remove_registry_value()?;
    }
    registry_status()
}

/// 删除旧版（便携版 / 开发版）写入的 `HKCU\...\Run\CloudLens`。返回是否真的删掉了值。
fn remove_registry_value() -> Result<bool> {
    let hkcu = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER);
    let key = match hkcu.open_subkey_with_flags(RUN_KEY, winreg::enums::KEY_SET_VALUE) {
        Ok(key) => key,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(false),
        Err(err) => return Err(err).context("打开开机启动注册表失败"),
    };
    match key.delete_value(RUN_VALUE) {
        Ok(()) => Ok(true),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(err) => Err(err).context("删除旧版开机启动注册表项失败"),
    }
}

/// 走系统 reg.exe 删除真实的 HKCU Run 值。打包进程内直接调 Win32 API 会被
/// MSIX 的注册表虚拟化截走，子进程不受影响。
#[cfg(windows)]
fn remove_registry_value_with_reg_exe() -> Result<bool> {
    use std::os::windows::process::CommandExt;
    use std::process::Command;

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let system_root = std::env::var_os("SystemRoot").unwrap_or_else(|| "C:\\Windows".into());
    let reg_exe = std::path::Path::new(&system_root)
        .join("System32")
        .join("reg.exe");
    let key_path = format!("HKCU\\{RUN_KEY}");
    let output = Command::new(reg_exe)
        .args(["delete", key_path.as_str(), "/v", RUN_VALUE, "/f"])
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .context("启动 reg.exe 失败")?;
    Ok(output.status.success())
}

#[cfg(not(windows))]
fn remove_registry_value_with_reg_exe() -> Result<bool> {
    Ok(false)
}

#[cfg(windows)]
fn map_task_state(state: windows::ApplicationModel::StartupTaskState) -> (bool, &'static str) {
    use windows::ApplicationModel::StartupTaskState;
    match state {
        StartupTaskState::Enabled => (true, "enabled"),
        StartupTaskState::EnabledByPolicy => (true, "enabled_by_policy"),
        StartupTaskState::Disabled => (false, "disabled"),
        StartupTaskState::DisabledByUser => (false, "disabled_by_user"),
        StartupTaskState::DisabledByPolicy => (false, "disabled_by_policy"),
        _ => (false, "unknown"),
    }
}

#[cfg(windows)]
fn task_status() -> Result<StartupStatus> {
    use windows::core::HSTRING;
    use windows::ApplicationModel::StartupTask;

    let task = StartupTask::GetAsync(&HSTRING::from(TASK_ID))
        .context("读取开机启动任务失败")?
        .get()
        .context("读取开机启动任务失败")?;
    let state = task.State().context("读取开机启动任务状态失败")?;
    let (enabled, name) = map_task_state(state);
    Ok(StartupStatus {
        enabled,
        state: name.into(),
        method: "startup_task".into(),
        supported: true,
        message: None,
    })
}

#[cfg(windows)]
fn set_task(enabled: bool) -> Result<StartupStatus> {
    use windows::core::HSTRING;
    use windows::ApplicationModel::StartupTask;

    let task = StartupTask::GetAsync(&HSTRING::from(TASK_ID))
        .context("读取开机启动任务失败")?
        .get()
        .context("读取开机启动任务失败")?;
    if enabled {
        let state = task
            .RequestEnableAsync()
            .context("开启开机自动启动失败")?
            .get()
            .context("开启开机自动启动失败")?;
        let (is_enabled, name) = map_task_state(state);
        if !is_enabled {
            return Ok(StartupStatus {
                enabled: false,
                state: name.into(),
                method: "startup_task".into(),
                supported: true,
                message: Some(if name == "disabled_by_user" {
                    "系统里已被用户关闭，请在「任务管理器 → 启动」里重新启用".into()
                } else {
                    "系统策略不允许开启开机启动".into()
                }),
            });
        }
    } else {
        task.Disable().context("关闭开机自动启动失败")?;
    }
    task_status()
}
