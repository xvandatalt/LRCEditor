use lofty::config::WriteOptions;
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::prelude::*;
use lofty::probe::Probe;
use lofty::tag::{ItemKey, Tag};
use serde::{Deserialize, Serialize};
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;

const ARTWORK_UNCHANGED: i32 = 0;
const ARTWORK_REPLACE: i32 = 1;
const ARTWORK_REMOVE: i32 = 2;

#[derive(Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TagReadPayload {
    pub title: String,
    pub album: String,
    pub artist: String,
    pub album_artist: String,
    pub composer: String,
    pub genre: String,
    pub lyricist: String,
    pub comment: String,
    pub track: String,
    pub disc: String,
    pub year: String,
    pub lyrics: String,
    pub has_artwork: bool,
    pub duration_ms: i64,
    pub format_name: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct ReadResponse {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    tags: Option<TagReadPayload>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TagPatchPayload {
    pub title: Option<String>,
    pub album: Option<String>,
    pub artist: Option<String>,
    pub album_artist: Option<String>,
    pub composer: Option<String>,
    pub genre: Option<String>,
    pub lyricist: Option<String>,
    pub comment: Option<String>,
    pub track: Option<String>,
    pub disc: Option<String>,
    pub year: Option<String>,
    pub lyrics: Option<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct WriteResponse {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

fn c_string_from_rust(s: String) -> *mut c_char {
    let sanitized = s.replace('\0', "");
    match CString::new(sanitized) {
        Ok(c) => c.into_raw(),
        Err(_) => CString::new("{\"ok\":false,\"error\":\"FFI string encoding failure\"}")
            .unwrap()
            .into_raw(),
    }
}

fn read_c_str(ptr: *const c_char) -> Result<String, String> {
    if ptr.is_null() {
        return Err("Null pointer passed to FFI".to_string());
    }
    let cstr = unsafe { CStr::from_ptr(ptr) };
    cstr.to_str()
        .map(|s| s.to_owned())
        .map_err(|e| format!("Invalid UTF-8 string: {e}"))
}

fn read_field(tag: &Tag, key: &ItemKey) -> String {
    tag.get_string(key).unwrap_or("").to_owned()
}

fn read_year(tag: &Tag) -> String {
    if let Some(d) = tag.get_string(&ItemKey::RecordingDate) {
        if !d.trim().is_empty() {
            return d.to_owned();
        }
    }
    if let Some(y) = tag.get_string(&ItemKey::Year) {
        if !y.trim().is_empty() {
            return y.to_owned();
        }
    }
    if let Some(y) = tag.year() {
        return y.to_string();
    }
    String::new()
}

fn read_lyrics(tag: &Tag) -> String {
    if let Some(l) = tag.get_string(&ItemKey::Lyrics) {
        return l.to_owned();
    }
    // Fallback for non-standard LYRICS / UNSYNCEDLYRICS custom keys
    for fallback_key in ["LYRICS", "UNSYNCEDLYRICS", "USLT"] {
        if let Some(l) = tag.get_string(&ItemKey::Unknown(fallback_key.to_string())) {
            if !l.is_empty() {
                return l.to_owned();
            }
        }
    }
    String::new()
}

fn apply_text_field(tag: &mut Tag, key: ItemKey, patch: &Option<String>) {
    if let Some(val) = patch {
        tag.remove_key(&key);
        let trimmed = val.trim();
        if !trimmed.is_empty() {
            tag.insert_text(key, trimmed.to_owned());
        }
    }
}

fn apply_multiline_field(tag: &mut Tag, key: ItemKey, patch: &Option<String>) {
    if let Some(val) = patch {
        tag.remove_key(&key);
        let trimmed = val.trim();
        if !trimmed.is_empty() {
            tag.insert_text(key, val.trim_end().to_owned());
        }
    }
}

fn apply_year_field(tag: &mut Tag, patch: &Option<String>) {
    if let Some(val) = patch {
        tag.remove_year();
        tag.remove_key(&ItemKey::Year);
        tag.remove_key(&ItemKey::RecordingDate);
        let trimmed = val.trim();
        if !trimmed.is_empty() {
            if let Ok(year_num) = trimmed.parse::<u32>() {
                tag.set_year(year_num);
            } else {
                tag.insert_text(ItemKey::RecordingDate, trimmed.to_owned());
            }
        }
    }
}

/// Ports Musicolet `Tag2Activity.A0`:
/// Always removes both synchronized (`SYLT`) and unsynchronized (`USLT`/`LYRICS`) lyrics
/// before writing the updated lyrics to `ItemKey::Lyrics`.
fn apply_lyrics_field(tag: &mut Tag, patch: &Option<String>) {
    if let Some(val) = patch {
        tag.remove_key(&ItemKey::Lyrics);
        for legacy in ["SYLT", "SYNCEDLYRICS", "UNSYNCEDLYRICS", "LYRICS", "USLT"] {
            tag.remove_key(&ItemKey::Unknown(legacy.to_string()));
        }
        let normalized = val.replace("\r\n", "\n").replace('\r', "\n");
        if !normalized.trim().is_empty() {
            tag.insert_text(ItemKey::Lyrics, normalized);
        }
    }
}

pub fn read_tags_from_path(path: &Path) -> Result<TagReadPayload, String> {
    let probe = Probe::open(path).map_err(|e| format!("Không thể mở tệp: {e}"))?;
    let probe = probe
        .guess_file_type()
        .map_err(|e| format!("Không nhận diện được định dạng âm thanh: {e}"))?;
    let tagged_file = probe
        .read()
        .map_err(|e| format!("Không thể đọc metadata tệp nhạc: {e}"))?;

    let duration_ms = tagged_file.properties().duration().as_millis() as i64;
    let format_name = format!("{:?}", tagged_file.file_type());

    let mut payload = TagReadPayload {
        duration_ms,
        format_name,
        ..Default::default()
    };

    if let Some(tag) = tagged_file
        .primary_tag()
        .or_else(|| tagged_file.first_tag())
    {
        payload.title = read_field(tag, &ItemKey::TrackTitle);
        payload.album = read_field(tag, &ItemKey::AlbumTitle);
        payload.artist = read_field(tag, &ItemKey::TrackArtist);
        payload.album_artist = read_field(tag, &ItemKey::AlbumArtist);
        payload.composer = read_field(tag, &ItemKey::Composer);
        payload.genre = read_field(tag, &ItemKey::Genre);
        payload.lyricist = read_field(tag, &ItemKey::Lyricist);
        payload.comment = read_field(tag, &ItemKey::Comment);
        payload.track = read_field(tag, &ItemKey::TrackNumber);
        payload.disc = read_field(tag, &ItemKey::DiscNumber);
        payload.year = read_year(tag);
        payload.lyrics = read_lyrics(tag);
        payload.has_artwork = !tag.pictures().is_empty();
    }

    Ok(payload)
}

pub fn read_artwork_from_path(path: &Path) -> Result<Option<Vec<u8>>, String> {
    let probe = Probe::open(path).map_err(|e| format!("Không thể mở tệp: {e}"))?;
    let probe = probe
        .guess_file_type()
        .map_err(|e| format!("Không nhận diện được định dạng âm thanh: {e}"))?;
    let tagged_file = probe
        .read()
        .map_err(|e| format!("Không thể đọc tệp nhạc: {e}"))?;

    let Some(tag) = tagged_file
        .primary_tag()
        .or_else(|| tagged_file.first_tag())
    else {
        return Ok(None);
    };

    let pictures = tag.pictures();
    if pictures.is_empty() {
        return Ok(None);
    }

    let chosen = pictures
        .iter()
        .find(|p| p.pic_type() == PictureType::CoverFront)
        .unwrap_or(&pictures[0]);

    Ok(Some(chosen.data().to_vec()))
}

pub fn write_tags_to_path(
    path: &Path,
    patch: &TagPatchPayload,
    artwork_bytes: Option<&[u8]>,
    artwork_action: i32,
) -> Result<(), String> {
    let probe = Probe::open(path).map_err(|e| format!("Không thể mở tệp: {e}"))?;
    let probe = probe
        .guess_file_type()
        .map_err(|e| format!("Không nhận diện được định dạng âm thanh: {e}"))?;
    let mut tagged_file = probe
        .read()
        .map_err(|e| format!("Không thể đọc tệp nhạc: {e}"))?;

    let tag_type = tagged_file.primary_tag_type();
    if tagged_file.primary_tag().is_none() && tagged_file.first_tag().is_none() {
        tagged_file.insert_tag(Tag::new(tag_type));
    }

    let tag = if tagged_file.primary_tag_mut().is_some() {
        tagged_file.primary_tag_mut().unwrap()
    } else {
        tagged_file
            .first_tag_mut()
            .ok_or_else(|| "Định dạng âm thanh này không hỗ trợ ghi tag".to_string())?
    };

    apply_text_field(tag, ItemKey::TrackTitle, &patch.title);
    apply_text_field(tag, ItemKey::AlbumTitle, &patch.album);
    apply_text_field(tag, ItemKey::TrackArtist, &patch.artist);
    apply_text_field(tag, ItemKey::AlbumArtist, &patch.album_artist);
    apply_text_field(tag, ItemKey::Composer, &patch.composer);
    apply_text_field(tag, ItemKey::Genre, &patch.genre);
    apply_text_field(tag, ItemKey::Lyricist, &patch.lyricist);
    apply_multiline_field(tag, ItemKey::Comment, &patch.comment);
    apply_text_field(tag, ItemKey::TrackNumber, &patch.track);
    apply_text_field(tag, ItemKey::DiscNumber, &patch.disc);
    apply_year_field(tag, &patch.year);
    apply_lyrics_field(tag, &patch.lyrics);

    match artwork_action {
        ARTWORK_UNCHANGED => {}
        ARTWORK_REMOVE => {
            while !tag.pictures().is_empty() {
                tag.remove_picture(0);
            }
        }
        ARTWORK_REPLACE => {
            let bytes = artwork_bytes
                .filter(|b| !b.is_empty())
                .ok_or_else(|| "Thiếu dữ liệu ảnh bìa để ghi".to_string())?;
            while !tag.pictures().is_empty() {
                tag.remove_picture(0);
            }
            let mime = detect_mime_type(bytes);
            let pic = Picture::new_unchecked(
                PictureType::CoverFront,
                Some(mime),
                None,
                bytes.to_vec(),
            );
            tag.push_picture(pic);
        }
        other => {
            return Err(format!("Mã thao tác ảnh bìa không hợp lệ: {other}"));
        }
    }

    tag.save_to_path(path, WriteOptions::default())
        .map_err(|e| format!("Ghi tag thất bại: {e}"))?;

    Ok(())
}

fn detect_mime_type(bytes: &[u8]) -> MimeType {
    if bytes.starts_with(&[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
        MimeType::Png
    } else if bytes.starts_with(b"GIF8") {
        MimeType::Gif
    } else if bytes.starts_with(b"BM") {
        MimeType::Bmp
    } else {
        MimeType::Jpeg
    }
}

#[no_mangle]
pub extern "C" fn tag_engine_read_json(path: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<TagReadPayload, String> {
        let path_str = read_c_str(path)?;
        read_tags_from_path(Path::new(&path_str))
    }));

    let resp = match result {
        Ok(Ok(tags)) => ReadResponse {
            ok: true,
            tags: Some(tags),
            error: None,
        },
        Ok(Err(err)) => ReadResponse {
            ok: false,
            tags: None,
            error: Some(err),
        },
        Err(_) => ReadResponse {
            ok: false,
            tags: None,
            error: Some("Internal panic in tag_engine_read_json".to_string()),
        },
    };

    let json = serde_json::to_string(&resp)
        .unwrap_or_else(|_| "{\"ok\":false,\"error\":\"JSON serialization failed\"}".to_string());
    c_string_from_rust(json)
}

#[no_mangle]
pub extern "C" fn tag_engine_read_artwork(path: *const c_char, out_len: *mut usize) -> *mut u8 {
    if !out_len.is_null() {
        unsafe { *out_len = 0 };
    }

    let result = catch_unwind(AssertUnwindSafe(|| -> Result<Option<Vec<u8>>, String> {
        let path_str = read_c_str(path)?;
        read_artwork_from_path(Path::new(&path_str))
    }));

    match result {
        Ok(Ok(Some(data))) if !data.is_empty() => {
            let mut boxed = data.into_boxed_slice();
            let len = boxed.len();
            let ptr = boxed.as_mut_ptr();
            std::mem::forget(boxed);
            if !out_len.is_null() {
                unsafe { *out_len = len };
            }
            ptr
        }
        _ => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn tag_engine_write_json(
    path: *const c_char,
    patch_json: *const c_char,
    artwork_bytes: *const u8,
    artwork_len: usize,
    artwork_action: i32,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let path_str = read_c_str(path)?;
        let patch_str = read_c_str(patch_json)?;
        let patch: TagPatchPayload = serde_json::from_str(&patch_str)
            .map_err(|e| format!("JSON patch không hợp lệ: {e}"))?;

        let art_slice = if !artwork_bytes.is_null() && artwork_len > 0 {
            Some(unsafe { std::slice::from_raw_parts(artwork_bytes, artwork_len) })
        } else {
            None
        };

        write_tags_to_path(Path::new(&path_str), &patch, art_slice, artwork_action)
    }));

    let resp = match result {
        Ok(Ok(())) => WriteResponse {
            ok: true,
            error: None,
        },
        Ok(Err(err)) => WriteResponse {
            ok: false,
            error: Some(err),
        },
        Err(_) => WriteResponse {
            ok: false,
            error: Some("Internal panic in tag_engine_write_json".to_string()),
        },
    };

    let json = serde_json::to_string(&resp)
        .unwrap_or_else(|_| "{\"ok\":false,\"error\":\"JSON serialization failed\"}".to_string());
    c_string_from_rust(json)
}

#[no_mangle]
pub extern "C" fn tag_engine_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[no_mangle]
pub extern "C" fn tag_engine_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() && len > 0 {
        unsafe {
            let slice = std::slice::from_raw_parts_mut(ptr, len);
            let _ = Box::from_raw(slice as *mut [u8]);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TEST_COUNTER: AtomicU64 = AtomicU64::new(0);

    /// Creates a minimal valid MPEG-1 Layer III (128kbps, 44.1kHz, stereo) file in temp dir.
    fn create_temp_mp3() -> PathBuf {
        let id = TEST_COUNTER.fetch_add(1, Ordering::SeqCst);
        let path = std::env::temp_dir().join(format!(
            "tag_engine_test_{}_{}.mp3",
            std::process::id(),
            id
        ));

        // MPEG1 Layer 3, 128 kbps, 44100 Hz, no padding -> 417 bytes per frame
        let mut frame = vec![0u8; 417];
        frame[0] = 0xFF;
        frame[1] = 0xFB;
        frame[2] = 0x90;
        frame[3] = 0x00;

        let mut audio = Vec::with_capacity(417 * 6);
        for _ in 0..6 {
            audio.extend_from_slice(&frame);
        }
        fs::write(&path, &audio).expect("write temp mp3");
        path
    }

    #[test]
    fn roundtrip_metadata_lyrics_and_artwork_on_mp3() {
        let path = create_temp_mp3();

        // 1. Initially empty tags
        let initial = read_tags_from_path(&path).expect("read initial mp3");
        assert!(initial.title.is_empty());
        assert!(!initial.has_artwork);

        // 2. Write all 12 fields + embedded LRC + JPEG artwork bytes
        let fake_jpeg: Vec<u8> = vec![0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0xFF, 0xD9];
        let lrc_lyrics = "[00:01.25]Dòng lời thứ nhất\n[00:04.50]Dòng lời thứ hai";
        let patch = TagPatchPayload {
            title: Some("Bài hát thử nghiệm".to_string()),
            album: Some("Album Việt Nam".to_string()),
            artist: Some("Nghệ sĩ A".to_string()),
            album_artist: Some("Various Artists".to_string()),
            composer: Some("Nhạc sĩ B".to_string()),
            genre: Some("Pop".to_string()),
            lyricist: Some("Tác giả lời C".to_string()),
            comment: Some("Dòng ghi chú 1\nDòng ghi chú 2".to_string()),
            track: Some("3".to_string()),
            disc: Some("1".to_string()),
            year: Some("2026".to_string()),
            lyrics: Some(lrc_lyrics.to_string()),
        };

        write_tags_to_path(&path, &patch, Some(&fake_jpeg), ARTWORK_REPLACE)
            .expect("write tags");

        let read_back = read_tags_from_path(&path).expect("read back");
        assert_eq!(read_back.title, "Bài hát thử nghiệm");
        assert_eq!(read_back.album, "Album Việt Nam");
        assert_eq!(read_back.artist, "Nghệ sĩ A");
        assert_eq!(read_back.album_artist, "Various Artists");
        assert_eq!(read_back.composer, "Nhạc sĩ B");
        assert_eq!(read_back.genre, "Pop");
        assert_eq!(read_back.lyricist, "Tác giả lời C");
        assert_eq!(read_back.comment, "Dòng ghi chú 1\nDòng ghi chú 2");
        assert_eq!(read_back.track, "3");
        assert_eq!(read_back.disc, "1");
        assert_eq!(read_back.year, "2026");
        assert_eq!(read_back.lyrics, lrc_lyrics);
        assert!(read_back.has_artwork);

        let art = read_artwork_from_path(&path)
            .expect("read artwork")
            .expect("artwork present");
        assert_eq!(art, fake_jpeg);

        // 3. Partial patch (batch-style: None preserves existing, Some("") deletes)
        let partial = TagPatchPayload {
            album: Some("Album Mới".to_string()),
            comment: Some("".to_string()),
            ..Default::default()
        };
        write_tags_to_path(&path, &partial, None, ARTWORK_REMOVE).expect("partial update");

        let after_partial = read_tags_from_path(&path).expect("read after partial");
        assert_eq!(after_partial.title, "Bài hát thử nghiệm"); // preserved
        assert_eq!(after_partial.album, "Album Mới"); // updated
        assert!(after_partial.comment.is_empty()); // deleted
        assert_eq!(after_partial.lyrics, lrc_lyrics); // preserved
        assert!(!after_partial.has_artwork); // artwork removed
        assert!(read_artwork_from_path(&path).unwrap().is_none());

        let _ = fs::remove_file(&path);
    }

    #[test]
    fn ffi_json_roundtrip_and_memory_cleanup() {
        let path = create_temp_mp3();
        let c_path = CString::new(path.to_str().unwrap()).unwrap();
        let patch_json = CString::new(
            r#"{"title":"FFI Song","artist":"FFI Artist","lyrics":"[00:10.00]Hello FFI"}"#,
        )
        .unwrap();

        let write_ptr = tag_engine_write_json(
            c_path.as_ptr(),
            patch_json.as_ptr(),
            std::ptr::null(),
            0,
            ARTWORK_UNCHANGED,
        );
        let write_str = unsafe { CStr::from_ptr(write_ptr) }.to_str().unwrap().to_owned();
        tag_engine_free_string(write_ptr);
        assert!(write_str.contains("\"ok\":true"), "unexpected: {write_str}");

        let read_ptr = tag_engine_read_json(c_path.as_ptr());
        let read_str = unsafe { CStr::from_ptr(read_ptr) }.to_str().unwrap().to_owned();
        tag_engine_free_string(read_ptr);
        assert!(read_str.contains("FFI Song"));
        assert!(read_str.contains("[00:10.00]Hello FFI"));

        let _ = fs::remove_file(&path);
    }
}
