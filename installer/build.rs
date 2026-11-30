use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-env-changed=CLOUDLENS_INNER_SETUP");
    println!("cargo:rerun-if-env-changed=CLOUDLENS_VERSION");
    println!(
        "cargo:rustc-env=CLOUDLENS_VERSION={}",
        env::var("CLOUDLENS_VERSION").unwrap_or_else(|_| "1.0.0".to_string())
    );
    println!("cargo:rerun-if-changed=app.rc");
    println!("cargo:rerun-if-changed=app.manifest");
    println!("cargo:rerun-if-changed=app.ico");

    let out = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR"));
    let inner = env::var("CLOUDLENS_INNER_SETUP")
        .expect("CLOUDLENS_INNER_SETUP 未设置：请先用 build.ps1 生成内层安装包");
    let inner_path = PathBuf::from(&inner);
    if !inner_path.exists() {
        panic!("内层安装包不存在：{inner}");
    }
    fs::copy(&inner_path, out.join("inner-setup.exe")).expect("复制内层安装包失败");
    fs::write(
        out.join("inner.rs"),
        "pub const INNER_SETUP: &[u8] = include_bytes!(concat!(env!(\"OUT_DIR\"), \"/inner-setup.exe\"));\n",
    )
    .expect("写入 inner.rs 失败");

    // 资源：应用图标
    let res = out.join("app.res");
    let status = Command::new("rc.exe")
        .current_dir(env::var("CARGO_MANIFEST_DIR").unwrap())
        .args(["/nologo", "/fo"])
        .arg(&res)
        .arg("app.rc")
        .status()
        .expect("找不到 rc.exe（请在 vcvars64 环境下构建）");
    if !status.success() {
        panic!("rc.exe 编译资源失败");
    }
    println!("cargo:rustc-link-arg-bins={}", res.display());

    // 清单（管理员权限 + DPI）通过 .rc 的 RT_MANIFEST 资源嵌入；
    // 关掉链接器自带的清单生成，避免与资源里的 requestedExecutionLevel 冲突。
    println!("cargo:rustc-link-arg-bins=/MANIFEST:NO");
}
