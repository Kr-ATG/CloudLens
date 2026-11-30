use crate::auth::{AuthStatus, TokenStore};
use crate::config::{self, Account, Settings};
use crate::google::DriveClient;
use crate::mount::MountManager;
use crate::office::OfficeManager;
use crate::sync::SyncManager;
use crate::transfers::TransferManager;
use anyhow::{bail, Result};
use parking_lot::{Mutex, RwLock};
use std::sync::Arc;

#[derive(Clone)]
pub struct AppState {
    inner: Arc<Inner>,
}

pub struct Inner {
    pub settings: RwLock<Settings>,
    pub auth: Mutex<AuthStatus>,
    pub mounts: Mutex<MountManager>,
    pub transfers: Arc<TransferManager>,
    pub office: Arc<OfficeManager>,
    pub sync: Arc<SyncManager>,
}

impl AppState {
    pub fn load() -> Result<Self> {
        let mut settings = config::load_settings();
        if settings.active_account.is_none() {
            settings.active_account = settings.accounts.first().map(|a| a.id.clone());
        }
        Ok(Self {
            inner: Arc::new(Inner {
                settings: RwLock::new(settings),
                auth: Mutex::new(AuthStatus::Idle),
                mounts: Mutex::new(MountManager::new()),
                transfers: TransferManager::new(),
                office: OfficeManager::shared(),
                sync: Arc::new(SyncManager::new()),
            }),
        })
    }

    pub fn settings(&self) -> Settings {
        self.inner.settings.read().clone()
    }

    pub fn save(&self) -> Result<()> {
        config::save_settings(&self.inner.settings.read())
    }

    pub fn set_auth(&self, status: AuthStatus) {
        *self.inner.auth.lock() = status;
    }

    pub fn auth_status(&self) -> AuthStatus {
        self.inner.auth.lock().clone()
    }

    pub fn upsert_account(&self, account: Account) -> Result<()> {
        {
            let mut settings = self.inner.settings.write();
            if let Some(existing) = settings.accounts.iter_mut().find(|a| a.id == account.id) {
                *existing = account.clone();
            } else {
                settings.accounts.push(account.clone());
            }
            settings.active_account = Some(account.id.clone());
        }
        self.save()
    }

    pub fn remove_account(&self, id: &str) -> Result<()> {
        {
            let mut settings = self.inner.settings.write();
            settings.accounts.retain(|a| a.id != id);
            if settings.active_account.as_deref() == Some(id) {
                settings.active_account = settings.accounts.first().map(|a| a.id.clone());
            }
        }
        let _ = TokenStore::delete(id);
        self.save()
    }

    pub fn activate(&self, id: &str) -> Result<()> {
        {
            let mut settings = self.inner.settings.write();
            if !settings.accounts.iter().any(|a| a.id == id) {
                bail!("账号不存在");
            }
            settings.active_account = Some(id.to_string());
        }
        self.save()
    }

    pub fn update_settings<F: FnOnce(&mut Settings)>(&self, f: F) -> Result<Settings> {
        let updated = {
            let mut settings = self.inner.settings.write();
            f(&mut settings);
            settings.clone()
        };
        self.save()?;
        Ok(updated)
    }

    pub fn drive(&self, account: Option<&str>) -> Result<DriveClient> {
        let settings = self.settings();
        let email = account
            .map(|s| s.to_string())
            .or_else(|| settings.active_account.clone())
            .ok_or_else(|| anyhow::anyhow!("还没有登录 Google 账号"))?;
        if !settings.accounts.iter().any(|a| a.id == email) {
            bail!("账号不存在，请重新登录");
        }
        let (client_id, client_secret) = crate::config::effective_google_client(&settings);
        if client_id.trim().is_empty() || client_secret.trim().is_empty() {
            bail!("请先完成 OAuth 配置：在设置页打开「OAuth 配置教程」，导入 client_secret.json");
        }
        DriveClient::new(&email, &client_id, &client_secret)
    }

    pub fn mounts(&self) -> &Mutex<MountManager> {
        &self.inner.mounts
    }

    pub fn transfers(&self) -> &Arc<TransferManager> {
        &self.inner.transfers
    }

    pub fn office(&self) -> &Arc<OfficeManager> {
        &self.inner.office
    }

    pub fn sync(&self) -> &Arc<SyncManager> {
        &self.inner.sync
    }
}
