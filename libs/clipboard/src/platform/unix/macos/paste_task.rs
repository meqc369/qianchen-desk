use crate::{
    platform::unix::{FileDescription, FileType, BLOCK_SIZE},
    has_channel, send_data, ClipboardFile, CliprdrError, ProgressPercent,
};
use base::fs::join_validated_path;
use hbb_common::{allow_err, log, tokio::time::Instant};
use objc2::rc::Id;
use objc2_foundation::NSProgress;
use std::{
    cmp::min,
    fs::{File, FileTimes, OpenOptions},
    io::{BufWriter, Write},
    os::macos::fs::FileTimesExt,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicI32, Ordering},
        mpsc::{Receiver, RecvTimeoutError},
        Arc, Mutex,
    },
    thread,
    time::Duration,
};

const RECV_RETRY_TIMES: usize = 3;

const DOWNLOAD_EXTENSION: &str = "rddownload";
// Qianchen Desk: upstream asks for 4 MB and gives up after 5 s, so anything below about
// 0.8 MB/s failed and the partial file vanished. A late block is waited for, never asked for
// again: responses carry no offset, so a duplicate would be written as the next block.
const RECEIVE_WAIT_TIMEOUT: Duration = Duration::from_secs(60);
const REQUEST_SIZE: u64 = 2 * 1024 * 1024;

// Every task gets its own stream ids, so a late response to a failed task is not taken for
// data of the next one.
static NEXT_STREAM_ID: AtomicI32 = AtomicI32::new(1);

/// Shows a message box in the remote window (`text` is a translation key).
pub(super) fn notify(conn_id: i32, text: &str) {
    send_data(
        conn_id,
        ClipboardFile::NotifyCallback {
            r#type: "custom-error-nocancel-nook-hasclose".to_owned(),
            title: "Clipboard".to_owned(),
            text: text.to_owned(),
        },
    )
    .ok();
}

/// Qianchen Desk: a pasted file keeps its old date and lands anywhere in a sorted folder, so Finder
/// is asked to select it. Only while Finder is in front: nobody is pulled out of other work.
fn reveal(paths: Vec<PathBuf>) {
    if cfg!(test) || paths.is_empty() {
        return;
    }
    use objc2::{class, msg_send, msg_send_id, rc::autoreleasepool, runtime::AnyObject};
    use objc2_foundation::{NSArray, NSString, NSURL};
    autoreleasepool(|_| unsafe {
        let workspace: Id<AnyObject> = msg_send_id![class!(NSWorkspace), sharedWorkspace];
        let front: Option<Id<AnyObject>> = msg_send_id![&workspace, frontmostApplication];
        let Some(front) = front else { return };
        let bundle_id: Option<Id<NSString>> = msg_send_id![&front, bundleIdentifier];
        if bundle_id.map_or(true, |id| id.to_string() != "com.apple.finder") {
            return;
        }
        let urls = paths
            .iter()
            .map(|p| NSURL::fileURLWithPath(&NSString::from_str(&p.to_string_lossy())))
            .collect();
        let urls = NSArray::from_vec(urls);
        let _: () = msg_send![&workspace, activateFileViewerSelectingURLs: &*urls];
    });
}

fn create_new_file(path: impl AsRef<Path>) -> std::io::Result<File> {
    OpenOptions::new().write(true).create_new(true).open(path)
}

fn finder_progress_byte_count(bytes: u64) -> Result<i64, CliprdrError> {
    i64::try_from(bytes).map_err(|_| CliprdrError::InvalidRequest {
        description: format!("File progress byte count exceeds i64::MAX: {bytes}"),
    })
}

pub struct FileContentsResponse {
    pub conn_id: i32,
    pub msg_flags: i32,
    pub stream_id: i32,
    pub requested_data: Vec<u8>,
}

#[derive(Debug)]
struct PasteTaskProgress {
    // Use list index to identify the file
    // `first_stream_id + list_index` is used as the stream id
    list_index: i32,
    first_stream_id: i32,
    offset: u64,
    total_size: u64,
    current_size: u64,
    last_sent_time: Instant,
    download_file_index: i32,
    download_file_size: u64,
    download_file_path: String,
    download_file_current_size: u64,
    file_handle: Option<BufWriter<File>>,
    finder_progress: Option<Id<NSProgress>>,
    error: Option<CliprdrError>,
    failure_notified: bool,
    is_canceled: bool,
}

struct PasteTaskHandle {
    progress: PasteTaskProgress,
    target_dir: PathBuf,
    files: Vec<FileDescription>,
    /// What the paste put into `target_dir`, by the names it got there.
    pasted: Vec<PathBuf>,
}

pub struct PasteTask {
    exit: Arc<Mutex<bool>>,
    handle: Arc<Mutex<Option<PasteTaskHandle>>>,
    handle_worker: Option<thread::JoinHandle<()>>,
}

impl Drop for PasteTask {
    fn drop(&mut self) {
        *self.exit.lock().unwrap() = true;
        if let Some(handle_worker) = self.handle_worker.take() {
            handle_worker.join().ok();
        }
    }
}

impl PasteTask {
    const INVALID_FILE_INDEX: i32 = -1;

    pub fn new(rx_file_contents: Receiver<FileContentsResponse>) -> Self {
        let exit = Arc::new(Mutex::new(false));
        let handle = Arc::new(Mutex::new(None));
        let handle_worker =
            Self::init_worker_thread(exit.clone(), handle.clone(), rx_file_contents);
        Self {
            handle,
            exit,
            handle_worker: Some(handle_worker),
        }
    }

    pub fn start(&mut self, target_dir: PathBuf, files: Vec<FileDescription>) {
        let mut task_lock = self.handle.lock().unwrap();
        if task_lock
            .as_ref()
            .map(|x| !x.is_finished())
            .unwrap_or(false)
        {
            log::error!("Previous paste task is not finished, ignore new request.");
            return;
        }
        let total_size = files.iter().map(|f| f.size).sum();
        let first_stream_id = NEXT_STREAM_ID.fetch_add(files.len() as i32, Ordering::Relaxed);
        let mut task_handle = PasteTaskHandle {
            progress: PasteTaskProgress {
                list_index: -1,
                first_stream_id,
                offset: 0,
                total_size,
                current_size: 0,
                last_sent_time: Instant::now(),
                download_file_index: Self::INVALID_FILE_INDEX,
                download_file_size: 0,
                download_file_path: "".to_owned(),
                download_file_current_size: 0,
                file_handle: None,
                finder_progress: None,
                error: None,
                failure_notified: false,
                is_canceled: false,
            },
            target_dir,
            files,
            pasted: vec![],
        };
        // Path validation and creation are not atomic. Local filesystem changes can
        // invalidate checked paths, and entries created before an error are not rolled back.
        if let Err(error) = task_handle
            .validate_paths()
            .and_then(|_| task_handle.update_next(0))
        {
            log::error!("Failed to initialize paste task: {}", &error);
            task_handle.on_error(error);
        }
        if task_handle.is_finished() {
            task_handle.on_finished();
        } else {
            if let Err(e) = task_handle.send_file_contents_request() {
                log::error!("Failed to send file contents request, error: {}", &e);
                task_handle.on_error(e);
            }
        }
        *task_lock = Some(task_handle);
    }

    pub fn cancel(&self) {
        let mut task_handle = self.handle.lock().unwrap();
        if let Some(task_handle) = task_handle.as_mut() {
            task_handle.progress.is_canceled = true;
            task_handle.on_cancelled();
        }
    }

    fn init_worker_thread(
        exit: Arc<Mutex<bool>>,
        handle: Arc<Mutex<Option<PasteTaskHandle>>>,
        rx_file_contents: Receiver<FileContentsResponse>,
    ) -> thread::JoinHandle<()> {
        thread::spawn(move || {
            let mut retry_count = 0;
            loop {
                if *exit.lock().unwrap() {
                    break;
                }

                match rx_file_contents.recv_timeout(Duration::from_millis(300)) {
                    Ok(file_contents) => {
                        let mut task_lock = handle.lock().unwrap();
                        let Some(task_handle) = task_lock.as_mut() else {
                            continue;
                        };
                        if task_handle.is_finished() {
                            continue;
                        }

                        if file_contents.stream_id != task_handle.stream_id() {
                            // ignore invalid stream id
                            continue;
                        } else if file_contents.msg_flags != 0x01 {
                            retry_count += 1;
                            if retry_count > RECV_RETRY_TIMES {
                                task_handle.progress.error = Some(CliprdrError::InvalidRequest {
                                    description: format!(
                                        "Failed to read file contents, stream id: {}, msg_flags: {}",
                                        file_contents.stream_id,
                                        file_contents.msg_flags
                                    ),
                                });
                            }
                        } else {
                            let resp_list_index = task_handle.progress.list_index;
                            let Some(file) = &task_handle.files.get(resp_list_index as usize)
                            else {
                                // unreachable
                                // Because `task_handle.progress.list_index >= task_handle.files.len()` should always be false
                                log::warn!(
                                    "Invalid response list index: {}, file length: {}",
                                    resp_list_index,
                                    task_handle.files.len()
                                );
                                continue;
                            };
                            if file.conn_id != file_contents.conn_id {
                                // unreachable
                                // We still add log here to make sure we can see the error message when it happens.
                                log::error!(
                                    "Invalid response conn id: {}, expected: {}",
                                    file_contents.conn_id,
                                    file.conn_id
                                );
                                continue;
                            }

                            if let Err(e) = task_handle.handle_file_contents_response(file_contents)
                            {
                                log::error!("Failed to handle file contents response: {}", &e);
                                task_handle.on_error(e);
                            }
                        }

                        if !task_handle.is_finished() {
                            if let Err(e) = task_handle.send_file_contents_request() {
                                log::error!("Failed to send file contents request: {}", &e);
                                task_handle.on_error(e);
                            }
                        } else {
                            retry_count = 0;
                            task_handle.on_finished();
                        }
                    }
                    Err(RecvTimeoutError::Timeout) => {
                        let mut task_lock = handle.lock().unwrap();
                        if let Some(task_handle) = task_lock.as_mut() {
                            if task_handle.check_receive_timemout() {
                                retry_count = 0;
                                task_handle.on_finished();
                            }
                        }
                    }
                    Err(RecvTimeoutError::Disconnected) => {
                        break;
                    }
                }
            }
        })
    }

    pub fn is_finished(&self) -> bool {
        self.handle
            .lock()
            .unwrap()
            .as_ref()
            .map(|handle| handle.is_finished())
            .unwrap_or(true)
    }

    pub fn progress_percent(&self) -> Option<ProgressPercent> {
        self.handle
            .lock()
            .unwrap()
            .as_ref()
            .map(|handle| handle.progress_percent())
    }
}

impl PasteTaskHandle {
    fn stream_id(&self) -> i32 {
        self.progress
            .first_stream_id
            .wrapping_add(self.progress.list_index)
    }

    fn validate_paths(&self) -> Result<(), CliprdrError> {
        for file in &self.files {
            Self::join_file_path(&self.target_dir, &file.name)?;
        }
        Ok(())
    }

    fn update_next(&mut self, size: u64) -> Result<(), CliprdrError> {
        if self.is_finished() {
            return Ok(());
        }
        self.progress.current_size += size;

        let is_start = self.progress.list_index == -1;
        if is_start || (self.progress.offset + size) >= self.progress.download_file_size {
            if !is_start {
                self.on_done()?;
            }
            for i in (self.progress.list_index + 1)..self.files.len() as i32 {
                let Some(file_desc) = self.files.get(i as usize) else {
                    return Err(CliprdrError::InvalidRequest {
                        description: format!("Invalid file index: {}", i),
                    });
                };
                match file_desc.kind {
                    FileType::File => {
                        if file_desc.size == 0 {
                            let path = Self::join_file_path(&self.target_dir, &file_desc.name)?;
                            if let Some(path) = Self::get_new_filename(path, file_desc) {
                                let f = create_new_file(&path).map_err(|err| {
                                    CliprdrError::FileError {
                                        path: path.clone(),
                                        err,
                                    }
                                })?;
                                Self::set_file_metadata(&f, file_desc);
                                self.add_pasted(&path);
                            }
                        } else {
                            self.progress.list_index = i;
                            self.progress.offset = 0;
                            self.open_new_writer()?;
                            break;
                        }
                    }
                    FileType::Directory => {
                        let path = Self::join_file_path(&self.target_dir, &file_desc.name)?;
                        std::fs::create_dir_all(&path).map_err(|err| CliprdrError::FileError {
                            path: path.to_string_lossy().to_string(),
                            err,
                        })?;
                        self.add_pasted(&path.to_string_lossy());
                    }
                    FileType::Symlink => {
                        // to-do: handle symlink
                    }
                }
            }
        } else {
            self.progress.offset += size;
            self.progress.download_file_current_size += size;
            self.update_progress_completed(None)?;
        }
        if self.progress.file_handle.is_none() {
            self.progress.list_index = self.files.len() as i32;
            self.progress.offset = 0;
            self.progress.download_file_size = 0;
            self.progress.download_file_current_size = 0;
        }
        Ok(())
    }

    fn start_progress_completed(&mut self) -> Result<(), CliprdrError> {
        use objc2::rc::autoreleasepool;
        use objc2_foundation::{
            NSProgressFileOperationKindDownloading, NSProgressKindFile, NSString, NSURL,
        };

        let total_bytes = finder_progress_byte_count(self.progress.download_file_size)?;
        // Finder can retain the legacy timestamp/xattr indicator after a single-chunk transfer.
        autoreleasepool(|_| unsafe {
            let progress = NSProgress::discreteProgressWithTotalUnitCount(total_bytes);
            let url =
                NSURL::fileURLWithPath(&NSString::from_str(&self.progress.download_file_path));
            progress.setKind(Some(NSProgressKindFile));
            progress.setFileOperationKind(Some(NSProgressFileOperationKindDownloading));
            progress.setFileURL(Some(&url));
            progress.setCancellable(false);
            progress.setPausable(false);
            progress.publish();
            self.progress.finder_progress = Some(progress);
        });
        Ok(())
    }

    fn update_progress_completed(
        &mut self,
        completed_bytes: Option<u64>,
    ) -> Result<(), CliprdrError> {
        use objc2::rc::autoreleasepool;

        let completed_bytes = finder_progress_byte_count(
            completed_bytes.unwrap_or(self.progress.download_file_current_size),
        )?;
        if let Some(progress) = self.progress.finder_progress.as_ref() {
            autoreleasepool(|_| unsafe {
                progress.setCompletedUnitCount(completed_bytes);
            });
        }
        Ok(())
    }

    #[inline]
    fn remove_progress_completed(&mut self) {
        use objc2::rc::autoreleasepool;

        if let Some(progress) = self.progress.finder_progress.take() {
            autoreleasepool(|_| unsafe { progress.unpublish() });
        }
    }

    fn open_new_writer(&mut self) -> Result<(), CliprdrError> {
        let Some(file) = &self.files.get(self.progress.list_index as usize) else {
            return Err(CliprdrError::InvalidRequest {
                description: format!(
                    "Invalid file index: {}, file count: {}",
                    self.progress.list_index,
                    self.files.len()
                ),
            });
        };

        let original_file_path = Self::join_file_path(&self.target_dir, &file.name)?
            .to_string_lossy()
            .to_string();
        let Some(download_file_path) = Self::get_first_filename(
            format!("{}.{}", original_file_path, DOWNLOAD_EXTENSION),
            file.kind,
        ) else {
            return Err(CliprdrError::CommonError {
                description: format!("Failed to get download file path: {}", original_file_path),
            });
        };
        let Some(download_path_parent) = Path::new(&download_file_path).parent() else {
            return Err(CliprdrError::CommonError {
                description: format!(
                    "Failed to get parent of the download file path: {}",
                    original_file_path
                ),
            });
        };
        if !download_path_parent.exists() {
            if let Err(e) = std::fs::create_dir_all(download_path_parent) {
                return Err(CliprdrError::FileError {
                    path: download_path_parent.to_string_lossy().to_string(),
                    err: e,
                });
            }
        }
        match create_new_file(&download_file_path) {
            Ok(handle) => {
                let writer = BufWriter::with_capacity(BLOCK_SIZE as usize * 2, handle);
                self.progress.download_file_index = self.progress.list_index;
                self.progress.download_file_size = file.size;
                self.progress.download_file_path = download_file_path;
                self.progress.download_file_current_size = 0;
                self.progress.file_handle = Some(writer);
                self.start_progress_completed()?;
            }
            Err(e) => {
                self.progress.error = Some(CliprdrError::FileError {
                    path: download_file_path,
                    err: e,
                });
            }
        };
        Ok(())
    }

    fn get_first_filename(path: String, r#type: FileType) -> Option<String> {
        let p = Path::new(&path);
        if !p.exists() {
            return Some(path);
        } else {
            for i in 1..9999999 {
                let new_path = match r#type {
                    FileType::File => {
                        if let Some(ext) = p.extension() {
                            let new_name = format!(
                                "{}-{}.{}",
                                p.file_stem().unwrap_or_default().to_string_lossy(),
                                i,
                                ext.to_string_lossy()
                            );
                            p.with_file_name(new_name).to_string_lossy().to_string()
                        } else {
                            format!("{} ({})", path, i)
                        }
                    }
                    FileType::Directory => format!("{} ({})", path, i),
                    FileType::Symlink => {
                        // to-do: handle symlink
                        return None;
                    }
                };
                if !Path::new(&new_path).exists() {
                    return Some(new_path);
                }
            }
        }
        // unreachable
        None
    }

    fn join_file_path(target_dir: &PathBuf, name: &Path) -> Result<PathBuf, CliprdrError> {
        let name = name.to_str().ok_or_else(|| CliprdrError::InvalidRequest {
            description: "clipboard file name is not valid UTF-8".to_string(),
        })?;
        join_validated_path(target_dir, name).map_err(|error| CliprdrError::InvalidRequest {
            description: error.to_string(),
        })
    }

    fn progress_percent(&self) -> ProgressPercent {
        let percent = self.progress.current_size as f64 / self.progress.total_size as f64;
        ProgressPercent {
            percent,
            is_canceled: self.progress.is_canceled,
            is_failed: self.progress.error.is_some(),
        }
    }

    fn is_finished(&self) -> bool {
        self.progress.is_canceled
            || self.progress.error.is_some()
            || self.progress.list_index >= self.files.len() as i32
    }

    fn check_receive_timemout(&mut self) -> bool {
        if !self.is_finished() {
            let disconnected = self
                .files
                .get(self.progress.list_index as usize)
                .map_or(false, |f| !has_channel(f.conn_id));
            if disconnected || self.progress.last_sent_time.elapsed() > RECEIVE_WAIT_TIMEOUT {
                self.progress.error = Some(CliprdrError::InvalidRequest {
                    description: if disconnected {
                        "The connection was closed".to_string()
                    } else {
                        "Timed out waiting for file contents".to_string()
                    },
                });
                return true;
            }
        }
        false
    }

    fn on_finished(&mut self) {
        if self.progress.error.is_some() {
            self.on_cancelled();
            self.notify_failure();
            return;
        }
        if let Err(error) = self.on_done() {
            log::error!("Failed to finish paste task: {}", &error);
            self.on_error(error);
            return;
        }
        if self.progress.current_size != self.progress.total_size {
            self.progress.error = Some(CliprdrError::InvalidRequest {
                description: "Failed to download all files".to_string(),
            });
        }
        reveal(std::mem::take(&mut self.pasted));
    }

    /// Things inside a pasted folder are not selected one by one.
    fn add_pasted(&mut self, path: &str) {
        let path = PathBuf::from(path);
        if path.parent() == Some(self.target_dir.as_path()) && !self.pasted.contains(&path) {
            self.pasted.push(path);
        }
    }

    fn on_error(&mut self, error: CliprdrError) {
        self.progress.error = Some(error);
        self.on_cancelled();
        self.notify_failure();
    }

    fn notify_failure(&mut self) {
        let Some(error) = self.progress.error.as_ref() else {
            return;
        };
        if self.progress.failure_notified {
            return;
        }
        self.progress.failure_notified = true;
        log::error!(
            "Paste failed after {} of {} bytes: {}",
            self.progress.current_size,
            self.progress.total_size,
            error
        );
        if let Some(file) = self.files.first() {
            let text = match error {
                CliprdrError::FileError { .. } => "qc-paste-write-failed",
                _ => "qc-paste-failed",
            };
            notify(file.conn_id, text);
        }
    }

    fn on_cancelled(&mut self) {
        self.remove_progress_completed();
        self.progress.file_handle = None;
        std::fs::remove_file(&self.progress.download_file_path).ok();
    }

    fn on_done(&mut self) -> Result<(), CliprdrError> {
        let Some(file) = self.progress.file_handle.as_mut() else {
            return Ok(());
        };
        if self.progress.download_file_index == PasteTask::INVALID_FILE_INDEX {
            log::error!("Invalid download file index");
            return Ok(());
        }

        if let Err(e) = file.flush() {
            log::error!("Failed to flush file: {:?}", e);
        }
        self.progress.file_handle = None;
        // Updating or unpublishing after rename can leave stale Finder/Dock progress.
        // https://crbug.com/40217637
        // https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/download/download_status_updater_mac.mm
        self.update_progress_completed(Some(self.progress.download_file_size))?;
        self.remove_progress_completed();

        let Some(file_desc) = self.files.get(self.progress.download_file_index as usize) else {
            // unreachable
            log::error!(
                "Failed to get file description: {}",
                self.progress.download_file_index
            );
            return Ok(());
        };
        let path = Self::join_file_path(&self.target_dir, &file_desc.name)?;
        let Some(rename_to_path) = Self::get_new_filename(path, file_desc) else {
            return Ok(());
        };
        std::fs::rename(&self.progress.download_file_path, &rename_to_path).map_err(|err| {
            CliprdrError::FileError {
                path: rename_to_path.clone(),
                err,
            }
        })?;
        Self::set_file_metadata2(&rename_to_path, file_desc);
        self.add_pasted(&rename_to_path);
        self.progress.download_file_path = "".to_owned();
        self.progress.download_file_index = PasteTask::INVALID_FILE_INDEX;
        Ok(())
    }

    fn get_new_filename(path: PathBuf, file_desc: &FileDescription) -> Option<String> {
        let mut rename_to_path = path.to_string_lossy().to_string();
        if Path::new(&rename_to_path).exists() {
            let Some(new_path) = Self::get_first_filename(rename_to_path.clone(), file_desc.kind)
            else {
                log::error!("Failed to get new file name: {}", &rename_to_path);
                return None;
            };
            rename_to_path = new_path;
        }
        Some(rename_to_path)
    }

    #[inline]
    fn set_file_metadata(f: &File, file_desc: &FileDescription) {
        let times = FileTimes::new()
            .set_accessed(file_desc.atime)
            .set_modified(file_desc.last_modified)
            .set_created(file_desc.creation_time);
        f.set_times(times).ok();
    }

    #[inline]
    fn set_file_metadata2(path: &str, file_desc: &FileDescription) {
        let times = FileTimes::new()
            .set_accessed(file_desc.atime)
            .set_modified(file_desc.last_modified)
            .set_created(file_desc.creation_time);
        File::options()
            .write(true)
            .open(path)
            .map(|f| f.set_times(times))
            .ok();
    }

    fn send_file_contents_request(&mut self) -> Result<(), CliprdrError> {
        if self.is_finished() {
            return Ok(());
        }

        let stream_id = self.stream_id();
        let list_index = self.progress.list_index;
        let Some(file) = &self.files.get(list_index as usize) else {
            // unreachable
            return Err(CliprdrError::InvalidRequest {
                description: format!("Invalid file index: {}", list_index),
            });
        };
        let cb_requested = min(REQUEST_SIZE, file.size - self.progress.offset);
        let conn_id = file.conn_id;
        let clip_data_id = file.clip_data_id;

        let (n_position_high, n_position_low) = (
            (self.progress.offset >> 32) as i32,
            (self.progress.offset & (u32::MAX as u64)) as i32,
        );
        let request = ClipboardFile::FileContentsRequest {
            stream_id,
            list_index,
            dw_flags: 2,
            n_position_low,
            n_position_high,
            cb_requested: cb_requested as _,
            have_clip_data_id: true,
            clip_data_id,
        };
        allow_err!(send_data(conn_id, request));
        self.progress.last_sent_time = Instant::now();

        Ok(())
    }

    fn handle_file_contents_response(
        &mut self,
        file_contents: FileContentsResponse,
    ) -> Result<(), CliprdrError> {
        if let Some(file) = self.progress.file_handle.as_mut() {
            let data = file_contents.requested_data.as_slice();
            if data.is_empty() {
                // The file got shorter on the peer; asking again would loop forever.
                return Err(CliprdrError::InvalidRequest {
                    description: "The peer returned no data".to_string(),
                });
            }
            let mut write_len = 0;
            while write_len < data.len() {
                match file.write(&data[write_len..]) {
                    Ok(len) => {
                        write_len += len;
                    }
                    Err(e) => {
                        return Err(CliprdrError::FileError {
                            path: self.progress.download_file_path.clone(),
                            err: e,
                        });
                    }
                }
            }
            self.update_next(write_len as _)?;
        } else {
            return Err(CliprdrError::FileError {
                path: self.progress.download_file_path.clone(),
                err: std::io::Error::new(std::io::ErrorKind::NotFound, "file handle is not opened"),
            });
        }
        Ok(())
    }
}

impl Drop for PasteTaskHandle {
    fn drop(&mut self) {
        self.remove_progress_completed();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{os::unix::fs::symlink, time::SystemTime};

    struct TestDirectory(PathBuf);

    impl Drop for TestDirectory {
        fn drop(&mut self) {
            std::fs::remove_dir_all(&self.0).ok();
        }
    }

    fn test_directories() -> (TestDirectory, PathBuf, PathBuf) {
        let temp = TestDirectory(std::env::temp_dir().join(uuid::Uuid::new_v4().to_string()));
        std::fs::create_dir(&temp.0).unwrap();
        let target = temp.0.join("target");
        let outside = temp.0.join("outside");
        std::fs::create_dir(&target).unwrap();
        std::fs::create_dir(&outside).unwrap();
        (temp, target, outside)
    }

    fn file_description(name: &str, kind: FileType, size: u64) -> FileDescription {
        FileDescription {
            // Not 0: that is sent to every channel, also those of tests running in parallel.
            conn_id: 910_000,
            name: PathBuf::from(name),
            kind,
            atime: SystemTime::UNIX_EPOCH,
            last_modified: SystemTime::UNIX_EPOCH,
            last_metadata_changed: SystemTime::UNIX_EPOCH,
            creation_time: SystemTime::UNIX_EPOCH,
            size,
            perm: 0,
            clip_data_id: 0,
        }
    }

    fn paste_task_handle(target_dir: PathBuf, files: Vec<FileDescription>) -> PasteTaskHandle {
        PasteTaskHandle {
            progress: PasteTaskProgress {
                list_index: -1,
                first_stream_id: 0,
                offset: 0,
                total_size: files.iter().map(|file| file.size).sum(),
                current_size: 0,
                last_sent_time: Instant::now(),
                download_file_index: PasteTask::INVALID_FILE_INDEX,
                download_file_size: 0,
                download_file_path: String::new(),
                download_file_current_size: 0,
                file_handle: None,
                finder_progress: None,
                error: None,
                failure_notified: false,
                is_canceled: false,
            },
            target_dir,
            files,
            pasted: vec![],
        }
    }

    #[test]
    fn only_what_lies_in_the_target_folder_is_selected_by_its_final_name() {
        let (_temp, target, _) = test_directories();
        std::fs::write(target.join("a.txt"), b"already here").unwrap();
        let files = vec![
            file_description("a.txt", FileType::File, 0),
            file_description("folder", FileType::Directory, 0),
            file_description("folder/inside.txt", FileType::File, 0),
            file_description("b.txt", FileType::File, 0),
        ];
        let mut task = paste_task_handle(target.clone(), files);
        task.update_next(0).unwrap();
        assert!(target.join("folder/inside.txt").exists());
        assert_eq!(task.pasted.len(), 3);
        assert!(task.pasted.iter().all(|p| p.exists() && p.parent() == Some(target.as_path())));
        assert!(!task.pasted.contains(&target.join("a.txt")), "that one was there before");
        assert_eq!(task.pasted[1..], [target.join("folder"), target.join("b.txt")]);
    }

    #[test]
    fn finder_progress_completes_single_response_transfer() {
        let (_temp, target, _) = test_directories();
        let data = b"single response";
        let file = file_description("small.txt", FileType::File, data.len() as u64);
        let mut task = paste_task_handle(target.clone(), vec![file]);
        task.update_next(0).unwrap();
        let download_path = PathBuf::from(&task.progress.download_file_path);
        let progress = task.progress.finder_progress.as_ref().unwrap().clone();
        assert_eq!(unsafe { progress.completedUnitCount() }, 0);

        task.handle_file_contents_response(FileContentsResponse {
            conn_id: 0,
            msg_flags: 1,
            stream_id: 0,
            requested_data: data.to_vec(),
        })
        .unwrap();

        unsafe {
            assert_eq!(progress.totalUnitCount(), data.len() as i64);
            assert_eq!(progress.completedUnitCount(), progress.totalUnitCount());
            assert!(progress.isFinished());
        }
        assert!(task.progress.finder_progress.is_none());
        assert!(task.progress.file_handle.is_none());
        assert!(task.is_finished());
        assert!(task.progress.error.is_none());
        assert!(!download_path.exists());
        assert_eq!(std::fs::read(target.join("small.txt")).unwrap(), data);
    }

    #[test]
    fn finder_progress_reports_bytes_below_one_percent() {
        let (_temp, target, _) = test_directories();
        let size = u32::MAX as u64 + 1;
        let file = file_description("large.bin", FileType::File, size);
        let mut task = paste_task_handle(target, vec![file]);
        task.update_next(0).unwrap();
        task.handle_file_contents_response(FileContentsResponse {
            conn_id: 0,
            msg_flags: 1,
            stream_id: 0,
            requested_data: vec![1],
        })
        .unwrap();

        let progress = task.progress.finder_progress.as_ref().unwrap();
        unsafe {
            assert_eq!(progress.totalUnitCount(), size as i64);
            assert_eq!(progress.completedUnitCount(), 1);
        }
        task.on_cancelled();
        assert!(task.progress.finder_progress.is_none());
        assert!(!Path::new(&task.progress.download_file_path).exists());
    }

    fn next_message(conn_id: i32) -> ClipboardFile {
        let rx = crate::get_rx_cliprdr_server(conn_id);
        for _ in 0..200 {
            if let Ok(msg) = rx.try_lock().unwrap().try_recv() {
                return msg;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("no message for conn {conn_id}");
    }

    #[test]
    fn late_block_is_kept_and_stale_block_is_ignored() {
        let (_temp, target, _) = test_directories();
        let conn_id = 910_001;
        crate::get_rx_cliprdr_server(conn_id);
        let (tx, rx) = std::sync::mpsc::channel();
        let mut task = PasteTask::new(rx);
        let content: Vec<u8> = (0..REQUEST_SIZE + 5).map(|i| (i % 251) as u8).collect();
        let mut file = file_description("slow.bin", FileType::File, content.len() as u64);
        file.conn_id = conn_id;
        task.start(target.clone(), vec![file]);

        let mut offset = 0usize;
        while offset < content.len() {
            let ClipboardFile::FileContentsRequest {
                stream_id,
                n_position_low,
                cb_requested,
                ..
            } = next_message(conn_id)
            else {
                panic!("unexpected message");
            };
            assert_eq!(n_position_low as usize, offset);
            let respond = |stream_id, requested_data| {
                tx.send(FileContentsResponse {
                    conn_id,
                    msg_flags: 1,
                    stream_id,
                    requested_data,
                })
                .unwrap()
            };
            // Left over from an earlier task.
            respond(stream_id - 1, vec![0xff; 16]);
            if offset == 0 {
                // Longer than the old limit of 5 s.
                thread::sleep(Duration::from_millis(6_000));
                assert!(!task.is_finished());
            }
            let end = offset + cb_requested as usize;
            respond(stream_id, content[offset..end].to_vec());
            offset = end;
        }
        for _ in 0..200 {
            if target.join("slow.bin").exists() {
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(std::fs::read(target.join("slow.bin")).unwrap(), content);
        crate::remove_channel_by_conn_id(conn_id);
    }

    #[test]
    fn failure_is_reported_once_and_disconnect_ends_the_task() {
        let (_temp, target, _) = test_directories();
        let conn_id = 910_002;
        crate::get_rx_cliprdr_server(conn_id);
        let mut file = file_description("lost.bin", FileType::File, 10);
        file.conn_id = conn_id;
        let mut task = paste_task_handle(target.clone(), vec![file]);
        task.update_next(0).unwrap();
        let download_path = PathBuf::from(&task.progress.download_file_path);
        assert!(!task.check_receive_timemout());

        task.progress.last_sent_time = Instant::now()
            .checked_sub(RECEIVE_WAIT_TIMEOUT + Duration::from_secs(1))
            .unwrap();
        assert!(task.check_receive_timemout());
        task.on_finished();
        task.on_finished();
        assert!(!download_path.exists());
        assert!(matches!(
            next_message(conn_id),
            ClipboardFile::NotifyCallback { text, .. } if text == "qc-paste-failed"
        ));
        let rx = crate::get_rx_cliprdr_server(conn_id);
        assert!(rx.try_lock().unwrap().try_recv().is_err());

        let mut file = file_description("gone.bin", FileType::File, 10);
        file.conn_id = conn_id;
        let mut task = paste_task_handle(target, vec![file]);
        task.update_next(0).unwrap();
        crate::remove_channel_by_conn_id(conn_id);
        assert!(task.check_receive_timemout());
    }

    #[test]
    fn validates_all_paths_before_creating_files() {
        let (_temp, target, outside) = test_directories();
        symlink(&outside, target.join("link")).unwrap();

        let files = vec![
            file_description("created.txt", FileType::File, 0),
            file_description("link/escaped", FileType::Directory, 0),
        ];
        let mut task = paste_task_handle(target.clone(), files);

        assert!(matches!(
            task.validate_paths().and_then(|_| task.update_next(0)),
            Err(CliprdrError::InvalidRequest { .. })
        ));
        assert!(!target.join("created.txt").exists());
        assert!(!outside.join("escaped").exists());
    }

    #[test]
    fn final_path_validation_failure_marks_task_failed_and_removes_download() {
        let (_temp, target, outside) = test_directories();

        let download_path = target.join("file.rddownload");
        let download_file = create_new_file(&download_path).unwrap();
        let files = vec![file_description("link/file.txt", FileType::File, 1)];
        let mut task = paste_task_handle(target.clone(), files);
        task.progress.list_index = 1;
        task.progress.current_size = 1;
        task.progress.download_file_index = 0;
        task.progress.download_file_size = 1;
        task.progress.download_file_path = download_path.to_string_lossy().to_string();
        task.progress.download_file_current_size = 1;
        task.progress.file_handle = Some(BufWriter::new(download_file));
        symlink(&outside, target.join("link")).unwrap();

        task.on_finished();

        assert!(matches!(
            task.progress.error,
            Some(CliprdrError::InvalidRequest { .. })
        ));
        assert!(!download_path.exists());
        assert!(!outside.join("file.txt").exists());
    }
}
