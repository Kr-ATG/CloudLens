//! 本地目录 → 云盘的自动同步。
//!
//! 采用「镜像上传」策略：本地新增/修改的文件会被上传到云端的同名文件夹，
//! 已同步且未变化的文件直接跳过；不会删除云端文件，避免误删。

use crate::config::{self, SyncSettings};
use crate::google::DriveClient;
use crate::state::AppState;
use anyhow::{anyhow, Context, Result};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Default)]
pub struct SyncStatus {
    pub running: bool,
    pub enabled: bool,
    pub busy: bool,
    pub local_dir: String,
    pub remote_folder: String,
    pub last_run_at: Option<i64>,
    pub last_error: Option<String>,
    pub scanned: usize,
    pub uploaded: usize,
    pub skipped: usize,
    pub failed: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct FileState {
    mtime: i64,
    size: u64,
    remote_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct SyncState {
    #[serde(default)]
    files: HashMap<String, FileState>,
    /// 相对目录 → 云端文件夹 ID
    #[serde(default)]
    folders: HashMap<String, String>,
    #[serde(default)]
    remote_root: Option<String>,
    #[serde(default)]
    remote_folder: String,
}

pub struct SyncManager {
    status: Mutex<SyncStatus>,
    state: Mutex<SyncState>,
    stop: Arc<AtomicBool>,
    thread: Mutex<Option<JoinHandle<()>>>,
    busy: Arc<AtomicBool>,
}

impl Default for SyncManager {
    fn default() -> Self {
        Self::new()
    }
}

impl SyncManager {
    pub fn new() -> Self {
        let state = std::fs::read_to_string(config::sync_state_path())
            .ok()
            .and_then(|text| serde_json::from_str::<SyncState>(&text).ok())
            .unwrap_or_default();
        Self {
            status: Mutex::new(SyncStatus::default()),
            state: Mutex::new(state),
            stop: Arc::new(AtomicBool::new(false)),
            thread: Mutex::new(None),
            busy: Arc::new(AtomicBool::new(false)),
        }
    }

    pub fn status(&self) -> SyncStatus {
        let mut status = self.status.lock().clone();
        let settings = config::load_settings();
        status.enabled = settings.sync.enabled;
        status.local_dir = settings.sync.local_dir.clone();
        status.remote_folder = settings.sync.remote_folder.clone();
        status.running = self
            .thread
            .lock()
            .as_ref()
            .map(|t| !t.is_finished())
            .unwrap_or(false);
        status.busy = self.busy.load(Ordering::Relaxed);
        status
    }

    /// 启动（或重启）后台同步线程。
    pub fn restart(&self, app: AppState) {
        self.stop();
        self.stop.store(false, Ordering::SeqCst);
        let manager = app.sync().clone();
        let stop = self.stop.clone();
        let handle = std::thread::spawn(move || {
            tracing::info!("sync loop started");
            loop {
                if stop.load(Ordering::SeqCst) {
                    break;
                }
                let settings = app.settings().sync;
                if settings.enabled {
                    if let Err(err) = manager.run_once(&app) {
                        tracing::warn!("sync run failed: {err:#}");
                        manager.status.lock().last_error = Some(format!("{err:#}"));
                    }
                }
                let wait = settings.interval_secs.clamp(15, 3600);
                for _ in 0..wait {
                    if stop.load(Ordering::SeqCst) {
                        break;
                    }
                    std::thread::sleep(Duration::from_secs(1));
                }
            }
            tracing::info!("sync loop stopped");
        });
        *self.thread.lock() = Some(handle);
    }

    pub fn stop(&self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(handle) = self.thread.lock().take() {
            let _ = handle.join();
        }
    }

    /// 立即执行一次同步（供「立即同步」按钮使用）。
    pub fn run_now(&self, app: AppState) -> Result<SyncStatus> {
        if self.busy.swap(true, Ordering::SeqCst) {
            return Ok(self.status());
        }
        let result = self.run_inner(&app);
        self.busy.store(false, Ordering::SeqCst);
        self.status.lock().busy = false;
        result?;
        Ok(self.status())
    }

    fn run_once(&self, app: &AppState) -> Result<()> {
        if self.busy.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        let result = self.run_inner(app);
        self.busy.store(false, Ordering::SeqCst);
        self.status.lock().busy = false;
        result
    }

    fn run_inner(&self, app: &AppState) -> Result<()> {
        let settings = app.settings().sync;
        if !settings.enabled {
            return Ok(());
        }
        if settings.local_dir.trim().is_empty() {
            return Err(anyhow!("还没有选择要同步的本地文件夹"));
        }
        if settings.remote_folder.trim().is_empty() {
            return Err(anyhow!("云端文件夹名称不能为空"));
        }
        let root = PathBuf::from(&settings.local_dir);
        std::fs::create_dir_all(&root).ok();

        let client = app.drive(None)?;
        {
            let mut status = self.status.lock();
            status.enabled = true;
            status.local_dir = settings.local_dir.clone();
            status.remote_folder = settings.remote_folder.clone();
            status.busy = true;
            status.last_error = None;
        }

        let mut files: Vec<(PathBuf, String)> = Vec::new();
        collect_files(&root, &root, &mut files)?;

        let remote_root = self.ensure_remote_root(&client, &settings)?;

        let mut uploaded = 0usize;
        let mut skipped = 0usize;
        let mut failed = 0usize;
        let mut first_error: Option<String> = None;

        for (path, rel) in &files {
            let meta = match std::fs::metadata(path) {
                Ok(m) => m,
                Err(_) => continue,
            };
            let size = meta.len();
            let mtime = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            {
                let state = self.state.lock();
                if let Some(known) = state.files.get(rel) {
                    if known.mtime == mtime && known.size == size {
                        skipped += 1;
                        continue;
                    }
                }
            }
            match self.upload_one(&client, &remote_root, rel, path, mtime, size) {
                Ok(_) => {
                    uploaded += 1;
                    self.save_state();
                }
                Err(err) => {
                    failed += 1;
                    if first_error.is_none() {
                        first_error = Some(format!("{rel}: {err:#}"));
                    }
                }
            }
        }

        {
            let mut status = self.status.lock();
            status.busy = false;
            status.scanned = files.len();
            status.uploaded = uploaded;
            status.skipped = skipped;
            status.failed = failed;
            status.last_run_at = Some(chrono::Utc::now().timestamp());
            status.last_error = first_error;
        }
        self.save_state();
        Ok(())
    }

    fn ensure_remote_root(&self, client: &DriveClient, settings: &SyncSettings) -> Result<String> {
        {
            let state = self.state.lock();
            if state.remote_folder == settings.remote_folder {
                if let Some(id) = &state.remote_root {
                    // 验证一下这个文件夹还在（被删除时自动重建）
                    if client.get(id).map(|e| e.is_folder()).unwrap_or(false) {
                        return Ok(id.clone());
                    }
                }
            }
        }
        let entry = client.ensure_folder("root", settings.remote_folder.trim())?;
        {
            let mut state = self.state.lock();
            state.remote_root = Some(entry.id.clone());
            state.remote_folder = settings.remote_folder.clone();
            state.folders.clear();
        }
        Ok(entry.id)
    }

    fn upload_one(
        &self,
        client: &DriveClient,
        root_id: &str,
        rel: &str,
        path: &Path,
        mtime: i64,
        size: u64,
    ) -> Result<()> {
        let segments: Vec<&str> = rel.split('\\').filter(|s| !s.is_empty()).collect();
        if segments.is_empty() {
            return Ok(());
        }
        let mut parent = root_id.to_string();
        let mut prefix = String::new();
        for segment in &segments[..segments.len() - 1] {
            if !prefix.is_empty() {
                prefix.push('\\');
            }
            prefix.push_str(segment);
            let cached = self.state.lock().folders.get(&prefix).cloned();
            if let Some(id) = cached {
                parent = id;
                continue;
            }
            let entry = client.ensure_folder(&parent, segment)?;
            parent = entry.id.clone();
            self.state.lock().folders.insert(prefix.clone(), entry.id);
        }
        let name = segments[segments.len() - 1];
        let known = self.state.lock().files.get(rel).cloned();
        let entry = match known {
            Some(existing) => match client.upload_replace(&existing.remote_id, path, |_, _| {}) {
                Ok(entry) => entry,
                Err(_) => {
                    // 云端文件可能被删了，重新创建
                    match client.find_child(&parent, name)? {
                        Some(found) => client.upload_replace(&found.id, path, |_, _| {})?,
                        None => client.upload_from(&parent, path, |_, _| {})?,
                    }
                }
            },
            None => match client.find_child(&parent, name)? {
                Some(found) => client.upload_replace(&found.id, path, |_, _| {})?,
                None => client.upload_from(&parent, path, |_, _| {})?,
            },
        };
        self.state.lock().files.insert(
            rel.to_string(),
            FileState {
                mtime,
                size,
                remote_id: entry.id,
            },
        );
        Ok(())
    }

    fn save_state(&self) {
        let state = self.state.lock().clone();
        let path = config::sync_state_path();
        let tmp = path.with_extension("json.tmp");
        if let Ok(text) = serde_json::to_string_pretty(&state) {
            if std::fs::write(&tmp, text).is_ok() {
                let _ = std::fs::rename(&tmp, &path);
            }
        }
    }

    /// 清空同步记录，下次会把所有文件当作新文件重新上传。
    pub fn reset_history(&self) {
        *self.state.lock() = SyncState::default();
        self.save_state();
    }
}

fn collect_files(root: &Path, dir: &Path, out: &mut Vec<(PathBuf, String)>) -> Result<()> {
    let entries = std::fs::read_dir(dir).with_context(|| format!("读取目录 {} 失败", dir.display()))?;
    for entry in entries.flatten() {
        let path = entry.path();
        let name = entry.file_name().to_string_lossy().to_string();
        if name.starts_with('.')
            || name == "desktop.ini"
            || name.starts_with("~$")
            || name.ends_with(".cloudlens-tmp")
        {
            continue;
        }
        let meta = match entry.metadata() {
            Ok(m) => m,
            Err(_) => continue,
        };
        if meta.is_dir() {
            let _ = collect_files(root, &path, out);
        } else if meta.is_file() {
            let Ok(relative) = path.strip_prefix(root) else {
                continue;
            };
            let rel = relative
                .components()
                .map(|c| c.as_os_str().to_string_lossy().to_string())
                .collect::<Vec<_>>()
                .join("\\");
            out.push((path, rel));
        }
    }
    Ok(())
}

/// 递归上传任意本地文件 / 文件夹（右键菜单「上传到云盘」使用）。
/// `progress` 收到的是每次新增的字节数（增量），方便上层累加。
pub fn upload_tree(
    client: DriveClient,
    parent: String,
    path: PathBuf,
    progress: Arc<dyn Fn(u64) + Send + Sync>,
) -> Result<()> {
    let meta = std::fs::metadata(&path)?;
    if meta.is_file() {
        let callback = progress.clone();
        let mut last = 0u64;
        client.upload_from(&parent, &path, move |done, _| {
            let delta = done.saturating_sub(last);
            last = done;
            callback(delta);
        })?;
        return Ok(());
    }
    let name = path
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "文件夹".into());
    let folder = client.ensure_folder(&parent, &name)?;
    upload_dir(&client, &folder.id, &path, &progress)?;
    Ok(())
}

fn upload_dir(
    client: &DriveClient,
    parent: &str,
    dir: &Path,
    progress: &Arc<dyn Fn(u64) + Send + Sync>,
) -> Result<()> {
    for entry in std::fs::read_dir(dir)?.flatten() {
        let path = entry.path();
        let name = entry.file_name().to_string_lossy().to_string();
        if name.starts_with('~') || name == "desktop.ini" || name.ends_with(".cloudlens-tmp") {
            continue;
        }
        let meta = entry.metadata()?;
        if meta.is_dir() {
            let sub = client.ensure_folder(parent, &name)?;
            upload_dir(client, &sub.id, &path, progress)?;
        } else if meta.is_file() {
            let callback = progress.clone();
            let mut last = 0u64;
            client.upload_from(parent, &path, move |done, _| {
                let delta = done.saturating_sub(last);
                last = done;
                callback(delta);
            })?;
        }
    }
    Ok(())
}

/// 统计文件夹总字节数（用于进度条）。
pub fn dir_size(path: &Path) -> u64 {
    let mut total = 0u64;
    if let Ok(entries) = std::fs::read_dir(path) {
        for entry in entries.flatten() {
            if let Ok(meta) = entry.metadata() {
                if meta.is_dir() {
                    total += dir_size(&entry.path());
                } else {
                    total += meta.len();
                }
            }
        }
    }
    total
}
