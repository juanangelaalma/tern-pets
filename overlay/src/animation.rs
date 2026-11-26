use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Deserialize, Serialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum State {
    #[default]
    Idle,
    #[serde(rename = "running-right", alias = "running_right")]
    RunningRight,
    #[serde(rename = "running-left", alias = "running_left")]
    RunningLeft,
    Waving,
    Jumping,
    Failed,
    Waiting,
    Running,
    Review,
    Working,
    Happy,
    Sad,
    Sleeping,
    Greeting,
    Thinking,
    Excited,
}

pub const ROWS: [(&str, &[u32]); 9] = [
    ("idle", &[280, 110, 110, 140, 140, 320]),
    ("running-right", &[120, 120, 120, 120, 120, 120, 120, 220]),
    ("running-left", &[120, 120, 120, 120, 120, 120, 120, 220]),
    ("waving", &[140, 140, 140, 280]),
    ("jumping", &[140, 140, 140, 140, 280]),
    ("failed", &[140, 140, 140, 140, 140, 140, 140, 240]),
    ("waiting", &[150, 150, 150, 150, 150, 260]),
    ("running", &[120, 120, 120, 120, 120, 220]),
    ("review", &[150, 150, 150, 150, 150, 280]),
];

impl State {
    pub fn key(self) -> &'static str {
        match self {
            Self::Idle => "idle", Self::RunningRight => "running-right",
            Self::RunningLeft => "running-left", Self::Waving => "waving",
            Self::Jumping => "jumping", Self::Failed => "failed",
            Self::Waiting => "waiting", Self::Running => "running", Self::Review => "review",
            Self::Working => "working", Self::Happy => "happy", Self::Sad => "sad",
            Self::Sleeping => "sleeping", Self::Greeting => "greeting",
            Self::Thinking => "thinking", Self::Excited => "excited",
        }
    }

    pub fn codex_key(self) -> &'static str {
        match self {
            Self::Working => "running", Self::Happy | Self::Excited => "jumping",
            Self::Sad => "failed", Self::Sleeping => "idle", Self::Greeting => "waving",
            Self::Thinking => "review", _ => self.key(),
        }
    }
}

/// Allocation-free sampling. At a boundary the following frame is selected;
/// finite playback holds the last frame and reports completion.
pub fn sample(durations: &[u32], elapsed_ms: u64, looping: bool) -> (usize, bool) {
    let total: u64 = durations.iter().map(|&v| u64::from(v)).sum();
    if total == 0 { return (0, !looping); }
    if !looping && elapsed_ms >= total { return (durations.len() - 1, true); }
    let mut time = elapsed_ms % total;
    for (index, &duration) in durations.iter().enumerate() {
        if time < u64::from(duration) { return (index, false); }
        time -= u64::from(duration);
    }
    (0, false)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_boundaries_and_completion() {
        let d = ROWS[0].1;
        assert_eq!(sample(d, 279, true), (0, false));
        assert_eq!(sample(d, 280, true), (1, false));
        assert_eq!(sample(d, 1100, true), (0, false));
        assert_eq!(sample(d, 1100, false), (5, true));
        assert_eq!(sample(d, u64::MAX, false), (5, true));
    }
    #[test]
    fn aliases_and_direction_names() {
        assert_eq!(State::Working.codex_key(), "running");
        assert_eq!(State::Greeting.codex_key(), "waving");
        assert_eq!(serde_json::from_str::<State>("\"running-left\"").unwrap(), State::RunningLeft);
        assert_eq!(serde_json::from_str::<State>("\"running_right\"").unwrap(), State::RunningRight);
    }
}
