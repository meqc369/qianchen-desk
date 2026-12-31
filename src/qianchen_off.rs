//! Qianchen Desk: shut this PC down after a delay. The countdown is Windows' own
//! (`shutdown /s /f /t`), so it goes on without network, without the controller and without this
//! program. A PC still up two minutes after it was due is shut down once more.
use std::{os::windows::process::CommandExt, process::Command, sync::Mutex, time::Duration};

use hbb_common::{config::LocalConfig, log};

const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const ERROR_NO_SHUTDOWN_IN_PROGRESS: i32 = 1116;
const ERROR_SHUTDOWN_IS_SCHEDULED: i32 = 1190;
const RETRY_AFTER: u64 = 120;
/// A year: harmless should it ever be left behind. Windows refuses ten (error 87).
const PROBE: u64 = 31_536_000;
/// The due time, kept for a restart of this program (an update).
const KEY: &str = "qc-off-at";

/// When it is due, in seconds since boot: a corrected clock does not move it.
static DUE: Mutex<Option<u64>> = Mutex::new(None);

extern "system" {
    fn GetTickCount64() -> u64;
}

fn uptime() -> u64 {
    unsafe { GetTickCount64() / 1000 }
}

/// Exit code of shutdown.exe, -1 if it could not start.
fn shutdown_exe(args: &[&str]) -> i32 {
    Command::new("shutdown.exe")
        .args(args)
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .ok()
        .and_then(|o| o.status.code())
        .unwrap_or(-1)
}

fn count_down(secs: u64) -> i32 {
    let t = secs.to_string();
    shutdown_exe(&["/s", "/f", "/t", t.as_str(), "/c", "千尘desk 定时关机"])
}

fn set(due: Option<u64>) {
    *DUE.lock().unwrap() = due;
    LocalConfig::set_option(KEY.to_owned(), due.map(|d| d.to_string()).unwrap_or_default());
}

/// Called once when the server starts. Windows refuses a second countdown while one is running;
/// if it accepts one, the PC was restarted since and the plan is gone.
pub fn restore() {
    let Ok(due) = LocalConfig::get_option(KEY).parse::<u64>() else { return };
    match count_down(PROBE) {
        ERROR_SHUTDOWN_IS_SCHEDULED => {
            *DUE.lock().unwrap() = Some(due);
            watch(due);
        }
        code => {
            if code == 0 {
                shutdown_exe(&["/a"]);
            }
            set(None);
        }
    }
}

/// Seconds left, None when nothing is planned.
pub fn remaining() -> Option<u64> {
    DUE.lock().unwrap().map(|d| d.saturating_sub(uptime()))
}

pub fn schedule(secs: u64) -> Result<(), String> {
    let mut code = count_down(secs);
    if code == ERROR_SHUTDOWN_IS_SCHEDULED {
        shutdown_exe(&["/a"]);
        code = count_down(secs);
    }
    if code != 0 {
        return Err(format!("shutdown.exe: {code}"));
    }
    let due = uptime() + secs;
    set(Some(due));
    watch(due);
    log::info!("Shutdown planned in {secs} s");
    Ok(())
}

/// Also called before an immediate restart or shutdown, so the two do not collide.
pub fn cancel() -> Result<(), String> {
    if remaining().is_none() {
        return Ok(());
    }
    match shutdown_exe(&["/a"]) {
        0 | ERROR_NO_SHUTDOWN_IN_PROGRESS => {
            set(None);
            log::info!("Planned shutdown cancelled");
            Ok(())
        }
        code => Err(format!("shutdown.exe: {code}")),
    }
}

/// None: not yet. Some(false): far too late, the PC slept through it and was just woken up.
fn retry(over: u64) -> Option<bool> {
    (over >= RETRY_AFTER).then_some(over < RETRY_AFTER + 60)
}

fn watch(due: u64) {
    std::thread::spawn(move || loop {
        std::thread::sleep(Duration::from_secs(5));
        if *DUE.lock().unwrap() != Some(due) {
            return; // cancelled or set again
        }
        let Some(force) = retry(uptime().saturating_sub(due)) else { continue };
        set(None);
        if force {
            log::warn!("Still running after the planned shutdown, forcing it");
            if let Err(e) = system_shutdown::force_shutdown() {
                log::error!("Failed to shutdown: {e}");
            }
        }
        return;
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forced_two_minutes_late_but_not_after_a_night_asleep() {
        assert_eq!(retry(0), None);
        assert_eq!(retry(119), None);
        assert_eq!(retry(124), Some(true));
        assert_eq!(retry(8 * 3600), Some(false));
    }

    /// Talks to the real Windows; nothing is shut down, every countdown is an hour or more.
    #[test]
    fn windows_counts_down_and_can_be_told_to_stop() {
        assert!(cancel().is_ok(), "nothing planned");
        schedule(7200).unwrap();
        assert!((7195..=7200).contains(&remaining().unwrap()));
        assert_eq!(count_down(PROBE), ERROR_SHUTDOWN_IS_SCHEDULED);
        schedule(3600).unwrap(); // set again
        assert!((3595..=3600).contains(&remaining().unwrap()));

        // This program restarts: the plan is still there.
        *DUE.lock().unwrap() = None;
        restore();
        assert!((3590..=3600).contains(&remaining().unwrap()));

        // The PC restarts: Windows forgot it, so do we, and no countdown is left behind.
        assert_eq!(shutdown_exe(&["/a"]), 0);
        *DUE.lock().unwrap() = None;
        restore();
        assert_eq!(remaining(), None);
        assert_eq!(shutdown_exe(&["/a"]), ERROR_NO_SHUTDOWN_IN_PROGRESS);

        schedule(3600).unwrap();
        cancel().unwrap();
        assert_eq!(remaining(), None);
        assert_eq!(shutdown_exe(&["/a"]), ERROR_NO_SHUTDOWN_IN_PROGRESS);
    }
}
