//! The sidecar's single Win32 UI thread. No terminal code runs in the window procedure.
use std::{cell::RefCell, collections::VecDeque, error::Error, ffi::c_void,
    mem::{size_of, zeroed}, path::Path, ptr::{null, null_mut},
    sync::{atomic::{AtomicBool, AtomicIsize, Ordering}, mpsc::{Receiver, TryRecvError}}, time::Instant};
use windows_sys::Win32::{Foundation::*, Graphics::{Dwm::*, Gdi::*},
    System::{LibraryLoader::GetModuleHandleW, Threading::*},
    UI::{HiDpi::*, Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON}, WindowsAndMessaging::*}};
use crate::{animation::{self, State}, assets::Asset, ipc::{Input, Output},
    protocol::{AssetSource, Command, Event, MenuAction, Mode, Owner, Position, Preferences}, AssetsRoots};

const WAKE: u32 = WM_APP + 1;
const FRAME_TIMER: usize = 1;
const OWNER_TIMER: usize = 2;
const DRAG_TIMER: usize = 3;
const STOP: u32 = WM_APP + 2;
static WINDOW: AtomicIsize = AtomicIsize::new(0);
static ABORT: AtomicBool = AtomicBool::new(false);
thread_local! {
    static EVENTS: RefCell<VecDeque<NativeEvent>> = const { RefCell::new(VecDeque::new()) };
}

pub fn wake() {
    let hwnd = WINDOW.load(Ordering::Acquire) as HWND;
    if !hwnd.is_null() { unsafe { PostMessageW(hwnd, WAKE, 0, 0); } }
}

pub fn wake_for_shutdown() {
    let hwnd = WINDOW.load(Ordering::Acquire) as HWND;
    if !hwnd.is_null() { unsafe { PostMessageW(hwnd, STOP, 0, 0); } }
}

pub fn abort() {
    ABORT.store(true, Ordering::Release);
    wake_for_shutdown();
}

#[derive(Clone, Copy)]
enum NativeEvent { Frame, TrackOwner, Dpi, Press, Drag, Menu, Close }
fn enqueue(event: NativeEvent) { EVENTS.with(|q| q.borrow_mut().push_back(event)); }

unsafe extern "system" fn window_proc(hwnd: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match message {
        WAKE => 0,
        STOP => { EndMenu(); 0 }
        WM_MOUSEACTIVATE => MA_NOACTIVATE as LRESULT,
        WM_ERASEBKGND => 1,
        WM_TIMER => {
            if w == FRAME_TIMER { KillTimer(hwnd, FRAME_TIMER); enqueue(NativeEvent::Frame); }
            else if w == OWNER_TIMER { enqueue(NativeEvent::TrackOwner); }
            else if w == DRAG_TIMER { enqueue(NativeEvent::Drag); }
            0
        }
        WM_LBUTTONDOWN => { enqueue(NativeEvent::Press); 0 }
        WM_CONTEXTMENU => { enqueue(NativeEvent::Menu); 0 }
        WM_DPICHANGED => {
            // Position and dimensions are recomputed from DIPs by the UI thread.
            enqueue(NativeEvent::Dpi); 0
        }
        WM_DISPLAYCHANGE | WM_SETTINGCHANGE => { enqueue(NativeEvent::Dpi); 0 }
        WM_CLOSE => { enqueue(NativeEvent::Close); 0 }
        WM_DESTROY => { PostQuitMessage(0); 0 }
        _ => DefWindowProcW(hwnd, message, w, l),
    }
}

fn wide(text: &str) -> Vec<u16> { text.encode_utf16().chain(Some(0)).collect() }
fn last_error() -> Box<dyn Error> { Box::new(std::io::Error::last_os_error()) }

/// A persistent top-down DIB. Resize is the only operation that allocates a surface.
struct Surface { dc: HDC, bitmap: HBITMAP, previous: HGDIOBJ, bits: *mut u8, side: i32 }
impl Surface {
    unsafe fn new(side: i32) -> Result<Self, Box<dyn Error>> {
        let dc = CreateCompatibleDC(null_mut());
        if dc.is_null() { return Err(last_error()); }
        let mut info: BITMAPINFO = zeroed();
        info.bmiHeader.biSize = size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = side;
        info.bmiHeader.biHeight = -side;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        let mut bits: *mut c_void = null_mut();
        let bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        if bitmap.is_null() { DeleteDC(dc); return Err(last_error()); }
        let previous = SelectObject(dc, bitmap);
        if previous.is_null() || previous as isize == -1 {
            DeleteObject(bitmap); DeleteDC(dc); return Err(last_error());
        }
        Ok(Self { dc, bitmap, previous, bits: bits.cast(), side })
    }
    unsafe fn draw(&mut self, pixels: &[u8], width: u32, height: u32) {
        let side = self.side as usize;
        let output = std::slice::from_raw_parts_mut(self.bits, side * side * 4);
        output.fill(0);
        let longest = width.max(height) as usize;
        let w = (width as usize * side / longest).max(1);
        let h = (height as usize * side / longest).max(1);
        let left = (side - w) / 2;
        let top = side - h; // Feet stay anchored when aspect ratios differ.
        for y in 0..h {
            let sy = y * height as usize / h;
            for x in 0..w {
                let sx = x * width as usize / w;
                let source = (sy * width as usize + sx) * 4;
                let dest = ((top + y) * side + left + x) * 4;
                output[dest..dest + 4].copy_from_slice(&pixels[source..source + 4]);
            }
        }
    }
    unsafe fn present(&self, hwnd: HWND) -> Result<(), Box<dyn Error>> {
        let size = SIZE { cx: self.side, cy: self.side };
        let origin = POINT { x: 0, y: 0 };
        let blend = BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, BlendFlags: 0,
            SourceConstantAlpha: 255, AlphaFormat: AC_SRC_ALPHA as u8 };
        if UpdateLayeredWindow(hwnd, null_mut(), null(), &size, self.dc, &origin, 0, &blend, ULW_ALPHA) == 0 {
            return Err(last_error());
        }
        Ok(())
    }
}
impl Drop for Surface {
    fn drop(&mut self) { unsafe { SelectObject(self.dc, self.previous); DeleteObject(self.bitmap); DeleteDC(self.dc); } }
}

struct OwnerWindow { hwnd: HWND, pid: u32, thread: u32 }
impl OwnerWindow {
    unsafe fn resolve(owner: Owner) -> Result<Self, Box<dyn Error>> {
        let hwnd = match owner {
            Owner::Handle { hwnd } => usize::try_from(hwnd).map_err(|_| "Owner handle is out of range")? as HWND,
            Owner::ForegroundProcess { executable } => {
                let hwnd = GetForegroundWindow();
                if hwnd.is_null() { return Err("No foreground Tern window is available".into()); }
                let mut pid = 0;
                GetWindowThreadProcessId(hwnd, &mut pid);
                let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
                if process.is_null() { return Err(last_error()); }
                let mut buffer = vec![0u16; 32768];
                let mut length = buffer.len() as u32;
                let success = QueryFullProcessImageNameW(process, 0, buffer.as_mut_ptr(), &mut length);
                CloseHandle(process);
                if success == 0 { return Err(last_error()); }
                let path = String::from_utf16_lossy(&buffer[..length as usize]);
                let basename = Path::new(&path).file_name().and_then(|v| v.to_str()).unwrap_or("");
                if executable.is_empty() || executable.contains(['/', '\\']) || !basename.eq_ignore_ascii_case(&executable) {
                    return Err("The foreground window does not belong to the configured Tern executable".into());
                }
                hwnd
            }
        };
        if hwnd.is_null() || IsWindow(hwnd) == 0 || GetAncestor(hwnd, GA_ROOT) != hwnd {
            return Err("The specified owner is not a live top-level window".into());
        }
        let mut pid = 0;
        let thread = GetWindowThreadProcessId(hwnd, &mut pid);
        if pid == GetCurrentProcessId() { return Err("The pet cannot own itself".into()); }
        Ok(Self { hwnd, pid, thread })
    }
    unsafe fn valid(&self) -> bool {
        let mut pid = 0;
        IsWindow(self.hwnd) != 0 && GetWindowThreadProcessId(self.hwnd, &mut pid) == self.thread && pid == self.pid
    }
    unsafe fn visible(&self) -> bool {
        let mut cloaked = 0u32;
        DwmGetWindowAttribute(self.hwnd, DWMWA_CLOAKED as u32,
            (&mut cloaked as *mut u32).cast(), size_of::<u32>() as u32);
        IsWindowVisible(self.hwnd) != 0 && IsIconic(self.hwnd) == 0 && cloaked == 0
    }
    unsafe fn bounds(&self) -> RECT {
        let mut rect: RECT = zeroed();
        GetClientRect(self.hwnd, &mut rect);
        let mut origin = POINT { x: 0, y: 0 };
        ClientToScreen(self.hwnd, &mut origin);
        rect.left += origin.x; rect.right += origin.x;
        rect.top += origin.y; rect.bottom += origin.y;
        rect
    }
}

struct Drag {
    cursor: POINT,
    origin: POINT,
    moved: bool,
}

struct Ui {
    hwnd: HWND, out: Output, roots: AssetsRoots, asset: Asset, prefs: Preferences,
    mode: Mode, owner: Option<OwnerWindow>, requested_visible: bool, shown: bool,
    state: State, started: Instant, surface: Option<Surface>, last_frame: Option<(State, usize, i32)>,
    owner_timer: bool, source: AssetSource, drag: Option<Drag>,
}
impl Ui {
    fn error(&self, error: impl std::fmt::Display) { self.out.send(Event::Error { message: error.to_string() }); }
    fn side(&self) -> i32 {
        let dpi = unsafe { GetDpiForWindow(self.hwnd) }.max(96);
        ((u64::from(self.prefs.size) * u64::from(dpi) + 48) / 96).clamp(1, 2048) as i32
    }
    fn dip_to_px(&self, dip: i32) -> i32 {
        let dpi = self.owner.as_ref().map(|o| unsafe { GetDpiForWindow(o.hwnd) }).unwrap_or(96).max(96);
        (i64::from(dip) * i64::from(dpi) / 96).clamp(i32::MIN as i64, i32::MAX as i64) as i32
    }
    unsafe fn position(&mut self) {
        let side = self.side();
        let (mut x, mut y) = if self.mode == Mode::TernOverlay {
            let Some(owner) = self.owner.as_ref() else { return; };
            let bounds = owner.bounds();
            let p = self.prefs.overlay_position.as_ref();
            let x = p.map(|p| self.dip_to_px(p.x)).unwrap_or(bounds.right - bounds.left - side - self.dip_to_px(24));
            let y = p.map(|p| self.dip_to_px(p.y)).unwrap_or(bounds.bottom - bounds.top - side - self.dip_to_px(16));
            (bounds.left.saturating_add(x.clamp(0, (bounds.right - bounds.left - side).max(0))),
             bounds.top.saturating_add(y.clamp(0, (bounds.bottom - bounds.top - side).max(0))))
        } else if let Some(p) = &self.prefs.desktop_position { (p.x, p.y) }
        else {
            let mut cursor = POINT { x: 0, y: 0 };
            GetCursorPos(&mut cursor);
            let work = work_area(cursor);
            (work.right - side - 24, work.bottom - side - 16)
        };
        if self.mode == Mode::Desktop {
            let work = work_area(POINT { x, y });
            x = x.clamp(work.left, (work.right - side).max(work.left));
            y = y.clamp(work.top, (work.bottom - side).max(work.top));
        }
        let mut current: RECT = zeroed();
        GetWindowRect(self.hwnd, &mut current);
        if current.left != x || current.top != y || current.right - current.left != side {
            SetWindowPos(self.hwnd, null_mut(), x, y, side, side, SWP_NOACTIVATE | SWP_NOZORDER);
        }
    }
    unsafe fn visibility(&mut self) {
        let owner_visible = self.mode != Mode::TernOverlay || self.owner.as_ref().is_some_and(|owner| {
            owner.visible() && (!self.prefs.hide_when_inactive || GetForegroundWindow() == owner.hwnd)
        });
        let visible = self.requested_visible && self.mode != Mode::Docked && owner_visible;
        if visible != self.shown {
            self.shown = visible;
            if visible {
                self.position();
                self.last_frame = None;
                if let Err(error) = self.render() { self.error(error); }
                ShowWindow(self.hwnd, SW_SHOWNOACTIVATE);
            } else {
                ShowWindow(self.hwnd, SW_HIDE);
                KillTimer(self.hwnd, FRAME_TIMER);
            }
            self.out.send(Event::VisibilityChanged { visible });
        }
        let track = self.mode == Mode::TernOverlay;
        if track != self.owner_timer {
            self.owner_timer = track;
            if track { SetTimer(self.hwnd, OWNER_TIMER, 100, None); }
            else { KillTimer(self.hwnd, OWNER_TIMER); }
        }
    }
    unsafe fn track_owner(&mut self) {
        if self.owner.as_ref().is_some_and(|o| !o.valid()) {
            self.owner = None;
            self.out.send(Event::OwnerUnavailable);
        }
        if self.drag.is_none() { self.position(); }
        self.visibility();
        if self.mode == Mode::TernOverlay && self.shown {
            if let Some(owner) = &self.owner {
                // Keep directly above the owner, not above unrelated applications.
                let above = GetWindow(owner.hwnd, GW_HWNDPREV);
                if above != self.hwnd {
                    SetWindowPos(self.hwnd, if above.is_null() { HWND_TOP } else { above },
                        0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
            }
        }
    }
    unsafe fn apply_preferences(&mut self) {
        let mut style = GetWindowLongPtrW(self.hwnd, GWL_EXSTYLE) as u32;
        if self.prefs.click_through { style |= WS_EX_TRANSPARENT; } else { style &= !WS_EX_TRANSPARENT; }
        SetWindowLongPtrW(self.hwnd, GWL_EXSTYLE, style as isize);
        SetWindowPos(self.hwnd, if self.mode == Mode::Desktop && self.prefs.always_on_top { HWND_TOPMOST } else { HWND_NOTOPMOST },
            0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        if self.drag.is_none() { self.position(); }
        self.visibility();
        self.last_frame = None;
        if let Err(error) = self.render() { self.error(error); }
        self.track_owner();
    }
    unsafe fn render(&mut self) -> Result<(), Box<dyn Error>> {
        KillTimer(self.hwnd, FRAME_TIMER);
        if !self.shown { return Ok(()); }
        let stretch = self.prefs.frame_stretch.max(1) as u64;
        let elapsed = self.started.elapsed().as_millis().min(u64::MAX as u128) as u64 / stretch;
        let mut system_motion = 1i32;
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, (&mut system_motion as *mut i32).cast(), 0);
        let animated = self.prefs.animations && system_motion != 0 && self.asset.durations(self.state).len() > 1;
        let mut state = if animated { self.state } else { State::Idle };
        let durations = self.asset.durations(state);
        let finite = matches!(state, State::Happy | State::Sad | State::Greeting | State::Excited |
            State::Waving | State::Jumping | State::Failed);
        let (mut frame, completed) = if animated { animation::sample(durations, elapsed, !finite) } else { (0, false) };
        if completed {
            self.out.send(Event::AnimationCompleted { state });
            self.state = State::Idle; self.started = Instant::now();
            state = State::Idle; frame = 0;
        }
        let side = self.side();
        if self.last_frame != Some((state, frame, side)) {
            if self.surface.as_ref().is_none_or(|s| s.side != side) { self.surface = Some(Surface::new(side)?); }
            let surface = self.surface.as_mut().unwrap();
            let pixels = if animated { self.asset.frame(state, frame) } else { self.asset.still(state) };
            surface.draw(&pixels.bgra, self.asset.width, self.asset.height);
            surface.present(self.hwnd)?;
            self.last_frame = Some((state, frame, side));
        }
        if animated && self.asset.durations(state).len() > 1 {
            let durations = self.asset.durations(state);
            let total: u64 = durations.iter().map(|&v| v as u64).sum();
            if total != 0 {
                let at = if completed { 0 } else { elapsed % total };
                let boundary: u64 = durations.iter().take(frame + 1).map(|&v| v as u64).sum();
                let delay = (boundary.saturating_sub(at).max(1) * stretch).clamp(10, u32::MAX as u64) as u32;
                if SetTimer(self.hwnd, FRAME_TIMER, delay, None) == 0 { return Err(last_error()); }
            }
        }
        Ok(())
    }
    unsafe fn save_position(&mut self) {
        let mut rect: RECT = zeroed();
        GetWindowRect(self.hwnd, &mut rect);
        let position = if self.mode == Mode::TernOverlay {
            let Some(owner) = &self.owner else { return; };
            let bounds = owner.bounds();
            let dpi = GetDpiForWindow(owner.hwnd).max(96) as i64;
            Position { x: ((rect.left as i64 - bounds.left as i64) * 96 / dpi) as i32,
                y: ((rect.top as i64 - bounds.top as i64) * 96 / dpi) as i32 }
        } else { Position { x: rect.left, y: rect.top } };
        if self.mode == Mode::TernOverlay { self.prefs.overlay_position = Some(position); }
        else { self.prefs.desktop_position = Some(position); }
        self.position();
        self.out.send(Event::PositionChanged { mode: self.mode, position: Some(position) });
    }
    unsafe fn begin_drag(&mut self) {
        if self.drag.is_some() || self.prefs.click_through { return; }
        let mut cursor: POINT = zeroed();
        let mut bounds: RECT = zeroed();
        if GetCursorPos(&mut cursor) == 0 || GetWindowRect(self.hwnd, &mut bounds) == 0 { return; }
        self.drag = Some(Drag { cursor, origin: POINT { x: bounds.left, y: bounds.top }, moved: false });
        SetTimer(self.hwnd, DRAG_TIMER, 16, None);
    }

    unsafe fn drag(&mut self) {
        let side = self.side();
        let Some(drag) = self.drag.as_mut() else { return; };
        let mut cursor: POINT = zeroed();
        GetCursorPos(&mut cursor);
        let dx = cursor.x.saturating_sub(drag.cursor.x);
        let dy = cursor.y.saturating_sub(drag.cursor.y);
        let dpi = GetDpiForWindow(self.hwnd).max(96);
        let threshold = 4 * dpi / 96;
        drag.moved |= dx.unsigned_abs() >= threshold || dy.unsigned_abs() >= threshold;
        if drag.moved && !self.prefs.position_locked {
            let mut x = drag.origin.x.saturating_add(dx);
            let mut y = drag.origin.y.saturating_add(dy);
            if let Some(owner) = self.owner.as_ref().filter(|_| self.mode == Mode::TernOverlay) {
                let bounds = owner.bounds();
                x = x.clamp(bounds.left, (bounds.right - side).max(bounds.left));
                y = y.clamp(bounds.top, (bounds.bottom - side).max(bounds.top));
            }
            SetWindowPos(self.hwnd, null_mut(), x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }
        if GetAsyncKeyState(i32::from(VK_LBUTTON)) >= 0 {
            let moved = drag.moved;
            self.drag = None;
            KillTimer(self.hwnd, DRAG_TIMER);
            if moved {
                if !self.prefs.position_locked { self.save_position(); }
            } else {
                self.state = State::Greeting;
                self.started = Instant::now();
                if let Err(error) = self.render() { self.error(error); }
            }
        }
    }
    unsafe fn reset_position(&mut self) {
        if self.mode == Mode::TernOverlay { self.prefs.overlay_position = None; }
        else { self.prefs.desktop_position = None; }
        self.position();
        self.out.send(Event::PositionChanged { mode: self.mode, position: None });
    }
    unsafe fn set_mode(&mut self, mode: Mode) {
        self.mode = mode;
        if mode != Mode::TernOverlay { self.owner = None; }
        self.apply_preferences();
        self.out.send(Event::DisplayModeChanged { mode });
    }
    unsafe fn command(&mut self, command: Command) -> bool {
        match command {
            Command::Hello { version } => {
                if version == crate::protocol::VERSION { self.out.send(Event::Ready { version }); }
                else { self.error(format!("Unsupported protocol version {version}")); }
            }
            Command::SetPet { source } => {
                if self.source == source {
                    self.out.send(Event::PetChanged);
                    return true;
                }
                let root = match &source { AssetSource::Builtin => &self.roots.builtin,
                    AssetSource::Library { .. } => &self.roots.data,
                    AssetSource::Codex { .. } => &self.roots.data };
                match Asset::load(root, &source) {
                    Ok(asset) => {
                        self.source = source;
                        self.asset = asset; self.state = State::Idle; self.started = Instant::now();
                        self.last_frame = None;
                        if let Err(error) = self.render() { self.error(error); }
                        self.out.send(Event::PetChanged);
                    }
                    Err(error) => self.error(error),
                }
            }
            Command::SetAnimation { state } => {
                if state != self.state { self.state = state; self.started = Instant::now(); self.last_frame = None; }
                if let Err(error) = self.render() { self.error(error); }
            }
            Command::SetDisplayMode { mode } => self.set_mode(mode),
            Command::SetPreferences { preferences } => {
                self.prefs = preferences;
                self.apply_preferences();
            }
            Command::SetOwner { owner } => {
                self.owner = match OwnerWindow::resolve(owner) {
                    Ok(owner) => Some(owner),
                    Err(_) => { self.out.send(Event::OwnerUnavailable); None }
                };
                self.track_owner();
            }
            Command::SetVisible { visible } => { self.requested_visible = visible; self.visibility(); }
            Command::ResetPosition => self.reset_position(),
            Command::Shutdown => return false,
        }
        true
    }
    unsafe fn menu(&mut self) -> bool {
        let menu = CreatePopupMenu();
        if menu.is_null() { self.error(std::io::Error::last_os_error()); return true; }
        let entries = [
            (1, "Change pet…", false), (2, "Change size…", false),
            (3, "Docked in Tern", self.mode == Mode::Docked),
            (4, "Tern overlay", self.mode == Mode::TernOverlay),
            (5, "Desktop", self.mode == Mode::Desktop),
            (6, "Lock position", self.prefs.position_locked), (7, "Reset position", false),
            (8, "Animations", self.prefs.animations), (9, "Click through", self.prefs.click_through),
            (10, "Hide pet", false), (11, "Exit overlay", false),
            (12, "Open pet settings", false),
        ];
        for (id, text, checked) in entries {
            AppendMenuW(menu, MF_STRING | if checked { MF_CHECKED } else { MF_UNCHECKED }, id, wide(text).as_ptr());
        }
        let mut cursor = POINT { x: 0, y: 0 }; GetCursorPos(&mut cursor);
        // This activation is exclusively in response to the user's context-menu gesture.
        let foreground = GetForegroundWindow();
        SetForegroundWindow(self.hwnd);
        let selected = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
            cursor.x, cursor.y, 0, self.hwnd, null()) as u32;
        DestroyMenu(menu); PostMessageW(self.hwnd, WM_NULL, 0, 0);
        if !foreground.is_null() && GetForegroundWindow() == self.hwnd { SetForegroundWindow(foreground); }
        let action = match selected {
            1 => MenuAction::ChangePet, 2 => MenuAction::ChangeSize,
            3 => MenuAction::Docked, 4 => MenuAction::TernOverlay, 5 => MenuAction::Desktop,
            6 => MenuAction::LockPosition, 7 => MenuAction::ResetPosition,
            8 => MenuAction::Animations, 9 => MenuAction::ClickThrough,
            10 => MenuAction::Hide, 11 => MenuAction::Exit,
            12 => { self.out.send(Event::SettingsRequested); return true; }
            _ => return true,
        };
        self.out.send(Event::MenuAction { action });
        match action {
            MenuAction::ChangePet | MenuAction::ChangeSize => self.out.send(Event::SettingsRequested),
            MenuAction::Docked => self.set_mode(Mode::Docked),
            MenuAction::TernOverlay => self.set_mode(Mode::TernOverlay),
            MenuAction::Desktop => self.set_mode(Mode::Desktop),
            MenuAction::LockPosition => { self.prefs.position_locked = !self.prefs.position_locked; self.apply_preferences(); }
            MenuAction::Animations => { self.prefs.animations = !self.prefs.animations; self.started = Instant::now(); self.apply_preferences(); }
            MenuAction::ClickThrough => { self.prefs.click_through = !self.prefs.click_through; self.apply_preferences(); }
            MenuAction::ResetPosition => self.reset_position(),
            MenuAction::Hide => { self.requested_visible = false; self.visibility(); }
            MenuAction::Exit => return false,
        }
        true
    }
}

unsafe fn work_area(point: POINT) -> RECT {
    let monitor = MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
    let mut info: MONITORINFO = zeroed();
    info.cbSize = size_of::<MONITORINFO>() as u32;
    if GetMonitorInfoW(monitor, &mut info) != 0 { info.rcWork }
    else { RECT { left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN) } }
}

struct WindowGuard(HWND);
impl Drop for WindowGuard {
    fn drop(&mut self) {
        WINDOW.store(0, Ordering::Release);
        unsafe { if IsWindow(self.0) != 0 { DestroyWindow(self.0); } }
    }
}

pub fn run(rx: Receiver<Input>, out: Output, roots: AssetsRoots) -> Result<(), Box<dyn Error>> {
    let asset = Asset::load(&roots.builtin, &AssetSource::Builtin)?;
    unsafe {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let instance = GetModuleHandleW(null());
        let class_name = wide("TernPets.LayeredOverlay");
        let class = WNDCLASSW { lpfnWndProc: Some(window_proc), hInstance: instance,
            hCursor: LoadCursorW(null_mut(), IDC_ARROW), lpszClassName: class_name.as_ptr(), ..zeroed() };
        if RegisterClassW(&class) == 0 { return Err(last_error()); }
        let hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class_name.as_ptr(), wide("Tern Pets").as_ptr(), WS_POPUP,
            0, 0, 160, 160, null_mut(), null_mut(), instance, null());
        if hwnd.is_null() { return Err(last_error()); }
        let _guard = WindowGuard(hwnd);
        WINDOW.store(hwnd as isize, Ordering::Release);
        let mut ui = Ui { hwnd, out, roots, asset, prefs: Preferences::default(), mode: Mode::Docked,
            owner: None, requested_visible: true, shown: false, state: State::Idle,
            started: Instant::now(), surface: None, last_frame: None, owner_timer: false,
            source: AssetSource::Builtin, drag: None };
        ui.apply_preferences();
        'messages: loop {
            if ABORT.load(Ordering::Acquire) { break; }
            loop {
                match rx.try_recv() {
                    Ok(Input::Command(command)) => if !ui.command(command) { break 'messages; },
                    Ok(Input::Closed) | Err(TryRecvError::Disconnected) => break 'messages,
                    Err(TryRecvError::Empty) => break,
                }
            }
            while let Some(event) = EVENTS.with(|q| q.borrow_mut().pop_front()) {
                match event {
                    NativeEvent::Frame => if let Err(error) = ui.render() { ui.error(error); },
                    NativeEvent::TrackOwner => ui.track_owner(),
                    NativeEvent::Dpi => {
                        if ui.drag.is_none() { ui.position(); }
                        ui.last_frame = None;
                        if let Err(error) = ui.render() { ui.error(error); }
                    }
                    NativeEvent::Press => ui.begin_drag(),
                    NativeEvent::Drag => ui.drag(),
                    NativeEvent::Menu => if !ui.menu() { break 'messages; },
                    NativeEvent::Close => break 'messages,
                }
            }
            let mut message: MSG = zeroed();
            let result = GetMessageW(&mut message, null_mut(), 0, 0);
            if result == -1 { return Err(last_error()); }
            if result == 0 { break; }
            TranslateMessage(&message); DispatchMessageW(&message);
        }
    }
    Ok(())
}
