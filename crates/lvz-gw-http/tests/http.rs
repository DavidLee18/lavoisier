//! End-to-end gateway tests: mount the real router on an ephemeral port with a stub
//! [`AgentHandle`], then drive it over HTTP with `reqwest`.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use async_trait::async_trait;
use futures::stream::{self, BoxStream, StreamExt};
use futures::SinkExt;
use lvz_gw_http::{GatewayConfig, HttpGateway};
use lvz_protocol::{AgentError, AgentHandle, Event, StopReason, ToolPolicy, TurnRequest, Usage};
use tokio_tungstenite::tungstenite::Message;

/// An agent that echoes a fixed event stream, prefixed with the turn's input so tests can
/// confirm the request body reached the handle.
struct EchoAgent;

#[async_trait]
impl AgentHandle for EchoAgent {
    async fn submit(
        &self,
        turn: TurnRequest,
    ) -> Result<BoxStream<'static, Result<Event, AgentError>>, AgentError> {
        let events = vec![
            Ok(Event::TextDelta(format!("echo:{}", turn.input))),
            Ok(Event::Usage(Usage {
                input_tokens: 3,
                output_tokens: 1,
                ..Default::default()
            })),
            Ok(Event::Done(StopReason::EndTurn)),
        ];
        Ok(stream::iter(events).boxed())
    }
}

/// An agent that fails the submit outright.
struct FailingAgent;

#[async_trait]
impl AgentHandle for FailingAgent {
    async fn submit(
        &self,
        _turn: TurnRequest,
    ) -> Result<BoxStream<'static, Result<Event, AgentError>>, AgentError> {
        Err(AgentError::BudgetExceeded)
    }
}

async fn spawn(agent: Arc<dyn AgentHandle>) -> String {
    spawn_with(agent, GatewayConfig::default()).await
}

async fn spawn_with(agent: Arc<dyn AgentHandle>, config: GatewayConfig) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let app = HttpGateway::router_with(agent, config);
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    format!("http://{addr}")
}

#[tokio::test]
async fn health_returns_ok() {
    let base = spawn(Arc::new(EchoAgent)).await;
    let body = reqwest::get(format!("{base}/health"))
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert_eq!(body, "ok");
}

#[tokio::test]
async fn post_turn_streams_events_as_sse() {
    let base = spawn(Arc::new(EchoAgent)).await;
    let resp = reqwest::Client::new()
        .post(format!("{base}/v1/turns"))
        .json(&serde_json::json!({ "input": "ping" }))
        .send()
        .await
        .unwrap();
    assert!(resp.status().is_success());
    assert!(resp
        .headers()
        .get("content-type")
        .unwrap()
        .to_str()
        .unwrap()
        .starts_with("text/event-stream"));

    let body = resp.text().await.unwrap();
    // The input reached the agent and the full event stream came back over SSE.
    assert!(body.contains("echo:ping"), "body was: {body}");
    assert!(body.contains("text_delta"));
    assert!(body.contains("usage"));
    assert!(body.contains("done"));
    assert!(body.contains("end_turn"));
}

#[tokio::test]
async fn submit_failure_is_reported_as_an_sse_error() {
    let base = spawn(Arc::new(FailingAgent)).await;
    let body = reqwest::Client::new()
        .post(format!("{base}/v1/turns"))
        .json(&serde_json::json!({ "session": "s1", "input": "x" }))
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert!(
        body.contains("event:error") || body.contains("event: error"),
        "body was: {body}"
    );
    assert!(body.contains("budget"), "body was: {body}");
}

#[tokio::test]
async fn metrics_endpoint_reports_turn_telemetry() {
    let base = spawn(Arc::new(EchoAgent)).await;
    let client = reqwest::Client::new();

    // Fresh gateway: counters start at zero.
    let before = reqwest::get(format!("{base}/metrics"))
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert!(
        before.contains("lavoisier_turns_total 0"),
        "metrics:\n{before}"
    );

    // Run a turn and drain it fully (so the per-turn tap records before we scrape).
    let body = client
        .post(format!("{base}/v1/turns"))
        .json(&serde_json::json!({ "input": "ping" }))
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert!(body.contains("echo:ping"));

    let after = reqwest::get(format!("{base}/metrics"))
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    // EchoAgent reports input=3, output=1 for the turn.
    assert!(
        after.contains("lavoisier_turns_total 1"),
        "metrics:\n{after}"
    );
    assert!(
        after.contains("lavoisier_input_tokens_total 3"),
        "metrics:\n{after}"
    );
    assert!(
        after.contains("lavoisier_output_tokens_total 1"),
        "metrics:\n{after}"
    );
    // The derived cache-hit-rate gauge is exported; EchoAgent bills no cache tokens ⇒ 0.
    assert!(
        after.contains("# TYPE lavoisier_cache_hit_rate gauge"),
        "metrics:\n{after}"
    );
    assert!(
        after.contains("lavoisier_cache_hit_rate 0\n"),
        "metrics:\n{after}"
    );
}

#[tokio::test]
async fn api_key_auth_gates_protected_routes() {
    let config = GatewayConfig::default().with_api_keys(["sk-test".to_string()]);
    let base = spawn_with(Arc::new(EchoAgent), config).await;
    let client = reqwest::Client::new();

    // /health is always open.
    let health = reqwest::get(format!("{base}/health")).await.unwrap();
    assert!(health.status().is_success());

    let body = serde_json::json!({ "input": "ping" });

    // No key → 401.
    let no_key = client
        .post(format!("{base}/v1/turns"))
        .json(&body)
        .send()
        .await
        .unwrap();
    assert_eq!(no_key.status(), reqwest::StatusCode::UNAUTHORIZED);

    // Wrong key → 401.
    let wrong = client
        .post(format!("{base}/v1/turns"))
        .bearer_auth("nope")
        .json(&body)
        .send()
        .await
        .unwrap();
    assert_eq!(wrong.status(), reqwest::StatusCode::UNAUTHORIZED);

    // Correct key → 200 and the stream flows.
    let ok = client
        .post(format!("{base}/v1/turns"))
        .bearer_auth("sk-test")
        .json(&body)
        .send()
        .await
        .unwrap();
    assert!(ok.status().is_success());
    assert!(ok.text().await.unwrap().contains("echo:ping"));
}

#[tokio::test]
async fn rate_limit_returns_429_past_the_quota() {
    let config = GatewayConfig::default().with_rate_limit(2, Duration::from_secs(60));
    let base = spawn_with(Arc::new(EchoAgent), config).await;
    let client = reqwest::Client::new();
    let turn = serde_json::json!({ "input": "x" });

    let post = || client.post(format!("{base}/v1/turns")).json(&turn).send();
    assert!(post().await.unwrap().status().is_success());
    assert!(post().await.unwrap().status().is_success());
    assert_eq!(
        post().await.unwrap().status(),
        reqwest::StatusCode::TOO_MANY_REQUESTS
    );

    // /health is not a protected route, so it is never rate-limited.
    assert!(reqwest::get(format!("{base}/health"))
        .await
        .unwrap()
        .status()
        .is_success());
}

struct ScriptedRecover;

impl lvz_gw_http::LeaseRecover for ScriptedRecover {
    fn recover(
        &self,
        generation: u64,
    ) -> Result<lvz_gw_http::RecoverReport, lvz_gw_http::RecoverRefuse> {
        match generation {
            1 => Ok(lvz_gw_http::RecoverReport::Recovered { jobs: 2 }),
            2 => Ok(lvz_gw_http::RecoverReport::AlreadyRecovered),
            _ => Err(lvz_gw_http::RecoverRefuse::StaleLease),
        }
    }
}

#[tokio::test]
async fn admin_recover_maps_the_hook() {
    let config = GatewayConfig::default().with_recover(Arc::new(ScriptedRecover));
    let base = spawn_with(Arc::new(EchoAgent), config).await;
    let client = reqwest::Client::new();
    let post = |gen: u64| {
        client
            .post(format!("{base}/v1/admin/recover"))
            .json(&serde_json::json!({"lease_generation": gen}))
            .send()
    };
    let recovered = post(1).await.unwrap();
    assert_eq!(recovered.status(), reqwest::StatusCode::OK);
    let body = recovered.text().await.unwrap();
    assert!(body.contains("recovered"), "{body}");
    assert!(body.contains("2"), "{body}");
    let again = post(2).await.unwrap();
    assert!(again.text().await.unwrap().contains("already_recovered"));
    let stale = post(0).await.unwrap();
    assert_eq!(stale.status(), reqwest::StatusCode::CONFLICT);
    assert!(stale.text().await.unwrap().contains("stale_lease"));
}

/// Records every [`TurnRequest`] the gateway submits.
struct RecordingAgent {
    turns: Mutex<Vec<TurnRequest>>,
}

#[async_trait]
impl AgentHandle for RecordingAgent {
    async fn submit(
        &self,
        turn: TurnRequest,
    ) -> Result<BoxStream<'static, Result<Event, AgentError>>, AgentError> {
        let input = turn.input.clone();
        self.turns.lock().unwrap().push(turn);
        let events = vec![
            Ok(Event::TextDelta(format!("echo:{input}"))),
            Ok(Event::Done(StopReason::EndTurn)),
        ];
        Ok(stream::iter(events).boxed())
    }
}

/// Room set `{read_file, shell}` intersected with a member set that contains both,
/// so a listed sender is granted exactly the room set. An unlisted sender gets nothing.
fn ops_policy() -> ToolPolicy {
    ToolPolicy::default()
        .with_room_tools([(
            "!ops:hs".to_string(),
            vec!["shell".to_string(), "read_file".to_string()],
        )])
        .with_user_tools([(
            "@admin:hs".to_string(),
            vec![
                "read_file".to_string(),
                "shell".to_string(),
                "write_file".to_string(),
            ],
        )])
}

fn room_set() -> Vec<String> {
    vec!["read_file".to_string(), "shell".to_string()]
}

#[derive(Clone, Copy)]
enum Wire {
    Post,
    Ws,
}

async fn granted(
    base: &str,
    agent: &RecordingAgent,
    body: serde_json::Value,
    wire: Wire,
) -> Option<Vec<String>> {
    let before = agent.turns.lock().unwrap().len();
    match wire {
        Wire::Post => {
            let resp = reqwest::Client::new()
                .post(format!("{base}/v1/turns"))
                .json(&body)
                .send()
                .await
                .unwrap();
            assert!(resp.status().is_success(), "status {}", resp.status());
            let text = resp.text().await.unwrap();
            assert!(text.contains("echo:"), "body was: {text}");
        }
        Wire::Ws => {
            let url = format!("{}/v1/ws", base.replacen("http://", "ws://", 1));
            let (mut socket, _) = tokio_tungstenite::connect_async(&url).await.unwrap();
            socket
                .send(Message::Text(serde_json::to_string(&body).unwrap().into()))
                .await
                .unwrap();
            let frame = tokio::time::timeout(Duration::from_secs(2), socket.next())
                .await
                .expect("timed out waiting for a websocket frame")
                .expect("socket closed")
                .expect("websocket error");
            assert!(
                matches!(frame, Message::Text(_)),
                "expected a text frame, got {frame:?}"
            );
        }
    }
    let turns = agent.turns.lock().unwrap();
    assert_eq!(turns.len(), before + 1, "the gateway did not submit a turn");
    turns[before].allowed_tools.clone()
}

async fn assert_policy_cases(wire: Wire) {
    let agent = Arc::new(RecordingAgent {
        turns: Mutex::new(Vec::new()),
    });
    let base = spawn_with(
        agent.clone(),
        GatewayConfig::default().with_tool_policy(ops_policy()),
    )
    .await;

    // 1. A legacy body has no sender, so the turn gets no tools.
    let legacy = serde_json::json!({ "session": "!ops:hs", "input": "hi" });
    assert_eq!(granted(&base, &agent, legacy, wire).await, Some(Vec::new()));

    // 2. A listed sender is granted exactly the policy set for that room.
    let listed = serde_json::json!({
        "session": "!ops:hs",
        "input": "hi",
        "sender": "@admin:hs"
    });
    assert_eq!(granted(&base, &agent, listed, wire).await, Some(room_set()));

    // 3. An unlisted sender is granted nothing.
    let guest = serde_json::json!({
        "session": "!ops:hs",
        "input": "hi",
        "sender": "@guest:hs"
    });
    assert_eq!(granted(&base, &agent, guest, wire).await, Some(Vec::new()));

    // 4. A caller list narrows and cannot widen.
    let subset = serde_json::json!({
        "session": "!ops:hs",
        "input": "hi",
        "sender": "@admin:hs",
        "allowed_tools": ["read_file"]
    });
    assert_eq!(
        granted(&base, &agent, subset, wire).await,
        Some(vec!["read_file".to_string()])
    );
    let superset = serde_json::json!({
        "session": "!ops:hs",
        "input": "hi",
        "sender": "@admin:hs",
        "allowed_tools": ["read_file", "shell", "write_file", "nope"]
    });
    assert_eq!(
        granted(&base, &agent, superset, wire).await,
        Some(room_set())
    );

    // 5. A gateway with no policy configured grants nothing, even to a named sender.
    let open_agent = Arc::new(RecordingAgent {
        turns: Mutex::new(Vec::new()),
    });
    let open = spawn_with(open_agent.clone(), GatewayConfig::default()).await;
    let named = serde_json::json!({
        "session": "!ops:hs",
        "input": "hi",
        "sender": "@admin:hs"
    });
    assert_eq!(
        granted(&open, &open_agent, named, wire).await,
        Some(Vec::new())
    );
}

#[tokio::test]
async fn post_turn_enforces_tool_policy() {
    assert_policy_cases(Wire::Post).await;
}

#[tokio::test]
async fn ws_turn_enforces_tool_policy() {
    assert_policy_cases(Wire::Ws).await;
}
