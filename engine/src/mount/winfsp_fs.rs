use crate::google::{DriveClient, DriveEntry, QuotaInfo};
use parking_lot::Mutex;
use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};
use winfsp::filesystem::{
    DirBuffer, DirInfo, DirMarker, FileInfo, FileSecurity, FileSystemContext, OpenFileInfo,
    VolumeInfo, WideNameInfo,
};
use winfsp::host::{FileSystemHost, VolumeParams};
use winfsp::{U16CStr, FspError};
use winfsp_sys::FILE_ACCESS_RIGHTS;

const FILE_ATTRIBUTE_READONLY: u32 = 0x1;
const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
const FILE_ATTRIBUTE_ARCHIVE: u32 = 0x20;

#[derive(Clone, Debug)]
pub struct Entry {
    pub id: String,
    pub name: String,
    pub is_dir: bool,
    pub size: u64,
    pub mtime: u64,
}

impl Entry {
    pub fn root() -> Self {
        Self {
            id: "root".into(),
            name: "".into(),
            is_dir: true,
            size: 0,
            mtime: 0,
        }
    }

    fn from_drive(e: &DriveEntry) -> Self {
        Self {
            id: e.id.clone(),
            name: e.name.clone(),
            is_dir: e.is_folder(),
            size: e.size_bytes(),
            mtime: e
                .modified_time
                .as_deref()
                .and_then(filetime_from_rfc3339)
                .unwrap_or(0),
        }
    }

    fn attributes(&self) -> u32 {
        if self.is_dir {
            FILE_ATTRIBUTE_DIRECTORY
        } else {
            FILE_ATTRIBUTE_READONLY | FILE_ATTRIBUTE_ARCHIVE
        }
    }
}

pub fn filetime_from_rfc3339(text: &str) -> Option<u64> {
    let dt = chrono::DateTime::parse_from_rfc3339(text)
        .ok()?
        .with_timezone(&chrono::Utc);
    let unix = dt.timestamp();
    let ft = (unix + 11_644_473_600) * 10_000_000 + (dt.timestamp_subsec_nanos() / 100) as i64;
    Some(ft.max(0) as u64)
}

fn fill_file_info(info: &mut FileInfo, entry: &Entry) {
    info.file_attributes = entry.attributes();
    info.file_size = if entry.is_dir { 0 } else { entry.size };
    info.allocation_size = if entry.is_dir {
        0
    } else {
        ((entry.size + 4095) / 4096) * 4096
    };
    info.creation_time = entry.mtime;
    info.last_access_time = entry.mtime;
    info.last_write_time = entry.mtime;
    info.change_time = entry.mtime;
    info.index_number = 0;
    info.hard_links = 0;
    info.ea_size = 0;
}

pub struct DriveFileContext {
    pub entry: Entry,
    pub dir_buffer: Option<DirBuffer>,
    dir_loaded: AtomicBool,
}

pub struct DriveFs {
    client: DriveClient,
    quota: Mutex<(Instant, QuotaInfo)>,
    dir_cache: Mutex<HashMap<String, (Instant, Vec<Entry>)>>,
    path_cache: Mutex<HashMap<String, (Instant, Entry)>>,
}

impl DriveFs {
    pub fn new(client: DriveClient, quota: QuotaInfo) -> Self {
        Self {
            client,
            quota: Mutex::new((Instant::now(), quota)),
            dir_cache: Mutex::new(HashMap::new()),
            path_cache: Mutex::new(HashMap::new()),
        }
    }

    fn children_of(&self, parent_id: &str) -> winfsp::Result<Vec<Entry>> {
        if let Some((at, items)) = self.dir_cache.lock().get(parent_id) {
            if at.elapsed() < Duration::from_secs(45) {
                return Ok(items.clone());
            }
        }
        let files = self
            .client
            .list_all(parent_id)
            .map_err(|_e| FspError::NTSTATUS(0xC0000034u32 as i32))?;
        let entries: Vec<Entry> = files.iter().map(Entry::from_drive).collect();
        self.dir_cache
            .lock()
            .insert(parent_id.to_string(), (Instant::now(), entries.clone()));
        Ok(entries)
    }

    fn find_in_children(&self, parent_id: &str, name: &str) -> winfsp::Result<Option<Entry>> {
        let children = self.children_of(parent_id)?;
        if let Some(found) = children
            .iter()
            .find(|e| e.name == name)
            .or_else(|| children.iter().find(|e| e.name.eq_ignore_ascii_case(name)))
        {
            return Ok(Some(found.clone()));
        }
        Ok(None)
    }

    fn resolve(&self, path: &U16CStr) -> winfsp::Result<Entry> {
        let path_str = String::from_utf16_lossy(path.as_slice());
        let cache_key = path_str.to_lowercase();
        if let Some((at, entry)) = self.path_cache.lock().get(&cache_key) {
            if at.elapsed() < Duration::from_secs(30) {
                return Ok(entry.clone());
            }
        }
        let mut stack: Vec<String> = Vec::new();
        for part in path_str.split(['\\', '/']) {
            match part {
                "" | "." => {}
                ".." => {
                    stack.pop();
                }
                other => stack.push(other.to_string()),
            }
        }
        let mut current = Entry::root();
        for part in stack {
            let found = self.find_in_children(&current.id, &part)?.ok_or_else(|| {
                FspError::NTSTATUS(0xC0000034u32 as i32) // STATUS_OBJECT_NAME_NOT_FOUND
            })?;
            current = found;
        }
        self.path_cache
            .lock()
            .insert(cache_key, (Instant::now(), current.clone()));
        Ok(current)
    }

    fn quota_snapshot(&self) -> QuotaInfo {
        let mut guard = self.quota.lock();
        if guard.0.elapsed() > Duration::from_secs(120) {
            if let Ok(q) = self.client.about() {
                *guard = (Instant::now(), q);
            }
        }
        guard.1.clone()
    }
}

fn fs_error(message: impl std::fmt::Display) -> FspError {
    tracing::warn!("mount error: {message}");
    FspError::NTSTATUS(0xC0000001u32 as i32) // STATUS_UNSUCCESSFUL
}

impl FileSystemContext for DriveFs {
    type FileContext = DriveFileContext;

    fn get_security_by_name(
        &self,
        file_name: &U16CStr,
        _security_descriptor: Option<&mut [c_void]>,
        _reparse_point_resolver: impl FnOnce(&U16CStr) -> Option<FileSecurity>,
    ) -> winfsp::Result<FileSecurity> {
        let entry = self.resolve(file_name)?;
        Ok(FileSecurity {
            reparse: false,
            sz_security_descriptor: 0,
            attributes: entry.attributes(),
        })
    }

    fn open(
        &self,
        file_name: &U16CStr,
        _create_options: u32,
        _granted_access: FILE_ACCESS_RIGHTS,
        file_info: &mut OpenFileInfo,
    ) -> winfsp::Result<Self::FileContext> {
        let entry = self.resolve(file_name)?;
        fill_file_info(file_info.as_mut(), &entry);
        let dir_buffer = if entry.is_dir {
            Some(DirBuffer::new())
        } else {
            None
        };
        Ok(DriveFileContext {
            entry,
            dir_buffer,
            dir_loaded: AtomicBool::new(false),
        })
    }

    fn close(&self, _context: Self::FileContext) {}

    fn get_file_info(
        &self,
        context: &Self::FileContext,
        file_info: &mut FileInfo,
    ) -> winfsp::Result<()> {
        fill_file_info(file_info, &context.entry);
        Ok(())
    }

    fn read_directory(
        &self,
        context: &Self::FileContext,
        _pattern: Option<&U16CStr>,
        marker: DirMarker<'_>,
        buffer: &mut [u8],
    ) -> winfsp::Result<u32> {
        let Some(dir_buffer) = context.dir_buffer.as_ref() else {
            return Ok(0);
        };
        if !context.dir_loaded.swap(true, Ordering::SeqCst) {
            let children = self.children_of(&context.entry.id)?;
            let lock = dir_buffer
                .acquire(true, Some(children.len() as u32 + 2))
                .map_err(fs_error)?;
            let mut dot = DirInfo::<255>::new();
            fill_file_info(dot.file_info_mut(), &context.entry);
            dot.file_info_mut().file_attributes = FILE_ATTRIBUTE_DIRECTORY;
            dot.set_name(".")?;
            lock.write(&mut dot).map_err(fs_error)?;

            let mut dotdot = DirInfo::<255>::new();
            let root = Entry::root();
            fill_file_info(dotdot.file_info_mut(), &root);
            dotdot.set_name("..")?;
            lock.write(&mut dotdot).map_err(fs_error)?;

            for entry in &children {
                let mut info = DirInfo::<255>::new();
                fill_file_info(info.file_info_mut(), entry);
                info.set_name(&entry.name)?;
                lock.write(&mut info).map_err(fs_error)?;
            }
        }
        Ok(dir_buffer.read(marker, buffer))
    }

    fn read(
        &self,
        context: &Self::FileContext,
        buffer: &mut [u8],
        offset: u64,
    ) -> winfsp::Result<u32> {
        if context.entry.is_dir {
            return Ok(0);
        }
        if buffer.is_empty() || offset >= context.entry.size {
            return Ok(0);
        }
        let want = (context.entry.size - offset).min(buffer.len() as u64) as usize;
        let data = self
            .client
            .read_range(&context.entry.id, offset, want)
            .map_err(fs_error)?;
        let n = data.len().min(buffer.len());
        buffer[..n].copy_from_slice(&data[..n]);
        Ok(n as u32)
    }

    fn get_volume_info(&self, out_volume_info: &mut VolumeInfo) -> winfsp::Result<()> {
        let q = self.quota_snapshot();
        out_volume_info.total_size = q.limit.unwrap_or(0);
        out_volume_info.free_size = q
            .free
            .unwrap_or_else(|| q.limit.unwrap_or(0).saturating_sub(q.usage));
        out_volume_info.set_volume_label("CloudLens");
        Ok(())
    }
}

pub fn build_host(
    client: DriveClient,
    quota: QuotaInfo,
    drive_letter: &str,
) -> anyhow::Result<FileSystemHost<DriveFs>> {
    let mut params = VolumeParams::new();
    params
        .filesystem_name("CloudLens")
        .read_only_volume(true)
        .case_preserved_names(true)
        .unicode_on_disk(true)
        .max_component_length(255)
        .sector_size(4096)
        .sectors_per_allocation_unit(1);
    let fs = DriveFs::new(client, quota);
    let host = FileSystemHost::<DriveFs>::new(params, fs)?;
    let _ = drive_letter;
    Ok(host)
}
