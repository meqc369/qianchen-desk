//! Qianchen Desk: files copied on one remote computer and pasted on another one. This Mac passes
//! the questions and answers on between the two sessions and keeps nothing of the files.
use crate::{platform::unix::filetype::file_list_id, send_data, ClipboardFile};
use hbb_common::log;
use std::{
    collections::{HashMap, VecDeque},
    sync::Mutex,
    time::{Duration, Instant},
};

const RESPONSE_FAIL: i32 = 0x2;
/// Stream ids of requests passed on start here; pastes on this Mac count up from 1.
const FIRST_STREAM_ID: i32 = 0x4000_0000;
/// Nobody waits longer than this for an answer.
const ANSWER_TIMEOUT: Duration = Duration::from_secs(60);

struct Stream {
    source: i32,
    asker: i32,
    id: i32, // the asker's own
    waiting: bool,
}

#[derive(Default)]
struct Relay {
    /// The session whose files the others were offered last, None: files of this Mac.
    source: Option<i32>,
    /// Who asked a source for its file list, oldest first (None: this Mac). The answers carry
    /// no id, but come in order.
    asked: HashMap<i32, VecDeque<(Option<i32>, Instant)>>,
    /// (asker, list id) -> source, so a paste goes on after something else was copied.
    lists: HashMap<(i32, i32), i32>,
    streams: HashMap<i32, Stream>,
    /// (source, asker, the asker's stream id) -> key of `streams`.
    stream_ids: HashMap<(i32, i32, i32), i32>,
}

lazy_static::lazy_static! {
    static ref RELAY: Mutex<Relay> = Default::default();
}

fn list_failed() -> ClipboardFile {
    ClipboardFile::FormatDataResponse {
        msg_flags: RESPONSE_FAIL,
        format_data: vec![],
    }
}

fn contents_failed(stream_id: i32) -> ClipboardFile {
    ClipboardFile::FileContentsResponse {
        msg_flags: RESPONSE_FAIL,
        stream_id,
        requested_data: vec![],
    }
}

/// The other sessions are about to be offered the files copied on `source`.
pub fn offer(source: i32) {
    RELAY.lock().unwrap().source = Some(source);
}

/// Files were copied on this Mac, the sessions are offered those.
pub fn end() {
    RELAY.lock().unwrap().source = None;
}

/// A paste on this Mac asks `source` for its file list.
pub(super) fn ask_for_list(source: i32, request: ClipboardFile) -> Result<(), crate::CliprdrError> {
    RELAY.lock().unwrap().ask(source, None, request)
}

/// A message from a session. Returned if it is meant for this Mac. `allowed`: the session may
/// have files of the others (file paste is on, not view only, the setting is on).
pub fn from_peer(conn_id: i32, allowed: bool, clip: ClipboardFile) -> Option<ClipboardFile> {
    RELAY.lock().unwrap().from_peer(conn_id, allowed, clip)
}

/// A session ended: whoever waits for it is told, not left waiting.
pub(crate) fn closed(conn_id: i32) {
    RELAY.lock().unwrap().closed(conn_id);
}

impl Relay {
    fn ask(
        &mut self,
        source: i32,
        asker: Option<i32>,
        request: ClipboardFile,
    ) -> Result<(), crate::CliprdrError> {
        send_data(source, request)?;
        self.asked
            .entry(source)
            .or_default()
            .push_back((asker, Instant::now()));
        Ok(())
    }

    fn next_asker(&mut self, source: i32) -> Option<i32> {
        let asked = self.asked.get_mut(&source)?;
        while let Some((asker, since)) = asked.pop_front() {
            if since.elapsed() < ANSWER_TIMEOUT {
                return asker;
            }
        }
        None
    }

    fn from_peer(
        &mut self,
        conn_id: i32,
        allowed: bool,
        clip: ClipboardFile,
    ) -> Option<ClipboardFile> {
        match clip {
            ClipboardFile::FormatDataRequest { .. } => {
                let Some(source) = self.source.filter(|s| *s != conn_id) else {
                    return Some(clip);
                };
                if !allowed {
                    send_data(conn_id, list_failed()).ok();
                    return None;
                }
                if let Err(e) = self.ask(source, Some(conn_id), clip) {
                    log::error!("Files of another session are gone: {e}");
                    send_data(conn_id, list_failed()).ok();
                }
                None
            }
            ClipboardFile::FormatDataResponse {
                msg_flags,
                format_data,
            } => {
                let asker = self.next_asker(conn_id);
                if let Some(asker) = asker {
                    self.lists
                        .insert((asker, file_list_id(&format_data)), conn_id);
                }
                let clip = ClipboardFile::FormatDataResponse {
                    msg_flags,
                    format_data,
                };
                match asker {
                    Some(asker) => {
                        send_data(asker, clip).ok();
                        None
                    }
                    None => Some(clip),
                }
            }
            ClipboardFile::FileContentsRequest {
                stream_id: id,
                list_index,
                dw_flags,
                n_position_low,
                n_position_high,
                cb_requested,
                have_clip_data_id,
                clip_data_id,
            } => {
                let source = if have_clip_data_id {
                    self.lists.get(&(conn_id, clip_data_id)).copied()
                } else {
                    self.source.filter(|s| *s != conn_id)
                };
                let request = |stream_id| ClipboardFile::FileContentsRequest {
                    stream_id,
                    list_index,
                    dw_flags,
                    n_position_low,
                    n_position_high,
                    cb_requested,
                    have_clip_data_id,
                    clip_data_id,
                };
                let Some(source) = source else {
                    return Some(request(id));
                };
                if !allowed {
                    send_data(conn_id, contents_failed(id)).ok();
                    return None;
                }
                // The same id for the whole file: the source keeps it open under that id.
                let next = FIRST_STREAM_ID + self.streams.len() as i32;
                let stream_id = *self
                    .stream_ids
                    .entry((source, conn_id, id))
                    .or_insert(next);
                let sent = send_data(source, request(stream_id));
                self.streams.insert(
                    stream_id,
                    Stream {
                        source,
                        asker: conn_id,
                        id,
                        waiting: sent.is_ok(),
                    },
                );
                if let Err(e) = sent {
                    log::error!("Files of another session are gone: {e}");
                    send_data(conn_id, contents_failed(id)).ok();
                }
                None
            }
            ClipboardFile::FileContentsResponse {
                msg_flags,
                stream_id,
                requested_data,
            } => {
                let Some(stream) = self
                    .streams
                    .get_mut(&stream_id)
                    .filter(|s| s.source == conn_id)
                else {
                    return Some(ClipboardFile::FileContentsResponse {
                        msg_flags,
                        stream_id,
                        requested_data,
                    });
                };
                stream.waiting = false;
                let answer = ClipboardFile::FileContentsResponse {
                    msg_flags,
                    stream_id: stream.id,
                    requested_data,
                };
                send_data(stream.asker, answer).ok();
                None
            }
            _ => Some(clip),
        }
    }

    fn closed(&mut self, conn_id: i32) {
        // `source` stays: a paste of these files has to fail, not get older files of this Mac.
        for (asker, _) in self.asked.remove(&conn_id).unwrap_or_default() {
            if let Some(asker) = asker {
                send_data(asker, list_failed()).ok();
            }
        }
        // Entries stay, so stream ids are never used twice; later requests find the source gone.
        for s in self.streams.values_mut() {
            if s.source == conn_id && s.waiting {
                s.waiting = false;
                send_data(s.asker, contents_failed(s.id)).ok();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // The relay is one for the whole program.
    static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

    fn next(conn_id: i32) -> Option<ClipboardFile> {
        let rx = crate::get_rx_cliprdr_server(conn_id);
        let msg = rx.try_lock().unwrap().try_recv().ok();
        msg
    }

    fn open(ids: &[i32]) {
        for id in ids {
            crate::get_rx_cliprdr_server(*id);
        }
    }

    fn close(ids: &[i32]) {
        for id in ids {
            crate::remove_channel_by_conn_id(*id);
        }
        end();
    }

    fn list_request() -> ClipboardFile {
        ClipboardFile::FormatDataRequest {
            requested_format_id: 49334,
        }
    }

    fn list(data: &[u8]) -> ClipboardFile {
        ClipboardFile::FormatDataResponse {
            msg_flags: 1,
            format_data: data.to_vec(),
        }
    }

    fn contents_request(stream_id: i32, list: &[u8], pos: i32) -> ClipboardFile {
        ClipboardFile::FileContentsRequest {
            stream_id,
            list_index: 3,
            dw_flags: 2,
            n_position_low: pos,
            n_position_high: 0,
            cb_requested: 4,
            have_clip_data_id: true,
            clip_data_id: file_list_id(list),
        }
    }

    fn contents(stream_id: i32, data: &[u8]) -> ClipboardFile {
        ClipboardFile::FileContentsResponse {
            msg_flags: 1,
            stream_id,
            requested_data: data.to_vec(),
        }
    }

    fn passed_on(conn_id: i32) -> (i32, i32, i32) {
        match next(conn_id) {
            Some(ClipboardFile::FileContentsRequest {
                stream_id,
                list_index,
                n_position_low,
                ..
            }) => (stream_id, list_index, n_position_low),
            other => panic!("unexpected {other:?}"),
        }
    }

    fn answered(conn_id: i32) -> (i32, i32, Vec<u8>) {
        match next(conn_id) {
            Some(ClipboardFile::FileContentsResponse {
                msg_flags,
                stream_id,
                requested_data,
            }) => (msg_flags, stream_id, requested_data),
            other => panic!("unexpected {other:?}"),
        }
    }

    #[test]
    fn two_sessions_paste_the_files_of_a_third_at_the_same_time() {
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        let (a, b, c) = (920_001, 920_002, 920_003);
        open(&[a, b, c]);
        offer(a);
        // b, this Mac and c ask in this order; the answers find their way back.
        assert!(from_peer(b, true, list_request()).is_none());
        ask_for_list(a, list_request()).unwrap();
        assert!(from_peer(c, true, list_request()).is_none());
        for _ in 0..3 {
            assert!(matches!(
                next(a),
                Some(ClipboardFile::FormatDataRequest {
                    requested_format_id: 49334
                })
            ));
        }
        assert!(from_peer(a, true, list(b"files")).is_none());
        assert!(from_peer(a, true, list(b"files")).is_some(), "asked by this Mac");
        assert!(from_peer(a, true, list(b"files")).is_none());
        for id in [b, c] {
            assert!(
                matches!(next(id), Some(ClipboardFile::FormatDataResponse { msg_flags: 1, format_data }) if format_data == b"files")
            );
        }

        // Both use stream id 1, as does a paste on this Mac.
        assert!(from_peer(b, true, contents_request(1, b"files", 0)).is_none());
        assert!(from_peer(c, true, contents_request(1, b"files", 8)).is_none());
        let (sb, sc) = (passed_on(a), passed_on(a));
        assert_eq!((sb.1, sb.2, sc.1, sc.2), (3, 0, 3, 8));
        assert!(sb.0 != sc.0 && sb.0 >= FIRST_STREAM_ID && sc.0 >= FIRST_STREAM_ID);
        assert!(from_peer(a, true, contents(1, b"mine")).is_some());
        assert!(from_peer(a, true, contents(sc.0, b"for c")).is_none());
        assert!(from_peer(a, true, contents(sb.0, b"for b")).is_none());
        assert_eq!(answered(b), (1, 1, b"for b".to_vec()));
        assert_eq!(answered(c), (1, 1, b"for c".to_vec()));
        // The next part of the same file goes out under the same id.
        assert!(from_peer(b, true, contents_request(1, b"files", 4)).is_none());
        assert_eq!(passed_on(a), (sb.0, 3, 4));
        close(&[a, b, c]);
    }

    #[test]
    fn a_copy_on_this_mac_takes_over_but_a_running_paste_goes_on() {
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        let (a, b) = (920_011, 920_012);
        open(&[a, b]);
        assert!(from_peer(b, true, list_request()).is_some(), "nothing offered yet");
        offer(a);
        assert!(from_peer(b, true, list_request()).is_none());
        assert!(from_peer(a, true, list(b"old")).is_none());
        end();
        assert!(from_peer(b, true, list_request()).is_some());
        assert!(from_peer(b, true, contents_request(1, b"of this Mac", 0)).is_some());
        assert!(from_peer(b, true, contents_request(2, b"old", 0)).is_none());
        // A session cannot read a list it was not given.
        assert!(from_peer(920_013, true, contents_request(2, b"old", 0)).is_some());
        close(&[a, b]);
    }

    #[test]
    fn nobody_is_left_waiting_when_the_source_disconnects() {
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        let (a, b) = (920_021, 920_022);
        open(&[a, b]);
        offer(a);
        from_peer(b, true, list_request());
        from_peer(a, true, list(b"files"));
        next(b).unwrap();
        from_peer(b, true, contents_request(7, b"files", 0));
        from_peer(b, true, list_request());
        crate::remove_channel_by_conn_id(a);
        assert!(matches!(
            next(b),
            Some(ClipboardFile::FormatDataResponse { msg_flags: 2, .. })
        ));
        assert_eq!(answered(b), (2, 7, vec![]));
        assert!(next(b).is_none());
        // Asked again later: told at once, and never given files of this Mac instead.
        assert!(from_peer(b, true, list_request()).is_none());
        assert!(matches!(
            next(b),
            Some(ClipboardFile::FormatDataResponse { msg_flags: 2, .. })
        ));
        from_peer(b, true, contents_request(7, b"files", 0));
        assert_eq!(answered(b), (2, 7, vec![]));
        close(&[b]);
    }

    #[test]
    fn a_session_without_file_paste_gets_nothing_of_the_others() {
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        let (a, b) = (920_031, 920_032);
        open(&[a, b]);
        offer(a);
        assert!(from_peer(b, false, list_request()).is_none());
        assert!(matches!(
            next(b),
            Some(ClipboardFile::FormatDataResponse { msg_flags: 2, .. })
        ));
        // Switched off while a paste is running.
        from_peer(b, true, list_request());
        from_peer(a, true, list(b"files"));
        next(b).unwrap();
        next(a).unwrap();
        assert!(from_peer(b, false, contents_request(5, b"files", 0)).is_none());
        assert_eq!(answered(b), (2, 5, vec![]));
        assert!(next(a).is_none(), "the source was not even asked");
        close(&[a, b]);
    }
}
