//! Qianchen Desk: a small JPEG of the primary screen for the device list's thumbnail view.
//! Taken only when the server asks (someone is looking at the thumbnails) and nobody is
//! connected, so it never competes with a remote session for the capturer.
//! DXGI (Windows) and CGDisplayStream (macOS) only hand out a frame when the screen changes,
//! so an idle PC never gave one: Windows uses GDI (a plain copy of the current screen),
//! macOS the system `screencapture` tool.
use hbb_common::{bail, ResultType};
#[cfg(not(target_os = "macos"))]
use scrap::{Display, Frame, TraitCapturer, TraitPixelBuffer};
#[cfg(not(target_os = "macos"))]
use std::{io::ErrorKind, time::Duration};

const THUMB_WIDTH: usize = 480;
/// For the device someone has open in the panel: 1080p screens stay unscaled, so text is sharp.
const SCREEN_WIDTH: usize = 1920;
const SCREEN_MAX_BYTES: usize = 600_000;

/// The thumbnail and, when asked for, the large picture of the same moment.
pub type Shots = (Vec<u8>, Option<Vec<u8>>);

#[cfg(target_os = "macos")]
pub fn capture_jpeg(large: bool) -> ResultType<Shots> {
    let path = std::env::temp_dir().join(format!("qc-thumb-{}.png", std::process::id()));
    let ok = std::process::Command::new("/usr/sbin/screencapture")
        .args(["-x", "-m", "-t", "png"])
        .arg(&path)
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    let img = if ok { image::open(&path).ok() } else { None };
    let _ = std::fs::remove_file(&path);
    let Some(img) = img else { bail!("screencapture failed") };
    let rgba = img.to_rgba8();
    let (w, h) = (rgba.width() as usize, rgba.height() as usize);
    shots(rgba.as_raw(), w, h, w * 4, false, large)
}

#[cfg(not(target_os = "macos"))]
pub fn capture_jpeg(large: bool) -> ResultType<Shots> {
    #[cfg(windows)]
    crate::platform::windows::try_change_desktop();
    // Our own window (the 千尘desk main window) would cover what the PC is really showing.
    #[cfg(windows)]
    let _hidden = own_windows::hide();
    // Display::primary() is not implemented on Windows (always NotFound): pick it from the list.
    let display = Display::all()?
        .into_iter()
        .reduce(|a, b| if !a.is_primary() && b.is_primary() { b } else { a })
        .ok_or_else(|| hbb_common::anyhow::anyhow!("no display"))?;
    let mut capturer = scrap::Capturer::new(display)?;
    #[cfg(windows)]
    capturer.set_gdi();
    for _ in 0..25 {
        match capturer.frame(Duration::from_millis(200)) {
            Ok(Frame::PixelBuffer(pb)) => {
                let (w, h) = (pb.width(), pb.height());
                let stride = pb.stride().first().copied().unwrap_or(w * 4);
                let bgr = matches!(pb.pixfmt(), scrap::Pixfmt::BGRA);
                return shots(pb.data(), w, h, stride, bgr, large);
            }
            Ok(Frame::Texture(_)) => bail!("texture frame"),
            Err(e) if e.kind() == ErrorKind::WouldBlock => continue,
            Err(e) => return Err(e.into()),
        }
    }
    bail!("no frame")
}

fn shots(data: &[u8], w: usize, h: usize, stride: usize, bgr: bool, large: bool) -> ResultType<Shots> {
    let small = encode(data, w, h, stride, bgr)?;
    let big = if large { Some(encode_large(data, w, h, stride, bgr)?) } else { None };
    Ok((small, big))
}

/// At most SCREEN_WIDTH wide. `encode` has already checked the frame size.
fn encode_large(data: &[u8], w: usize, h: usize, stride: usize, bgr: bool) -> ResultType<Vec<u8>> {
    let mut rgb = Vec::with_capacity(w * h * 3);
    for row in data.chunks(stride).take(h) {
        for p in row[..w * 4].chunks_exact(4) {
            rgb.extend_from_slice(&if bgr { [p[2], p[1], p[0]] } else { [p[0], p[1], p[2]] });
        }
    }
    let Some(mut img) = image::RgbImage::from_raw(w as u32, h as u32, rgb) else {
        bail!("bad frame")
    };
    if w > SCREEN_WIDTH {
        let th = (h * SCREEN_WIDTH / w).max(1);
        img = image::imageops::thumbnail(&img, SCREEN_WIDTH as u32, th as u32);
    }
    let mut out = Vec::new();
    for quality in [75, 50] {
        out.clear();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, quality).encode(
            &img,
            img.width(),
            img.height(),
            image::ColorType::Rgb8,
        )?;
        if out.len() <= SCREEN_MAX_BYTES {
            break;
        }
    }
    Ok(out)
}

/// Box-filter down to THUMB_WIDTH and encode as JPEG.
fn encode(data: &[u8], w: usize, h: usize, stride: usize, bgr: bool) -> ResultType<Vec<u8>> {
    if w == 0 || h == 0 || data.len() < stride * (h - 1) + w * 4 {
        bail!("bad frame");
    }
    let step = ((w + THUMB_WIDTH - 1) / THUMB_WIDTH).max(1);
    let (tw, th) = (w / step, h / step);
    let mut rgb = Vec::with_capacity(tw * th * 3);
    for ty in 0..th {
        for tx in 0..tw {
            let (mut r, mut g, mut b) = (0u32, 0u32, 0u32);
            for dy in 0..step {
                let row = (ty * step + dy) * stride;
                for dx in 0..step {
                    let i = row + (tx * step + dx) * 4;
                    let (c0, c1, c2) = (data[i] as u32, data[i + 1] as u32, data[i + 2] as u32);
                    if bgr {
                        b += c0;
                        g += c1;
                        r += c2;
                    } else {
                        r += c0;
                        g += c1;
                        b += c2;
                    }
                }
            }
            let n = (step * step) as u32;
            rgb.extend_from_slice(&[(r / n) as u8, (g / n) as u8, (b / n) as u8]);
        }
    }
    let mut out = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 60).encode(
        &rgb,
        tw as u32,
        th as u32,
        image::ColorType::Rgb8,
    )?;
    Ok(out)
}

/// Qianchen Desk: 千尘desk's own windows on a controlled PC (often left open, maximized) are
/// hidden for the moment of the thumbnail and shown again right after (when dropped), without
/// activating or moving them. Only done while nobody is connected.
#[cfg(windows)]
mod own_windows {
    use windows::{
        core::{BOOL, PWSTR},
        Win32::{
            Foundation::{CloseHandle, HWND, LPARAM},
            System::Threading::{
                OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
                PROCESS_QUERY_LIMITED_INFORMATION,
            },
            UI::WindowsAndMessaging::{
                EnumWindows, GetWindowThreadProcessId, IsIconic, IsWindowVisible, SetWindowPos,
                SWP_HIDEWINDOW, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER,
                SWP_SHOWWINDOW,
            },
        },
    };

    pub struct Hidden(Vec<HWND>);

    impl Drop for Hidden {
        fn drop(&mut self) {
            for &w in self.0.iter().rev() {
                unsafe {
                    let _ = SetWindowPos(w, None, 0, 0, 0, 0, SWP_SHOWWINDOW | KEEP);
                }
            }
        }
    }

    const KEEP: windows::Win32::UI::WindowsAndMessaging::SET_WINDOW_POS_FLAGS =
        windows::Win32::UI::WindowsAndMessaging::SET_WINDOW_POS_FLAGS(
            SWP_NOMOVE.0 | SWP_NOSIZE.0 | SWP_NOZORDER.0 | SWP_NOACTIVATE.0,
        );

    pub fn hide() -> Hidden {
        let mut found: Vec<HWND> = Vec::new();
        unsafe {
            let _ = EnumWindows(Some(collect), LPARAM(&mut found as *mut Vec<HWND> as isize));
            for &w in &found {
                let _ = SetWindowPos(w, None, 0, 0, 0, 0, SWP_HIDEWINDOW | KEEP);
            }
        }
        if !found.is_empty() {
            // Let the desktop repaint what was underneath before it is copied.
            std::thread::sleep(std::time::Duration::from_millis(300));
        }
        Hidden(found)
    }

    unsafe extern "system" fn collect(hwnd: HWND, lp: LPARAM) -> BOOL {
        let out = &mut *(lp.0 as *mut Vec<HWND>);
        if IsWindowVisible(hwnd).as_bool() && !IsIconic(hwnd).as_bool() {
            let mut pid = 0u32;
            GetWindowThreadProcessId(hwnd, Some(&mut pid));
            if pid != 0 && pid != std::process::id() && is_our_exe(pid) {
                out.push(hwnd);
            }
        }
        true.into()
    }

    fn is_our_exe(pid: u32) -> bool {
        let Ok(me) = std::env::current_exe() else { return false };
        unsafe {
            let Ok(h) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
                return false;
            };
            let mut buf = [0u16; 1024];
            let mut n = buf.len() as u32;
            let ok = QueryFullProcessImageNameW(h, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut n)
                .is_ok();
            let _ = CloseHandle(h);
            ok && String::from_utf16_lossy(&buf[..n as usize])
                .eq_ignore_ascii_case(&me.to_string_lossy())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// BGRA rows with padding: left half red, right half blue.
    fn frame(w: usize, h: usize, stride: usize) -> Vec<u8> {
        let mut d = vec![0u8; stride * h];
        for y in 0..h {
            for x in 0..w {
                let i = y * stride + x * 4;
                d[i + if x < w / 2 { 2 } else { 0 }] = 255;
            }
        }
        d
    }

    #[test]
    fn large_shot_keeps_1080p_and_scales_4k() {
        for (w, h, out) in [(1920, 1080, (1920, 1080)), (3840, 2160, (1920, 1080)), (1366, 768, (1366, 768))] {
            let stride = w * 4 + 64;
            let (small, big) = shots(&frame(w, h, stride), w, h, stride, true, true).unwrap();
            let small = image::load_from_memory(&small).unwrap().to_rgb8();
            assert!(small.width() <= THUMB_WIDTH as u32);
            let big = image::load_from_memory(&big.unwrap()).unwrap().to_rgb8();
            assert_eq!(big.dimensions(), out);
            let (l, r) = (big.get_pixel(10, 10), big.get_pixel(out.0 - 10, out.1 - 10));
            assert!(l[0] > 200 && l[2] < 60 && r[2] > 200 && r[0] < 60, "{l:?} {r:?}");
        }
        assert!(shots(&frame(640, 480, 2560), 640, 480, 2560, true, false).unwrap().1.is_none());
    }
}
