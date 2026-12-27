//! `POST /v1/jobs/{id}` — run **one attempt** of a scheduled job for an external clock
//! (`lav --serve-jobs`; spec: lvz-matrix-infra `LAV-JOBS-ROUTE-SPEC.md`).
//!
//! The caller owns the clock, the lease and the retry chain; this route owns nothing durable.
//! Request `{"scheduled_minute", "idempotency_key", "attempt"}`; the answer is an SSE stream:
//! at most one `event: waiting` (`{"job","body"}`), then exactly one terminal `event: report`
//! (`{"job","ok","body","attempt","retry_in_s","gave_up","images","replayed"}`, plus `silent: true`
//! when the job is logs-only, and `image` when the attempt carried a JPEG) or `event: error`
//! (`{"error"}`), with a keep-alive comment every 15 s. When `silent` is true the caller must
//! not post the body to Matrix.
//!
//! Idempotency is in memory (lost on restart, which the caller's fenced receipt covers): a key
//! that is still running answers 409, a finished key replays its terminal event with
//! `replayed: true`. The attempt runs on its own task, so a dropped stream does not cancel it;
//! the configured jobs timeout still ends the task and the SSE body. One attempt per job at a
//! time (409 `in_progress` for a second key while one runs).
use std::collections::HashMap;
use std::convert::Infallible;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use async_trait::async_trait;
use axum::{
    body::Bytes,
    extract::{Path, State},
    http::StatusCode,
    response::{
        sse::{Event as SseEvent, KeepAlive, Sse},
        IntoResponse, Response,
    },
    routing::post,
    Json, Router,
};
use futures::stream::{self, StreamExt};
use futures::FutureExt;
use serde::{Deserialize, Serialize};

/// Finished keys kept for replay, at most.
pub const MAX_ENTRIES: usize = 1024;
/// How long a finished key is replayable.
pub const ENTRY_TTL: Duration = Duration::from_secs(24 * 3600);
/// Oldest `scheduled_minute` accepted, relative to now.
pub const MAX_AGE_SECS: u64 = 6 * 3600;
/// Default hard cap on one attempt when the caller does not set one. Matches `--jobs-timeout`.
pub const DEFAULT_JOBS_TIMEOUT_SECS: u64 = 1800;
/// Extra time after the configured cap before the HTTP stream itself ends. The runner's own
/// timer is the cap; this grace lets that report win, and still closes the socket if `run`
/// never returns.
const STREAM_GRACE: Duration = Duration::from_secs(1);

/// The request body.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct JobRequest {
    /// The cron slot being run: unix seconds, a multiple of 60.
    pub scheduled_minute: u64,
    /// Caller's key for this attempt (convention `{bot}:{job}:{minute}:{attempt}`).
    pub idempotency_key: String,
    /// 1-based attempt number within the caller's retry chain.
    pub attempt: u32,
}

/// Why a request is refused before anything runs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum JobRejection {
    /// No such job id (404).
    UnknownJob,
    /// 422 with a machine code (`not_a_slot`, `bad_attempt`, …) and a human message.
    Invalid(&'static str, String),
}

/// The verdict of one attempt.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct JobReport {
    /// Whether the attempt succeeded.
    pub ok: bool,
    /// The preformatted report text.
    pub body: String,
    /// The attempt number.
    pub attempt: u32,
    /// Seconds before the caller's next attempt; `None` = do not retry.
    pub retry_in_s: Option<u64>,
    /// The chain is exhausted.
    pub gave_up: bool,
    /// How many images the terminal result carried.
    pub images: usize,
    /// First JPEG from the terminal result. The caller uploads it and sends
    /// `m.image`. Absent when the attempt had no JPEG. `images` stays the count.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<ReportImage>,
    /// When true, the attempt ran and was logged, but the caller must not post the
    /// body (or any waiting line) to Matrix. Defaults to false so a stored report
    /// that lacks the field still deserializes. Omitted from JSON when false so
    /// existing callers that match the previous report shape keep working.
    #[serde(default, skip_serializing_if = "is_false")]
    pub silent: bool,
}

fn is_false(flag: &bool) -> bool {
    !*flag
}

/// One JPEG a job attempt wants posted as Matrix `m.image`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReportImage {
    /// Filename, also the `m.image` body.
    pub filename: String,
    /// MIME type, `image/jpeg` or `image/jpg`.
    pub media_type: String,
    /// Base64 payload. Not a sliced prefix.
    pub data_base64: String,
}

/// Why a JPEG was not attached to a [`JobReport`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReportImageError {
    /// Base64 longer than [`lvz_protocol::MAX_TOOL_IMAGE_BASE64`]. The payload is not sliced.
    TooLarge {
        /// Length of `data_base64` in bytes.
        len: usize,
    },
}

impl std::fmt::Display for ReportImageError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::TooLarge { len } => write!(
                f,
                "image base64 is {len} bytes, over the {} byte limit",
                lvz_protocol::MAX_TOOL_IMAGE_BASE64
            ),
        }
    }
}

impl std::error::Error for ReportImageError {}

impl ReportImage {
    /// Build a report image, or [`ReportImageError::TooLarge`] when `data_base64` exceeds
    /// [`lvz_protocol::MAX_TOOL_IMAGE_BASE64`]. The string is not sliced.
    pub fn try_new(
        filename: impl Into<String>,
        media_type: impl Into<String>,
        data_base64: impl Into<String>,
    ) -> Result<Self, ReportImageError> {
        let image = Self {
            filename: filename.into(),
            media_type: media_type.into(),
            data_base64: data_base64.into(),
        };
        image.check()?;
        Ok(image)
    }

    fn check(&self) -> Result<(), ReportImageError> {
        if self.data_base64.len() > lvz_protocol::MAX_TOOL_IMAGE_BASE64 {
            Err(ReportImageError::TooLarge {
                len: self.data_base64.len(),
            })
        } else {
            Ok(())
        }
    }
}

impl JobReport {
    /// `Ok(())` when [`JobReport::image`] is absent or within the tool-image cap.
    pub fn check_image(&self) -> Result<(), ReportImageError> {
        match &self.image {
            Some(image) => image.check(),
            None => Ok(()),
        }
    }
}

/// The first JPEG in `images` (`image/jpeg` or `image/jpg`), named `{job}.jpg`.
///
/// `Ok(None)` when there is no JPEG. [`ReportImageError::TooLarge`] when that first JPEG's
/// base64 exceeds [`lvz_protocol::MAX_TOOL_IMAGE_BASE64`]; a later smaller JPEG is not used.
pub fn first_report_jpeg(
    job: &str,
    images: &[lvz_protocol::ToolImage],
) -> Result<Option<ReportImage>, ReportImageError> {
    let Some(image) = images.iter().find(|image| is_jpeg(&image.media_type)) else {
        return Ok(None);
    };
    ReportImage::try_new(
        format!("{job}.jpg"),
        image.media_type.clone(),
        image.data.clone(),
    )
    .map(Some)
}

fn is_jpeg(media_type: &str) -> bool {
    let media_type = media_type.trim();
    media_type.eq_ignore_ascii_case("image/jpeg") || media_type.eq_ignore_ascii_case("image/jpg")
}

fn admit_report(report: JobReport) -> Terminal {
    match report.check_image() {
        Ok(()) => Terminal::Report(report),
        Err(err) => Terminal::Error(err.to_string()),
    }
}

/// What runs the attempt (implemented by `lavoisier` over `lvz-schedule`).
#[async_trait]
pub trait JobRunner: Send + Sync + 'static {
    /// Job-specific checks: known id, `scheduled_minute` is a cron slot, `attempt` in range.
    fn validate(&self, job: &str, req: &JobRequest) -> Result<(), JobRejection>;
    /// Run one attempt to its verdict. `waiting` gets the `⏳` line if work is accepted.
    /// `Err` = the attempt could not run at all (reported as `event: error`).
    async fn run(
        &self,
        job: &str,
        req: &JobRequest,
        waiting: Box<dyn FnMut(String) + Send>,
    ) -> Result<JobReport, String>;

    /// Cancel the real work of a running attempt. The default does nothing.
    async fn cancel(&self, _job: &str, _key: &str) {}
}

#[derive(Clone)]
enum Terminal {
    Report(JobReport),
    Error(String),
}

struct Entry {
    job: String,
    done: Option<Terminal>,
    /// Set when a persisted `running` row is read back after a restart.
    lost: bool,
    waiting: Option<String>,
    at: Instant,
}

pub(crate) struct JobsState {
    runner: Arc<dyn JobRunner>,
    entries: Mutex<HashMap<String, Entry>>,
    dir: Option<std::path::PathBuf>,
    /// Configured attempt cap. The socket closes [`STREAM_GRACE`] after this.
    timeout: Duration,
}

enum Frame {
    Event(SseEvent),
    /// Yield this event and then end the body, even if a stuck task still holds a sender.
    Terminal(SseEvent),
}

/// The route, unguarded; `router_with` puts it behind the API-key guard.
///
/// `dir` persists attempts. A `running` row read back at startup is `lost`.
pub(crate) fn router(
    runner: Arc<dyn JobRunner>,
    dir: Option<std::path::PathBuf>,
    timeout: Duration,
) -> Router {
    let mut entries = HashMap::new();
    if let Some(dir) = &dir {
        for (key, entry) in load_attempts(dir) {
            entries.insert(key, entry);
        }
    }
    let state = Arc::new(JobsState {
        runner,
        entries: Mutex::new(entries),
        dir,
        timeout,
    });
    Router::new()
        .route("/v1/jobs/{id}", post(post_job))
        .route(
            "/v1/jobs/{id}/attempts/{key}",
            axum::routing::get(get_attempt).delete(delete_attempt),
        )
        .with_state(state)
}

fn reject(status: StatusCode, code: &str, message: &str) -> Response {
    (
        status,
        Json(serde_json::json!({ "error": code, "message": message })),
    )
        .into_response()
}

fn key_ok(k: &str) -> bool {
    (1..=128).contains(&k.len())
        && k.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._:@#-".contains(&b))
}

fn terminal_event(job: &str, t: &Terminal, replayed: bool) -> SseEvent {
    match t {
        Terminal::Report(r) => {
            let mut v = serde_json::to_value(r).unwrap_or_default();
            v["job"] = job.into();
            v["replayed"] = replayed.into();
            SseEvent::default().event("report").data(v.to_string())
        }
        Terminal::Error(e) => SseEvent::default()
            .event("error")
            .data(serde_json::json!({ "error": e }).to_string()),
    }
}

fn timeout_error(timeout: Duration) -> SseEvent {
    let message = format!(
        "attempt did not finish within the jobs timeout ({}s)",
        timeout.as_secs()
    );
    SseEvent::default()
        .event("error")
        .data(serde_json::json!({ "error": message }).to_string())
}

fn sse(rx: tokio::sync::mpsc::UnboundedReceiver<Frame>, timeout: Duration) -> Response {
    // Polled on the connection task, not the attempt task. A tool that blocks a worker
    // without yielding cannot postpone this deadline.
    let deadline = tokio::time::Instant::now()
        + timeout
            .saturating_add(STREAM_GRACE)
            .saturating_add(STREAM_GRACE);
    let s = stream::unfold(Some(rx), move |rx| async move {
        let mut rx = rx?;
        let sleep = tokio::time::sleep_until(deadline);
        tokio::pin!(sleep);
        tokio::select! {
            biased;
            maybe = rx.recv() => match maybe {
                Some(Frame::Event(event)) => Some((Ok::<_, Infallible>(event), Some(rx))),
                Some(Frame::Terminal(event)) => Some((Ok(event), None)),
                None => None,
            },
            _ = &mut sleep => Some((Ok(timeout_error(timeout)), None)),
        }
    });
    Sse::new(s.boxed())
        .keep_alive(KeepAlive::new().interval(Duration::from_secs(15)))
        .into_response()
}

fn respond_async(headers: &axum::http::HeaderMap) -> bool {
    headers
        .get("prefer")
        .and_then(|value| value.to_str().ok())
        .is_some_and(|value| value.to_ascii_lowercase().contains("respond-async"))
}

async fn post_job(
    Path(id): Path<String>,
    State(st): State<Arc<JobsState>>,
    headers: axum::http::HeaderMap,
    body: Bytes,
) -> Response {
    let req: JobRequest = match serde_json::from_slice(&body) {
        Ok(r) => r,
        Err(e) => return reject(StatusCode::UNPROCESSABLE_ENTITY, "bad_body", &e.to_string()),
    };
    if !key_ok(&req.idempotency_key) {
        let m = "idempotency_key: 1-128 chars of [A-Za-z0-9._:@#-]";
        return reject(StatusCode::UNPROCESSABLE_ENTITY, "bad_key", m);
    }
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let m = req.scheduled_minute;
    if !m.is_multiple_of(60) {
        let msg = "scheduled_minute must be a multiple of 60";
        return reject(StatusCode::UNPROCESSABLE_ENTITY, "not_a_slot", msg);
    }
    if m > now + 60 || m + MAX_AGE_SECS < now {
        let msg = "scheduled_minute is in the future or older than 6 h";
        return reject(StatusCode::UNPROCESSABLE_ENTITY, "stale", msg);
    }
    match st.runner.validate(&id, &req) {
        Ok(()) => {}
        Err(JobRejection::UnknownJob) => {
            return reject(
                StatusCode::NOT_FOUND,
                "unknown_job",
                &format!("no job {id}"),
            )
        }
        Err(JobRejection::Invalid(code, msg)) => {
            return reject(StatusCode::UNPROCESSABLE_ENTITY, code, &msg)
        }
    }

    let async_ack = respond_async(&headers);
    let timeout = st.timeout;
    let (tx, rx) = tokio::sync::mpsc::unbounded_channel();
    {
        let mut map = lock_entries(&st);
        map.retain(|_, e| e.done.is_none() || e.at.elapsed() < ENTRY_TTL);
        if let Some(e) = map.get(&req.idempotency_key) {
            if e.job != id {
                let msg = "idempotency_key already used for another job";
                return reject(StatusCode::UNPROCESSABLE_ENTITY, "bad_key", msg);
            }
            return match &e.done {
                None => reject(StatusCode::CONFLICT, "in_progress", "this key is running"),
                Some(t) => {
                    let _ = tx.send(Frame::Terminal(terminal_event(&id, t, true)));
                    drop(tx);
                    sse(rx, timeout)
                }
            };
        }
        if map.values().any(|e| e.job == id && e.done.is_none()) {
            let msg = "another attempt of this job is running";
            return reject(StatusCode::CONFLICT, "in_progress", msg);
        }
        while map.len() >= MAX_ENTRIES {
            let oldest = map
                .iter()
                .filter(|(_, e)| e.done.is_some())
                .min_by_key(|(_, e)| e.at)
                .map(|(k, _)| k.clone());
            match oldest {
                Some(k) => map.remove(&k),
                None => break,
            };
        }
        map.insert(
            req.idempotency_key.clone(),
            Entry {
                job: id.clone(),
                done: None,
                lost: false,
                waiting: None,
                at: Instant::now(),
            },
        );
    }
    // File IO stays off the map lock. `save_attempt` locks again; calling it while this
    // guard was held deadlocked the worker (`Mutex` is not reentrant) before any byte
    // was written, and on a current-thread runtime that wedged the whole listener.
    save_attempt(&st, &req.idempotency_key);

    // A dropped stream does not cancel the attempt. The cap still ends it, from a task
    // that is not the one inside `run`, so a stuck tool cannot postpone the terminal event.
    let status_key = req.idempotency_key.clone();
    let status_job = id.clone();
    tokio::spawn(async move {
        let wtx = tx.clone();
        let wjob = id.clone();
        let wst = Arc::clone(&st);
        let wkey = req.idempotency_key.clone();
        let mut sent = false;
        let waiting = Box::new(move |body: String| {
            if let Ok(mut map) = wst.entries.lock() {
                if let Some(entry) = map.get_mut(&wkey) {
                    if entry.waiting.is_none() {
                        entry.waiting = Some(body.clone());
                    }
                }
            }
            if !std::mem::replace(&mut sent, true) {
                let d = serde_json::json!({ "job": wjob, "body": body }).to_string();
                let _ = wtx.send(Frame::Event(SseEvent::default().event("waiting").data(d)));
            }
        });
        let run_st = Arc::clone(&st);
        let run_id = id.clone();
        let run_req = req.clone();
        let mut child = tokio::spawn(async move {
            let run = run_st.runner.run(&run_id, &run_req, waiting);
            match std::panic::AssertUnwindSafe(run).catch_unwind().await {
                Ok(Ok(r)) => admit_report(r),
                Ok(Err(e)) => Terminal::Error(e),
                Err(_) => Terminal::Error("job attempt panicked".into()),
            }
        });
        let t = tokio::select! {
            joined = &mut child => match joined {
                Ok(t) => t,
                Err(_) => Terminal::Error("job attempt panicked".into()),
            },
            _ = tokio::time::sleep(timeout.saturating_add(STREAM_GRACE)) => {
                child.abort();
                Terminal::Error(format!(
                    "attempt did not finish within the jobs timeout ({}s)",
                    timeout.as_secs()
                ))
            }
        };
        {
            let mut map = lock_entries(&st);
            if let Some(entry) = map.get_mut(&req.idempotency_key) {
                if entry.done.is_none() {
                    entry.done = Some(t.clone());
                    entry.at = Instant::now();
                }
            }
        }
        save_attempt(&st, &req.idempotency_key);
        let _ = tx.send(Frame::Terminal(terminal_event(&id, &t, false)));
    });
    if async_ack {
        let status_url = format!("/v1/jobs/{status_job}/attempts/{status_key}");
        return (
            StatusCode::ACCEPTED,
            Json(serde_json::json!({
                "attempt": status_key,
                "status_url": status_url,
            })),
        )
            .into_response();
    }
    sse(rx, timeout)
}

fn lock_entries(st: &JobsState) -> std::sync::MutexGuard<'_, HashMap<String, Entry>> {
    match st.entries.lock() {
        Ok(map) => map,
        Err(err) => err.into_inner(),
    }
}

async fn get_attempt(
    Path((id, key)): Path<(String, String)>,
    State(st): State<Arc<JobsState>>,
) -> Response {
    let map = match st.entries.lock() {
        Ok(map) => map,
        Err(err) => err.into_inner(),
    };
    let Some(entry) = map.get(&key) else {
        return reject(StatusCode::NOT_FOUND, "unknown_attempt", "no such attempt");
    };
    if entry.job != id {
        return reject(StatusCode::NOT_FOUND, "unknown_attempt", "no such attempt");
    }
    let state = if entry.lost {
        "lost"
    } else {
        match &entry.done {
            None => "running",
            Some(Terminal::Report(report)) if report.ok => "done",
            Some(_) => "failed",
        }
    };
    let report = match &entry.done {
        Some(Terminal::Report(report)) => serde_json::to_value(report).unwrap_or_default(),
        _ => serde_json::Value::Null,
    };
    Json(serde_json::json!({
        "state": state,
        "report": report,
        "waiting": entry.waiting,
    }))
    .into_response()
}

async fn delete_attempt(
    Path((id, key)): Path<(String, String)>,
    State(st): State<Arc<JobsState>>,
) -> StatusCode {
    st.runner.cancel(&id, &key).await;
    StatusCode::NO_CONTENT
}

fn save_attempt(st: &JobsState, key: &str) {
    let Some(dir) = st.dir.clone() else {
        return;
    };
    let record = {
        let map = match st.entries.lock() {
            Ok(map) => map,
            Err(err) => err.into_inner(),
        };
        let Some(entry) = map.get(key) else {
            return;
        };
        let state = if entry.lost {
            "lost"
        } else if entry.done.is_none() {
            "running"
        } else {
            "terminal"
        };
        serde_json::json!({
            "job": entry.job,
            "state": state,
            "waiting": entry.waiting,
            "done": match &entry.done {
                Some(Terminal::Report(report)) => serde_json::to_value(report).unwrap_or(serde_json::Value::Null),
                Some(Terminal::Error(text)) => serde_json::json!({ "error": text }),
                None => serde_json::Value::Null,
            },
        })
    };
    let _ = write_attempt(&dir, key, &record.to_string());
}

fn write_attempt(dir: &std::path::Path, key: &str, body: &str) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    let path = dir.join(key);
    let tmp = dir.join(format!(".{key}.tmp"));
    let mut file = std::fs::File::create(&tmp)?;
    std::io::Write::write_all(&mut file, body.as_bytes())?;
    file.sync_all()?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

fn load_attempts(dir: &std::path::Path) -> Vec<(String, Entry)> {
    let Ok(read) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for item in read.flatten() {
        let Some(name) = item.file_name().to_str().map(str::to_string) else {
            continue;
        };
        if name.starts_with('.') {
            continue;
        }
        let Ok(bytes) = std::fs::read(item.path()) else {
            continue;
        };
        let Ok(value) = serde_json::from_slice::<serde_json::Value>(&bytes) else {
            continue;
        };
        let Some(job) = value.get("job").and_then(|v| v.as_str()) else {
            continue;
        };
        let state = value.get("state").and_then(|v| v.as_str()).unwrap_or("");
        let done = match value.get("done") {
            Some(done) if done.get("error").and_then(|v| v.as_str()).is_some() => Some(
                Terminal::Error(done["error"].as_str().unwrap_or("").to_string()),
            ),
            Some(done) if done.get("ok").is_some() => {
                serde_json::from_value(done.clone()).ok().map(admit_report)
            }
            _ => None,
        };
        let lost = state == "running";
        if !lost && done.is_none() {
            continue;
        }
        out.push((
            name,
            Entry {
                job: job.to_string(),
                done,
                lost,
                waiting: value
                    .get("waiting")
                    .and_then(|v| v.as_str())
                    .map(str::to_string),
                at: Instant::now(),
            },
        ));
    }
    out
}

#[cfg(test)]
mod report_image_tests {
    use super::*;
    use lvz_protocol::ToolImage;

    fn jpeg(media_type: &str, data: &str) -> ToolImage {
        ToolImage {
            media_type: media_type.into(),
            data: data.into(),
        }
    }

    fn report(image: Option<ReportImage>) -> JobReport {
        JobReport {
            ok: true,
            body: "ok".into(),
            attempt: 1,
            retry_in_s: None,
            gave_up: false,
            images: usize::from(image.is_some()),
            image,
            silent: false,
        }
    }

    #[test]
    fn serialises_without_image_and_reads_an_old_report() {
        let value = serde_json::to_value(report(None)).unwrap();
        assert!(value.get("image").is_none(), "{value}");
        let old = serde_json::json!({
            "ok": true,
            "body": "ok",
            "attempt": 1,
            "retry_in_s": null,
            "gave_up": false,
            "images": 0
        });
        let parsed: JobReport = serde_json::from_value(old).unwrap();
        assert_eq!(parsed, report(None));
        assert!(!parsed.silent);
    }

    #[test]
    fn serialises_with_image() {
        let image = ReportImage::try_new("wake.jpg", "image/jpeg", "abcd").unwrap();
        let value = serde_json::to_value(report(Some(image.clone()))).unwrap();
        assert_eq!(
            value["image"],
            serde_json::json!({
                "filename": "wake.jpg",
                "media_type": "image/jpeg",
                "data_base64": "abcd"
            })
        );
        let parsed: JobReport = serde_json::from_value(value).unwrap();
        assert_eq!(parsed.image, Some(image));
    }

    #[test]
    fn first_jpeg_skips_a_leading_png_and_keeps_the_tool_media_type() {
        let images = vec![
            jpeg("image/png", "png-bytes"),
            jpeg("image/jpg", "first"),
            jpeg("image/jpeg", "second"),
        ];
        let got = first_report_jpeg("wake", &images).unwrap();
        assert_eq!(
            got,
            Some(ReportImage {
                filename: "wake.jpg".into(),
                media_type: "image/jpg".into(),
                data_base64: "first".into(),
            })
        );
        assert_eq!(first_report_jpeg("wake", &[]).unwrap(), None);
        assert_eq!(
            first_report_jpeg("wake", &[jpeg("image/png", "only")]).unwrap(),
            None
        );
    }

    #[test]
    fn first_jpeg_over_the_cap_is_a_typed_error_and_is_not_sliced() {
        let huge = "a".repeat(lvz_protocol::MAX_TOOL_IMAGE_BASE64 + 1);
        let images = vec![
            jpeg("image/png", &huge),
            jpeg("image/jpeg", &huge),
            jpeg("image/jpeg", "small"),
        ];
        let err = first_report_jpeg("wake", &images).unwrap_err();
        assert_eq!(
            err,
            ReportImageError::TooLarge {
                len: lvz_protocol::MAX_TOOL_IMAGE_BASE64 + 1
            }
        );
        let message = err.to_string();
        assert!(message.contains(&(lvz_protocol::MAX_TOOL_IMAGE_BASE64 + 1).to_string()));
        assert!(
            !message.contains(&huge),
            "the error names the length and does not carry a sliced payload"
        );
        let direct = ReportImage {
            filename: "wake.jpg".into(),
            media_type: "image/jpeg".into(),
            data_base64: huge,
        };
        assert_eq!(
            direct.check(),
            Err(ReportImageError::TooLarge {
                len: lvz_protocol::MAX_TOOL_IMAGE_BASE64 + 1
            })
        );
    }
}
