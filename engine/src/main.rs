#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod api;
mod auth;
mod config;
mod google;
mod mount;
mod notify;
mod shell;
mod startup;
mod state;
mod sync;
mod transfers;
mod tray;
mod tray_menu;

use anyhow::Result;
use std::sync::Mutex;
use tracing_subscriber::EnvFilter;

fn main() -> Result<()> {
    // 右键菜单会直接调用 `cloudlens-engine.exe --shell-*`，这条路径不需要启动服务。
    if let Some(code) = handle_shell_cli() {
        std::process::exit(code);
    }

    let log_file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(config::log_path())?;
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info"));
    tracing_subscriber::fmt()
        .with_writer(Mutex::new(log_file))
        .with_ansi(false)
        .with_env_filter(filter)
        .init();

    // MSIX 版自愈：清掉旧版写进 HKCU Run 的启动项，避免和 StartupTask 重复拉起。
    startup::cleanup_legacy();

    let args: Vec<String> = std::env::args().collect();
    let mut desired_port: u16 = 47653;
    if let Some(idx) = args.iter().position(|a| a == "--port") {
        if let Some(value) = args.get(idx + 1) {
            desired_port = value.parse().unwrap_or(47653);
        }
    }

    let state = state::AppState::load()?;
    if args.iter().any(|a| a == "--tray") {
        tray::start(state.clone());
    }
    if state.settings().sync.enabled {
        state.sync().restart(state.clone());
    }
    let app = api::router(state);

    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()?
        .block_on(async move {
            let listener = match tokio::net::TcpListener::bind(("127.0.0.1", desired_port)).await {
                Ok(l) => l,
                Err(_) => tokio::net::TcpListener::bind(("127.0.0.1", 0)).await?,
            };
            let addr = listener.local_addr()?;
            std::fs::write(config::port_path(), addr.port().to_string())?;
            tracing::info!("CloudLens engine listening on http://{addr}");
            println!("CLOUDLENS_PORT={}", addr.port());
            axum::serve(listener, app).await?;
            Ok::<(), anyhow::Error>(())
        })
}

fn handle_shell_cli() -> Option<i32> {
    let args: Vec<String> = std::env::args().collect();
    let idx = args.iter().position(|a| a.starts_with("--shell-"))?;
    let flag = args[idx].clone();
    let rest: Vec<String> = args[idx + 1..].to_vec();
    let path = rest.first().cloned().unwrap_or_default();
    let result = match flag.as_str() {
        "--shell-upload" => shell::cli_upload(&rest),
        "--shell-sync" => shell::cli_sync(&path),
        "--shell-install" => shell::cli_install_menu(),
        "--shell-uninstall" => shell::cli_uninstall_menu(),
        _ => return None,
    };
    Some(match result {
        Ok(()) => 0,
        Err(_) => 1,
    })
}
