use crate::animation::State;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

pub const VERSION: u32 = 1;
pub const MAX_MESSAGE: usize = 64 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum AssetSource {
    Builtin,
    Library { key: String },
    Codex { directory: PathBuf },
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Owner {
    Handle { hwnd: u64 },
    ForegroundProcess { executable: String },
}

#[derive(Debug, Default, Copy, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    #[default]
    Docked,
    TernOverlay,
    Desktop,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Position {
    pub x: i32,
    pub y: i32,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Preferences {
    pub size: u32,
    pub always_on_top: bool,
    pub click_through: bool,
    pub position_locked: bool,
    pub remember_position: bool,
    pub hide_when_inactive: bool,
    pub animations: bool,
    pub frame_stretch: u32,
    pub desktop_position: Option<Position>,
    pub overlay_position: Option<Position>,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            size: 160,
            always_on_top: true,
            click_through: false,
            position_locked: false,
            remember_position: true,
            hide_when_inactive: true,
            animations: true,
            frame_stretch: 1,
            desktop_position: None,
            overlay_position: None,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Hello { version: u32 },
    SetPet { source: AssetSource },
    SetAnimation { state: State },
    SetDisplayMode { mode: Mode },
    SetPreferences { preferences: Preferences },
    SetOwner { owner: Owner },
    SetVisible { visible: bool },
    ResetPosition,
    Shutdown,
}

impl Command {
    pub fn validate(&self) -> Result<(), &'static str> {
        match self {
            Self::Hello { version } if *version != VERSION => Err("Unsupported protocol version"),
            Self::SetPet { source: AssetSource::Library { key } }
                if key.len() != 64 || !key.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)) =>
            {
                Err("Invalid library pet key")
            }
            Self::SetPet { source: AssetSource::Codex { directory } }
                if !directory.is_absolute() =>
            {
                Err("This transport does not accept that Codex asset path")
            }
            Self::SetPreferences { preferences: p }
                if !(48..=384).contains(&p.size) || ![1, 2, 4].contains(&p.frame_stretch)
                    || [p.desktop_position, p.overlay_position].into_iter().flatten().any(|pos| {
                        !(-1_000_000..=1_000_000).contains(&pos.x) || !(-1_000_000..=1_000_000).contains(&pos.y)
                    }) =>
            {
                Err("Invalid companion size, animation speed, or position")
            }
            Self::SetOwner { owner: Owner::ForegroundProcess { executable } }
                if executable.is_empty() || executable.len() > 128
                    || !executable.bytes().all(|b| b.is_ascii_alphanumeric() || b"._- ".contains(&b)) =>
            {
                Err("Invalid owner executable name")
            }
            Self::SetOwner { owner: Owner::Handle { hwnd } }
                if *hwnd == 0 || usize::try_from(*hwnd).is_err() => Err("Invalid owner window handle"),
            _ => Ok(()),
        }
    }
}

#[derive(Debug, Copy, Clone, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum MenuAction {
    ChangePet,
    ChangeSize,
    Docked,
    TernOverlay,
    Desktop,
    LockPosition,
    ResetPosition,
    Animations,
    ClickThrough,
    Hide,
    Exit,
}

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Event {
    Ready { version: u32 },
    PetChanged,
    PositionChanged { mode: Mode, position: Option<Position> },
    DisplayModeChanged { mode: Mode },
    VisibilityChanged { visible: bool },
    SettingsRequested,
    MenuAction { action: MenuAction },
    AnimationCompleted { state: State },
    OwnerUnavailable,
    Error { message: String },
    Shutdown,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_untrusted_library_paths_and_bad_sizes() {
        let pet = serde_json::from_str::<Command>(r#"{"type":"set_pet","source":{"kind":"library","key":"../elsewhere"}}"#).unwrap();
        assert!(pet.validate().is_err());
        let size = serde_json::from_str::<Command>(r#"{"type":"set_preferences","preferences":{"size":4294967295}}"#).unwrap();
        assert!(size.validate().is_err());
    }

    #[test]
    fn rejects_incompatible_version_before_dispatch() {
        let hello = serde_json::from_str::<Command>(r#"{"type":"hello","version":2}"#).unwrap();
        assert_eq!(hello.validate(), Err("Unsupported protocol version"));
        assert!(serde_json::from_str::<Command>(r#"{"type":"execute","argv":["cmd"]}"#).is_err());
    }
}
