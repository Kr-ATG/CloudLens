mod winfsp_fs;

pub use winfsp_fs::*;

use crate::google::{DriveClient, QuotaInfo};
use anyhow::{anyhow, bail, Result};
use parking_lot::Mutex;
use serde::Serialize;
use std::path::Path;
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::Duration;

/// WinFsp 是否已安装（按官方安装目录里的 x64 DLL 判断）。
pub fn winfsp_installed() -> bool {
    Path::new(r"C:\Program Files (x86)\WinFsp\bin\winfsp-x64.dll").exists()
        || Path::new(r"C:\Program Files\WinFsp\bin\winfsp-x64.dll").exists()
}

#[derive(Debug, Clone, Serialize, Default)]
pub struct MountStatus {
    pub running: bool,
    pub drive_letter: Option<String>,
    pub account: Option<String>,
    pub error: Option<String>,
    pub total_bytes: Option<u64>,
    pub free_bytes: Option<u64>,
    pub started_at: Option<i64>,
}

struct Inner {
    stop: Option<mpsc::Sender<()>>,
    thread: Option<JoinHandle<()>>,
    status: MountStatus,
}

pub struct MountManager {
    inner: Mutex<Inner>,
}

impl Default for MountManager {
    fn default() -> Self {
        Self::new()
    }
}

impl MountManager {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(Inner {
                stop: None,
                thread: None,
                status: MountStatus::default(),
            }),
        }
    }

    pub fn status(&self) -> MountStatus {
        self.inner.lock().status.clone()
    }

    pub fn start(
        &self,
        account_email: &str,
        client_id: &str,
        client_secret: &str,
        drive_letter: &str,
    ) -> Result<MountStatus> {
        let mut guard = self.inner.lock();
        if guard.status.running {
            bail!("虚拟盘已经在运行中");
        }
        let client = DriveClient::new(account_email, client_id, client_secret)?;
        let quota: QuotaInfo = client.about()?;
        let quota_for_status = quota.clone();
        let drive = drive_letter.trim().to_uppercase();
        if !drive.ends_with(':') || drive.len() != 2 {
            bail!("盘符格式不正确，请使用类似 X: 的格式");
        }

        let (ready_tx, ready_rx) = mpsc::channel::<std::result::Result<(), String>>();
        let (stop_tx, stop_rx) = mpsc::channel::<()>();
        let drive_for_thread = drive.clone();
        let account_for_thread = account_email.to_string();
        let handle = std::thread::spawn(move || {
            let result = (|| -> Result<winfsp::host::FileSystemHost<DriveFs>> {
                let _init = winfsp::winfsp_init()
                    .map_err(|e| anyhow!("WinFsp 初始化失败，请确认已安装 WinFsp：{e:?}"))?;
                let mut host = build_host(client, quota, &drive_for_thread)?;
                host.mount(drive_for_thread.as_str())
                    .map_err(|e| anyhow!("挂载盘符失败：{e:?}"))?;
                host.start()
                    .map_err(|e| anyhow!("启动虚拟盘失败：{e:?}"))?;
                Ok(host)
            })();
            match result {
                Ok(mut host) => {
                    let _ = ready_tx.send(Ok(()));
                    let _ = stop_rx.recv();
                    tracing::info!("stopping mount {}", drive_for_thread);
                    host.stop();
                    host.unmount();
                }
                Err(e) => {
                    let _ = ready_tx.send(Err(e.to_string()));
                }
            }
            let _ = account_for_thread;
        });

        match ready_rx.recv_timeout(Duration::from_secs(15)) {
            Ok(Ok(())) => {
                let status = MountStatus {
                    running: true,
                    drive_letter: Some(drive),
                    account: Some(account_email.to_string()),
                    error: None,
                    total_bytes: quota_for_status.limit,
                    free_bytes: quota_for_status.free,
                    started_at: Some(chrono::Utc::now().timestamp()),
                };
                guard.stop = Some(stop_tx);
                guard.thread = Some(handle);
                guard.status = status.clone();
                Ok(status)
            }
            Ok(Err(e)) => {
                let _ = handle.join();
                guard.status = MountStatus {
                    error: Some(e.clone()),
                    ..MountStatus::default()
                };
                bail!(e)
            }
            Err(_) => {
                let _ = stop_tx.send(());
                let _ = handle.join();
                let message = "启动虚拟盘超时，请检查 WinFsp 是否安装正确";
                guard.status = MountStatus {
                    error: Some(message.to_string()),
                    ..MountStatus::default()
                };
                bail!(message)
            }
        }
    }

    pub fn stop(&self) -> Result<MountStatus> {
        let mut guard = self.inner.lock();
        if let Some(stop) = guard.stop.take() {
            let _ = stop.send(());
        }
        if let Some(thread) = guard.thread.take() {
            let _ = thread.join();
        }
        guard.status = MountStatus::default();
        Ok(guard.status.clone())
    }
}
