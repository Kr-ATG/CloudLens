//! Explorer 右键菜单的「CloudLens 云镜」入口点击后，弹出我们自绘的操作面板。
//!
//! Explorer 原生菜单的条目由系统绘制，无法换皮；所以系统菜单里只保留一个
//! 「CloudLens 云镜」入口，点开后由这个模块画我们自己的深色圆角面板：
//!   上传到 CloudLens 云盘 / 用 CloudLens 打开并编辑 / 立即同步 / 打开主界面 / 取消

use crate::state::AppState;
use std::path::Path;
use std::sync::atomic::{AtomicIsize, Ordering};
use std::sync::OnceLock;
use std::time::Instant;

const WND_CLASS: &str = "CloudLensShellMenuWnd";
const MENU_W: i32 = 300;
const HEADER_H: i32 = 66;
const ROW_H: i32 = 42;
const ROW_COUNT: usize = 5;
const CANCEL_TOP: i32 = 236;
const MENU_H: i32 = 286;

static OPEN_MENU: AtomicIsize = AtomicIsize::new(0);
static REGISTERED: OnceLock<()> = OnceLock::new();

struct Item {
    action: &'static str,
    label: String,
    hint: String,
    glyph: u16,
    enabled: bool,
}

struct MenuState {
    items: Vec<Item>,
    hover: Option<usize>,
    icon: isize,
    start: Instant,
    alpha: u8,
    state: AppState,
    paths: Vec<String>,
    subtitle: String,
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
const SW_SHOW: i32 = 5;
const WM_PAINT: u32 = 0x000F;
const WM_TIMER: u32 = 0x0113;
const WM_DESTROY: u32 = 0x0002;
const WM_MOUSEMOVE: u32 = 0x0200;
const WM_LBUTTONUP: u32 = 0x0202;
const WM_KEYDOWN: u32 = 0x0100;
const WM_ACTIVATE: u32 = 0x0006;
const WM_KILLFOCUS: u32 = 0x0008;
const WM_MOUSEACTIVATE: u32 = 0x0021;
const WM_ERASEBKGND: u32 = 0x0014;
const GWLP_USERDATA: i32 = -21;
const LWA_ALPHA: u32 = 0x2;
const WA_INACTIVE: usize = 0;
const MA_ACTIVATE: isize = 1;
const VK_ESCAPE: usize = 0x1B;
const VK_RETURN: usize = 0x0D;
const VK_UP: usize = 0x26;
const VK_DOWN: usize = 0x28;
const SPI_GETWORKAREA: u32 = 0x0030;
const TRANSPARENT: i32 = 1;
const DT_LEFT: u32 = 0;
const DT_RIGHT: u32 = 0x2;
const DT_VCENTER: u32 = 0x4;
const DT_SINGLELINE: u32 = 0x20;
const DT_NOPREFIX: u32 = 0x0800;
const FW_NORMAL: i32 = 400;
const FW_SEMIBOLD: i32 = 600;
const DEFAULT_CHARSET: u32 = 1;
const CLEARTYPE_QUALITY: u32 = 5;
const SRCCOPY: u32 = 0x00CC_0020;
const DI_NORMAL: u32 = 0x0003;
const NULL_PEN: i32 = 8;

fn rgb(r: u8, g: u8, b: u8) -> u32 {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn file_name(path: &str) -> String {
    Path::new(path)
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| path.to_string())
}

fn is_office(path: &str) -> bool {
    crate::office::DocKind::from_name(path).is_some()
}

/// 从 Explorer 打开面板。`paths` 是当前选中的一个或多个文件 / 文件夹。
pub fn show(state: AppState, paths: Vec<String>) {
    if paths.is_empty() {
        return;
    }
    // 每次菜单都在自己的线程里创建窗口并跑消息循环，API 线程可以立即返回。
    std::thread::spawn(move || unsafe {
        show_inner(state, paths);
    });
}

unsafe fn show_inner(state: AppState, paths: Vec<String>) {
    unsafe {
        let existing = OPEN_MENU.load(Ordering::SeqCst);
        if existing != 0 && IsWindow(existing) != 0 {
            DestroyWindow(existing);
        }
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

        let single_office = paths.len() == 1 && is_office(&paths[0]);
        let subtitle = if paths.len() == 1 {
            file_name(&paths[0])
        } else {
            format!("{} 个选中项目", paths.len())
        };
        let items = vec![
            Item {
                action: "upload",
                label: "上传到 CloudLens 云盘".to_string(),
                hint: String::new(),
                glyph: 0xE898,
                enabled: true,
            },
            Item {
                action: "open",
                label: "用 CloudLens 打开并编辑".to_string(),
                hint: String::new(),
                glyph: 0xE8A5,
                enabled: single_office,
            },
            Item {
                action: "sync",
                label: "立即同步".to_string(),
                hint: String::new(),
                glyph: 0xE895,
                enabled: true,
            },
            Item {
                action: "show",
                label: "打开主界面".to_string(),
                hint: String::new(),
                glyph: 0xE80F,
                enabled: true,
            },
            Item {
                action: "cancel",
                label: "取消".to_string(),
                hint: String::new(),
                glyph: 0xE711,
                enabled: true,
            },
        ];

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
        let mut cursor = Point { x: 0, y: 0 };
        GetCursorPos(&mut cursor);
        let x = cursor
            .x
            .clamp(work.left + 8, (work.right - MENU_W - 8).max(work.left + 8));
        let y = cursor
            .y
            .clamp(work.top + 8, (work.bottom - MENU_H - 8).max(work.top + 8));

        let class_name = wide(WND_CLASS);
        let title = wide("CloudLens");
        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
            class_name.as_ptr(),
            title.as_ptr(),
            WS_POPUP,
            x,
            y,
            MENU_W,
            MENU_H,
            0,
            0,
            instance,
            std::ptr::null_mut(),
        );
        if hwnd == 0 {
            return;
        }

        let payload = Box::new(MenuState {
            items,
            hover: Some(0),
            icon: crate::tray::load_icon(),
            start: Instant::now(),
            alpha: 0,
            state,
            paths,
            subtitle,
        });
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, Box::into_raw(payload) as isize);
        let region = CreateRoundRectRgn(0, 0, MENU_W + 1, MENU_H + 1, 16, 16);
        SetWindowRgn(hwnd, region, 1);
        SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
        SetTimer(hwnd, 1, 16, 0);

        ShowWindow(hwnd, SW_SHOW);
        SetForegroundWindow(hwnd);
        SetFocus(hwnd);
        InvalidateRect(hwnd, std::ptr::null(), 0);
        OPEN_MENU.store(hwnd, Ordering::SeqCst);

        let mut msg: Msg = std::mem::zeroed();
        while GetMessageW(&mut msg, 0, 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

unsafe extern "system" fn wnd_proc(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize {
    unsafe {
        match msg {
            WM_PAINT => {
                paint(hwnd);
                0
            }
            WM_ERASEBKGND => 1,
            WM_TIMER => {
                if let Some(state) = state_mut(hwnd) {
                    let elapsed = state.start.elapsed().as_millis() as u32;
                    let alpha = ((elapsed * 255) / 120).min(255) as u8;
                    if alpha != state.alpha {
                        state.alpha = alpha;
                        SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
                    }
                    if alpha >= 255 {
                        KillTimer(hwnd, 1);
                    }
                }
                0
            }
            WM_MOUSEMOVE => {
                let y = ((lp >> 16) & 0xFFFF) as i32;
                if let Some(state) = state_mut(hwnd) {
                    let next = hit_test(y).filter(|index| state.items[*index].enabled);
                    if state.hover != next {
                        state.hover = next;
                        InvalidateRect(hwnd, std::ptr::null(), 0);
                    }
                }
                0
            }
            WM_LBUTTONUP => {
                let y = ((lp >> 16) & 0xFFFF) as i32;
                if let Some(index) = hit_test(y) {
                    if let Some(state) = state_mut(hwnd) {
                        if state.items[index].enabled {
                            let action = state.items[index].action;
                            let app = state.state.clone();
                            let paths = state.paths.clone();
                            DestroyWindow(hwnd);
                            run_action(&app, &paths, action);
                            return 0;
                        }
                    }
                }
                DestroyWindow(hwnd);
                0
            }
            WM_KEYDOWN => {
                if let Some(state) = state_mut(hwnd) {
                    match wp {
                        VK_ESCAPE => {
                            DestroyWindow(hwnd);
                            return 0;
                        }
                        VK_RETURN => {
                            if let Some(index) = state.hover {
                                if state.items[index].enabled {
                                    let action = state.items[index].action;
                                    let app = state.state.clone();
                                    let paths = state.paths.clone();
                                    DestroyWindow(hwnd);
                                    run_action(&app, &paths, action);
                                    return 0;
                                }
                            }
                        }
                        VK_UP => {
                            state.hover = Some(match state.hover {
                                Some(0) | None => ROW_COUNT - 1,
                                Some(index) => index - 1,
                            });
                            InvalidateRect(hwnd, std::ptr::null(), 0);
                        }
                        VK_DOWN => {
                            state.hover = Some(match state.hover {
                                Some(index) if index + 1 < ROW_COUNT => index + 1,
                                _ => 0,
                            });
                            InvalidateRect(hwnd, std::ptr::null(), 0);
                        }
                        _ => {}
                    }
                }
                0
            }
            WM_ACTIVATE => {
                if (wp & 0xFFFF) == WA_INACTIVE {
                    DestroyWindow(hwnd);
                }
                0
            }
            WM_KILLFOCUS => {
                DestroyWindow(hwnd);
                0
            }
            WM_MOUSEACTIVATE => MA_ACTIVATE,
            WM_DESTROY => {
                let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut MenuState;
                if !ptr.is_null() {
                    SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                    let state = Box::from_raw(ptr);
                    if state.icon != 0 {
                        DestroyIcon(state.icon);
                    }
                }
                OPEN_MENU.store(0, Ordering::SeqCst);
                PostQuitMessage(0);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wp, lp),
        }
    }
}

fn run_action(state: &AppState, paths: &[String], action: &str) {
    match action {
        "upload" => {
            if let Ok(client) = state.drive(None) {
                for path in paths {
                    state
                        .transfers()
                        .start_upload_tree(client.clone(), "root".to_string(), Path::new(path).to_path_buf());
                }
            }
        }
        "open" => {
            if let Some(path) = paths.first() {
                crate::shell::push_open(path);
            }
            crate::tray::perform_action("show");
        }
        "sync" => {
            let app = state.clone();
            std::thread::spawn(move || {
                let _ = app.sync().run_now(app.clone());
            });
        }
        "show" => crate::tray::perform_action("show"),
        _ => {}
    }
}

fn state_mut(hwnd: isize) -> Option<&'static mut MenuState> {
    unsafe {
        let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut MenuState;
        if ptr.is_null() {
            None
        } else {
            Some(&mut *ptr)
        }
    }
}

fn row_top(index: usize) -> i32 {
    if index < 4 {
        HEADER_H + index as i32 * ROW_H
    } else {
        CANCEL_TOP
    }
}

fn hit_test(y: i32) -> Option<usize> {
    if y >= HEADER_H && y < HEADER_H + 4 * ROW_H {
        return Some(((y - HEADER_H) / ROW_H) as usize);
    }
    if y >= CANCEL_TOP && y < CANCEL_TOP + ROW_H {
        return Some(4);
    }
    None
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
            right: MENU_W,
            bottom: MENU_H,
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

        let border = CreateSolidBrush(rgb(44, 44, 50));
        FrameRect(mem, &client, border);
        DeleteObject(border);

        SetBkMode(mem, TRANSPARENT);

        let font_title = CreateFontW(
            -14, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );
        let font_sub = CreateFontW(
            -10, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );
        let font_item = CreateFontW(
            -13, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Microsoft YaHei UI").as_ptr(),
        );
        let font_icon = CreateFontW(
            -15, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
            wide("Segoe MDL2 Assets").as_ptr(),
        );

        let state = state_mut(hwnd);
        let icon = state.as_ref().map(|s| s.icon).unwrap_or(0);
        if icon != 0 {
            DrawIconEx(mem, 18, 18, icon, 20, 20, 0, 0, DI_NORMAL);
        }

        SelectObject(mem, font_title);
        SetTextColor(mem, rgb(242, 242, 244));
        let mut rect = Rect {
            left: 48,
            top: 12,
            right: width - 16,
            bottom: 32,
        };
        let title = wide("CloudLens 云镜");
        DrawTextW(mem, title.as_ptr(), -1, &mut rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

        SelectObject(mem, font_sub);
        SetTextColor(mem, rgb(122, 122, 130));
        let mut rect = Rect {
            left: 48,
            top: 32,
            right: width - 16,
            bottom: 52,
        };
        let subtitle = state
            .as_ref()
            .map(|s| s.subtitle.clone())
            .unwrap_or_default();
        let sub = wide(&subtitle);
        DrawTextW(mem, sub.as_ptr(), -1, &mut rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

        let line = CreateSolidBrush(rgb(32, 32, 36));
        let divider = Rect {
            left: 16,
            top: HEADER_H - 1,
            right: width - 16,
            bottom: HEADER_H,
        };
        FillRect(mem, &divider, line);
        let cancel_divider = Rect {
            left: 16,
            top: CANCEL_TOP - 5,
            right: width - 16,
            bottom: CANCEL_TOP - 4,
        };
        FillRect(mem, &cancel_divider, line);
        DeleteObject(line);

        if let Some(state) = state {
            for (index, item) in state.items.iter().enumerate() {
                let top = row_top(index);
                let hovered = state.hover == Some(index) && item.enabled;
                if hovered {
                    let brush = CreateSolidBrush(rgb(32, 32, 38));
                    let old_pen = SelectObject(mem, GetStockObject(NULL_PEN));
                    let old_brush = SelectObject(mem, brush);
                    RoundRect(mem, 8, top + 4, width - 8, top + 38, 16, 16);
                    SelectObject(mem, old_brush);
                    SelectObject(mem, old_pen);
                    DeleteObject(brush);
                }

                let text_color = if !item.enabled {
                    rgb(90, 90, 98)
                } else if item.action == "cancel" {
                    rgb(200, 200, 206)
                } else {
                    rgb(236, 236, 240)
                };

                SelectObject(mem, font_icon);
                SetTextColor(mem, if item.enabled { rgb(190, 190, 198) } else { rgb(90, 90, 98) });
                let glyph = vec![item.glyph, 0];
                let mut icon_rect = Rect {
                    left: 20,
                    top,
                    right: 44,
                    bottom: top + ROW_H,
                };
                DrawTextW(mem, glyph.as_ptr(), -1, &mut icon_rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

                SelectObject(mem, font_item);
                SetTextColor(mem, text_color);
                let mut text_rect = Rect {
                    left: 48,
                    top,
                    right: if item.hint.is_empty() { width - 16 } else { width - 150 },
                    bottom: top + ROW_H,
                };
                let label = wide(&item.label);
                DrawTextW(mem, label.as_ptr(), -1, &mut text_rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

                if !item.hint.is_empty() {
                    SelectObject(mem, font_sub);
                    SetTextColor(mem, if item.enabled { rgb(110, 110, 118) } else { rgb(78, 78, 84) });
                    let mut hint_rect = Rect {
                        left: width - 140,
                        top,
                        right: width - 16,
                        bottom: top + ROW_H,
                    };
                    let hint = wide(&item.hint);
                    DrawTextW(mem, hint.as_ptr(), -1, &mut hint_rect, DT_RIGHT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
                }
            }
        }

        DeleteObject(font_title);
        DeleteObject(font_sub);
        DeleteObject(font_item);
        DeleteObject(font_icon);

        BitBlt(hdc, 0, 0, width, height, mem, 0, 0, SRCCOPY);
        SelectObject(mem, old_bitmap);
        DeleteObject(bitmap);
        DeleteDC(mem);
        EndPaint(hwnd, &ps);
    }
}

// ---------------------------------------------------------------------------
// Win32 / GDI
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
    fn DestroyWindow(hwnd: isize) -> i32;
    fn PostQuitMessage(code: i32);
    fn GetMessageW(msg: *mut Msg, hwnd: isize, min: u32, max: u32) -> i32;
    fn TranslateMessage(msg: *const Msg) -> i32;
    fn DispatchMessageW(msg: *const Msg) -> isize;
    fn IsWindow(hwnd: isize) -> i32;
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn SetFocus(hwnd: isize) -> isize;
    fn SetTimer(hwnd: isize, id: usize, ms: u32, proc: isize) -> usize;
    fn KillTimer(hwnd: isize, id: usize) -> i32;
    fn SetWindowLongPtrW(hwnd: isize, index: i32, value: isize) -> isize;
    fn GetWindowLongPtrW(hwnd: isize, index: i32) -> isize;
    fn SetWindowRgn(hwnd: isize, region: isize, redraw: i32) -> i32;
    fn SetLayeredWindowAttributes(hwnd: isize, key: u32, alpha: u8, flags: u32) -> i32;
    fn InvalidateRect(hwnd: isize, rect: *const Rect, erase: i32) -> i32;
    fn BeginPaint(hwnd: isize, ps: *mut PaintStruct) -> isize;
    fn EndPaint(hwnd: isize, ps: *const PaintStruct) -> i32;
    fn FillRect(hdc: isize, rect: *const Rect, brush: isize) -> i32;
    fn FrameRect(hdc: isize, rect: *const Rect, brush: isize) -> i32;
    fn DrawTextW(hdc: isize, text: *const u16, len: i32, rect: *mut Rect, format: u32) -> i32;
    fn SetBkMode(hdc: isize, mode: i32) -> i32;
    fn SetTextColor(hdc: isize, color: u32) -> u32;
    fn GetClientRect(hwnd: isize, rect: *mut Rect) -> i32;
    fn GetCursorPos(point: *mut Point) -> i32;
    fn SystemParametersInfoW(action: u32, param: u32, pv: *mut std::ffi::c_void, win_ini: u32) -> i32;
    fn GetModuleHandleW(name: *const u16) -> isize;
    fn LoadCursorW(instance: isize, name: *const u16) -> isize;
    fn DestroyIcon(icon: isize) -> i32;
    fn DrawIconEx(
        hdc: isize,
        x: i32,
        y: i32,
        icon: isize,
        width: i32,
        height: i32,
        step: u32,
        flicker: isize,
        flags: u32,
    ) -> i32;
}

#[link(name = "gdi32")]
unsafe extern "system" {
    fn CreateSolidBrush(color: u32) -> isize;
    fn DeleteObject(obj: isize) -> i32;
    fn SelectObject(hdc: isize, obj: isize) -> isize;
    fn GetStockObject(obj: i32) -> isize;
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
    fn CreateRoundRectRgn(x1: i32, y1: i32, x2: i32, y2: i32, w: i32, h: i32) -> isize;
    fn RoundRect(hdc: isize, left: i32, top: i32, right: i32, bottom: i32, width: i32, height: i32) -> i32;
}
