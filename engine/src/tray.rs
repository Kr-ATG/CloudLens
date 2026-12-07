//! 系统托盘图标 + 托盘右键菜单。
//!
//! 托盘跑在 Rust 引擎里（不是 Flutter 插件），所以即使主窗口被隐藏到托盘，
//! 图标和菜单依然可用。菜单里的「显示 / 隐藏 / 立即同步」直接由引擎处理，
//! 「传输中心 / 退出」会放进队列，由 Flutter 每秒轮询后执行。

use crate::state::AppState;
use parking_lot::Mutex;
use std::sync::atomic::{AtomicIsize, Ordering};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

const WM_TRAY: u32 = 0x8000 + 1;
const WM_DESTROY: u32 = 0x0002;
const WM_CLOSE: u32 = 0x0010;
const WM_LBUTTONUP: u32 = 0x0202;
const WM_LBUTTONDBLCLK: u32 = 0x0203;
const WM_RBUTTONUP: u32 = 0x0205;
const WM_CONTEXTMENU: u32 = 0x007B;
const NIM_ADD: u32 = 0;
const NIM_DELETE: u32 = 2;
const NIF_MESSAGE: u32 = 0x1;
const NIF_ICON: u32 = 0x2;
const NIF_TIP: u32 = 0x4;
const GMEM_MOVEABLE: u32 = 0x0002;
const CF_UNICODETEXT: u32 = 13;

static ACTIONS: OnceLock<Mutex<Vec<String>>> = OnceLock::new();

/// 托盘窗口句柄。退出时先给它发 WM_CLOSE，让线程执行 NIM_DELETE 删除图标。
static TRAY_HWND: AtomicIsize = AtomicIsize::new(0);

fn action_queue() -> &'static Mutex<Vec<String>> {
    ACTIONS.get_or_init(|| Mutex::new(Vec::new()))
}

pub(crate) fn push_action(action: &str) {
    let mut queue = action_queue().lock();
    if queue.len() < 32 {
        queue.push(action.to_string());
    }
}

/// 托盘自绘菜单点击后统一走这里。
pub(crate) fn perform_action(action: &str) {
    match action {
        "show" => show_app(),
        "hide" => hide_app(),
        "sync" => {
            if let Some(state) = tray_state() {
                std::thread::spawn(move || {
                    let _ = state.sync().run_now(state.clone());
                });
            }
        }
        "toggle_sync" => {
            if let Some(state) = tray_state() {
                std::thread::spawn(move || {
                    let enabled = state.settings().sync.enabled;
                    if state
                        .update_settings(|settings| settings.sync.enabled = !enabled)
                        .is_err()
                    {
                        return;
                    }
                    if enabled {
                        state.sync().stop();
                    } else {
                        state.sync().restart(state.clone());
                    }
                    push_action("sync_changed");
                });
            }
        }
        // 打开 Google Drive 网页版。
        "drive" => {
            let _ = crate::shell::open_external_url("https://drive.google.com/drive/my-drive");
        }
        // 退出：先交给 Flutter 处理（销毁窗口）；若 Flutter 无响应，4 秒后
        // 引擎自行清理托盘图标并退出，避免留下幽灵图标。
        "quit" => {
            push_action("quit");
            std::thread::spawn(|| {
                std::thread::sleep(Duration::from_secs(4));
                quit();
            });
        }
        // 复制 CloudLens 自己的下载 / 分享链接。
        "share_app" => {
            copy_to_clipboard("https://github.com/Kr-ATG/CloudLens/releases/latest");
            crate::notify::info(
                "分享链接已复制",
                "CloudLens 云镜 · 下载与介绍页",
                "粘贴到聊天窗口即可分享",
            );
        }
        // 主界面可能被隐藏在托盘（开机自启默认就是隐藏启动），先把它显示
        // 出来，再让 Flutter 轮询切到对应页面。
        "files" | "transfers" | "settings" => {
            show_app();
            push_action(action);
        }
        other => push_action(other),
    }
}

/// 把文本写入 Windows 剪贴板（托盘菜单「复制应用分享链接」用）。
fn copy_to_clipboard(text: &str) {
    unsafe {
        if OpenClipboard(0) == 0 {
            return;
        }
        let _ = EmptyClipboard();
        let text = wide(text);
        let bytes = text.len() * std::mem::size_of::<u16>();
        let handle = GlobalAlloc(GMEM_MOVEABLE, bytes);
        if handle != 0 {
            let ptr = GlobalLock(handle);
            if !ptr.is_null() {
                std::ptr::copy_nonoverlapping(text.as_ptr() as *const u8, ptr as *mut u8, bytes);
                let _ = GlobalUnlock(handle);
                if SetClipboardData(CF_UNICODETEXT, handle) == 0 {
                    let _ = GlobalFree(handle);
                }
            } else {
                let _ = GlobalFree(handle);
            }
        }
        let _ = CloseClipboard();
    }
}

/// 主窗口当前是否可见（托盘菜单据此显示「显示」或「隐藏」）。
pub(crate) fn app_visible() -> bool {
    let hwnd = find_app_window();
    hwnd != 0 && unsafe { IsWindowVisible(hwnd) != 0 }
}

/// 取出待处理动作（Flutter 轮询用）。
pub fn take_actions() -> Vec<String> {
    let mut queue = action_queue().lock();
    std::mem::take(&mut *queue)
}

/// 启动托盘（只在应用启动引擎时传入 `--tray` 才会调用）。
pub fn start(state: AppState) {
    remember_state(state);
    let _ = std::thread::Builder::new()
        .name("cloudlens-tray".into())
        .spawn(move || unsafe {
            let instance = GetModuleHandleW(std::ptr::null());
            register_class(instance);
            let class_name = wide("CloudLensTrayWnd");
            let title = wide("CloudLens");
            let hwnd = CreateWindowExW(
                0,
                class_name.as_ptr(),
                title.as_ptr(),
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                instance,
                std::ptr::null_mut(),
            );
            if hwnd == 0 {
                tracing::warn!("failed to create tray window");
                return;
            }
            TRAY_HWND.store(hwnd, Ordering::SeqCst);

            let icon = load_icon();
            let nid = NotifyIconDataW::new(hwnd, icon);
            let added = Shell_NotifyIconW(NIM_ADD, &nid);
            tracing::info!("tray icon registered: {added}");

            spawn_watchdog();

            let mut msg: Msg = std::mem::zeroed();
            while GetMessageW(&mut msg, 0, 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }

            Shell_NotifyIconW(NIM_DELETE, &nid);
            if icon != 0 {
                DestroyIcon(icon);
            }
            TRAY_HWND.store(0, Ordering::SeqCst);
            // 托盘线程是引擎的 UI 线程；清理完图标后整个进程退出。
            std::process::exit(0);
        });
}

/// 请求退出引擎：先走正常窗口销毁流程（删除托盘图标），超时再强制结束。
pub fn quit() {
    std::thread::spawn(|| {
        std::thread::sleep(Duration::from_millis(120));
        let hwnd = TRAY_HWND.load(Ordering::SeqCst);
        if hwnd != 0 {
            unsafe {
                let _ = PostMessageW(hwnd, WM_CLOSE, 0, 0);
            }
            std::thread::sleep(Duration::from_millis(1200));
        }
        std::process::exit(0);
    });
}

/// 主窗口消失（崩溃 / 被强杀）后，托盘线程负责把引擎也收掉，避免残留进程。
fn spawn_watchdog() {
    std::thread::spawn(|| {
        let start = Instant::now();
        let mut missing = 0;
        loop {
            std::thread::sleep(Duration::from_secs(5));
            if start.elapsed() < Duration::from_secs(30) {
                continue;
            }
            if find_app_window() == 0 {
                missing += 1;
                if missing >= 3 {
                    std::process::exit(0);
                }
            } else {
                missing = 0;
            }
        }
    });
}

unsafe extern "system" fn wnd_proc(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize {
    unsafe {
        match msg {
            WM_TRAY => {
                let event = lp as u32;
                match event {
                    WM_LBUTTONUP | WM_LBUTTONDBLCLK => show_app(),
                    WM_RBUTTONUP | WM_CONTEXTMENU => crate::tray_menu::show(hwnd),
                    _ => {}
                }
                0
            }
            WM_DESTROY => {
                PostQuitMessage(0);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wp, lp),
        }
    }
}

fn find_app_window() -> isize {
    crate::notify::find_window_by_class("FLUTTER_RUNNER_WIN32_WINDOW")
}

fn show_app() {
    let hwnd = find_app_window();
    if hwnd != 0 {
        unsafe {
            ShowWindow(hwnd, 9); // SW_RESTORE
            ShowWindow(hwnd, 5); // SW_SHOW
            SetForegroundWindow(hwnd);
        }
    }
}

fn hide_app() {
    let hwnd = find_app_window();
    if hwnd != 0 {
        unsafe {
            ShowWindow(hwnd, 0); // SW_HIDE
        }
    }
}

pub(crate) fn load_icon() -> isize {
    unsafe {
        if let Ok(exe) = std::env::current_exe() {
            let app = exe.with_file_name("cloudlens.exe");
            if app.exists() {
                let path = wide(&app.to_string_lossy());
                let mut large = 0isize;
                let mut small = 0isize;
                let count = ExtractIconExW(path.as_ptr(), 0, &mut large, &mut small, 1);
                if count > 0 {
                    if large != 0 {
                        DestroyIcon(large);
                    }
                    if small != 0 {
                        return small;
                    }
                }
            }
        }
        LoadIconW(0, 32512 as *const u16)
    }
}

static REGISTERED: OnceLock<()> = OnceLock::new();

fn register_class(instance: isize) {
    REGISTERED.get_or_init(|| unsafe {
        let class_name = wide("CloudLensTrayWnd");
        let wc = WndClassW {
            style: 0,
            lpfn_wnd_proc: Some(wnd_proc),
            cb_cls_extra: 0,
            cb_wnd_extra: 0,
            h_instance: instance,
            h_icon: 0,
            h_cursor: LoadCursorW(0, 32512 as *const u16),
            hbr_background: 0,
            lpsz_menu_name: std::ptr::null(),
            lpsz_class_name: class_name.as_ptr(),
        };
        RegisterClassW(&wc);
    });
}

// ---------------------------------------------------------------------------
// 结构体与常量
// ---------------------------------------------------------------------------

#[repr(C)]
struct Point {
    x: i32,
    y: i32,
}

#[repr(C)]
struct Msg {
    hwnd: isize,
    message: u32,
    w_param: usize,
    l_param: isize,
    time: u32,
    pt: Point,
}

#[repr(C)]
struct WndClassW {
    style: u32,
    lpfn_wnd_proc: Option<unsafe extern "system" fn(isize, u32, usize, isize) -> isize>,
    cb_cls_extra: i32,
    cb_wnd_extra: i32,
    h_instance: isize,
    h_icon: isize,
    h_cursor: isize,
    hbr_background: isize,
    lpsz_menu_name: *const u16,
    lpsz_class_name: *const u16,
}

#[repr(C)]
struct NotifyIconDataW {
    cb_size: u32,
    hwnd: isize,
    uid: u32,
    flags: u32,
    callback_message: u32,
    hicon: isize,
    tip: [u16; 128],
    state: u32,
    state_mask: u32,
    info: [u16; 256],
    version: u32,
    info_title: [u16; 64],
    info_flags: u32,
    guid_item: [u8; 16],
    balloon_icon: isize,
}

impl NotifyIconDataW {
    fn new(hwnd: isize, icon: isize) -> Self {
        let mut data: Self = unsafe { std::mem::zeroed() };
        data.cb_size = std::mem::size_of::<Self>() as u32;
        data.hwnd = hwnd;
        data.uid = 1;
        data.flags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        data.callback_message = WM_TRAY;
        data.hicon = icon;
        let tip = wide("CloudLens 云镜");
        for (index, ch) in tip.iter().take(127).enumerate() {
            data.tip[index] = *ch;
        }
        data
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

// ---------------------------------------------------------------------------
// Win32
// ---------------------------------------------------------------------------

#[link(name = "user32")]
unsafe extern "system" {
    fn RegisterClassW(class: *const WndClassW) -> u16;
    fn CreateWindowExW(
        ex_style: u32,
        class_name: *const u16,
        window_name: *const u16,
        style: u32,
        x: i32,
        y: i32,
        width: i32,
        height: i32,
        parent: isize,
        menu: isize,
        instance: isize,
        param: *mut std::ffi::c_void,
    ) -> isize;
    fn DefWindowProcW(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize;
    fn PostQuitMessage(code: i32);
    fn GetMessageW(msg: *mut Msg, hwnd: isize, min: u32, max: u32) -> i32;
    fn TranslateMessage(msg: *const Msg) -> i32;
    fn DispatchMessageW(msg: *const Msg) -> isize;
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn IsWindowVisible(hwnd: isize) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn PostMessageW(hwnd: isize, msg: u32, wp: usize, lp: isize) -> i32;
    fn GetModuleHandleW(name: *const u16) -> isize;
    fn LoadCursorW(instance: isize, name: *const u16) -> isize;
    fn LoadIconW(instance: isize, name: *const u16) -> isize;
    fn DestroyIcon(icon: isize) -> i32;
    fn OpenClipboard(owner: isize) -> i32;
    fn EmptyClipboard() -> i32;
    fn SetClipboardData(format: u32, data: isize) -> isize;
    fn CloseClipboard() -> i32;
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn GlobalAlloc(flags: u32, bytes: usize) -> isize;
    fn GlobalLock(handle: isize) -> *mut std::ffi::c_void;
    fn GlobalUnlock(handle: isize) -> i32;
    fn GlobalFree(handle: isize) -> isize;
}

#[link(name = "shell32")]
unsafe extern "system" {
    fn Shell_NotifyIconW(message: u32, data: *const NotifyIconDataW) -> i32;
    fn ExtractIconExW(
        file: *const u16,
        index: i32,
        large: *mut isize,
        small: *mut isize,
        count: u32,
    ) -> u32;
}

// 托盘菜单里的「立即同步」需要 AppState，用全局弱引用持有（引擎生命周期内有效）。
static STATE: OnceLock<AppState> = OnceLock::new();

pub fn remember_state(state: AppState) {
    let _ = STATE.set(state);
}

pub fn tray_state() -> Option<AppState> {
    STATE.get().cloned()
}
