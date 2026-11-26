#![cfg_attr(windows, windows_subsystem = "windows")]
#![cfg_attr(not(windows), allow(dead_code))]

mod animation;
mod assets;
mod ipc;
mod protocol;
#[cfg(windows)]
mod window;
#[cfg(windows)]
mod owner;

use std::path::PathBuf;

type Result<T, E = Box<dyn std::error::Error>> = std::result::Result<T, E>;

pub struct AssetsRoots {
    pub builtin: PathBuf,
    pub data: PathBuf,
}

#[cfg(windows)]
fn dispatch(sender: &std::sync::mpsc::SyncSender<ipc::Input>, input: ipc::Input) -> bool {
    let stopping = matches!(&input, ipc::Input::Closed | ipc::Input::Command(protocol::Command::Shutdown));
    if sender.try_send(input).is_err() {
        window::abort();
        return false;
    }
    if stopping { window::wake_for_shutdown(); } else { window::wake(); }
    true
}

#[cfg(windows)]
fn stdio(roots: AssetsRoots) -> Result<()> {
    use crate::ipc::{read_message, write_message, Input, Output};
    use crate::protocol::{Command, Event, VERSION};
    use std::{io, sync::mpsc, thread};

    let (sender, receiver) = mpsc::sync_channel(64);
    let (output, events) = mpsc::sync_channel(128);
    let errors = Output(output.clone());
    let stdout = thread::spawn(move || {
        let mut stdout = io::stdout().lock();
        for event in events {
            let shutdown = matches!(event, Event::Shutdown);
            if write_message(&mut stdout, &event).is_err() || shutdown {
                break;
            }
        }
    });
    thread::spawn(move || {
        let mut stdin = io::stdin().lock();
        let mut buffer = Vec::new();
        let mut negotiated = false;
        loop {
            let command = match read_message(&mut stdin, &mut buffer) {
                Ok(false) => break,
                Err(error) => {
                    errors.send(Event::Error { message: error.to_string() });
                    break;
                }
                Ok(true) => match serde_json::from_slice::<Command>(&buffer) {
                    Ok(command) => command,
                    Err(error) => {
                        errors.send(Event::Error { message: error.to_string() });
                        continue;
                    }
                },
            };
            if let Err(message) = command.validate() {
                errors.send(Event::Error { message: message.into() });
                if !negotiated { break; }
                continue;
            }
            if matches!(command, Command::Hello { .. }) {
                negotiated = true;
                errors.send(Event::Ready { version: VERSION });
            } else if !negotiated {
                errors.send(Event::Error { message: "Send hello before companion commands".into() });
            } else if !dispatch(&sender, Input::Command(command)) {
                break;
            }
        }
        dispatch(&sender, Input::Closed);
    });
    let result = window::run(receiver, Output(output.clone()), roots);
    if let Err(error) = &result {
        let _ = output.send(Event::Error { message: error.to_string() });
    }
    // A native menu can close the overlay while stdin is still open. Flush the
    // final event without waiting on the stdin thread.
    let _ = output.send(Event::Shutdown);
    let _ = stdout.join();
    result
}

#[cfg(windows)]
fn run() -> Result<()> {
    use windows_sys::Win32::{Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, HANDLE},
        System::Threading::CreateMutexW};
    struct Instance(HANDLE);
    impl Drop for Instance {
        fn drop(&mut self) { unsafe { CloseHandle(self.0); } }
    }

    let mut args = std::env::args_os().skip(1).peekable();
    if args.peek().is_some_and(|arg| arg == "--identify-owner") {
        args.next();
        if args.next().is_some() { return Err("--identify-owner accepts no other arguments".into()); }
        return owner::print_parent_window();
    }
    let (mut builtin, mut data) = (None, None);
    while let Some(arg) = args.next() {
        match arg.to_str() {
            Some("--builtin-root") if builtin.is_none() => builtin = args.next().map(PathBuf::from),
            Some("--data-root") if data.is_none() => data = args.next().map(PathBuf::from),
            Some("--help") => {
                println!("tern-pets-overlay --builtin-root <assets> --data-root <data>\nTransport: newline-delimited JSON on stdin and stdout.");
                return Ok(());
            }
            _ => return Err("Unknown or repeated companion argument (see --help)".into()),
        }
    }
    let roots = AssetsRoots {
        builtin: builtin.ok_or("Missing --builtin-root")?.canonicalize()?,
        data: data.ok_or("Missing --data-root")?.canonicalize()?,
    };
    if !roots.builtin.is_dir() || !roots.data.is_dir() { return Err("Asset roots must be directories".into()); }
    let hash = roots.data.to_string_lossy().to_lowercase().bytes().fold(0xcbf29ce484222325u64,
        |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(0x100000001b3));
    let name: Vec<u16> = format!(r"Local\TernPets-overlay-{hash:016x}").encode_utf16().chain(Some(0)).collect();
    let mutex = unsafe { CreateMutexW(std::ptr::null(), 0, name.as_ptr()) };
    if mutex.is_null() { return Err(std::io::Error::last_os_error().into()); }
    let _instance = Instance(mutex);
    if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        return Err("This Tern Pets installation already has a native companion".into());
    }
    stdio(roots)
}

#[cfg(not(windows))]
fn run() -> Result<()> {
    Err("The native companion is currently available only on Windows".into())
}

fn main() {
    if let Err(error) = run() {
        eprintln!("tern-pets-overlay: {error}");
        std::process::exit(1);
    }
}
