//! `lvz-gw-http` — the HTTP/REST + WebSocket gateway (§7.2).
//!
//! A concrete [`Gateway`] that fronts the shared agent over HTTP. It depends only on
//! `lvz-protocol` (the [`Gateway`]/[`AgentHandle`] contracts + the normalised [`Event`]
//! stream) — never on a provider or on `lvz-agent`'s internals — so the same agent core
//! serves the CLI and this gateway unchanged (§6 invariant).
//!
//! Surface:
//! - `GET  /health`   — liveness probe.
//! - `POST /v1/turns` — submit one turn
//!   (`{ "session"?, "input", "sender"?, "allowed_tools"? }`), stream the resulting
//!   events back as **Server-Sent Events** (one JSON-encoded [`Event`] per `data:` frame).
//!   A turn with no usable `sender` is granted no tools. `allowed_tools` can only narrow
//!   the server policy. Every turn is submitted with an allowlist, never the full tool set.
//! - `GET  /v1/ws`    — a **WebSocket**: each text frame is the same turn JSON as
//!   `POST /v1/turns`, and the same tool policy applies. Events come back as JSON text
//!   frames; the socket stays open for further turns.
//! - `POST /v1/jobs/{id}` — only with [`GatewayConfig::with_jobs`]: run one attempt of a
//!   scheduled job for an external clock (see [`jobs`]). The jobs route does not use the
//!   turn tool policy.

#![warn(missing_docs)]

pub mod jobs;

use std::collections::{HashMap, HashSet};
use std::convert::Infallible;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use axum::{
    extract::{
        ws::{Message as WsMessage, WebSocket, WebSocketUpgrade},
        Path, Query, Request, State,
    },
    http::{
        header::{AUTHORIZATION, CONTENT_TYPE},
        HeaderMap, StatusCode,
    },
    middleware::{self, Next},
    response::{
        sse::{Event as SseEvent, Sse},
        IntoResponse, Response,
    },
    routing::{get, post},
    Json, Router,
};
use futures::stream::{self, BoxStream, StreamExt};
use lvz_protocol::{
    AgentError, AgentHandle, Event, Gateway, GatewayError, ToolPolicy, TurnContext, TurnRequest,
};
use serde::Deserialize;

/// The shared agent, as every handler sees it.
type SharedAgent = Arc<dyn AgentHandle>;

/// Auth + quota policy for the protected routes (§7.3). Defaults are wide open
/// (no keys required, no rate limit) — suitable for local use; lock down for exposed deploys.
#[derive(Clone, Default)]
pub struct GatewayConfig {
    /// Accepted API keys. Empty ⇒ no auth (open access).
    api_keys: HashSet<String>,
    /// Optional fixed-window per-principal request quota.
    rate_limit: Option<(u32, Duration)>,
    /// Serve `POST /v1/jobs/{id}` through this runner (behind the same guard).
    jobs: Option<Arc<dyn jobs::JobRunner>>,
    /// Room and member tool policy for `POST /v1/turns` and `GET /v1/ws`.
    /// Empty (the default) grants no tools on every turn.
    tool_policy: ToolPolicy,
    /// `POST /v1/admin/recover`. Absent ⇒ the route is not mounted.
    recover: Option<Arc<dyn LeaseRecover>>,
    /// `GET /v1/outbox` and `POST /v1/outbox/ack`. Absent ⇒ the routes are not mounted.
    outbox: Option<Arc<dyn OutboxRead>>,
    /// Directory of persisted job attempts. Absent ⇒ the table stays in memory.
    attempt_dir: Option<std::path::PathBuf>,
    /// Hard cap on one `POST /v1/jobs/{id}` attempt. `None` ⇒ 1800s.
    jobs_timeout: Option<Duration>,
    /// `GET /v1/sessions/{session}/trace`. Absent ⇒ the route is not mounted.
    trace: Option<Arc<dyn TraceRead>>,
    /// `POST /v1/confirm`. Absent ⇒ the route is not mounted.
    confirm: Option<Arc<dyn ConfirmExec>>,
}

impl GatewayConfig {
    /// Require one of these API keys (sent as `Authorization: Bearer <key>`) on protected
    /// routes. An empty set leaves the gateway open.
    pub fn with_api_keys<I: IntoIterator<Item = String>>(mut self, keys: I) -> Self {
        self.api_keys = keys.into_iter().collect();
        self
    }

    /// Cap each principal (API key, or all anonymous callers together) to `max_requests`
    /// protected requests per `window`.
    pub fn with_rate_limit(mut self, max_requests: u32, window: Duration) -> Self {
        self.rate_limit = Some((max_requests, window));
        self
    }

    /// Serve `POST /v1/jobs/{id}` (one attempt of a scheduled job per call) through `runner`.
    pub fn with_jobs(mut self, runner: Arc<dyn jobs::JobRunner>) -> Self {
        self.jobs = Some(runner);
        self
    }

    /// Bound one `POST /v1/jobs/{id}` attempt. `None` keeps the 1800s default.
    ///
    /// The SSE stream ends at this deadline even when the runner is still inside a tool call.
    pub fn with_jobs_timeout(mut self, timeout: Duration) -> Self {
        self.jobs_timeout = Some(timeout);
        self
    }

    /// Apply the room and member tool policy to every HTTP and WebSocket turn.
    ///
    /// The default policy is empty, which grants no tools. There is no switch that
    /// restores the full tool set: a turn is always submitted with an allowlist.
    pub fn with_tool_policy(mut self, policy: ToolPolicy) -> Self {
        self.tool_policy = policy;
        self
    }

    /// Replace the tool policy from the Matrix TOML maps.
    ///
    /// Same decision as [`Self::with_tool_policy`]. An empty pair still grants no tools.
    /// The jobs route does not consult this policy.
    pub fn with_tool_maps(
        mut self,
        rooms: HashMap<String, Vec<String>>,
        users: HashMap<String, Vec<String>>,
    ) -> Self {
        self.tool_policy = ToolPolicy::default()
            .with_room_tools(rooms)
            .with_user_tools(users);
        self
    }

    /// Mount `POST /v1/admin/recover` and pass each body to `hook`.
    pub fn with_recover(mut self, hook: Arc<dyn LeaseRecover>) -> Self {
        self.recover = Some(hook);
        self
    }

    /// Mount the detached-result outbox.
    pub fn with_outbox(mut self, outbox: Arc<dyn OutboxRead>) -> Self {
        self.outbox = Some(outbox);
        self
    }

    /// Persist job attempts under `dir`. A `running` row read at startup is `lost`.
    pub fn with_attempt_dir(mut self, dir: std::path::PathBuf) -> Self {
        self.attempt_dir = Some(dir);
        self
    }

    /// Mount `GET /v1/sessions/{session}/trace`.
    pub fn with_trace(mut self, trace: Arc<dyn TraceRead>) -> Self {
        self.trace = Some(trace);
        self
    }

    /// Mount `POST /v1/confirm`.
    pub fn with_confirm(mut self, confirm: Arc<dyn ConfirmExec>) -> Self {
        self.confirm = Some(confirm);
        self
    }
}

/// One outbox record the SSE handler can forward without knowing the job table.
#[derive(Debug, Clone)]
pub struct OutRecord {
    /// Sequence number. Also the SSE `id`.
    pub seq: u64,
    /// JSON body. Includes `seq`.
    pub body: serde_json::Value,
}

/// Read side of the detached outbox. The HTTP crate does not own the files.
pub trait OutboxRead: Send + Sync {
    /// Records with `seq` greater than `after`.
    fn since(&self, after: u64) -> Vec<OutRecord>;
    /// Drop `seq`. A second call is a no-op.
    fn ack(&self, seq: u64);
    /// Wakes when [`since`](Self::since) may have something new.
    fn poke(&self) -> Arc<tokio::sync::Notify>;
}

/// Read side of the staged trace. The HTTP crate does not own the files.
pub trait TraceRead: Send + Sync {
    /// Newest `last` records for `session`.
    fn read(&self, session: &str, last: usize) -> Vec<serde_json::Value>;
}

/// Body of `POST /v1/confirm`.
#[derive(Debug, Clone, Deserialize)]
pub struct ConfirmBody {
    /// Pending code.
    pub code: String,
    /// The member who reacted.
    pub context: TurnContext,
}

/// Runs a stored call after the gate accepts the confirmer.
#[async_trait]
pub trait ConfirmExec: Send + Sync {
    /// `(status, json)`. The text is present even when the outbox is off.
    async fn confirm(&self, body: ConfirmBody) -> (u16, serde_json::Value);
}

/// Outcome of one `POST /v1/admin/recover`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RecoverReport {
    /// Rows were settled.
    Recovered {
        /// Rows touched.
        jobs: usize,
    },
    /// This generation was already adopted, or boot recovery already ran.
    AlreadyRecovered,
}

/// Why `POST /v1/admin/recover` refuses.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RecoverRefuse {
    /// `lease_generation` is not the generation already accepted.
    StaleLease,
}

/// Sync hook for lease-gated job recovery. The HTTP crate does not own the job table.
pub trait LeaseRecover: Send + Sync {
    /// Adopt persisted jobs for `lease_generation`.
    fn recover(&self, lease_generation: u64) -> Result<RecoverReport, RecoverRefuse>;
}

/// The HTTP/WebSocket gateway. Construct with a bind address (+ optional [`GatewayConfig`]),
/// then [`Gateway::serve`] it with an [`AgentHandle`].
pub struct HttpGateway {
    addr: SocketAddr,
    config: GatewayConfig,
}

impl HttpGateway {
    /// Bind-address constructor with an open (no-auth) policy.
    pub fn new(addr: SocketAddr) -> Self {
        Self {
            addr,
            config: GatewayConfig::default(),
        }
    }

    /// Parse a `host:port` string into a gateway, surfacing a [`GatewayError::Bind`] on a
    /// malformed address.
    pub fn bind(addr: &str) -> Result<Self, GatewayError> {
        let addr = addr
            .parse()
            .map_err(|e: std::net::AddrParseError| GatewayError::Bind(e.to_string()))?;
        Ok(Self::new(addr))
    }

    /// Apply an auth/quota policy to the protected routes.
    pub fn with_config(mut self, config: GatewayConfig) -> Self {
        self.config = config;
        self
    }

    /// Build the router for a given agent with an open policy. Exposed so callers (and tests)
    /// can mount it on their own listener.
    pub fn router(agent: SharedAgent) -> Router {
        Self::router_with(agent, GatewayConfig::default())
    }

    /// Build the router with an explicit auth/quota policy. `/health` and `/metrics` are
    /// always open; `/v1/turns`, `/v1/ws` (and `/v1/jobs/{id}` when configured) sit behind the
    /// [`GatewayConfig`] guard.
    pub fn router_with(agent: SharedAgent, config: GatewayConfig) -> Router {
        let state = Arc::new(AppState {
            agent,
            metrics: Arc::new(Metrics::default()),
            policy: Arc::new(config.tool_policy.clone()),
            recover: config.recover.clone(),
            outbox: config.outbox.clone(),
            trace: config.trace.clone(),
            confirm: config.confirm.clone(),
        });
        let mount_recover = config.recover.is_some();
        let jobs = config.jobs.clone();
        let attempt_dir = config.attempt_dir.clone();
        let jobs_timeout = config.jobs_timeout;
        let guard = Arc::new(Guard::new(config));
        let mut routes = Router::new()
            .route("/v1/turns", post(post_turn))
            .route("/v1/ws", get(ws_upgrade));
        if mount_recover {
            routes = routes.route("/v1/admin/recover", post(post_recover));
        }
        if state.outbox.is_some() {
            routes = routes
                .route("/v1/outbox", get(get_outbox))
                .route("/v1/outbox/ack", post(post_outbox_ack));
        }
        if state.trace.is_some() {
            routes = routes.route("/v1/sessions/{session}/trace", get(get_trace));
        }
        if state.confirm.is_some() {
            routes = routes.route("/v1/confirm", post(post_confirm));
        }
        let mut protected = routes.with_state(state.clone());
        if let Some(runner) = jobs {
            let timeout =
                jobs_timeout.unwrap_or(Duration::from_secs(jobs::DEFAULT_JOBS_TIMEOUT_SECS));
            protected = protected.merge(jobs::router(runner, attempt_dir, timeout));
        }
        let protected = protected.route_layer(middleware::from_fn_with_state(guard, guard_request));
        Router::new()
            .route("/health", get(health))
            .route("/metrics", get(metrics))
            .with_state(state)
            .merge(protected)
    }
}

/// Shared handler state: the agent plus the cross-cutting telemetry recorder (the design notes
/// §6.4, §7.3).
struct AppState {
    agent: SharedAgent,
    metrics: Arc<Metrics>,
    policy: Arc<ToolPolicy>,
    recover: Option<Arc<dyn LeaseRecover>>,
    outbox: Option<Arc<dyn OutboxRead>>,
    trace: Option<Arc<dyn TraceRead>>,
    confirm: Option<Arc<dyn ConfirmExec>>,
}

#[async_trait]
impl Gateway for HttpGateway {
    fn name(&self) -> &str {
        "http"
    }

    async fn serve(self: Arc<Self>, agent: SharedAgent) -> Result<(), GatewayError> {
        let app = HttpGateway::router_with(agent, self.config.clone());
        let listener = tokio::net::TcpListener::bind(self.addr)
            .await
            .map_err(|e| GatewayError::Bind(e.to_string()))?;
        axum::serve(listener, app)
            .await
            .map_err(|e| GatewayError::Io(e.to_string()))
    }
}

// --- auth + quota middleware ---

/// Runtime guard state behind the protected routes.
struct Guard {
    api_keys: HashSet<String>,
    limiter: Option<Limiter>,
}

impl Guard {
    fn new(config: GatewayConfig) -> Self {
        Self {
            api_keys: config.api_keys,
            limiter: config
                .rate_limit
                .map(|(max, window)| Limiter::new(max, window)),
        }
    }
}

/// A fixed-window request counter keyed by principal.
struct Limiter {
    max: u32,
    window: Duration,
    windows: Mutex<std::collections::HashMap<String, Window>>,
}

struct Window {
    start: Instant,
    count: u32,
}

impl Limiter {
    fn new(max: u32, window: Duration) -> Self {
        Self {
            max,
            window,
            windows: Mutex::new(std::collections::HashMap::new()),
        }
    }

    /// Record a request for `principal`; `false` once it exceeds `max` within the window.
    fn allow(&self, principal: &str) -> bool {
        let now = Instant::now();
        let mut windows = self.windows.lock().unwrap();
        let w = windows.entry(principal.to_string()).or_insert(Window {
            start: now,
            count: 0,
        });
        if now.duration_since(w.start) >= self.window {
            w.start = now;
            w.count = 0;
        }
        if w.count >= self.max {
            false
        } else {
            w.count += 1;
            true
        }
    }
}

fn bearer(headers: &HeaderMap) -> Option<&str> {
    headers
        .get(AUTHORIZATION)?
        .to_str()
        .ok()?
        .strip_prefix("Bearer ")
        .map(str::trim)
}

/// Authenticate (if keys are configured) then rate-limit (if configured) before the handler.
async fn guard_request(
    State(guard): State<Arc<Guard>>,
    headers: HeaderMap,
    request: Request,
    next: Next,
) -> Response {
    // Identify the principal: a valid API key, or "anon" when auth is disabled.
    let principal = if guard.api_keys.is_empty() {
        "anon".to_string()
    } else {
        match bearer(&headers) {
            Some(key) if guard.api_keys.contains(key) => key.to_string(),
            _ => return (StatusCode::UNAUTHORIZED, "missing or invalid API key").into_response(),
        }
    };
    if let Some(limiter) = &guard.limiter {
        if !limiter.allow(&principal) {
            return (StatusCode::TOO_MANY_REQUESTS, "rate limit exceeded").into_response();
        }
    }
    next.run(request).await
}

// --- telemetry (§6.4): tokens, cache hits, latency, per-turn counts ---

/// Process-wide counters, exported in Prometheus text format at `GET /metrics`. The agent
/// emits exactly one terminal [`Usage`] per turn (the task total across round-trips), so the
/// per-turn tap records that single total — never double-counting.
#[derive(Default)]
struct Metrics {
    turns_total: AtomicU64,
    errors_total: AtomicU64,
    input_tokens_total: AtomicU64,
    output_tokens_total: AtomicU64,
    cache_read_tokens_total: AtomicU64,
    cache_creation_tokens_total: AtomicU64,
    turn_duration_micros_total: AtomicU64,
}

impl Metrics {
    fn record_turn(&self, usage: &lvz_protocol::Usage, elapsed: Duration, errored: bool) {
        self.turns_total.fetch_add(1, Ordering::Relaxed);
        if errored {
            self.errors_total.fetch_add(1, Ordering::Relaxed);
        }
        self.input_tokens_total
            .fetch_add(usage.input_tokens, Ordering::Relaxed);
        self.output_tokens_total
            .fetch_add(usage.output_tokens, Ordering::Relaxed);
        self.cache_read_tokens_total
            .fetch_add(usage.cache_read_tokens, Ordering::Relaxed);
        self.cache_creation_tokens_total
            .fetch_add(usage.cache_creation_tokens, Ordering::Relaxed);
        self.turn_duration_micros_total
            .fetch_add(elapsed.as_micros() as u64, Ordering::Relaxed);
    }

    /// Render the Prometheus text exposition format (v0.0.4). Operators scrape this directly,
    /// or bridge it to OTLP at the collector — keeping the gateway free of a heavy exporter.
    fn render_prometheus(&self) -> String {
        let g = |a: &AtomicU64| a.load(Ordering::Relaxed);
        let mut s = String::new();
        let mut counter = |name: &str, help: &str, value: u64| {
            s.push_str(&format!(
                "# HELP {name} {help}\n# TYPE {name} counter\n{name} {value}\n"
            ));
        };
        counter(
            "lavoisier_turns_total",
            "Agent turns completed.",
            g(&self.turns_total),
        );
        counter(
            "lavoisier_turn_errors_total",
            "Turns that ended in an error.",
            g(&self.errors_total),
        );
        counter(
            "lavoisier_input_tokens_total",
            "Billed input tokens across all turns.",
            g(&self.input_tokens_total),
        );
        counter(
            "lavoisier_output_tokens_total",
            "Generated output tokens across all turns.",
            g(&self.output_tokens_total),
        );
        counter(
            "lavoisier_cache_read_tokens_total",
            "Prompt tokens served from cache.",
            g(&self.cache_read_tokens_total),
        );
        counter(
            "lavoisier_cache_creation_tokens_total",
            "Prompt tokens written to cache.",
            g(&self.cache_creation_tokens_total),
        );
        counter(
            "lavoisier_turn_duration_micros_total",
            "Summed wall-clock turn latency, microseconds.",
            g(&self.turn_duration_micros_total),
        );
        // Derived gauge: the share of prompt tokens served from cache. Total prompt tokens =
        // fresh input + cache reads + cache writes; the ratio is the single number operators
        // watch to confirm the caching levers (§6.1) are paying off. 0.0 until any prompt
        // tokens are billed (avoids a NaN from 0/0).
        let cache_read = g(&self.cache_read_tokens_total);
        let prompt_total =
            g(&self.input_tokens_total) + cache_read + g(&self.cache_creation_tokens_total);
        let hit_rate = if prompt_total == 0 {
            0.0
        } else {
            cache_read as f64 / prompt_total as f64
        };
        s.push_str(&format!(
            "# HELP {name} {help}\n# TYPE {name} gauge\n{name} {hit_rate}\n",
            name = "lavoisier_cache_hit_rate",
            help =
                "Fraction of prompt tokens served from cache (cache_read / total prompt tokens)."
        ));
        s
    }
}

/// Wrap an agent's per-turn event stream to record telemetry on completion: accumulate the
/// last [`Usage`] (last-wins) and, on the terminal `Done` or stream end, record the turn.
fn instrument(
    inner: BoxStream<'static, Result<Event, AgentError>>,
    metrics: Arc<Metrics>,
) -> BoxStream<'static, Result<Event, AgentError>> {
    let tap = MetricTap {
        inner,
        metrics,
        start: Instant::now(),
        usage: lvz_protocol::Usage::default(),
        errored: false,
        recorded: false,
    };
    stream::unfold(tap, |mut tap| async move {
        match tap.inner.next().await {
            Some(item) => {
                match &item {
                    Ok(Event::Usage(u)) => tap.usage = *u,
                    Err(_) => tap.errored = true,
                    _ => {}
                }
                if matches!(item, Ok(Event::Done(_))) {
                    tap.record();
                }
                Some((item, tap))
            }
            None => {
                tap.record();
                None
            }
        }
    })
    .boxed()
}

struct MetricTap {
    inner: BoxStream<'static, Result<Event, AgentError>>,
    metrics: Arc<Metrics>,
    start: Instant,
    usage: lvz_protocol::Usage,
    errored: bool,
    recorded: bool,
}

impl MetricTap {
    fn record(&mut self) {
        if self.recorded {
            return;
        }
        self.recorded = true;
        self.metrics
            .record_turn(&self.usage, self.start.elapsed(), self.errored);
    }
}

/// Inbound turn payload. `session` defaults so a single-session client can omit it.
///
/// `sender` is the principal the caller attributes the turn to. Absent, null, empty,
/// whitespace-only, or longer than 255 bytes means there is no sender context, and the
/// turn is granted no tools. `allowed_tools`, when present, can only narrow the server
/// policy. `context` is the trusted caller identity from the Matrix endpoint. Unknown
/// keys are ignored so older and newer callers keep working.
#[derive(Deserialize)]
struct TurnDto {
    #[serde(default = "default_session")]
    session: String,
    input: String,
    #[serde(default)]
    sender: Option<String>,
    #[serde(default)]
    allowed_tools: Option<Vec<String>>,
    /// Trusted caller identity. Set by the Matrix endpoint; absent for a plain CLI client.
    #[serde(default)]
    context: Option<TurnContext>,
}

/// Build the agent turn for `dto`. The allowlist is always `Some`: this path never
/// asks the agent for its full tool set. A present `context` is attached unchanged.
fn build_turn(policy: &ToolPolicy, dto: TurnDto) -> TurnRequest {
    let granted = policy.closed_tools_for(
        &dto.session,
        dto.sender.as_deref(),
        dto.allowed_tools.as_deref(),
    );
    let dropped = dropped_tool_count(policy, &dto, &granted);
    tracing::debug!(
        room = %dto.session,
        granted = granted.len(),
        dropped,
        "HTTP turn tool grant"
    );
    let mut turn = TurnRequest::new(dto.session, dto.input).with_allowed_tools(granted);
    if let Some(ctx) = dto.context {
        turn = turn.with_context(ctx);
    }
    turn
}

/// Names refused on this turn: caller-requested names that were not granted, plus policy
/// names the caller's list removed. The body and the tool names are not logged.
fn dropped_tool_count(policy: &ToolPolicy, dto: &TurnDto, granted: &[String]) -> usize {
    let have: HashSet<&str> = granted.iter().map(String::as_str).collect();
    let mut dropped = 0;
    if let Some(requested) = &dto.allowed_tools {
        dropped += requested
            .iter()
            .filter(|name| !have.contains(name.as_str()))
            .count();
    }
    if let Some(sender) = ToolPolicy::accepted_sender(dto.sender.as_deref()) {
        if let Some(base) = policy.tools_for(&dto.session, sender) {
            dropped += base
                .iter()
                .filter(|name| !have.contains(name.as_str()))
                .count();
        }
    }
    dropped
}

fn default_session() -> String {
    "default".into()
}

async fn health() -> &'static str {
    "ok"
}

/// `GET /metrics` — Prometheus text exposition of the cross-cutting telemetry.
async fn metrics(State(state): State<Arc<AppState>>) -> impl IntoResponse {
    (
        [(CONTENT_TYPE, "text/plain; version=0.0.4")],
        state.metrics.render_prometheus(),
    )
}

#[derive(Deserialize)]
struct RecoverDto {
    lease_generation: u64,
}

/// `POST /v1/admin/recover` — adopt persisted jobs for one lease generation.
async fn post_recover(
    State(state): State<Arc<AppState>>,
    Json(body): Json<RecoverDto>,
) -> Response {
    let Some(hook) = state.recover.as_ref() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    match hook.recover(body.lease_generation) {
        Ok(RecoverReport::Recovered { jobs }) => (
            StatusCode::OK,
            Json(serde_json::json!({"status": "recovered", "jobs": jobs})),
        )
            .into_response(),
        Ok(RecoverReport::AlreadyRecovered) => (
            StatusCode::OK,
            Json(serde_json::json!({"status": "already_recovered"})),
        )
            .into_response(),
        Err(RecoverRefuse::StaleLease) => (
            StatusCode::CONFLICT,
            Json(serde_json::json!({"error": "stale_lease"})),
        )
            .into_response(),
    }
}

fn last_event_id(headers: &HeaderMap) -> u64 {
    headers
        .get("last-event-id")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse().ok())
        .unwrap_or(0)
}

/// `GET /v1/outbox` — SSE of detached replies, resuming after `Last-Event-ID`.
#[derive(Deserialize)]
struct TraceQuery {
    #[serde(default)]
    last: Option<usize>,
}

async fn post_confirm(
    State(state): State<Arc<AppState>>,
    Json(body): Json<ConfirmBody>,
) -> Response {
    let Some(exec) = &state.confirm else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let (status, body) = exec.confirm(body).await;
    let code = StatusCode::from_u16(status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    (code, Json(body)).into_response()
}

async fn get_trace(
    State(state): State<Arc<AppState>>,
    Path(session): Path<String>,
    Query(query): Query<TraceQuery>,
) -> Response {
    let Some(source) = &state.trace else {
        return StatusCode::NOT_FOUND.into_response();
    };
    Json(source.read(&session, query.last.unwrap_or(20))).into_response()
}

async fn get_outbox(State(state): State<Arc<AppState>>, headers: HeaderMap) -> Response {
    let Some(source) = state.outbox.clone() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let after = last_event_id(&headers);
    let body = futures::stream::unfold(Some((source, after)), |slot| async move {
        let (source, mut after) = slot?;
        loop {
            if let Some(record) = source.since(after).into_iter().next() {
                let id = record.seq.to_string();
                after = record.seq;
                let event = match SseEvent::default().id(id).json_data(record.body) {
                    Ok(event) => event,
                    Err(_) => SseEvent::default().comment("unencodable"),
                };
                return Some((Ok::<SseEvent, Infallible>(event), Some((source, after))));
            }
            let notify = source.poke();
            tokio::select! {
                _ = notify.notified() => {}
                _ = tokio::time::sleep(Duration::from_secs(15)) => {
                    return Some((
                        Ok(SseEvent::default().comment("ping")),
                        Some((source, after)),
                    ));
                }
            }
        }
    })
    .boxed();
    Sse::new(body).into_response()
}

#[derive(Deserialize)]
struct AckDto {
    seq: u64,
}

/// `POST /v1/outbox/ack` — drop one delivered item.
async fn post_outbox_ack(
    State(state): State<Arc<AppState>>,
    Json(body): Json<AckDto>,
) -> StatusCode {
    if let Some(source) = &state.outbox {
        source.ack(body.seq);
    }
    StatusCode::NO_CONTENT
}

/// `POST /v1/turns` — run one turn and stream its events as SSE.
async fn post_turn(
    State(state): State<Arc<AppState>>,
    Json(dto): Json<TurnDto>,
) -> Sse<BoxStream<'static, Result<SseEvent, Infallible>>> {
    let turn = build_turn(&state.policy, dto);
    let body: BoxStream<'static, Result<SseEvent, Infallible>> =
        match state.agent.submit(turn).await {
            Ok(events) => instrument(events, state.metrics.clone())
                .map(|item| Ok(to_sse(item)))
                .boxed(),
            Err(e) => {
                state
                    .metrics
                    .record_turn(&lvz_protocol::Usage::default(), Duration::ZERO, true);
                stream::once(async move { Ok(error_sse(&e)) }).boxed()
            }
        };
    Sse::new(body)
}

/// `GET /v1/ws` — upgrade to a WebSocket and serve turns on it.
async fn ws_upgrade(State(state): State<Arc<AppState>>, ws: WebSocketUpgrade) -> impl IntoResponse {
    ws.on_upgrade(move |socket| ws_loop(socket, state))
}

/// One WebSocket connection: each inbound text frame is a [`TurnDto`]; the agent's events for
/// that turn stream back as JSON text frames before the next inbound frame is read.
async fn ws_loop(mut socket: WebSocket, state: Arc<AppState>) {
    while let Some(Ok(msg)) = socket.recv().await {
        let text = match msg {
            WsMessage::Text(t) => t,
            WsMessage::Close(_) => break,
            // Ping/Pong are handled by axum; binary turns aren't supported.
            _ => continue,
        };
        let dto: TurnDto = match serde_json::from_str(text.as_str()) {
            Ok(dto) => dto,
            Err(e) => {
                if send_text(&mut socket, error_json(&e.to_string()))
                    .await
                    .is_err()
                {
                    return;
                }
                continue;
            }
        };
        let turn = build_turn(&state.policy, dto);
        match state.agent.submit(turn).await {
            Ok(events) => {
                let mut events = instrument(events, state.metrics.clone());
                while let Some(item) = events.next().await {
                    if send_text(&mut socket, to_json(item)).await.is_err() {
                        return;
                    }
                }
            }
            Err(e) => {
                state
                    .metrics
                    .record_turn(&lvz_protocol::Usage::default(), Duration::ZERO, true);
                if send_text(&mut socket, error_json(&e.to_string()))
                    .await
                    .is_err()
                {
                    return;
                }
            }
        }
    }
}

async fn send_text(socket: &mut WebSocket, payload: String) -> Result<(), axum::Error> {
    socket.send(WsMessage::Text(payload.into())).await
}

// --- event → wire encoding (the only place the gateway's JSON shape is decided) ---

/// Encode one agent stream item as an SSE frame: successes carry the JSON [`Event`]; errors
/// are tagged with an `error` event name and an `{"error": …}` payload.
fn to_sse(item: Result<Event, AgentError>) -> SseEvent {
    match item {
        Ok(Event::ConfirmRequired {
            code,
            room,
            tool,
            expires_s,
        }) => SseEvent::default().event("confirm_required").data(
            serde_json::json!({
                "code": code,
                "room": room,
                "tool": tool,
                "expires_s": expires_s,
            })
            .to_string(),
        ),
        Ok(event) => SseEvent::default().data(encode_event(&event)),
        Err(e) => error_sse(&e),
    }
}

fn error_sse(e: &AgentError) -> SseEvent {
    SseEvent::default()
        .event("error")
        .data(error_json(&e.to_string()))
}

/// Encode one agent stream item as a WebSocket text payload (JSON either way).
fn to_json(item: Result<Event, AgentError>) -> String {
    match item {
        Ok(event) => encode_event(&event),
        Err(e) => error_json(&e.to_string()),
    }
}

fn encode_event(event: &Event) -> String {
    // Event is adjacently tagged and always serializes; the fallback is defensive only.
    serde_json::to_string(event).unwrap_or_else(|e| error_json(&e.to_string()))
}

fn error_json(message: &str) -> String {
    serde_json::json!({ "error": message }).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    use lvz_protocol::{StopReason, Usage};

    #[test]
    fn turn_dto_defaults_the_session() {
        let dto: TurnDto = serde_json::from_str(r#"{"input":"hi"}"#).unwrap();
        assert_eq!(dto.session, "default");
        assert_eq!(dto.input, "hi");
        assert!(dto.sender.is_none());
        assert!(dto.allowed_tools.is_none());
        assert!(dto.context.is_none());

        // Older callers may send extra keys. They must still parse.
        let extra: TurnDto =
            serde_json::from_str(r#"{"input":"hi","sender":null,"note":"legacy"}"#).unwrap();
        assert!(extra.sender.is_none());
        assert!(extra.allowed_tools.is_none());
        assert!(extra.context.is_none());

        let full: TurnDto = serde_json::from_str(
            r#"{"session":"!room:server","input":"text","sender":"@user:server","allowed_tools":["read_file"],"extra":1,"context":{"sender":"@a:hs","event_id":"$e","room":"!r:hs","seq":3,"origin_ts_ms":9,"raw_input":"hi","future":true}}"#,
        )
        .unwrap();
        assert_eq!(full.session, "!room:server");
        assert_eq!(full.input, "text");
        assert_eq!(full.sender.as_deref(), Some("@user:server"));
        assert_eq!(
            full.allowed_tools.as_deref(),
            Some(["read_file".to_string()].as_slice())
        );
        let ctx = full.context.as_ref().expect("context");
        assert_eq!(ctx.sender, "@a:hs");
        assert_eq!(ctx.room, "!r:hs");
        assert_eq!(ctx.seq, 3);
        assert_eq!(ctx.raw_input, "hi");
    }

    #[test]
    fn tool_maps_grant_the_intersection_and_an_empty_policy_grants_nothing() {
        let rooms = HashMap::from([("!ops:hs".into(), vec!["read_file".into(), "shell".into()])]);
        let users = HashMap::from([(
            "@admin:hs".into(),
            vec!["read_file".into(), "write_file".into()],
        )]);
        let config = GatewayConfig::default().with_tool_maps(rooms, users);
        let listed: TurnDto = serde_json::from_str(
            r#"{"session":"!ops:hs","input":"hi","sender":"@admin:hs","context":{"sender":"@a:hs","room":"!ops:hs"}}"#,
        )
        .unwrap();
        let turn = build_turn(&config.tool_policy, listed);
        assert_eq!(turn.allowed_tools, Some(vec!["read_file".to_string()]));
        assert!(turn.context.is_some());

        let no_sender: TurnDto =
            serde_json::from_str(r#"{"session":"!ops:hs","input":"hi"}"#).unwrap();
        assert_eq!(
            build_turn(&config.tool_policy, no_sender).allowed_tools,
            Some(Vec::new())
        );

        let open = build_turn(
            &ToolPolicy::default(),
            serde_json::from_str(r#"{"session":"s","input":"hi","sender":"@a:hs"}"#).unwrap(),
        );
        assert_eq!(open.allowed_tools, Some(Vec::new()));
    }

    #[test]
    fn build_turn_always_sets_an_allowlist_and_keeps_context() {
        let bare: TurnDto = serde_json::from_str(r#"{"session":"!ops:hs","input":"hi"}"#).unwrap();
        let open = build_turn(&ToolPolicy::default(), bare);
        assert_eq!(open.allowed_tools, Some(Vec::new()));
        assert_eq!(open.session, "!ops:hs");
        assert_eq!(open.input, "hi");
        assert!(open.context.is_none());

        let policy = ToolPolicy::default()
            .with_room_tools([("!ops:hs".into(), vec!["shell".into(), "read_file".into()])])
            .with_user_tools([(
                "@admin:hs".into(),
                vec!["read_file".into(), "write_file".into()],
            )]);
        let listed: TurnDto = serde_json::from_str(
            r#"{"session":"!ops:hs","input":"hi","sender":"@admin:hs","allowed_tools":["read_file","shell"],"context":{"sender":"@a:hs","event_id":"$e","room":"!r:hs","seq":3,"origin_ts_ms":9,"raw_input":"hi"}}"#,
        )
        .unwrap();
        let turn = build_turn(&policy, listed);
        assert_eq!(turn.allowed_tools, Some(vec!["read_file".to_string()]));
        assert_eq!(turn.context.as_ref().expect("context").sender, "@a:hs");

        let blank: TurnDto = serde_json::from_str(
            r#"{"session":"!ops:hs","input":"hi","sender":"  ","allowed_tools":["read_file"]}"#,
        )
        .unwrap();
        assert_eq!(build_turn(&policy, blank).allowed_tools, Some(Vec::new()));
    }

    #[test]
    fn ok_events_encode_as_their_json() {
        let payload = to_json(Ok(Event::TextDelta("hi".into())));
        let value: serde_json::Value = serde_json::from_str(&payload).unwrap();
        assert_eq!(value["kind"], "text_delta");
        assert_eq!(value["data"], "hi");

        let usage = to_json(Ok(Event::Usage(Usage {
            input_tokens: 5,
            output_tokens: 2,
            ..Default::default()
        })));
        let value: serde_json::Value = serde_json::from_str(&usage).unwrap();
        assert_eq!(value["kind"], "usage");
        assert_eq!(value["data"]["input_tokens"], 5);

        let done = to_json(Ok(Event::Done(StopReason::EndTurn)));
        assert!(done.contains("done") && done.contains("end_turn"));
    }

    #[test]
    fn cache_hit_rate_gauge_reflects_recorded_usage() {
        let metrics = Metrics::default();
        // Empty: gauge present and 0.0 (no division by zero).
        let empty = metrics.render_prometheus();
        assert!(empty.contains("# TYPE lavoisier_cache_hit_rate gauge"));
        assert!(empty.contains("lavoisier_cache_hit_rate 0\n"));

        // 30 fresh input + 60 cache reads + 10 cache writes ⇒ 60/100 = 0.6.
        metrics.record_turn(
            &Usage {
                input_tokens: 30,
                cache_read_tokens: 60,
                cache_creation_tokens: 10,
                ..Default::default()
            },
            Duration::ZERO,
            false,
        );
        let out = metrics.render_prometheus();
        assert!(out.contains("lavoisier_cache_hit_rate 0.6\n"), "got: {out}");
    }

    #[test]
    fn agent_errors_encode_as_an_error_envelope() {
        let payload = to_json(Err(AgentError::BudgetExceeded));
        let value: serde_json::Value = serde_json::from_str(&payload).unwrap();
        assert!(value["error"].as_str().unwrap().contains("budget"));
    }
}
