//! 托盘右键菜单：完全自绘的深色圆角面板（不是系统菜单）。
//!
//! 右键托盘图标后在光标上方弹出，支持鼠标悬停、上下键 + 回车、Esc 关闭；
//! 点击面板外部会自动收起。视觉与上传完成通知保持一致。

use std::sync::atomic::{AtomicIsize, Ordering};
use std::sync::OnceLock;
use std::time::Instant;

const WND_CLASS: &str = "CloudLensTrayMenuWnd";
const MENU_W: i32 = 252;
const HEADER_H: i32 = 58;
const ROW_H: i32 = 40;

static OPEN_MENU: AtomicIsize = AtomicIsize::new(0);
static REGISTERED: OnceLock<()> = OnceLock::new();

struct Item {
    action: &'static str,
    label: String,
    glyph: u16,
    danger: bool,
}

struct MenuState {
    items: Vec<Item>,
    hover: Option<usize>,
    sync_on: bool,
    icon: isize,
    start: Instant,
    alpha: u8,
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
const DT_VCENTER: u32 = 0x4;
const DT_SINGLELINE: u32 = 0x20;
const DT_NOPREFIX: u32 = 0x0800;
const FW_NORMAL: i32 = 400;
const FW_SEMIBOLD: i32 = 600;
const DEFAULT_CHARSET: u32 = 1;
const CLEARTYPE_QUALITY: u32 = 5;
const SRCCOPY: u32 = 0x00CC_0020;
const DI_NORMAL: u32 = 0x0003;

fn rgb(r: u8, g: u8, b: u8) -> u32 {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn quit_top(row_count: usize) -> i32 {
    HEADER_H + row_count.saturating_sub(1) as i32 * ROW_H + 8
}

fn menu_height(row_count: usize) -> i32 {
    quit_top(row_count) + ROW_H + 10
}

fn row_top(index: usize, row_count: usize) -> i32 {
    if index + 1 < row_count {
        HEADER_H + index as i32 * ROW_H
    } else {
        quit_top(row_count)
    }
}

/// 右键托盘时调用；如果菜单已经打开则收起。
pub fn show(owner: isize) {
    unsafe {
        let existing = OPEN_MENU.load(Ordering::SeqCst);
        if existing != 0 && IsWindow(existing) != 0 {
            DestroyWindow(existing);
            return;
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

        let visible = crate::tray::app_visible();
        let sync_on = crate::config::load_settings().sync.enabled;
        let items = vec![
            Item {
                action: if visible { "hide" } else { "show" },
                label: if visible { "隐藏到托盘" } else { "显示主界面" }.to_string(),
                glyph: 0xE80F,
                danger: false,
            },
            Item {
                action: "files",
                label: "打开文件".to_string(),
                glyph: 0xE8B7,
                danger: false,
            },
            Item {
                action: "transfers",
                label: "传输中心".to_string(),
                glyph: 0xE8AB,
                danger: false,
            },
            Item {
                action: "drive",
                label: "打开云端硬盘".to_string(),
                glyph: 0xE774,
                danger: false,
            },
            Item {
                action: "toggle_sync",
                label: if sync_on { "关闭自动同步" } else { "开启自动同步" }.to_string(),
                glyph: 0xE895,
                danger: false,
            },
            Item {
                action: "sync",
                label: "立即同步".to_string(),
                glyph: 0xE895,
                danger: false,
            },
            Item {
                action: "share_app",
                label: "复制应用分享链接".to_string(),
                glyph: 0xE72D,
                danger: false,
            },
            Item {
                action: "settings",
                label: "打开设置".to_string(),
                glyph: 0xE713,
                danger: false,
            },
            Item {
                action: "quit",
                label: "退出 CloudLens".to_string(),
                glyph: 0xE7E8,
                danger: true,
            },
        ];

        let row_count = items.len();
        let menu_h = menu_height(row_count);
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
        let x = (cursor.x - MENU_W + 12).clamp(work.left + 8, (work.right - MENU_W - 8).max(work.left + 8));
        let y = (cursor.y - menu_h - 12).clamp(work.top + 8, (work.bottom - menu_h - 8).max(work.top + 8));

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
            menu_h,
            0,
            0,
            instance,
            std::ptr::null_mut(),
        );
        if hwnd == 0 {
            return;
        }

        let state = Box::new(MenuState {
            items,
            hover: Some(0),
            sync_on,
            icon: crate::tray::load_icon(),
            start: Instant::now(),
            alpha: 0,
        });
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, Box::into_raw(state) as isize);
        let region = CreateRoundRectRgn(0, 0, MENU_W + 1, menu_h + 1, 16, 16);
        SetWindowRgn(hwnd, region, 1);
        SetLayeredWindowAttributes(hwnd, 0, 0, LWA_ALPHA);
        SetTimer(hwnd, 1, 16, 0);

        ShowWindow(hwnd, SW_SHOW);
        SetForegroundWindow(hwnd);
        SetFocus(hwnd);
        InvalidateRect(hwnd, std::ptr::null(), 0);
        OPEN_MENU.store(hwnd, Ordering::SeqCst);
        let _ = owner;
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
                let x = (lp & 0xFFFF) as i32;
                let y = ((lp >> 16) & 0xFFFF) as i32;
                if let Some(state) = state_mut(hwnd) {
                    let next = hit_test(y, state.items.len());
                    if state.hover != next {
                        state.hover = next;
                        InvalidateRect(hwnd, std::ptr::null(), 0);
                    }
                    let _ = x;
                }
                0
            }
            WM_LBUTTONUP => {
                let y = ((lp >> 16) & 0xFFFF) as i32;
                if let Some(state) = state_mut(hwnd) {
                    if let Some(index) = hit_test(y, state.items.len()) {
                        let action = state.items[index].action;
                        crate::tray::perform_action(action);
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
                                let action = state.items[index].action;
                                crate::tray::perform_action(action);
                            }
                            DestroyWindow(hwnd);
                            return 0;
                        }
                        VK_UP => {
                            let row_count = state.items.len();
                            state.hover = Some(match state.hover {
                                Some(0) | None => row_count.saturating_sub(1),
                                Some(index) => index - 1,
                            });
                            InvalidateRect(hwnd, std::ptr::null(), 0);
                        }
                        VK_DOWN => {
                            let row_count = state.items.len();
                            state.hover = Some(match state.hover {
                                Some(index) if index + 1 < row_count => index + 1,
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
                0
            }
            _ => DefWindowProcW(hwnd, msg, wp, lp),
        }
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

fn state_ref(hwnd: isize) -> Option<&'static MenuState> {
    unsafe {
        let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const MenuState;
        if ptr.is_null() {
            None
        } else {
            Some(&*ptr)
        }
    }
}

fn hit_test(y: i32, row_count: usize) -> Option<usize> {
    if row_count < 2 {
        return None;
    }
    let regular_rows = (row_count - 1) as i32;
    if y >= HEADER_H && y < HEADER_H + regular_rows * ROW_H {
        return Some(((y - HEADER_H) / ROW_H) as usize);
    }
    let quit = quit_top(row_count);
    if y >= quit && y < quit + ROW_H {
        return Some(row_count - 1);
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
            bottom: 0,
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

        let state = state_ref(hwnd);

        // 顶部：应用图标 + 标题 + 同步状态
        let icon = state.map(|s| s.icon).unwrap_or(0);
        if icon != 0 {
            DrawIconEx(mem, 18, 18, icon, 20, 20, 0, 0, DI_NORMAL);
        }
        SelectObject(mem, font_title);
        SetTextColor(mem, rgb(242, 242, 244));
        let mut rect = Rect {
            left: 48,
            top: 11,
            right: width - 16,
            bottom: 30,
        };
        let title = wide("CloudLens 云镜");
        DrawTextW(mem, title.as_ptr(), -1, &mut rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

        SelectObject(mem, font_sub);
        SetTextColor(mem, rgb(122, 122, 130));
        let mut rect = Rect {
            left: 48,
            top: 31,
            right: width - 16,
            bottom: 48,
        };
        let subtitle = if state.map(|s| s.sync_on).unwrap_or(false) {
            "自动同步已开启"
        } else {
            "自动同步已关闭"
        };
        let sub = wide(subtitle);
        DrawTextW(mem, sub.as_ptr(), -1, &mut rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

        // 分隔线
        let line = CreateSolidBrush(rgb(32, 32, 36));
        let divider = Rect {
            left: 16,
            top: HEADER_H - 1,
            right: width - 16,
            bottom: HEADER_H,
        };
        FillRect(mem, &divider, line);
        let row_count = state.map(|s| s.items.len()).unwrap_or(2);
        let quit = quit_top(row_count);
        let quit_divider = Rect {
            left: 16,
            top: quit - 5,
            right: width - 16,
            bottom: quit - 4,
        };
        FillRect(mem, &quit_divider, line);
        DeleteObject(line);

        // 菜单项
        if let Some(state) = state {
            for (index, item) in state.items.iter().enumerate() {
            let top = row_top(index, row_count);
            let hovered = state.hover == Some(index);
            if hovered {
                let brush = CreateSolidBrush(rgb(32, 32, 38));
                let old_pen = SelectObject(mem, GetStockObject(NULL_PEN));
                let old_brush = SelectObject(mem, brush);
                RoundRect(mem, 8, top + 4, width - 8, top + 36, 16, 16);
                SelectObject(mem, old_brush);
                SelectObject(mem, old_pen);
                DeleteObject(brush);
            }

            SelectObject(mem, font_icon);
            SetTextColor(mem, if item.danger { rgb(214, 140, 140) } else { rgb(190, 190, 198) });
            let glyph = vec![item.glyph, 0];
            let mut icon_rect = Rect {
                left: 20,
                top,
                right: 44,
                bottom: top + ROW_H,
            };
            DrawTextW(mem, glyph.as_ptr(), -1, &mut icon_rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);

            SelectObject(mem, font_item);
            SetTextColor(mem, if item.danger { rgb(222, 156, 156) } else { rgb(236, 236, 240) });
            let mut text_rect = Rect {
                left: 48,
                top,
                right: width - 16,
                bottom: top + ROW_H,
            };
            let label = wide(&item.label);
            DrawTextW(mem, label.as_ptr(), -1, &mut text_rect, DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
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

const NULL_PEN: i32 = 8;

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
    fn DestroyWindow(hwnd: isize) -> i32;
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
