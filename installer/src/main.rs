#![windows_subsystem = "windows"]

//! CloudLens 极简安装器：无边框自绘窗口，底层调用内嵌的 Inno Setup 静默安装。
//! 只做三件事：显示图标与名称、选择安装位置、开始安装。

use std::ffi::c_void;
use std::os::windows::process::CommandExt;
use std::path::Path;
use std::process::Command;
use std::sync::{Arc, Mutex};

use windows_sys::Win32::Foundation::*;
use windows_sys::Win32::Graphics::Dwm::DwmSetWindowAttribute;
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::Graphics::GdiPlus::{
    FillModeAlternate, GdiplusStartup, GdiplusStartupInput, GdipAddPathArc, GdipClosePathFigure,
    GdipCreateFromHDC, GdipCreatePath, GdipCreateSolidFill, GdipDeleteBrush, GdipDeleteGraphics,
    GdipDeletePath, GdipFillPath, GdipSetSmoothingMode, GpBrush, GpGraphics, GpPath, GpSolidFill,
    SmoothingModeAntiAlias,
};
use windows_sys::Win32::System::Com::{CoInitializeEx, COINIT_APARTMENTTHREADED};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Registry::{RegGetValueW, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ};
use windows_sys::Win32::UI::HiDpi::GetDpiForSystem;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    ReleaseCapture, TrackMouseEvent, TME_LEAVE, TRACKMOUSEEVENT, VK_ESCAPE,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

include!(concat!(env!("OUT_DIR"), "/inner.rs"));

const APP_NAME: &str = "CloudLens";
const APP_VERSION: &str = env!("CLOUDLENS_VERSION");
const WND_CLASS: &str = "CloudLensSetupWnd";
const WM_APP_DONE: u32 = WM_APP + 1;
const WM_MOUSELEAVE: u32 = 0x02A3;

// 逻辑尺寸（96 DPI 下的像素）
const W: f32 = 460.0;
const H: f32 = 250.0;

// 配色（GDI 的 0x00BBGGRR）
const INK: u32 = 0x0011_1111;
const MUTED: u32 = 0x0093_8E8E;
const SUBTLE: u32 = 0x00B9_B4B4;
const FIELD_BG: u32 = 0x00F7_F5F5;
const TRACK: u32 = 0x00ED_EDED;
const HOVER_DARK: u32 = 0x0026_2626;
const WHITE: u32 = 0x00FF_FFFF;

fn argb(c: u32) -> u32 {
    0xFF00_0000 | (c & 0x00FF_FFFF)
}

#[derive(PartialEq, Clone, Copy)]
enum Phase {
    Choose,
    Installing,
    Done,
    Failed,
}

#[derive(PartialEq, Clone, Copy)]
enum Hot {
    None,
    Close,
    Path,
    Primary,
    Secondary,
}

struct Fonts {
    title: HFONT,
    sub: HFONT,
    label: HFONT,
    body: HFONT,
    button: HFONT,
    small: HFONT,
}

struct App {
    hwnd: HWND,
    dpi: u32,
    phase: Phase,
    dir: String,
    hot: Hot,
    anim: f64,
    error: String,
    result: Arc<Mutex<Option<Result<(), String>>>>,
    fonts: Fonts,
    icon: HICON,
    hand: HCURSOR,
    tracking: bool,
}

static mut APP: *mut App = std::ptr::null_mut();

fn to_wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

unsafe fn text(hdc: HDC, font: HFONT, color: u32, s: &str, x: i32, y: i32, w: i32, h: i32, flags: u32) {
    let old = SelectObject(hdc, font as HGDIOBJ);
    SetTextColor(hdc, color);
    SetBkMode(hdc, TRANSPARENT as i32);
    let mut buf: Vec<u16> = s.encode_utf16().collect();
    let mut rc = RECT { left: x, top: y, right: x + w, bottom: y + h };
    DrawTextW(hdc, buf.as_mut_ptr(), buf.len() as i32, &mut rc, flags);
    SelectObject(hdc, old);
}

unsafe fn round_rect(hdc: HDC, r: RECT, radius: f32, color: u32) {
    let mut g: *mut GpGraphics = std::ptr::null_mut();
    if GdipCreateFromHDC(hdc, &mut g) != 0 {
        return;
    }
    GdipSetSmoothingMode(g, SmoothingModeAntiAlias);
    let mut p: *mut GpPath = std::ptr::null_mut();
    if GdipCreatePath(FillModeAlternate, &mut p) == 0 {
        let x = r.left as f32;
        let y = r.top as f32;
        let w = (r.right - r.left) as f32;
        let h = (r.bottom - r.top) as f32;
        let d = (radius * 2.0).min(w).min(h);
        GdipAddPathArc(p, x, y, d, d, 180.0, 90.0);
        GdipAddPathArc(p, x + w - d, y, d, d, 270.0, 90.0);
        GdipAddPathArc(p, x + w - d, y + h - d, d, d, 0.0, 90.0);
        GdipAddPathArc(p, x, y + h - d, d, d, 90.0, 90.0);
        GdipClosePathFigure(p);
        let mut b: *mut GpSolidFill = std::ptr::null_mut();
        if GdipCreateSolidFill(argb(color), &mut b) == 0 {
            GdipFillPath(g, b as *mut GpBrush, p);
            GdipDeleteBrush(b as *mut GpBrush);
        }
        GdipDeletePath(p);
    }
    GdipDeleteGraphics(g);
}

unsafe fn create_font(px: f32, weight: i32) -> HFONT {
    let face = to_wide("Microsoft YaHei UI");
    CreateFontW(
        -(px.round() as i32),
        0,
        0,
        0,
        weight,
        0,
        0,
        0,
        DEFAULT_CHARSET as u32,
        OUT_TT_PRECIS as u32,
        CLIP_DEFAULT_PRECIS as u32,
        CLEARTYPE_QUALITY as u32,
        (DEFAULT_PITCH | FF_DONTCARE) as u32,
        face.as_ptr(),
    )
}

impl App {
    fn s(&self, v: f32) -> i32 {
        (v * self.dpi as f32 / 96.0).round() as i32
    }

    fn rect_close(&self) -> RECT {
        RECT { left: self.s(W - 26.0 - 24.0), top: self.s(22.0), right: self.s(W - 26.0), bottom: self.s(46.0) }
    }

    fn rect_field(&self) -> RECT {
        RECT { left: self.s(26.0), top: self.s(114.0), right: self.s(434.0), bottom: self.s(154.0) }
    }

    fn rect_primary(&self) -> RECT {
        let right = if self.phase == Phase::Choose || self.phase == Phase::Installing {
            self.s(434.0)
        } else {
            self.s(276.0)
        };
        RECT { left: self.s(26.0), top: self.s(176.0), right, bottom: self.s(218.0) }
    }

    fn rect_secondary(&self) -> RECT {
        RECT { left: self.s(288.0), top: self.s(176.0), right: self.s(434.0), bottom: self.s(218.0) }
    }

    fn inside(&self, r: &RECT, x: i32, y: i32) -> bool {
        x >= r.left && x < r.right && y >= r.top && y < r.bottom
    }

    fn hit(&self, x: i32, y: i32) -> Hot {
        if self.inside(&self.rect_close(), x, y) {
            return Hot::Close;
        }
        match self.phase {
            Phase::Choose => {
                if self.inside(&self.rect_field(), x, y) {
                    Hot::Path
                } else if self.inside(&self.rect_primary(), x, y) {
                    Hot::Primary
                } else {
                    Hot::None
                }
            }
            Phase::Installing => Hot::None,
            Phase::Done | Phase::Failed => {
                if self.inside(&self.rect_primary(), x, y) {
                    Hot::Primary
                } else if self.inside(&self.rect_secondary(), x, y) {
                    Hot::Secondary
                } else {
                    Hot::None
                }
            }
        }
    }

    unsafe fn rebuild_fonts(&mut self) {
        let s = |v: f32| -> f32 { v * self.dpi as f32 / 96.0 };
        for f in [self.fonts.title, self.fonts.sub, self.fonts.label, self.fonts.body, self.fonts.button, self.fonts.small] {
            if !f.is_null() {
                DeleteObject(f as HGDIOBJ);
            }
        }
        self.fonts = Fonts {
            title: create_font(s(17.0), 600),
            sub: create_font(s(11.0), 400),
            label: create_font(s(11.0), 400),
            body: create_font(s(12.5), 400),
            button: create_font(s(13.5), 600),
            small: create_font(s(10.5), 400),
        };
    }

    unsafe fn paint(&mut self) {
        let mut ps: PAINTSTRUCT = std::mem::zeroed();
        let hdc = BeginPaint(self.hwnd, &mut ps);
        let mut rc: RECT = std::mem::zeroed();
        GetClientRect(self.hwnd, &mut rc);

        let mdc = CreateCompatibleDC(hdc);
        let bmp = CreateCompatibleBitmap(hdc, rc.right, rc.bottom);
        let old_bmp = SelectObject(mdc, bmp as HGDIOBJ);

        let bg = CreateSolidBrush(WHITE);
        FillRect(mdc, &rc, bg);
        DeleteObject(bg as HGDIOBJ);

        // 顶部：图标 + 名称 + 版本
        DrawIconEx(mdc, self.s(26.0), self.s(23.0), self.icon, self.s(40.0), self.s(40.0), 0, std::ptr::null_mut(), DI_NORMAL);
        text(mdc, self.fonts.title, INK, APP_NAME, self.s(78.0), self.s(22.0), self.s(300.0), self.s(22.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        text(mdc, self.fonts.sub, MUTED, &format!("云镜 · {}", APP_VERSION), self.s(78.0), self.s(44.0), self.s(300.0), self.s(16.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);

        // 关闭按钮
        let c = self.rect_close();
        let cx = (c.left + c.right) / 2;
        let cy = (c.top + c.bottom) / 2;
        let cc = if self.hot == Hot::Close && self.phase != Phase::Installing { INK } else { MUTED };
        let pen = CreatePen(PS_SOLID, (self.dpi as f32 / 96.0).max(1.0) as i32, cc);
        let old_pen = SelectObject(mdc, pen as HGDIOBJ);
        let d = self.s(5.0);
        MoveToEx(mdc, cx - d, cy - d, std::ptr::null_mut());
        LineTo(mdc, cx + d, cy + d);
        MoveToEx(mdc, cx + d, cy - d, std::ptr::null_mut());
        LineTo(mdc, cx - d, cy + d);
        SelectObject(mdc, old_pen);
        DeleteObject(pen as HGDIOBJ);

        match self.phase {
            Phase::Choose => self.paint_choose(mdc),
            Phase::Installing => self.paint_installing(mdc),
            Phase::Done => self.paint_done(mdc),
            Phase::Failed => self.paint_failed(mdc),
        }

        BitBlt(hdc, 0, 0, rc.right, rc.bottom, mdc, 0, 0, SRCCOPY);
        SelectObject(mdc, old_bmp);
        DeleteObject(bmp as HGDIOBJ);
        DeleteDC(mdc);
        EndPaint(self.hwnd, &ps);
    }

    unsafe fn paint_choose(&mut self, hdc: HDC) {
        text(hdc, self.fonts.label, MUTED, "安装位置", self.s(26.0), self.s(94.0), self.s(300.0), self.s(16.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);

        let f = self.rect_field();
        round_rect(hdc, f, self.dpi as f32 / 96.0 * 9.0, FIELD_BG);
        text(hdc, self.fonts.body, INK, &self.dir, f.left + self.s(14.0), f.top, f.right - f.left - self.s(70.0), f.bottom - f.top,
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_PATH_ELLIPSIS);
        text(hdc, self.fonts.label, if self.hot == Hot::Path { INK } else { MUTED }, "更改",
             f.right - self.s(52.0), f.top, self.s(38.0), f.bottom - f.top,
             DT_RIGHT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);

        self.paint_button(hdc, self.rect_primary(), "安装", true, self.hot == Hot::Primary);
    }

    unsafe fn paint_installing(&mut self, hdc: HDC) {
        text(hdc, self.fonts.body, INK, "正在安装…", self.s(26.0), self.s(106.0), self.s(300.0), self.s(18.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);

        let track = RECT { left: self.s(26.0), top: self.s(136.0), right: self.s(434.0), bottom: self.s(139.0) };
        round_rect(hdc, track, 1.5 * self.dpi as f32 / 96.0, TRACK);
        let seg_w = self.s(130.0);
        let span = track.right - track.left - seg_w;
        let t = (1.0 - (self.anim * std::f64::consts::TAU).cos()) / 2.0;
        let x = track.left + (span as f64 * t) as i32;
        let seg = RECT { left: x, top: track.top, right: x + seg_w, bottom: track.bottom };
        round_rect(hdc, seg, 1.5 * self.dpi as f32 / 96.0, INK);

        text(hdc, self.fonts.small, SUBTLE, &self.dir, self.s(26.0), self.s(148.0), self.s(408.0), self.s(16.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_PATH_ELLIPSIS);

        let r = self.rect_primary();
        round_rect(hdc, r, 10.0 * self.dpi as f32 / 96.0, TRACK);
        text(hdc, self.fonts.button, SUBTLE, "请稍候", r.left, r.top, r.right - r.left, r.bottom - r.top,
             DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    }

    unsafe fn paint_done(&mut self, hdc: HDC) {
        text(hdc, self.fonts.title, INK, "安装完成", self.s(26.0), self.s(96.0), self.s(300.0), self.s(24.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        text(hdc, self.fonts.small, MUTED, &self.dir, self.s(26.0), self.s(124.0), self.s(408.0), self.s(16.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_PATH_ELLIPSIS);
        self.paint_button(hdc, self.rect_primary(), "打开 CloudLens", true, self.hot == Hot::Primary);
        self.paint_button(hdc, self.rect_secondary(), "完成", false, self.hot == Hot::Secondary);
    }

    unsafe fn paint_failed(&mut self, hdc: HDC) {
        text(hdc, self.fonts.title, INK, "安装失败", self.s(26.0), self.s(96.0), self.s(300.0), self.s(24.0),
             DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        text(hdc, self.fonts.small, MUTED, &self.error, self.s(26.0), self.s(122.0), self.s(408.0), self.s(40.0),
             DT_LEFT | DT_TOP | DT_WORDBREAK | DT_NOPREFIX);
        self.paint_button(hdc, self.rect_primary(), "重试", true, self.hot == Hot::Primary);
        self.paint_button(hdc, self.rect_secondary(), "关闭", false, self.hot == Hot::Secondary);
    }

    unsafe fn paint_button(&mut self, hdc: HDC, r: RECT, label: &str, primary: bool, hover: bool) {
        let (bg, fg) = if primary {
            (if hover { HOVER_DARK } else { INK }, WHITE)
        } else {
            (FIELD_BG, INK)
        };
        round_rect(hdc, r, 10.0 * self.dpi as f32 / 96.0, bg);
        text(hdc, self.fonts.button, fg, label, r.left, r.top, r.right - r.left, r.bottom - r.top,
             DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    }

    unsafe fn start_install(&mut self) {
        self.phase = Phase::Installing;
        self.anim = 0.0;
        self.error.clear();
        self.hot = Hot::None;
        let dir = self.dir.clone();
        let result = self.result.clone();
        let hwnd_val = self.hwnd as isize;
        std::thread::spawn(move || {
            let r = install(&dir);
            if let Ok(mut slot) = result.lock() {
                *slot = Some(r);
            }
            PostMessageW(hwnd_val as HWND, WM_APP_DONE, 0, 0);
        });
        SetTimer(self.hwnd, 1, 16, None);
        InvalidateRect(self.hwnd, std::ptr::null(), 0);
    }

    unsafe fn finish_install(&mut self) {
        KillTimer(self.hwnd, 1);
        let outcome = self.result.lock().ok().and_then(|mut s| s.take());
        match outcome {
            Some(Ok(())) => {
                self.phase = Phase::Done;
                self.hot = Hot::None;
            }
            Some(Err(e)) => {
                self.phase = Phase::Failed;
                self.error = e;
                self.hot = Hot::None;
            }
            None => {
                self.phase = Phase::Failed;
                self.error = "安装线程没有返回结果".to_string();
            }
        }
        InvalidateRect(self.hwnd, std::ptr::null(), 0);
    }
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    let app = &mut *APP;
    match msg {
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            app.paint();
            0
        }
        WM_MOUSEMOVE => {
            let x = (lp as i32) & 0xFFFF;
            let y = ((lp as i32) >> 16) & 0xFFFF;
            let hot = app.hit(x, y);
            if hot != app.hot {
                app.hot = hot;
                InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            if !app.tracking {
                let mut tme: TRACKMOUSEEVENT = std::mem::zeroed();
                tme.cbSize = std::mem::size_of::<TRACKMOUSEEVENT>() as u32;
                tme.dwFlags = TME_LEAVE;
                tme.hwndTrack = hwnd;
                TrackMouseEvent(&mut tme);
                app.tracking = true;
            }
            0
        }
        WM_MOUSELEAVE => {
            app.tracking = false;
            if app.hot != Hot::None {
                app.hot = Hot::None;
                InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            0
        }
        WM_SETCURSOR => {
            if app.hot != Hot::None && !(app.phase == Phase::Installing && app.hot == Hot::Close) {
                SetCursor(app.hand);
            } else {
                SetCursor(LoadCursorW(std::ptr::null_mut(), IDC_ARROW));
            }
            1
        }
        WM_LBUTTONDOWN => {
            let x = (lp as i32) & 0xFFFF;
            let y = ((lp as i32) >> 16) & 0xFFFF;
            if app.hit(x, y) == Hot::None {
                ReleaseCapture();
                SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION as WPARAM, 0);
            }
            0
        }
        WM_LBUTTONUP => {
            let x = (lp as i32) & 0xFFFF;
            let y = ((lp as i32) >> 16) & 0xFFFF;
            match (app.phase, app.hit(x, y)) {
                (_, Hot::Close) => {
                    if app.phase != Phase::Installing {
                        DestroyWindow(hwnd);
                    }
                }
                (Phase::Choose, Hot::Path) => {
                    if let Some(dir) = browse_folder(hwnd) {
                        app.dir = dir;
                        InvalidateRect(hwnd, std::ptr::null(), 0);
                    }
                }
                (Phase::Choose, Hot::Primary) => app.start_install(),
                (Phase::Done, Hot::Primary) => {
                    let exe = Path::new(&app.dir).join("cloudlens.exe");
                    let _ = Command::new(exe).spawn();
                    DestroyWindow(hwnd);
                }
                (Phase::Done, Hot::Secondary) => {
                    DestroyWindow(hwnd);
                }
                (Phase::Failed, Hot::Primary) => app.start_install(),
                (Phase::Failed, Hot::Secondary) => {
                    DestroyWindow(hwnd);
                }
                _ => {}
            }
            0
        }
        WM_TIMER => {
            if wp == 1 {
                app.anim += 0.010;
                if app.anim > 1.0 {
                    app.anim -= 1.0;
                }
                InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            0
        }
        WM_APP_DONE => {
            app.finish_install();
            0
        }
        WM_KEYDOWN => {
            if wp == VK_ESCAPE as usize && app.phase != Phase::Installing {
                DestroyWindow(hwnd);
            }
            0
        }
        WM_DPICHANGED => {
            let new_dpi = (wp as u32) & 0xFFFF;
            app.dpi = new_dpi;
            app.rebuild_fonts();
            let suggested = &*(lp as *const RECT);
            SetWindowPos(hwnd, std::ptr::null_mut(), suggested.left, suggested.top,
                         suggested.right - suggested.left, suggested.bottom - suggested.top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
            InvalidateRect(hwnd, std::ptr::null(), 0);
            0
        }
        WM_CLOSE => {
            if app.phase != Phase::Installing {
                DestroyWindow(hwnd);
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


unsafe fn browse_folder(hwnd: HWND) -> Option<String> {
    use windows::core::HSTRING;
    use windows::Win32::Foundation::HWND as WinHWND;
    use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER};
    use windows::Win32::UI::Shell::{
        FileOpenDialog, IFileOpenDialog, FOS_FORCEFILESYSTEM, FOS_PICKFOLDERS, SIGDN_FILESYSPATH,
    };

    let dialog: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER).ok()?;
    dialog.SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM).ok()?;
    dialog.SetTitle(&HSTRING::from("选择安装位置")).ok()?;
    if dialog.Show(WinHWND(hwnd)).is_err() {
        return None; // 用户取消
    }
    let item = dialog.GetResult().ok()?;
    let pw = item.GetDisplayName(SIGDN_FILESYSPATH).ok()?;
    let path = pw.to_string().ok();
    windows_sys::Win32::System::Com::CoTaskMemFree(pw.0 as *const c_void);
    let path = path?;
    if path.trim().is_empty() {
        None
    } else {
        Some(path.trim_end_matches(['\\', '/']).to_string())
    }
}

fn default_dir() -> String {
    if let Some(dir) = installed_dir() {
        if Path::new(&dir).exists() {
            return dir;
        }
    }
    let pf = std::env::var("ProgramFiles").unwrap_or_else(|_| r"C:\Program Files".to_string());
    format!(r"{}\CloudLens", pf.trim_end_matches('\\'))
}

fn installed_dir() -> Option<String> {
    let sub = to_wide(r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8E4C1B62-2F7D-4B5A-9C31-6D2E7A0F5B18}_is1");
    let val = to_wide("InstallLocation");
    let mut buf = [0u16; 1024];
    let mut cb = (buf.len() * 2) as u32;
    let rc = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            sub.as_ptr(),
            val.as_ptr(),
            RRF_RT_REG_SZ,
            std::ptr::null_mut(),
            buf.as_mut_ptr() as *mut c_void,
            &mut cb,
        )
    };
    if rc != 0 {
        return None;
    }
    let len = (cb as usize / 2).saturating_sub(1);
    let s = String::from_utf16_lossy(&buf[..len]).trim_end_matches(['\\', '/']).to_string();
    if s.trim().is_empty() {
        None
    } else {
        Some(s)
    }
}

fn kill_running() {
    for name in ["cloudlens.exe", "cloudlens-engine.exe"] {
        let _ = Command::new("taskkill")
            .args(["/F", "/IM", name, "/T"])
            .creation_flags(0x0800_0000)
            .status();
    }
}

fn install(dir: &str) -> Result<(), String> {
    kill_running();

    let tmp = std::env::temp_dir().join(format!("cloudlens-setup-{}", std::process::id()));
    std::fs::create_dir_all(&tmp).map_err(|e| format!("无法创建临时目录：{e}"))?;
    let exe = tmp.join("CloudLens-Setup-inner.exe");
    std::fs::write(&exe, INNER_SETUP).map_err(|e| format!("无法写入临时安装包：{e}"))?;

    let status = Command::new(&exe)
        .args(["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-", "/LANG=chinesesimplified"])
        .raw_arg(format!("/DIR=\"{}\"", dir))
        .status()
        .map_err(|e| format!("无法启动安装程序：{e}"))?;

    let _ = std::fs::remove_file(&exe);
    let _ = std::fs::remove_dir(&tmp);

    if !status.success() {
        return Err(format!("安装程序返回错误码 {}", status.code().unwrap_or(-1)));
    }
    if !Path::new(dir).join("cloudlens.exe").exists() {
        return Err("安装结束后没有找到 cloudlens.exe，请检查目录权限".to_string());
    }
    Ok(())
}

fn main() {
    unsafe {
        CoInitializeEx(std::ptr::null(), COINIT_APARTMENTTHREADED as u32);

        let mut gdip_token: usize = 0;
        let input = GdiplusStartupInput {
            GdiplusVersion: 1,
            DebugEventCallback: 0,
            SuppressBackgroundThread: 0,
            SuppressExternalCodecs: 0,
        };
        GdiplusStartup(&mut gdip_token, &input, std::ptr::null_mut());

        let hinst = GetModuleHandleW(std::ptr::null());
        let dpi = GetDpiForSystem();
        let scale = dpi as f32 / 96.0;
        let class = to_wide(WND_CLASS);
        let title = to_wide(APP_NAME);
        let icon_size = (40.0 * scale) as i32;
        let icon = LoadImageW(hinst, 101 as _, IMAGE_ICON, icon_size, icon_size, LR_DEFAULTCOLOR) as HICON;

        let wc = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            style: CS_DROPSHADOW,
            lpfnWndProc: Some(wndproc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinst,
            hIcon: icon,
            hCursor: LoadCursorW(std::ptr::null_mut(), IDC_ARROW),
            hbrBackground: std::ptr::null_mut(),
            lpszMenuName: std::ptr::null(),
            lpszClassName: class.as_ptr(),
            hIconSm: icon,
        };
        RegisterClassExW(&wc);

        let width = (W * scale).round() as i32;
        let height = (H * scale).round() as i32;
        let sw = GetSystemMetrics(SM_CXSCREEN);
        let sh = GetSystemMetrics(SM_CYSCREEN);

        let hwnd = CreateWindowExW(
            WS_EX_APPWINDOW,
            class.as_ptr(),
            title.as_ptr(),
            WS_POPUP,
            (sw - width) / 2,
            (sh - height) / 2,
            width,
            height,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinst,
            std::ptr::null(),
        );
        if hwnd.is_null() {
            return;
        }

        // Win11 圆角（旧系统忽略）
        let pref: i32 = 2;
        DwmSetWindowAttribute(hwnd, 33, &pref as *const i32 as *const c_void, 4);

        let mut app = Box::new(App {
            hwnd,
            dpi,
            phase: Phase::Choose,
            dir: default_dir(),
            hot: Hot::None,
            anim: 0.0,
            error: String::new(),
            result: Arc::new(Mutex::new(None)),
            fonts: Fonts {
                title: std::ptr::null_mut(),
                sub: std::ptr::null_mut(),
                label: std::ptr::null_mut(),
                body: std::ptr::null_mut(),
                button: std::ptr::null_mut(),
                small: std::ptr::null_mut(),
            },
            icon,
            hand: LoadCursorW(std::ptr::null_mut(), IDC_HAND),
            tracking: false,
        });
        app.rebuild_fonts();
        APP = Box::into_raw(app);

        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);

        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}
