use crate::protocol::{Command, Event, MAX_MESSAGE};
use std::io::{self, BufRead, Write};
use std::sync::mpsc::{SyncSender, TrySendError};

pub enum Input {
    Command(Command),
    Closed,
}

#[derive(Clone)]
pub struct Output(pub SyncSender<Event>);

impl Output {
    pub fn send(&self, event: Event) {
        if let Err(TrySendError::Full(event)) = self.0.try_send(event) {
            // Animation and duplicate state notifications must never block the UI.
            if !matches!(event, Event::AnimationCompleted { .. }) {
                eprintln!("Companion event queue is full");
            }
        }
    }
}

pub fn read_message(reader: &mut impl BufRead, buffer: &mut Vec<u8>) -> io::Result<bool> {
    buffer.clear();
    loop {
        let chunk = reader.fill_buf()?;
        if chunk.is_empty() {
            return Ok(!buffer.is_empty());
        }
        let end = chunk.iter().position(|&byte| byte == b'\n');
        let count = end.map_or(chunk.len(), |end| end + 1);
        if buffer.len() + count > MAX_MESSAGE {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "IPC message is too large"));
        }
        buffer.extend_from_slice(&chunk[..count]);
        reader.consume(count);
        if end.is_some() {
            return Ok(true);
        }
    }
}

pub fn write_message(writer: &mut impl Write, message: &impl serde::Serialize) -> io::Result<()> {
    serde_json::to_writer(&mut *writer, message)?;
    writer.write_all(b"\n")?;
    writer.flush()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufReader, Cursor};

    #[test]
    fn stops_at_frame_boundary_and_bounds_unterminated_input() {
        let mut reader = BufReader::with_capacity(2, Cursor::new(b"{}\n[]\n"));
        let mut buffer = Vec::new();
        assert!(read_message(&mut reader, &mut buffer).unwrap());
        assert_eq!(buffer, b"{}\n");
        assert!(read_message(&mut reader, &mut buffer).unwrap());
        assert_eq!(buffer, b"[]\n");
        assert!(!read_message(&mut reader, &mut buffer).unwrap());
        let mut overlong = Cursor::new(vec![b' '; MAX_MESSAGE + 1]);
        assert_eq!(read_message(&mut overlong, &mut buffer).unwrap_err().kind(), io::ErrorKind::InvalidData);
        assert!(buffer.len() <= MAX_MESSAGE);
    }
}
