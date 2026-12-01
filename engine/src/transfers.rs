use crate::google::DriveClient;
use parking_lot::Mutex;
use serde::Serialize;
use std::path::PathBuf;
use std::sync::Arc;

#[derive(Debug, Clone, Serialize)]
pub struct Transfer {
    pub id: String,
    pub name: String,
    pub direction: String,
    pub status: String,
    pub total_bytes: u64,
    pub done_bytes: u64,
    pub speed_bps: u64,
    pub error: Option<String>,
    pub local_path: String,
    pub remote_id: Option<String>,
    pub created_at: i64,
}

pub struct TransferManager {
    items: Arc<Mutex<Vec<Transfer>>>,
}

impl TransferManager {
    pub fn new() -> Arc<Self> {
        Arc::new(Self {
            items: Arc::new(Mutex::new(Vec::new())),
        })
    }

    pub fn list(&self) -> Vec<Transfer> {
        self.items.lock().clone()
    }

    pub fn clear_finished(&self) {
        self.items
            .lock()
            .retain(|t| t.status == "running" || t.status == "queued");
    }

    fn update<F: FnOnce(&mut Transfer)>(items: &Arc<Mutex<Vec<Transfer>>>, id: &str, f: F) {
        let mut guard = items.lock();
        if let Some(t) = guard.iter_mut().find(|t| t.id == id) {
            f(t);
        }
    }

    pub fn start_upload(
        self: &Arc<Self>,
        client: DriveClient,
        parent: String,
        path: PathBuf,
    ) -> String {
        let id = uuid::Uuid::new_v4().to_string();
        let name = path
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| "未命名文件".into());
        let total = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        let notify_name = name.clone();
        let transfer = Transfer {
            id: id.clone(),
            name,
            direction: "upload".into(),
            status: "running".into(),
            total_bytes: total,
            done_bytes: 0,
            speed_bps: 0,
            error: None,
            local_path: path.to_string_lossy().to_string(),
            remote_id: None,
            created_at: chrono::Utc::now().timestamp(),
        };
        self.items.lock().push(transfer);

        let items = self.items.clone();
        let tid = id.clone();
        let local = path.clone();
        std::thread::spawn(move || {
            let items_cb = items.clone();
            let tid_cb = tid.clone();
            let mut last_done = 0u64;
            let mut last_at = std::time::Instant::now();
            let result = client.upload_from(&parent, &local, move |done, total| {
                let now = std::time::Instant::now();
                let elapsed = now.duration_since(last_at).as_secs_f64();
                let mut speed = 0u64;
                if elapsed >= 0.25 {
                    speed = ((done.saturating_sub(last_done)) as f64 / elapsed) as u64;
                    last_done = done;
                    last_at = now;
                }
                Self::update(&items_cb, &tid_cb, |t| {
                    t.done_bytes = done;
                    t.total_bytes = total.max(done);
                    if speed > 0 {
                        t.speed_bps = speed;
                    }
                });
            });
            match result {
                Ok(entry) => {
                    Self::update(&items, &tid, |t| {
                        t.status = "done".into();
                        t.done_bytes = t.total_bytes;
                        t.remote_id = Some(entry.id);
                    });
                    crate::notify::upload_finished(&notify_name, total, true);
                }
                Err(e) => {
                    Self::update(&items, &tid, |t| {
                        t.status = "error".into();
                        t.error = Some(e.to_string());
                    });
                    crate::notify::upload_finished(&notify_name, total, false);
                }
            }
        });
        id
    }

    /// 上传一个本地文件或整个文件夹（右键菜单「上传到云盘」使用）。
    pub fn start_upload_tree(
        self: &Arc<Self>,
        client: DriveClient,
        parent: String,
        path: PathBuf,
    ) -> String {
        let id = uuid::Uuid::new_v4().to_string();
        let is_dir = path.is_dir();
        let name = path
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| "上传".into());
        let total = if is_dir {
            crate::sync::dir_size(&path)
        } else {
            std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0)
        };
        let notify_name = name.clone();
        let transfer = Transfer {
            id: id.clone(),
            name: if is_dir {
                format!("{name}（文件夹）")
            } else {
                name
            },
            direction: "upload".into(),
            status: "running".into(),
            total_bytes: total,
            done_bytes: 0,
            speed_bps: 0,
            error: None,
            local_path: path.to_string_lossy().to_string(),
            remote_id: None,
            created_at: chrono::Utc::now().timestamp(),
        };
        self.items.lock().push(transfer);

        let items = self.items.clone();
        let tid = id.clone();
        let local = path.clone();
        std::thread::spawn(move || {
            let items_cb = items.clone();
            let tid_cb = tid.clone();
            let counters = std::sync::Arc::new(parking_lot::Mutex::new((0u64, 0u64, std::time::Instant::now())));
            let counters_cb = counters.clone();
            let progress = std::sync::Arc::new(move |delta: u64| {
                let mut guard = counters_cb.lock();
                guard.0 = guard.0.saturating_add(delta);
                let now = std::time::Instant::now();
                let elapsed = now.duration_since(guard.2).as_secs_f64();
                let mut speed = 0u64;
                if elapsed >= 0.25 {
                    speed = ((guard.0.saturating_sub(guard.1)) as f64 / elapsed) as u64;
                    guard.1 = guard.0;
                    guard.2 = now;
                }
                let done_total = guard.0;
                drop(guard);
                Self::update(&items_cb, &tid_cb, |t| {
                    t.done_bytes = done_total;
                    if t.total_bytes < done_total {
                        t.total_bytes = done_total;
                    }
                    if speed > 0 {
                        t.speed_bps = speed;
                    }
                });
            });
            let result = crate::sync::upload_tree(client, parent, local, progress);
            match result {
                Ok(()) => {
                    Self::update(&items, &tid, |t| {
                        t.status = "done".into();
                        t.done_bytes = t.total_bytes;
                    });
                    crate::notify::upload_finished(&notify_name, total, true);
                }
                Err(e) => {
                    Self::update(&items, &tid, |t| {
                        t.status = "error".into();
                        t.error = Some(format!("{e:#}"));
                    });
                    crate::notify::upload_finished(&notify_name, total, false);
                }
            }
        });
        id
    }

    pub fn start_download(
        self: &Arc<Self>,
        client: DriveClient,
        file_id: String,
        file_name: String,
        dest: PathBuf,
        total_hint: u64,
    ) -> String {
        let id = uuid::Uuid::new_v4().to_string();
        let transfer = Transfer {
            id: id.clone(),
            name: file_name,
            direction: "download".into(),
            status: "running".into(),
            total_bytes: total_hint,
            done_bytes: 0,
            speed_bps: 0,
            error: None,
            local_path: dest.to_string_lossy().to_string(),
            remote_id: Some(file_id.clone()),
            created_at: chrono::Utc::now().timestamp(),
        };
        self.items.lock().push(transfer);

        let items = self.items.clone();
        let tid = id.clone();
        std::thread::spawn(move || {
            let mut last_done = 0u64;
            let mut last_at = std::time::Instant::now();
            let result = client.download_to(&file_id, &dest, |done, total| {
                let now = std::time::Instant::now();
                let elapsed = now.duration_since(last_at).as_secs_f64();
                let mut speed = 0u64;
                if elapsed >= 0.25 {
                    speed = ((done.saturating_sub(last_done)) as f64 / elapsed) as u64;
                    last_done = done;
                    last_at = now;
                }
                Self::update(&items, &tid, |t| {
                    t.done_bytes = done;
                    t.total_bytes = total.max(done);
                    if speed > 0 {
                        t.speed_bps = speed;
                    }
                });
            });
            match result {
                Ok(_) => Self::update(&items, &tid, |t| {
                    t.status = "done".into();
                    t.done_bytes = t.total_bytes;
                }),
                Err(e) => Self::update(&items, &tid, |t| {
                    t.status = "error".into();
                    t.error = Some(e.to_string());
                }),
            }
        });
        id
    }
}
