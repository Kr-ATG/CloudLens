use crate::config::Account;
use crate::state::AppState;
use anyhow::{anyhow, bail, Context, Result};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, Instant};
use url::Url;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TokenSet {
    pub access_token: String,
    #[serde(default)]
    pub refresh_token: Option<String>,
    pub expires_at: i64,
    #[serde(default)]
    pub token_type: String,
    #[serde(default)]
    pub scope: String,
}

impl TokenSet {
    pub fn is_expired(&self) -> bool {
        chrono::Utc::now().timestamp() >= self.expires_at - 90
    }
}

pub struct TokenStore;

impl TokenStore {
    fn entry(email: &str) -> Result<keyring::Entry> {
        Ok(keyring::Entry::new("CloudLens", email)?)
    }

    pub fn save(email: &str, token: &TokenSet) -> Result<()> {
        let entry = Self::entry(email)?;
        entry.set_password(&serde_json::to_string(token)?)?;
        Ok(())
    }

    pub fn load(email: &str) -> Result<TokenSet> {
        let entry = Self::entry(email)?;
        let text = entry
            .get_password()
            .with_context(|| format!("没有找到 {email} 的登录凭据，请重新登录"))?;
        Ok(serde_json::from_str(&text)?)
    }

    pub fn delete(email: &str) -> Result<()> {
        let entry = Self::entry(email)?;
        match entry.delete_credential() {
            Ok(()) => Ok(()),
            Err(keyring::Error::NoEntry) => Ok(()),
            Err(e) => Err(e.into()),
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum AuthStatus {
    Idle,
    Pending { auth_url: String },
    Success { account: Account },
    Error { message: String },
}

impl Default for AuthStatus {
    fn default() -> Self {
        Self::Idle
    }
}

#[derive(Debug, Deserialize)]
struct TokenResponse {
    access_token: Option<String>,
    expires_in: Option<i64>,
    refresh_token: Option<String>,
    token_type: Option<String>,
    scope: Option<String>,
    error: Option<String>,
    error_description: Option<String>,
}

#[derive(Debug, Deserialize)]
struct DriveAbout {
    user: Option<DriveUser>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DriveUser {
    #[serde(default)]
    email_address: String,
    #[serde(default)]
    display_name: String,
    #[serde(default)]
    photo_link: Option<String>,
}

pub fn token_from_response(resp: TokenResponse) -> Result<TokenSet> {
    if let Some(err) = resp.error {
        bail!("{}: {}", err, resp.error_description.unwrap_or_default());
    }
    let access_token = resp
        .access_token
        .ok_or_else(|| anyhow!("Google 未返回 access_token"))?;
    let expires_in = resp.expires_in.unwrap_or(3600).max(60);
    Ok(TokenSet {
        access_token,
        refresh_token: resp.refresh_token,
        expires_at: chrono::Utc::now().timestamp() + expires_in,
        token_type: resp.token_type.unwrap_or_else(|| "Bearer".into()),
        scope: resp.scope.unwrap_or_default(),
    })
}

pub fn exchange_code(
    client_id: &str,
    client_secret: &str,
    code: &str,
    code_verifier: &str,
    redirect_uri: &str,
) -> Result<TokenSet> {
    let http = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(60))
        .build()?;
    let mut form = vec![
        ("client_id", client_id),
        ("code", code),
        ("code_verifier", code_verifier),
        ("grant_type", "authorization_code"),
        ("redirect_uri", redirect_uri),
    ];
    if !client_secret.is_empty() {
        form.push(("client_secret", client_secret));
    }
    let resp = http
        .post("https://oauth2.googleapis.com/token")
        .form(&form)
        .send()
        .context("请求 Google token 接口失败")?;
    let status = resp.status();
    let text = resp.text()?;
    if !status.is_success() {
        bail!("Google 授权失败（{status}）：{text}");
    }
    let token_resp: TokenResponse =
        serde_json::from_str(&text).with_context(|| format!("解析 token 响应失败: {text}"))?;
    token_from_response(token_resp)
}

pub fn refresh_token(
    client_id: &str,
    client_secret: &str,
    refresh_token: &str,
) -> Result<TokenSet> {
    let http = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(60))
        .build()?;
    let mut form = vec![
        ("client_id", client_id),
        ("refresh_token", refresh_token),
        ("grant_type", "refresh_token"),
    ];
    if !client_secret.is_empty() {
        form.push(("client_secret", client_secret));
    }
    let resp = http
        .post("https://oauth2.googleapis.com/token")
        .form(&form)
        .send()
        .context("刷新 Google token 失败")?;
    let status = resp.status();
    let text = resp.text()?;
    if !status.is_success() {
        bail!("刷新登录凭据失败（{status}）：{text}");
    }
    let mut token = token_from_response(serde_json::from_str(&text)?)?;
    if token.refresh_token.is_none() {
        token.refresh_token = Some(refresh_token.to_string());
    }
    Ok(token)
}

fn fetch_drive_user(access_token: &str) -> Result<DriveUser> {
    let http = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()?;
    let url = "https://www.googleapis.com/drive/v3/about?fields=user(displayName,emailAddress,photoLink)";
    for attempt in 0..3 {
        let resp = http
            .get(url)
            .bearer_auth(access_token)
            .send()
            .context("获取 Google 账号信息失败")?;
        let status = resp.status();
        let text = resp.text()?;
        if status.is_success() {
            let about: DriveAbout = serde_json::from_str(&text)?;
            return about
                .user
                .ok_or_else(|| anyhow!("Google 没有返回账号信息"));
        }
        if status == reqwest::StatusCode::FORBIDDEN
            && text.contains("rateLimitExceeded")
            && attempt < 2
        {
            std::thread::sleep(Duration::from_secs(2 * (attempt as u64 + 1)));
            continue;
        }
        if status == reqwest::StatusCode::FORBIDDEN && text.contains("rateLimitExceeded") {
            bail!("Google 公共登录客户端达到请求配额限制（403）。请稍后重试，或在登录失败提示中导入自己的 OAuth 客户端 client_secret.json。");
        }
        bail!("获取账号信息失败（{status}）：{text}");
    }
    bail!("获取 Google 账号信息失败")
}

fn generate_pkce() -> (String, String) {
    let bytes: [u8; 32] = rand::random();
    let verifier = URL_SAFE_NO_PAD.encode(bytes);
    let digest = Sha256::digest(verifier.as_bytes());
    let challenge = URL_SAFE_NO_PAD.encode(digest);
    (verifier, challenge)
}

fn wait_for_code(listener: &TcpListener, expected_state: &str, timeout: Duration) -> Result<String> {
    let deadline = Instant::now() + timeout;
    loop {
        match listener.accept() {
            Ok((mut stream, _addr)) => {
                let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
                let mut reader = BufReader::new(stream.try_clone()?);
                let mut request_line = String::new();
                if reader.read_line(&mut request_line).is_err() {
                    continue;
                }
                let path = request_line.split_whitespace().nth(1).unwrap_or("/");
                let full = format!("http://127.0.0.1{path}");
                let parsed = Url::parse(&full)?;
                let params: HashMap<String, String> =
                    parsed.query_pairs().into_owned().collect();
                let (title, message, code) = if let Some(err) = params.get("error") {
                    (
                        "授权未完成",
                        format!("Google 返回错误：{err}，可以关闭此页面回到 CloudLens 重试。"),
                        Err(anyhow!("Google 授权被取消：{err}")),
                    )
                } else if params.get("state").map(String::as_str) != Some(expected_state) {
                    (
                        "授权校验失败",
                        "state 参数不匹配，可以关闭此页面重试。".to_string(),
                        Err(anyhow!("OAuth state 校验失败")),
                    )
                } else if let Some(code) = params.get("code") {
                    (
                        "CloudLens 授权成功",
                        "已拿到 Google 授权，可以关闭此页面回到 CloudLens。".to_string(),
                        Ok(code.clone()),
                    )
                } else {
                    (
                        "等待授权",
                        "没有收到授权码，可以关闭此页面重试。".to_string(),
                        Err(anyhow!("没有收到 code 参数")),
                    )
                };
                let html = format!(
                    "<!doctype html><html><head><meta charset=\"utf-8\"><title>{title}</title>\
                     <style>body{{font-family:'Segoe UI',sans-serif;background:#0f1115;color:#e8eaf0;\
                     display:flex;align-items:center;justify-content:center;height:100vh;margin:0}}\
                     .box{{text-align:center;padding:40px 48px;border:1px solid #2a2f3a;border-radius:16px;\
                     background:#151922}}h1{{font-size:22px;margin:0 0 12px}}p{{color:#9aa3b2;margin:0}}\
                     </style></head><body><div class=\"box\"><h1>{title}</h1><p>{message}</p></div>\
                     <script>setTimeout(function(){{try{{window.close()}}catch(e){{}}}},1600)</script></body></html>"
                );
                let response = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    html.as_bytes().len(),
                    html
                );
                let _ = stream.write_all(response.as_bytes());
                let _ = stream.flush();
                return code;
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                if Instant::now() >= deadline {
                    bail!("等待浏览器授权超时，请重试");
                }
                std::thread::sleep(Duration::from_millis(120));
            }
            Err(e) => return Err(e.into()),
        }
    }
}

fn finish_auth(
    state: &AppState,
    client_id: &str,
    client_secret: &str,
    code: &str,
    verifier: &str,
    redirect_uri: &str,
) -> Result<Account> {
    let token = exchange_code(client_id, client_secret, code, verifier, redirect_uri)?;
    let info = fetch_drive_user(&token.access_token)?;
    if info.email_address.is_empty() {
        bail!("Google 账号没有返回邮箱地址，无法创建账号记录");
    }
    TokenStore::save(&info.email_address, &token)?;
    let account = Account {
        id: info.email_address.clone(),
        email: info.email_address,
        name: if info.display_name.is_empty() {
            "Google 账号".to_string()
        } else {
            info.display_name
        },
        picture: info.photo_link,
        added_at: chrono::Utc::now().timestamp(),
    };
    state.upsert_account(account.clone())?;
    Ok(account)
}

fn open_login_window(url: &str) -> Result<()> {
    let mut candidates: Vec<PathBuf> = vec![
        PathBuf::from(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
        PathBuf::from(r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"),
        PathBuf::from(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        PathBuf::from(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
    ];
    if let Ok(local) = std::env::var("LOCALAPPDATA") {
        candidates.push(PathBuf::from(local).join(r"Google\Chrome\Application\chrome.exe"));
    }
    for browser in candidates {
        if !browser.exists() {
            continue;
        }
        let result = Command::new(&browser)
            .arg(format!("--app={url}"))
            .arg("--window-size=560,760")
            .arg("--window-position=640,140")
            .spawn();
        if result.is_ok() {
            return Ok(());
        }
    }
    open::that(url).context("打开 Google 登录窗口失败")
}

pub fn start_auth(
    state: AppState,
    client_id: String,
    client_secret: String,
) -> Result<String> {
    if client_id.trim().is_empty() {
        bail!("请先在设置中填写 Google OAuth 客户端 ID");
    }
    let listener = TcpListener::bind(("127.0.0.1", 0))?;
    listener.set_nonblocking(true)?;
    let port = listener.local_addr()?.port();
    let redirect_uri = format!("http://localhost:{port}/oauth2callback");
    let (verifier, challenge) = generate_pkce();
    let oauth_state = uuid::Uuid::new_v4().to_string();
    let mut url = Url::parse("https://accounts.google.com/o/oauth2/v2/auth")?;
    url.query_pairs_mut()
        .append_pair("client_id", &client_id)
        .append_pair("redirect_uri", &redirect_uri)
        .append_pair("response_type", "code")
        .append_pair("scope", "https://www.googleapis.com/auth/drive")
        .append_pair("code_challenge", &challenge)
        .append_pair("code_challenge_method", "S256")
        .append_pair("access_type", "offline")
        .append_pair("prompt", "consent")
        .append_pair("state", &oauth_state);
    let auth_url = url.to_string();

    state.set_auth(AuthStatus::Pending {
        auth_url: auth_url.clone(),
    });

    let st = state.clone();
    let cid = client_id.clone();
    let secret = client_secret.clone();
    std::thread::spawn(move || {
        let result = (|| -> Result<Account> {
            let code = wait_for_code(&listener, &oauth_state, Duration::from_secs(300))?;
            finish_auth(&st, &cid, &secret, &code, &verifier, &redirect_uri)
        })();
        match result {
            Ok(account) => st.set_auth(AuthStatus::Success { account }),
            Err(e) => st.set_auth(AuthStatus::Error {
                message: e.to_string(),
            }),
        }
    });

    let _ = open_login_window(&auth_url);
    Ok(auth_url)
}

#[allow(dead_code)]
pub fn empty_mutex() -> Mutex<()> {
    Mutex::new(())
}
