use crate::animation::{State, ROWS};
use crate::protocol::AssetSource;
use base64::{engine::general_purpose::STANDARD, Engine};
use image::{AnimationDecoder, ImageDecoder, ImageFormat, RgbaImage};
use serde::{de::{self, MapAccess, SeqAccess, Visitor}, Deserialize, Deserializer};
use serde_json::Value;
use std::{collections::BTreeMap, error::Error, fs::File, io::{Cursor, Read}, path::Path};

const MIB: usize = 1024 * 1024;
const MAX_FILE: usize = 15 * MIB;
const MAX_ASSET: usize = 2 * MIB;
const MAX_PIXELS: u64 = 16 * 1024 * 1024;
type Result<T, E = Box<dyn Error>> = std::result::Result<T, E>;

pub struct Frame { pub bgra: Vec<u8> }
struct Animation { frames: Vec<Frame>, still: Frame, durations: Vec<u32> }
pub struct Asset {
    pub width: u32,
    pub height: u32,
    pub codex: bool,
    animations: BTreeMap<String, Animation>,
}

impl Asset {
    pub fn load(root: &Path, source: &AssetSource) -> Result<Self> {
        let path = match source {
            AssetSource::Builtin => {
                let original = root.join("mochi").join("pet.json");
                if original.exists() { original } else { root.join("mochi.ternpet") }
            }
            AssetSource::Library { key } => {
                validate_id(key)?;
                let folder = root.join("pets");
                if folder.canonicalize()? != root.canonicalize()?.join("pets") {
                    return Err("Pet library must be inside the application data directory".into());
                }
                folder.join(format!("{key}.ternpet"))
            }
            AssetSource::Codex { directory } => directory.join("pet.json"),
        };
        Self::load_path(&path)
    }

    pub fn load_path(path: &Path) -> Result<Self> {
        let raw = read_bounded(path, MAX_FILE)?;
        let value = strict_json(&raw)?;
        if path.file_name().and_then(|s| s.to_str()) == Some("pet.json") {
            Self::from_manifest(path, &value)
        } else { Self::from_pack(&value, raw.len()) }
    }

    fn animation(&self, state: State) -> &Animation {
        let key = if self.codex { state.codex_key() } else {
            match state {
                State::Running | State::RunningLeft | State::RunningRight => "working",
                State::Waving => "greeting", State::Jumping => "happy",
                State::Failed => "sad", State::Review | State::Waiting => "thinking",
                _ => state.key(),
            }
        };
        self.animations.get(key).unwrap_or_else(|| &self.animations["idle"])
    }

    pub fn frame(&self, state: State, index: usize) -> &Frame {
        let animation = self.animation(state);
        if self.codex && state == State::Sleeping { return &animation.still; }
        &animation.frames[index % animation.frames.len()]
    }

    pub fn still(&self, state: State) -> &Frame { &self.animation(state).still }

    pub fn durations(&self, state: State) -> &[u32] {
        if self.codex && state == State::Sleeping { return &[1000]; }
        &self.animation(state).durations
    }

    fn from_manifest(path: &Path, value: &Value) -> Result<Self> {
        let object = as_object(value)?;
        fields(object, &["id", "displayName", "description", "spritesheetPath"], &["spriteVersionNumber"])?;
        validate_id(text(object, "id", 64)?)?;
        text(object, "displayName", 80)?;
        text(object, "description", 280)?;
        let version = match object.get("spriteVersionNumber") {
            None => 1, Some(v) => v.as_u64().filter(|v| *v == 1 || *v == 2).ok_or("Unsupported spriteVersionNumber")?,
        };
        let sheet = object["spritesheetPath"].as_str().ok_or("Invalid spritesheetPath")?;
        if !matches!(sheet, "spritesheet.png" | "spritesheet.webp") { return Err("Spritesheet must be a sibling PNG or WebP".into()); }
        let raw = read_bounded(&path.with_file_name(sheet), MAX_FILE)?;
        let format = if sheet.ends_with(".png") { ImageFormat::Png } else { ImageFormat::WebP };
        let expected = (1536, if version == 2 { 2288 } else { 1872 });
        let atlas = decode_static(&raw, format, expected, true)?;
        let mut animations = BTreeMap::new();
        for row in 0..(expected.1 / 208) as usize {
            let used = if row < ROWS.len() { ROWS[row].1.len() } else { 8 };
            let mut frames = Vec::with_capacity(used);
            for col in 0..8 {
                let cell = image::imageops::crop_imm(&atlas, col * 192, row as u32 * 208, 192, 208).to_image();
                if col < used as u32 || (version == 2 && row == 0 && col == 6) {
                    visible(&cell)?;
                    if (col as usize) < used { frames.push(cell); }
                } else if cell.as_raw().iter().any(|&b| b != 0) { return Err("Unused atlas cells must be transparent black".into()); }
            }
            if row < ROWS.len() {
                let still = convert(&frames[0]);
                animations.insert(ROWS[row].0.to_owned(), Animation { frames: frames.iter().map(convert).collect(), still, durations: ROWS[row].1.to_vec() });
            }
        }
        Ok(Self { width: 192, height: 208, codex: true, animations })
    }

    fn from_pack(value: &Value, bytes: usize) -> Result<Self> {
        let object = as_object(value)?;
        let version = object.get("schema_version").and_then(Value::as_u64).ok_or("Invalid schema version")?;
        if version != 1 && version != 2 { return Err("Unsupported pack schema".into()); }
        let codex = version == 2;
        fields(object, &["schema_version", "id", "name", "author", "style", "images"], if codex { &["description"] } else { &[] })?;
        if bytes > if codex { MAX_FILE } else { 8 * MIB } { return Err("Pack exceeds transport limit".into()); }
        validate_id(text(object, "id", 64)?)?;
        text(object, "name", 80)?;
        text(object, "author", 80)?; text(object, "style", 80)?;
        if codex { text(object, "description", 280)?; }
        let images = as_object(&object["images"])?;
        let legacy = ["idle", "working", "happy", "sad", "sleeping", "greeting", "thinking", "excited"];
        if !images.contains_key("idle") || images.keys().any(|key| if codex { !ROWS.iter().any(|r| r.0 == key) } else { !legacy.contains(&key.as_str()) }) || (codex && images.len() != 9) {
            return Err("Pack has unsupported or missing animation states".into());
        }
        let mut decoded = Vec::new();
        let mut budget = 0u64;
        let mut width = 0; let mut height = 0;
        for (state, entry) in images {
            let entry = as_object(entry)?;
            fields(entry, &["still"], &["motion"])?;
            let raw = embedded(&entry["still"])?;
            let still = decode_static(&raw, ImageFormat::Png, if codex { (192, 208) } else { (1024, 1024) }, codex)?;
            charge(&mut budget, still.width(), still.height())?;
            if codex { visible(&still)?; }
            let (frames, durations) = if let Some(encoded) = entry.get("motion") {
                let raw = embedded(encoded)?;
                let expected = if codex { Some(ROWS.iter().find(|r| r.0 == state).unwrap().1) } else { None };
                decode_motion(&raw, expected, &mut budget)?
            } else {
                if codex { return Err("Codex rows require motion".into()); }
                (vec![still.clone()], vec![1000])
            };
            if codex && frames[0] != still { return Err("Still does not match first animation frame".into()); }
            width = width.max(still.width()); height = height.max(still.height());
            for frame in &frames { width = width.max(frame.width()); height = height.max(frame.height()); }
            decoded.push((state.clone(), still, frames, durations));
        }
        // Legacy packs may use different canvases. Pad once at load time, never
        // resize or allocate while a frame is being displayed.
        let count: usize = decoded.iter().map(|(_, _, f, _)| f.len() + 1).sum();
        if u64::from(width) * u64::from(height) * count as u64 > MAX_PIXELS { return Err("Padded pack exceeds decoded pixel budget".into()); }
        let mut animations = BTreeMap::new();
        for (state, still, frames, durations) in decoded {
            animations.insert(state, Animation { still: padded(still, width, height), frames: frames.into_iter().map(|f| padded(f, width, height)).collect(), durations });
        }
        Ok(Self { width, height, codex, animations })
    }
}

fn limits(width: u32, height: u32) -> image::Limits {
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(width); limits.max_image_height = Some(height);
    limits.max_alloc = Some(64 * 1024 * 1024);
    limits
}

fn decode_static(raw: &[u8], format: ImageFormat, size: (u32, u32), exact: bool) -> Result<RgbaImage> {
    if format == ImageFormat::Png {
        if !raw.starts_with(b"\x89PNG\r\n\x1a\n") { return Err("Still is not PNG".into()); }
        let mut p = 8;
        while p + 12 <= raw.len() {
            let len = u32::from_be_bytes(raw[p..p+4].try_into()?) as usize;
            let end = p.checked_add(len).and_then(|v| v.checked_add(12)).ok_or("Invalid PNG chunk")?;
            if end > raw.len() { return Err("Truncated PNG".into()); }
            if &raw[p+4..p+8] == b"acTL" { return Err("Animated PNG is not a still".into()); }
            p = end;
        }
    } else if chunks(raw)?.iter().any(|(tag, _)| *tag == b"ANIM" || *tag == b"ANMF") { return Err("Atlas must not be animated".into()); }
    let mut reader = image::ImageReader::with_format(Cursor::new(raw), format);
    reader.limits(limits(size.0, size.1));
    let decoder = reader.into_decoder()?;
    let dimensions = decoder.dimensions();
    if dimensions.0 == 0 || dimensions.1 == 0 || dimensions.0 > size.0 || dimensions.1 > size.1 || (exact && dimensions != size) { return Err("Invalid image dimensions".into()); }
    if exact && !decoder.color_type().has_alpha() { return Err("Codex images require alpha".into()); }
    Ok(image::DynamicImage::from_decoder(decoder)?.into_rgba8())
}

fn decode_motion(raw: &[u8], expected: Option<&[u32]>, budget: &mut u64) -> Result<(Vec<RgbaImage>, Vec<u32>)> {
    let frames = if let Some(durations) = expected {
        validate_webp(raw, durations)?;
        let mut decoder = image::codecs::webp::WebPDecoder::new(Cursor::new(raw))?;
        decoder.set_limits(limits(192, 208))?;
        decoder.into_frames()
    } else {
        if !raw.starts_with(b"GIF87a") && !raw.starts_with(b"GIF89a") { return Err("Legacy motion must be GIF".into()); }
        let mut decoder = image::codecs::gif::GifDecoder::new(Cursor::new(raw))?;
        decoder.set_limits(limits(1024, 1024))?;
        decoder.into_frames()
    };
    let mut output = Vec::new(); let mut durations = Vec::new();
    for (index, frame) in frames.enumerate() {
        if index >= expected.map_or(64, <[u32]>::len) { return Err("Too many animation frames".into()); }
        let frame = frame?;
        let (num, den) = frame.delay().numer_denom_ms();
        let duration = num / den.max(1);
        let rgba = frame.into_buffer();
        charge(budget, rgba.width(), rgba.height())?;
        if let Some(timings) = expected {
            if rgba.dimensions() != (192, 208) || duration != timings[index] { return Err("Incorrect Codex geometry or timing".into()); }
            visible(&rgba)?;
            durations.push(timings[index]);
        } else { durations.push(duration.clamp(20, 10000)); }
        output.push(rgba);
    }
    if output.is_empty() || expected.is_some_and(|d| d.len() != output.len()) { return Err("Incorrect animation frame count".into()); }
    Ok((output, durations))
}

fn chunks(raw: &[u8]) -> Result<Vec<(&[u8], &[u8])>> {
    if raw.len() < 12 || &raw[..4] != b"RIFF" || &raw[8..12] != b"WEBP" || u32::from_le_bytes(raw[4..8].try_into()?) as usize != raw.len() - 8 { return Err("Invalid WebP container".into()); }
    subchunks(raw, 12)
}
fn subchunks(raw: &[u8], mut p: usize) -> Result<Vec<(&[u8], &[u8])>> {
    let mut result = Vec::new();
    while p < raw.len() {
        if p + 8 > raw.len() { return Err("Truncated WebP chunk".into()); }
        let len = u32::from_le_bytes(raw[p+4..p+8].try_into()?) as usize;
        let end = p.checked_add(8).and_then(|v| v.checked_add(len)).ok_or("Invalid WebP chunk")?;
        let next = end.checked_add(len & 1).ok_or("Invalid WebP padding")?;
        if next > raw.len() { return Err("Truncated WebP payload".into()); }
        result.push((&raw[p..p+4], &raw[p+8..end])); p = next;
    }
    Ok(result)
}
fn u24(data: &[u8]) -> u32 { u32::from(data[0]) | u32::from(data[1]) << 8 | u32::from(data[2]) << 16 }
fn validate_webp(raw: &[u8], timings: &[u32]) -> Result<()> {
    let mut header = false; let mut animation = false; let mut count = 0;
    for (kind, data) in chunks(raw)? {
        match kind {
            b"VP8X" => {
                if header || data.len() != 10 || data[0] & 2 == 0 || (u24(&data[4..7])+1, u24(&data[7..10])+1) != (192, 208) { return Err("Invalid animated WebP canvas".into()); }
                header = true;
            }
            b"ANIM" => {
                if !header || animation || data != [0; 6] { return Err("Invalid WebP loop or background".into()); }
                animation = true;
            }
            b"ANMF" => {
                if !animation || count >= timings.len() || data.len() < 16 { return Err("Invalid WebP frame count".into()); }
                let (w, h) = (u24(&data[6..9])+1, u24(&data[9..12])+1);
                if u24(&data[..3])*2+w > 192 || u24(&data[3..6])*2+h > 208 || u24(&data[12..15]) != timings[count] || data[15] & !3 != 0 { return Err("Invalid WebP frame bounds or timing".into()); }
                let nested = subchunks(data, 16)?;
                if nested.len() != 1 || nested[0].0 != b"VP8L" { return Err("Codex row motion must be lossless WebP".into()); }
                let encoded = nested[0].1;
                if encoded.len() < 5 || encoded[0] != 0x2f { return Err("Invalid lossless WebP header".into()); }
                let bits = u32::from_le_bytes(encoded[1..5].try_into()?);
                if ((bits & 0x3fff)+1, ((bits >> 14) & 0x3fff)+1) != (w, h) { return Err("Inconsistent WebP frame dimensions".into()); }
                count += 1;
            }
            b"ICCP" | b"EXIF" | b"XMP " => {},
            _ => return Err("Unsupported WebP animation chunk".into()),
        }
    }
    if count != timings.len() { return Err("Incorrect WebP frame count".into()); }
    Ok(())
}

fn visible(image: &RgbaImage) -> Result<()> {
    let mut occupied = 0;
    for pixel in image.pixels() {
        if pixel[3] != 0 { occupied += 1; }
        else if pixel.0[..3] != [0, 0, 0] { return Err("Transparent Codex pixels must have zero RGB".into()); }
    }
    if occupied < 50 || occupied * 100 > image.width() * image.height() * 95 { return Err("Codex cells require a visible pet and transparent background".into()); }
    Ok(())
}
fn convert(image: &RgbaImage) -> Frame {
    let mut bgra = Vec::with_capacity(image.as_raw().len());
    for p in image.pixels() {
        let a = u16::from(p[3]);
        bgra.extend_from_slice(&[((u16::from(p[2])*a+127)/255) as u8, ((u16::from(p[1])*a+127)/255) as u8, ((u16::from(p[0])*a+127)/255) as u8, p[3]]);
    }
    Frame { bgra }
}
fn padded(image: RgbaImage, width: u32, height: u32) -> Frame {
    if image.dimensions() == (width, height) { return convert(&image); }
    let mut canvas = RgbaImage::new(width, height);
    image::imageops::replace(&mut canvas, &image, i64::from((width-image.width())/2), i64::from(height-image.height()));
    convert(&canvas)
}
fn charge(budget: &mut u64, width: u32, height: u32) -> Result<()> {
    if width == 0 || height == 0 || width > 1024 || height > 1024 { return Err("Image exceeds dimensions limit".into()); }
    *budget += u64::from(width)*u64::from(height);
    if *budget > MAX_PIXELS { return Err("Pack exceeds decoded pixel budget".into()); }
    Ok(())
}
fn read_bounded(path: &Path, limit: usize) -> Result<Vec<u8>> {
    let metadata = path.symlink_metadata()?;
    if !metadata.is_file() || metadata.file_type().is_symlink() {
        return Err("Asset must be a regular file, not a link".into());
    }
    let file = File::open(path)?;
    if !file.metadata()?.is_file() || file.metadata()?.len() > limit as u64 { return Err("Asset is not a bounded regular file".into()); }
    let mut data = Vec::new(); file.take(limit as u64 + 1).read_to_end(&mut data)?;
    if data.len() > limit { return Err("Asset exceeds file limit".into()); }
    Ok(data)
}
fn embedded(value: &Value) -> Result<Vec<u8>> {
    let text = value.as_str().ok_or("Image must be base64 text")?;
    if text.len() > 4 * ((MAX_ASSET + 2) / 3) { return Err("Embedded image exceeds size limit".into()); }
    let raw = STANDARD.decode(text)?;
    if raw.is_empty() || raw.len() > MAX_ASSET { return Err("Embedded image exceeds size limit".into()); }
    Ok(raw)
}
fn as_object(value: &Value) -> Result<&serde_json::Map<String, Value>> { value.as_object().ok_or_else(|| "Expected JSON object".into()) }
fn fields(object: &serde_json::Map<String, Value>, required: &[&str], optional: &[&str]) -> Result<()> {
    if required.iter().any(|key| !object.contains_key(*key)) || object.keys().any(|key| !required.contains(&key.as_str()) && !optional.contains(&key.as_str())) { return Err("Unexpected or missing manifest fields".into()); }
    Ok(())
}
fn text<'a>(object: &'a serde_json::Map<String, Value>, key: &str, max: usize) -> Result<&'a str> {
    let value = object.get(key).and_then(Value::as_str).ok_or("Missing text field")?;
    if value.is_empty() || value.chars().count() > max || value.trim() != value || value.chars().any(|c| c.is_control() || ('\u{202a}'..='\u{202e}').contains(&c) || ('\u{2066}'..='\u{2069}').contains(&c)) { return Err("Invalid manifest text".into()); }
    Ok(value)
}
fn validate_id(id: &str) -> Result<()> {
    if id.is_empty() || id.len() > 64 || !id.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-') || !id.as_bytes()[0].is_ascii_alphanumeric() { return Err("Invalid pet identifier".into()); }
    Ok(())
}

// Deserialize recursively so duplicate fields are rejected, including nested
// image entries, instead of silently letting a later value replace an earlier one.
struct Strict(Value);
impl<'de> Deserialize<'de> for Strict {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> std::result::Result<Self, D::Error> {
        struct StrictVisitor;
        impl<'de> Visitor<'de> for StrictVisitor {
            type Value = Strict;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result { f.write_str("strict JSON") }
            fn visit_map<M: MapAccess<'de>>(self, mut map: M) -> std::result::Result<Strict, M::Error> {
                let mut output = serde_json::Map::new();
                while let Some((key, Strict(value))) = map.next_entry::<String, Strict>()? {
                    if output.insert(key, value).is_some() { return Err(de::Error::custom("Duplicate JSON field")); }
                }
                Ok(Strict(Value::Object(output)))
            }
            fn visit_seq<S: SeqAccess<'de>>(self, mut seq: S) -> std::result::Result<Strict, S::Error> {
                let mut values = Vec::new(); while let Some(Strict(v)) = seq.next_element()? { values.push(v); }
                Ok(Strict(Value::Array(values)))
            }
            fn visit_str<E: de::Error>(self, v: &str) -> std::result::Result<Strict, E> { Ok(Strict(Value::String(v.to_owned()))) }
            fn visit_string<E: de::Error>(self, v: String) -> std::result::Result<Strict, E> { Ok(Strict(Value::String(v))) }
            fn visit_bool<E: de::Error>(self, v: bool) -> std::result::Result<Strict, E> { Ok(Strict(Value::Bool(v))) }
            fn visit_u64<E: de::Error>(self, v: u64) -> std::result::Result<Strict, E> { Ok(Strict(Value::Number(v.into()))) }
            fn visit_i64<E: de::Error>(self, v: i64) -> std::result::Result<Strict, E> { Ok(Strict(Value::Number(v.into()))) }
            fn visit_f64<E: de::Error>(self, v: f64) -> std::result::Result<Strict, E> { serde_json::Number::from_f64(v).map(|n| Strict(Value::Number(n))).ok_or_else(|| E::custom("Nonfinite number")) }
            fn visit_unit<E: de::Error>(self) -> std::result::Result<Strict, E> { Ok(Strict(Value::Null)) }
        }
        deserializer.deserialize_any(StrictVisitor)
    }
}
fn strict_json(raw: &[u8]) -> Result<Value> { Ok(serde_json::from_slice::<Strict>(raw)?.0) }

#[cfg(test)]
mod tests {
    #[test]
    fn decodes_legacy_png_and_gif_and_preserves_delays() {
        let first = image::RgbaImage::from_pixel(2, 2, image::Rgba([255, 0, 0, 255]));
        let second = image::RgbaImage::from_pixel(2, 2, image::Rgba([0, 255, 0, 255]));
        let mut png = Cursor::new(Vec::new());
        image::DynamicImage::ImageRgba8(first.clone()).write_to(&mut png, ImageFormat::Png).unwrap();
        let mut gif = Vec::new();
        {
            let mut encoder = image::codecs::gif::GifEncoder::new(&mut gif);
            for (rgba, delay) in [(first, 120), (second, 220)] {
                encoder.encode_frame(image::Frame::from_parts(rgba, 0, 0, image::Delay::from_numer_denom_ms(delay, 1))).unwrap();
            }
        }
        let value = serde_json::json!({
            "schema_version": 1, "id": "legacy", "name": "Legacy",
            "author": "Test", "style": "Pixel",
            "images": {"idle": {"still": STANDARD.encode(png.into_inner()), "motion": STANDARD.encode(gif)}}
        });
        let asset = Asset::from_pack(&value, 1000).unwrap();
        assert_eq!((asset.width, asset.height), (2, 2));
        assert!(!asset.codex);
        assert_eq!(asset.durations(State::Idle), &[120, 220]);
        assert_eq!(asset.frame(State::Idle, 1).bgra[..4], [0, 255, 0, 255]);
        assert_eq!(asset.frame(State::Working, 0).bgra[..4], [0, 0, 255, 255]);
    }

    #[test]
    fn rejects_png_bombs_and_animated_stills_before_decode() {
        let mut raw = b"\x89PNG\r\n\x1a\n".to_vec();
        raw.extend_from_slice(&0u32.to_be_bytes());
        raw.extend_from_slice(b"acTL");
        raw.extend_from_slice(&[0; 4]);
        assert!(decode_static(&raw, ImageFormat::Png, (1024, 1024), false).is_err());
        let mut budget = MAX_PIXELS;
        assert!(charge(&mut budget, 1, 1).is_err());
        assert!(charge(&mut 0, 65535, 65535).is_err());
    }
    use super::*;
    #[test]
    fn premultiplies_bgra_exactly_once() {
        let image = RgbaImage::from_raw(2, 1, vec![255, 100, 50, 128, 250, 200, 100, 0]).unwrap();
        assert_eq!(convert(&image).bgra, [25, 50, 128, 128, 0, 0, 0, 0]);
    }
    #[test]
    fn rejects_duplicate_fields_and_path_traversal() {
        assert!(strict_json(br#"{"images":{"idle":1,"idle":2}}"#).is_err());
        for id in ["../mochi", "Mochi", "-mochi", "a/b", ""] { assert!(validate_id(id).is_err()); }
    }
    #[test]
    fn rejects_malformed_webp_before_decode() {
        assert!(validate_webp(b"RIFF\x04\0\0\0WEBP", ROWS[0].1).is_err());
        assert!(validate_webp(b"RIFF\xff\xff\xff\xffWEBP", ROWS[0].1).is_err());
    }
    #[test]
    fn loads_bundled_v2_without_python() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../plugin/assets/mochi.ternpet");
        let asset = Asset::load_path(&path).unwrap();
        assert_eq!((asset.width, asset.height), (192, 208));
        assert_eq!(asset.durations(State::Working), ROWS[7].1);
        assert_eq!(asset.frame(State::Idle, 0).bgra.len(), 192 * 208 * 4);
    }
    #[test]
    fn loads_original_atlas_with_exact_row_timings() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../assets/mochi/pet.json");
        let asset = Asset::load_path(&path).unwrap();
        assert!(asset.codex);
        assert_eq!(asset.durations(State::Idle), ROWS[0].1);
        assert_eq!(asset.durations(State::RunningLeft), ROWS[2].1);
        assert_eq!(asset.frame(State::Sleeping, 3).bgra, asset.still(State::Idle).bgra);
    }
}
