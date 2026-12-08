//! 上传完成后的桌面通知：自绘无边框小窗 + 提示音。
//!
//! 不依赖 Windows 通知中心（用户要求「自制界面」）：窗口用 GDI 绘制，
//! 右下角滑出式淡入、3 秒后自动消失，点击可把主窗口带到前台。
//! 声音用 winmm 的 `PlaySoundW` 播放内存里合成的两声提示音，不需要额外资源文件。

use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

const WND_CLASS: &str = "CloudLensNotifyWnd";
const WND_W: i32 = 380;
const WND_H: i32 = 92;
const MARGIN: i32 = 18;

#[derive(Clone)]
struct Notice {
    title: String,
    body: String,
    detail: String,
    ok: bool,
    size: u64,
}

static TX: OnceLock<Sender<Notice>> = OnceLock::new();

/// 启动通知线程（第一次通知时自动调用）。
fn ensure_started() {
    TX.get_or_init(|| {
        let (tx, rx) = channel::<Notice>();
        let _ = std::thread::Builder::new()
            .name("cloudlens-notify".into())
            .spawn(move || run(rx));
        tx
    });
}

/// 一个上传任务结束（成功或失败）时调用。
pub fn upload_finished(name: &str, size: u64, ok: bool) {
    let settings = crate::config::load_settings();
    if !settings.ui.notify_upload_done {
        return;
    }
    ensure_started();
    let detail = if ok {
        format!("已上传 · {}", human_size(size))
    } else {
        "请到「传输」页查看失败原因".to_string()
    };
    let notice = Notice {
        title: if ok { "上传完成".into() } else { "上传失败".into() },
        body: truncate(name, 46),
        detail,
        ok,
        size,
    };
    if let Some(tx) = TX.get() {
        let _ = tx.send(notice);
    }
}

/// 通用的轻量提示（例如托盘菜单复制分享链接后）。
pub fn info(title: &str, body: &str, detail: &str) {
    ensure_started();
    let notice = Notice {
        title: title.to_string(),
        body: body.to_string(),
        detail: detail.to_string(),
        ok: true,
        size: 0,
    };
    if let Some(tx) = TX.get() {
        let _ = tx.send(notice);
    }
}

fn run(rx: Receiver<Notice>) {
    while let Ok(first) = rx.recv() {
        let mut batch = vec![first];
        let deadline = Instant::now() + Duration::from_millis(600);
        while batch.len() < 8 {
            let now = Instant::now();
            if now >= deadline {
                break;
            }
            match rx.recv_timeout(deadline.saturating_duration_since(now)) {
                Ok(next) => batch.push(next),
                Err(_) => break,
            }
        }

        let (title, body, detail, ok) = if batch.len() == 1 {
            let item = &batch[0];
            (
                item.title.clone(),
                item.body.clone(),
                item.detail.clone(),
                item.ok,
            )
        } else {
            let ok = batch.iter().all(|n| n.ok);
            let total: u64 = batch.iter().map(|n| n.size).sum();
            let names = batch
                .iter()
                .take(2)
                .map(|n| n.body.clone())
                .collect::<Vec<_>>()
                .join("、");
            let body = if batch.len() > 2 {
                format!("{names} 等 {} 个文件", batch.len())
            } else {
                names
            };
            (
                if ok {
                    format!("{} 个文件上传完成", batch.len())
                } else {
                    format!("{} 个文件上传结束", batch.len())
                },
                body,
                if ok {
                    format!("共 {}", human_size(total))
                } else {
                    "部分文件失败，请到「传输」页查看".to_string()
                },
                ok,
            )
        };

        show_window(&title, &body, &detail, ok);
        if crate::config::load_settings().ui.notify_sound {
            play_sound();
        }
    }
}

// ---------------------------------------------------------------------------
// 窗口
// ---------------------------------------------------------------------------

struct Payload {
    title: String,
    body: String,
    detail: String,
    ok: bool,
    start: Instant,
}

#[repr(C)]
struct Rect {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
}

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
struct PaintStruct {
    hdc: isize,
    f_erase: i32,
    rc_paint: Rect,
    f_restore: i32,
    f_inc_update: i32,
    rgb_reserved: [u8; 32],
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

const WS_POPUP: u32 = 0x8000_0000;
const WS_EX_TOPMOST: u32 = 0x0000_0008;
const WS_EX_TOOLWINDOW: u32 = 0x0000_0080;
const WS_EX_LAYERED: u32 = 0x0008_0000;
const SW_SHOWNOACTIVATE: i32 = 4;
const WM_PAINT: u32 = 0x000F;
const WM_TIMER: u32 = 0x0113;
const WM_DESTROY: u32 = 0x0002;
const WM_LBUTTONUP: u32 = 0x0202;
const WM_ERASEBKGND: u32 = 0x0014;
const GWLP_USERDATA: i32 = -21;
const LWA_ALPHA: u32 = 0x2;
const SPI_GETWORKAREA: u32 = 0x0030;
const TRANSPARENT: i32 = 1;
const DT_LEFT: u32 = 0;
const DT_RIGHT: u32 = 0x2;
const DT_VCENTER: u32 = 0x4;
const DT_SINGLELINE: u32 = 0x20;
const DT_END_ELLIPSIS: u32 = 0x8000;
const DT_NOPREFIX: u32 = 0x0800;
const FW_NORMAL: i32 = 400;
const FW_SEMIBOLD: i32 = 600;
const DEFAULT_CHARSET: u32 = 1;
const CLEARTYPE_QUALITY: u32 = 5;
const PS_SOLID: i32 = 0;
const SRCCOPY: u32 = 0x00CC_0020;
const NULL_BRUSH: i32 = 5;

fn rgb(r: u8, g: u8, b: u8) -> u32 {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

static REGISTERED: OnceLock<()> = OnceLock::new();

fn show_window(title: &str, body: &str, detail: &str, ok: bool) {
    unsafe {
        let instance = GetModuleHandleW(std::ptr::null());
        REGISTERED.get_or_init(|| {
            let class_name = wide(WND_CLASS);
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

        let mut work = Rect {
            left: 0,
            top: 0,
            right: 1280,
            bottom: 720,
        };
        SystemParametersInfoW(
            SPI_GETWORKAREA,
            0,
            &mut work as *mut Rect as *mut std::ffi::c_void,
            0,
        );
        let x = (work.right - WND_W - MARGIN).max(0);
        let y = (work.bottom - WND_H - MARGIN).max(0);

        let class_name = wide(WND_CLASS);
        let window_title = wide("CloudLens");
        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
            class_name.as_ptr(),
            window_title.as_ptr(),
            WS_POPUP,
            x,
            y,
            WND_W,
            WND_H,
            0,
            0,
            instance,
            std::ptr::null_mut(),
        );
        if hwnd == 0 {
            return;
        }

        let payload = Box::into_raw(Box::new(Payload {
            title: title.to_string(),
            body: body.to_string(),
            detail: detail.to_string(),
            ok,
            start: Instant::now(),
        }));
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, payload as isize);

        let region = CreateRoundRectRgn(0, 0, WND_W + 1, WND_H + 1, 18, 18);
        SetWindowRgn(hwnd, region, 1);
        SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
        SetTimer(hwnd, 1, 16, 0);

        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        UpdateWindow(hwnd);

        let mut msg: Msg = std::mem::zeroed();
        while GetMessageW(&mut msg, 0, 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

unsafe extern "system" fn wnd_proc(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize {
    match msg {
        WM_PAINT => {
            paint(hwnd);
            0
        }
        WM_ERASEBKGND => 1,
        WM_TIMER => {
            tick(hwnd);
            0
        }
        WM_LBUTTONUP => {
            focus_app();
            DestroyWindow(hwnd);
            0
        }
        WM_DESTROY => {
            let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut Payload;
            if !ptr.is_null() {
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                drop(Box::from_raw(ptr));
            }
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn tick(hwnd: isize) {
    unsafe {
        let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut Payload;
        if ptr.is_null() {
            return;
        }
        let elapsed = (*ptr).start.elapsed().as_millis() as i64;
        let alpha = if elapsed < 180 {
            (elapsed * 255 / 180).clamp(0, 255) as u8
        } else if elapsed < 3200 {
            255
        } else if elapsed < 3500 {
            ((3500 - elapsed) * 255 / 300).clamp(0, 255) as u8
        } else {
            DestroyWindow(hwnd);
            return;
        };
        SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
    }
}

fn paint(hwnd: isize) {
    unsafe {
        let mut ps: PaintStruct = std::mem::zeroed();
        let hdc = BeginPaint(hwnd, &mut ps);
        if hdc == 0 {
            return;
        }
        let mut client = Rect {
            left: 0,
            top: 0,
            right: WND_W,
            bottom: WND_H,
        };
        GetClientRect(hwnd, &mut client);
        let width = client.right;
        let height = client.bottom;

        let mem = CreateCompatibleDC(hdc);
        let bitmap = CreateCompatibleBitmap(hdc, width, height);
        let old_bitmap = SelectObject(mem, bitmap);

        let bg = CreateSolidBrush(rgb(16, 16, 18));
        FillRect(mem, &client, bg);
        DeleteObject(bg);

        // 细边框
        let border = CreateSolidBrush(rgb(42, 42, 46));
        FrameRect(mem, &client, border);
        DeleteObject(border);

        let payload = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut Payload;
        let ok = !payload.is_null() && (*payload).ok;

        // 左侧圆形图标 + 对勾 / 感叹号
        let ring = CreatePen(PS_SOLID, 2, rgb(228, 228, 232));
        let old_pen = SelectObject(mem, ring);
        let old_brush = SelectObject(mem, GetStockObject(NULL_BRUSH));
        Ellipse(mem, 20, 30, 52, 62);
        let mark = CreatePen(PS_SOLID, 2, if ok { rgb(228, 228, 232) } else { rgb(214, 138, 138) });
        SelectObject(mem, mark);
        if ok {
            MoveToEx(mem, 28, 46, std::ptr::null_mut());
            LineTo(mem, 34, 52);
            LineTo(mem, 45, 39);
        } else {
            MoveToEx(mem, 36, 38, std::ptr::null_mut());
            LineTo(mem, 36, 48);
            MoveToEx(mem, 36, 53, std::ptr::null_mut());
            LineTo(mem, 36, 55);
        }
        DeleteObject(mark);
        SelectObject(mem, old_brush);
        SelectObject(mem, old_pen);
        DeleteObject(ring);

        SetBkMode(mem, TRANSPARENT);

        let title = if payload.is_null() {
            "上传完成".to_string()
        } else {
            (*payload).title.clone()
        };
        let body = if payload.is_null() {
            String::new()
        } else {
            (*payload).body.clone()
        };
        let detail = if payload.is_null() {
            String::new()
        } else {
            (*payload).detail.clone()
        };

        let font_title = CreateFontW(
            -16, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );
        let font_body = CreateFontW(
            -12, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );
        let font_small = CreateFontW(
            -10, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );

        let old_font = SelectObject(mem, font_title);
        SetTextColor(mem, rgb(245, 245, 247));
        let mut rect = Rect {
            left: 64,
            top: 18,
            right: width - 16,
            bottom: 40,
        };
        let title_w = wide(&title);
        DrawTextW(
            mem,
            title_w.as_ptr(),
            -1,
            &mut rect,
            DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX,
        );

        SelectObject(mem, font_body);
        SetTextColor(mem, rgb(168, 168, 174));
        let mut rect = Rect {
            left: 64,
            top: 40,
            right: width - 16,
            bottom: 60,
        };
        let body_w = wide(&body);
        DrawTextW(
            mem,
            body_w.as_ptr(),
            -1,
            &mut rect,
            DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX,
        );

        SelectObject(mem, font_small);
        SetTextColor(mem, rgb(110, 110, 118));
        let mut rect = Rect {
            left: 64,
            top: 60,
            right: width - 90,
            bottom: 78,
        };
        let detail_w = wide(&detail);
        DrawTextW(
            mem,
            detail_w.as_ptr(),
            -1,
            &mut rect,
            DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX,
        );

        SetTextColor(mem, rgb(76, 76, 82));
        let mut rect = Rect {
            left: width - 96,
            top: 60,
            right: width - 16,
            bottom: 78,
        };
        let brand = wide("CloudLens");
        DrawTextW(
            mem,
            brand.as_ptr(),
            -1,
            &mut rect,
            DT_RIGHT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX,
        );

        SelectObject(mem, old_font);
        DeleteObject(font_title);
        DeleteObject(font_body);
        DeleteObject(font_small);

        BitBlt(hdc, 0, 0, width, height, mem, 0, 0, SRCCOPY);
        SelectObject(mem, old_bitmap);
        DeleteObject(bitmap);
        DeleteDC(mem);
        EndPaint(hwnd, &ps);
    }
}

const APP_WINDOW_CLASS: &str = "FLUTTER_RUNNER_WIN32_WINDOW";
const APP_WINDOW_TITLE: &str = "CloudLens 云镜";

fn focus_app() {
    unsafe {
        let hwnd = find_app_window();
        if hwnd != 0 {
            ShowWindow(hwnd, 9);
            SetForegroundWindow(hwnd);
        }
    }
}

/// 找 CloudLens 自己的主窗口。
///
/// 不能只按窗口类名找：所有 Flutter Windows 应用的顶层窗口类都是
/// `FLUTTER_RUNNER_WIN32_WINDOW`。机器上同时运行 FlClash 等其他 Flutter
/// 应用时，EnumWindows 可能先枚举到别人的窗口，点托盘图标就会把别的
/// 应用显示出来，而不是 CloudLens。这里额外用窗口标题锁定本应用。
pub(crate) fn find_app_window() -> isize {
    find_window_by_class_and_title(APP_WINDOW_CLASS, APP_WINDOW_TITLE)
}

fn find_window_by_class_and_title(class_name: &str, title: &str) -> isize {
    unsafe {
        let mut wanted_class = wide(class_name);
        wanted_class.pop(); // 去掉结尾的 0，方便比较
        let mut wanted_title = wide(title);
        wanted_title.pop();
        let mut context = FindContext {
            class: wanted_class,
            title: wanted_title,
            found: 0,
        };
        EnumWindows(
            Some(find_callback),
            &mut context as *mut FindContext as isize,
        );
        context.found
    }
}

struct FindContext {
    class: Vec<u16>,
    title: Vec<u16>,
    found: isize,
}

unsafe extern "system" fn find_callback(hwnd: isize, lparam: isize) -> i32 {
    unsafe {
        let context = &mut *(lparam as *mut FindContext);
        let mut buffer = [0u16; 256];
        let length = GetClassNameW(hwnd, buffer.as_mut_ptr(), buffer.len() as i32);
        if length > 0 {
            let name = &buffer[..length as usize];
            if name == context.class.as_slice() {
                let mut title_buffer = [0u16; 256];
                let title_length =
                    GetWindowTextW(hwnd, title_buffer.as_mut_ptr(), title_buffer.len() as i32);
                if title_length > 0
                    && &title_buffer[..title_length as usize] == context.title.as_slice()
                {
                    context.found = hwnd;
                    return 0;
                }
            }
        }
        1
    }
}

// ---------------------------------------------------------------------------
// 提示音
// ---------------------------------------------------------------------------

static WAV: OnceLock<Vec<u8>> = OnceLock::new();

fn play_sound() {
    let data = WAV.get_or_init(build_chime);
    unsafe {
        PlaySoundW(
            data.as_ptr() as *const u16,
            0,
            SND_MEMORY | SND_ASYNC | SND_NODEFAULT,
        );
    }
}

fn build_chime() -> Vec<u8> {
    let rate: u32 = 44_100;
    let mut samples: Vec<i16> = Vec::new();
    let notes = [(880.0f32, 0.20f32), (1318.51f32, 0.40f32)];
    for (freq, duration) in notes {
        let count = (rate as f32 * duration) as usize;
        for i in 0..count {
            let t = i as f32 / rate as f32;
            let attack = (t / 0.006).min(1.0);
            let decay = (-t * 5.2).exp();
            let wave = (std::f32::consts::TAU * freq * t).sin() * 0.72
                + (std::f32::consts::TAU * freq * 2.0 * t).sin() * 0.18;
            samples.push((wave * attack * decay * 0.26 * i16::MAX as f32) as i16);
        }
    }
    samples.extend(std::iter::repeat_n(0i16, (rate as f32 * 0.05) as usize));

    let data_len = (samples.len() * 2) as u32;
    let mut out = Vec::with_capacity(44 + data_len as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + data_len).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&1u16.to_le_bytes()); // mono
    out.extend_from_slice(&rate.to_le_bytes());
    out.extend_from_slice(&(rate * 2).to_le_bytes()); // byte rate
    out.extend_from_slice(&2u16.to_le_bytes()); // block align
    out.extend_from_slice(&16u16.to_le_bytes()); // bits
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_len.to_le_bytes());
    for sample in samples {
        out.extend_from_slice(&sample.to_le_bytes());
    }
    out
}

// ---------------------------------------------------------------------------
// 工具
// ---------------------------------------------------------------------------

fn human_size(bytes: u64) -> String {
    const UNITS: [&str; 6] = ["B", "KB", "MB", "GB", "TB", "PB"];
    if bytes == 0 {
        return "0 B".to_string();
    }
    let mut value = bytes as f64;
    let mut index = 0usize;
    while value >= 1024.0 && index < UNITS.len() - 1 {
        value /= 1024.0;
        index += 1;
    }
    if index == 0 {
        format!("{} {}", bytes, UNITS[index])
    } else {
        format!("{value:.1} {}", UNITS[index])
    }
}

fn truncate(text: &str, max_chars: usize) -> String {
    let count = text.chars().count();
    if count <= max_chars {
        return text.to_string();
    }
    let head: String = text.chars().take(max_chars.saturating_sub(1)).collect();
    format!("{head}…")
}

// ---------------------------------------------------------------------------
// Win32 / GDI / winmm
// ---------------------------------------------------------------------------

const SND_ASYNC: u32 = 0x0001;
const SND_NODEFAULT: u32 = 0x0002;
const SND_MEMORY: u32 = 0x0004;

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
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn UpdateWindow(hwnd: isize) -> i32;
    fn DestroyWindow(hwnd: isize) -> i32;
    fn PostQuitMessage(code: i32);
    fn GetMessageW(msg: *mut Msg, hwnd: isize, min: u32, max: u32) -> i32;
    fn TranslateMessage(msg: *const Msg) -> i32;
    fn DispatchMessageW(msg: *const Msg) -> isize;
    fn SetTimer(hwnd: isize, id: usize, ms: u32, proc: isize) -> usize;
    fn SetWindowLongPtrW(hwnd: isize, index: i32, value: isize) -> isize;
    fn GetWindowLongPtrW(hwnd: isize, index: i32) -> isize;
    fn SetWindowRgn(hwnd: isize, region: isize, redraw: i32) -> i32;
    fn SetLayeredWindowAttributes(hwnd: isize, key: u32, alpha: u8, flags: u32) -> i32;
    fn BeginPaint(hwnd: isize, ps: *mut PaintStruct) -> isize;
    fn EndPaint(hwnd: isize, ps: *const PaintStruct) -> i32;
    fn FillRect(hdc: isize, rect: *const Rect, brush: isize) -> i32;
    fn FrameRect(hdc: isize, rect: *const Rect, brush: isize) -> i32;
    fn DrawTextW(hdc: isize, text: *const u16, len: i32, rect: *mut Rect, format: u32) -> i32;
    fn SetBkMode(hdc: isize, mode: i32) -> i32;
    fn SetTextColor(hdc: isize, color: u32) -> u32;
    fn SystemParametersInfoW(action: u32, param: u32, pv: *mut std::ffi::c_void, win_ini: u32) -> i32;
    fn EnumWindows(callback: Option<unsafe extern "system" fn(isize, isize) -> i32>, lparam: isize) -> i32;
    fn GetClassNameW(hwnd: isize, buffer: *mut u16, max: i32) -> i32;
    fn GetWindowTextW(hwnd: isize, buffer: *mut u16, max: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn GetModuleHandleW(name: *const u16) -> isize;
    fn GetClientRect(hwnd: isize, rect: *mut Rect) -> i32;
    fn LoadCursorW(instance: isize, name: *const u16) -> isize;
}

#[link(name = "gdi32")]
unsafe extern "system" {
    fn CreateSolidBrush(color: u32) -> isize;
    fn DeleteObject(obj: isize) -> i32;
    fn CreatePen(style: i32, width: i32, color: u32) -> isize;
    fn SelectObject(hdc: isize, obj: isize) -> isize;
    fn CreateFontW(
        height: i32,
        width: i32,
        escapement: i32,
        orientation: i32,
        weight: i32,
        italic: u32,
        underline: u32,
        strike_out: u32,
        charset: u32,
        out_precision: u32,
        clip_precision: u32,
        quality: u32,
        pitch: u32,
        face: *const u16,
    ) -> isize;
    fn MoveToEx(hdc: isize, x: i32, y: i32, old: *mut Point) -> i32;
    fn LineTo(hdc: isize, x: i32, y: i32) -> i32;
    fn Ellipse(hdc: isize, left: i32, top: i32, right: i32, bottom: i32) -> i32;
    fn CreateCompatibleDC(hdc: isize) -> isize;
    fn CreateCompatibleBitmap(hdc: isize, width: i32, height: i32) -> isize;
    fn BitBlt(
        dst: isize,
        x: i32,
        y: i32,
        width: i32,
        height: i32,
        src: isize,
        src_x: i32,
        src_y: i32,
        rop: u32,
    ) -> i32;
    fn DeleteDC(hdc: isize) -> i32;
    fn GetStockObject(obj: i32) -> isize;
    fn CreateRoundRectRgn(x1: i32, y1: i32, x2: i32, y2: i32, w: i32, h: i32) -> isize;
}

#[link(name = "winmm")]
unsafe extern "system" {
    fn PlaySoundW(sound: *const u16, module: isize, flags: u32) -> i32;
}
