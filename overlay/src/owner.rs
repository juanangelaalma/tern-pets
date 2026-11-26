use crate::Result;
use std::{io, mem::{size_of, zeroed}, ptr::null_mut};
use windows_sys::Win32::{Foundation::{CloseHandle, HANDLE, HWND, INVALID_HANDLE_VALUE, LPARAM},
    System::{Diagnostics::ToolHelp::{CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS},
        Threading::GetCurrentProcessId}, UI::WindowsAndMessaging::*};

struct Snapshot(HANDLE);
impl Drop for Snapshot {
    fn drop(&mut self) { unsafe { CloseHandle(self.0); } }
}

fn parent_pid() -> Result<u32> {
    unsafe {
        let handle = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if handle == INVALID_HANDLE_VALUE { return Err(io::Error::last_os_error().into()); }
        let snapshot = Snapshot(handle);
        let mut entry: PROCESSENTRY32W = zeroed();
        entry.dwSize = size_of::<PROCESSENTRY32W>() as u32;
        let pid = GetCurrentProcessId();
        if Process32FirstW(snapshot.0, &mut entry) != 0 {
            loop {
                if entry.th32ProcessID == pid { return Ok(entry.th32ParentProcessID); }
                if Process32NextW(snapshot.0, &mut entry) == 0 { break; }
            }
        }
    }
    Err("Could not identify the calling application process".into())
}

struct Search { pid: u32, window: HWND, ambiguous: bool }

unsafe extern "system" fn inspect(hwnd: HWND, data: LPARAM) -> i32 {
    let search = &mut *(data as *mut Search);
    let mut pid = 0;
    GetWindowThreadProcessId(hwnd, &mut pid);
    if pid == search.pid && IsWindowVisible(hwnd) != 0 && GetWindow(hwnd, GW_OWNER).is_null()
        && GetWindowLongPtrW(hwnd, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW == 0
    {
        if search.window.is_null() { search.window = hwnd; } else { search.ambiguous = true; }
    }
    1
}

pub fn print_parent_window() -> Result<()> {
    let mut search = Search { pid: parent_pid()?, window: null_mut(), ambiguous: false };
    unsafe {
        let foreground = GetForegroundWindow();
        if !foreground.is_null() {
            inspect(foreground, (&mut search as *mut Search) as LPARAM);
        }
        if search.window.is_null() {
            EnumWindows(Some(inspect), (&mut search as *mut Search) as LPARAM);
        }
    }
    if search.window.is_null() || search.ambiguous {
        return Err("Could not identify an unambiguous application window".into());
    }
    // Win32 window handles are representable as JSON integers in Luau.
    let hwnd = search.window as usize;
    if hwnd > (1u64 << 53) as usize { return Err("Window handle exceeds the protocol range".into()); }
    crate::ipc::write_message(&mut io::stdout().lock(), &serde_json::json!({ "kind": "handle", "hwnd": hwnd }))?;
    Ok(())
}
