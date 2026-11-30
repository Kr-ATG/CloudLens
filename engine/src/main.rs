#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod api;
mod auth;
mod config;
mod google;
mod mount;
mod state;
mod transfers;

use anyhow::Result;
use std::sync::Mutex;
use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> Result<()> {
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

    let args: Vec<String> = std::env::args().collect();
    let mut desired_port: u16 = 47653;
    if let Some(idx) = args.iter().position(|a| a == "--port") {
        if let Some(value) = args.get(idx + 1) {
            desired_port = value.parse().unwrap_or(47653);
        }
    }

    let state = state::AppState::load()?;
    let app = api::router(state);

    let listener = match tokio::net::TcpListener::bind(("127.0.0.1", desired_port)).await {
        Ok(l) => l,
        Err(_) => tokio::net::TcpListener::bind(("127.0.0.1", 0)).await?,
    };
    let addr = listener.local_addr()?;
    std::fs::write(config::port_path(), addr.port().to_string())?;
    tracing::info!("CloudLens engine listening on http://{addr}");
    println!("CLOUDLENS_PORT={}", addr.port());

    axum::serve(listener, app).await?;
    Ok(())
}
