//! Fixture-driven tests for the xAI Responses transport.
//!
//! `tests/fixtures/xai-responses-*.sse` are **recorded live streams**. xAI documents the Responses
//! request body but not its streaming events, so these recordings — not the docs — are the
//! decoder's specification. If the wire moves, re-record rather than guess.

use futures::StreamExt;
use lvz_protocol::{Event, StopReason};
use lvz_xai::ResponsesTransport;

/// Drive the real provider `stream()` against a local server replaying a recorded fixture, so the
/// test exercises the same path a live call takes (negotiation, HTTP, decoder) rather than poking
/// at the decoder directly.
async fn events_from_fixture(fixture: &str) -> Vec<Event> {
    use std::net::SocketAddr;
    use tokio::io::AsyncWriteExt;
    use tokio::net::TcpListener;

    let body = std::fs::read_to_string(format!(
        "{}/tests/fixtures/{fixture}",
        env!("CARGO_MANIFEST_DIR")
    ))
    .expect("fixture must exist");

    let listener = TcpListener::bind::<SocketAddr>("127.0.0.1:0".parse().unwrap())
        .await
        .unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        let (mut sock, _) = listener.accept().await.unwrap();
        // Read the request headers so the client's write completes, then reply with the recording.
        let mut buf = [0u8; 8192];
        let _ = tokio::io::AsyncReadExt::read(&mut sock, &mut buf).await;
        let head = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: {}\r\n\r\n",
            body.len()
        );
        sock.write_all(head.as_bytes()).await.unwrap();
        sock.write_all(body.as_bytes()).await.unwrap();
        sock.flush().await.unwrap();
    });

    let provider = ResponsesTransport::with_base_url("test-key", format!("http://{addr}/v1"));
    let mut req = lvz_protocol::ChatRequest::new("grok-4.6");
    req.messages = vec![lvz_protocol::Message::user("hi")];
    let mut stream = <ResponsesTransport as lvz_protocol::Provider>::stream(&provider, req)
        .await
        .expect("stream must open");
    let mut out = Vec::new();
    use futures::StreamExt;
    while let Some(ev) = stream.next().await {
        out.push(ev.expect("no decode errors in a recorded stream"));
    }
    out
}

#[tokio::test]
async fn tool_call_echoes_the_call_id_not_the_item_id() {
    // THE trap this transport carries: the stream reports two ids per tool call. `id` (`fc_…`)
    // correlates the argument deltas; `call_id` (`call-…`) is what must be echoed back on the
    // result. They are different strings, and emitting the item id yields a tool result the
    // provider cannot match — the loop then stalls with no error to explain why.
    let events = events_from_fixture("xai-responses-toolcall.sse").await;

    let call_id = "call-055b61a7-eb60-4674-a42a-e910871fd1c3-0";
    let item_id = "fc_16d1dacd-2732-9d47-a131-d6e1e83b4981_0";

    let starts: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::ToolUseStart { id, name } => Some((id.as_str(), name.as_str())),
            _ => None,
        })
        .collect();
    assert_eq!(starts, vec![(call_id, "read_file")], "{events:?}");

    // The delta frame is keyed by item_id on the wire; it must come out under the call id.
    let deltas: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::ToolUseDelta { id, json } => Some((id.as_str(), json.as_str())),
            _ => None,
        })
        .collect();
    assert_eq!(
        deltas,
        vec![(call_id, r#"{"path":"notes.txt"}"#)],
        "{events:?}"
    );

    let ends: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::ToolUseEnd { id } => Some(id.as_str()),
            _ => None,
        })
        .collect();
    assert_eq!(ends, vec![call_id], "{events:?}");

    // And the item id must appear nowhere in the emitted stream.
    let rendered = format!("{events:?}");
    assert!(
        !rendered.contains(item_id),
        "the fc_ item id leaked into the event stream: {rendered}"
    );
}

#[tokio::test]
async fn a_turn_that_called_a_tool_ends_as_tool_use() {
    let events = events_from_fixture("xai-responses-toolcall.sse").await;
    match events.last() {
        Some(Event::Done(StopReason::ToolUse)) => {}
        other => panic!("expected Done(ToolUse), got {other:?}"),
    }
}

#[tokio::test]
async fn usage_is_read_from_the_response_envelope() {
    let events = events_from_fixture("xai-responses-toolcall.sse").await;
    let usage = events
        .iter()
        .find_map(|e| match e {
            Event::Usage(u) => Some(u),
            _ => None,
        })
        .expect("a completed response carries usage");
    assert_eq!(usage.input_tokens, 716);
    assert_eq!(usage.output_tokens, 44);
    // input_tokens_details.cached_tokens is the cache READ; xAI has no cache-creation counter,
    // which is also why this transport declares no PromptCaching.
    assert_eq!(usage.cache_read_tokens, 512);
    assert_eq!(usage.cache_creation_tokens, 0);
}

#[tokio::test]
async fn text_thinking_citations_and_server_tools_decode() {
    let events = events_from_fixture("xai-responses-stream.sse").await;

    let text: String = events
        .iter()
        .filter_map(|e| match e {
            Event::TextDelta(t) => Some(t.as_str()),
            _ => None,
        })
        .collect();
    assert!(!text.is_empty(), "expected answer text: {events:?}");

    let thinking: String = events
        .iter()
        .filter_map(|e| match e {
            Event::Thinking(t) => Some(t.as_str()),
            _ => None,
        })
        .collect();
    assert!(!thinking.is_empty(), "expected a reasoning summary");

    let citations: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::Citation { source, .. } => Some(source.as_str()),
            _ => None,
        })
        .collect();
    assert!(
        citations.iter().any(|s| s.starts_with("https://")),
        "expected url citations, got {citations:?}"
    );

    // The provider-run web search must surface as a ServerToolUse/ServerToolResult pair sharing an
    // id, so a frontend can show that a search happened.
    let uses: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::ServerToolUse { id, name, .. } => Some((id.as_str(), name.as_str())),
            _ => None,
        })
        .collect();
    assert!(
        uses.iter().any(|(_, n)| *n == "web_search"),
        "expected a web_search ServerToolUse, got {uses:?}"
    );
    let results: Vec<_> = events
        .iter()
        .filter_map(|e| match e {
            Event::ServerToolResult { id, .. } => Some(id.as_str()),
            _ => None,
        })
        .collect();
    for (id, _) in &uses {
        assert!(
            results.contains(id),
            "server tool {id} was opened but never closed: {results:?}"
        );
    }

    match events.last() {
        Some(Event::Done(StopReason::EndTurn)) => {}
        other => panic!("a turn with no function call ends as EndTurn, got {other:?}"),
    }
}

use std::time::{Duration, Instant};

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

fn sse(frames: &[impl AsRef<str>]) -> String {
    let mut out = String::new();
    for frame in frames {
        out.push_str("data: ");
        out.push_str(frame.as_ref());
        out.push_str("\n\n");
    }
    out
}

fn chunk(payload: &str) -> Vec<u8> {
    let mut out = format!("{:X}\r\n", payload.len()).into_bytes();
    out.extend_from_slice(payload.as_bytes());
    out.extend_from_slice(b"\r\n");
    out
}

fn reasoning_added() -> &'static str {
    r#"{"type":"response.output_item.added","item":{"id":"rs_1","type":"reasoning","summary":[],"status":"in_progress"}}"#
}

fn reasoning_delta(text: &str) -> String {
    format!(
        r#"{{"type":"response.reasoning_summary_text.delta","delta":"{text}","item_id":"rs_1"}}"#
    )
}

fn message_added() -> &'static str {
    r#"{"type":"response.output_item.added","item":{"id":"msg_1","type":"message","role":"assistant","status":"in_progress","content":[]}}"#
}

fn text_delta(text: &str) -> String {
    format!(r#"{{"type":"response.output_text.delta","delta":"{text}","item_id":"msg_1"}}"#)
}

fn function_added() -> &'static str {
    r#"{"type":"response.output_item.added","item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"server_state","arguments":"{}","status":"in_progress"}}"#
}

fn completed(output_type: &str) -> String {
    format!(
        r#"{{"type":"response.completed","response":{{"status":"completed","usage":{{"input_tokens":3,"output_tokens":1,"input_tokens_details":{{"cached_tokens":0}}}},"output":[{{"type":"{output_type}"}}]}}}}"#
    )
}

struct SseScript {
    first: String,
    tail: Vec<String>,
    gap: Duration,
    finish: bool,
}

async fn read_http_headers(sock: &mut TcpStream) {
    let mut buf = Vec::new();
    let mut tmp = [0u8; 1024];
    loop {
        let n = sock.read(&mut tmp).await.expect("read request");
        assert!(n > 0, "client closed before the request");
        buf.extend_from_slice(&tmp[..n]);
        if buf.windows(4).any(|w| w == b"\r\n\r\n") {
            break;
        }
    }
}

/// Replay `script` as a chunked SSE body. Returns how many tail chunks were written
/// before the client dropped the connection.
async fn serve_script(mut sock: TcpStream, script: SseScript) -> u32 {
    sock.set_nodelay(true).expect("nodelay");
    read_http_headers(&mut sock).await;
    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nCache-Control: no-cache\r\n\r\n";
    sock.write_all(head.as_bytes()).await.expect("head");
    sock.write_all(&chunk(&script.first))
        .await
        .expect("first chunk");
    sock.flush().await.expect("flush first");
    let mut wrote = 0u32;
    let mut buf = [0u8; 64];
    for frame in &script.tail {
        tokio::select! {
            biased;
            res = sock.read(&mut buf) => {
                let _ = res;
                return wrote;
            }
            _ = tokio::time::sleep(script.gap) => {
                if sock.write_all(&chunk(frame)).await.is_err() {
                    return wrote;
                }
                if sock.flush().await.is_err() {
                    return wrote;
                }
                wrote += 1;
            }
        }
    }
    if script.finish {
        let _ = sock.write_all(b"0\r\n\r\n").await;
        let _ = sock.flush().await;
    }
    wrote
}

fn armed_request() -> lvz_protocol::ChatRequest {
    let mut req = lvz_protocol::ChatRequest::new("grok-4.3");
    req.messages = vec![lvz_protocol::Message::user("hi")];
    req.tool_choice = Some(lvz_protocol::ToolChoice::Required);
    req.abort_message_before_tool = true;
    req
}

async fn drive(req: lvz_protocol::ChatRequest, script: SseScript) -> (Vec<Event>, Duration, u32) {
    let listener = TcpListener::bind("127.0.0.1:0".parse::<std::net::SocketAddr>().unwrap())
        .await
        .unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        let (sock, _) = listener.accept().await.unwrap();
        serve_script(sock, script).await
    });
    let provider = ResponsesTransport::with_base_url("test-key", format!("http://{addr}/v1"));
    let started = Instant::now();
    let mut stream = <ResponsesTransport as lvz_protocol::Provider>::stream(&provider, req)
        .await
        .expect("stream must open");
    let mut out = Vec::new();
    let read = async {
        while let Some(ev) = stream.next().await {
            out.push(ev.expect("no transport error"));
        }
        out
    };
    let out = tokio::time::timeout(Duration::from_secs(4), read)
        .await
        .expect("stream did not finish before the deadline");
    let elapsed = started.elapsed();
    drop(stream);
    let wrote = tokio::time::timeout(Duration::from_secs(3), server)
        .await
        .expect("sse server hung after the client finished")
        .expect("sse server");
    (out, elapsed, wrote)
}

#[tokio::test]
async fn required_abort_cancels_a_message_before_the_slow_tail() {
    let delta = reasoning_delta("think");
    let tail: Vec<String> = (0..5)
        .map(|i| sse(&[text_delta(&format!("SLOWTAIL{i}"))]))
        .collect();
    let (events, elapsed, wrote) = drive(
        armed_request(),
        SseScript {
            first: sse(&[reasoning_added(), delta.as_str(), message_added()]),
            tail,
            gap: Duration::from_millis(350),
            finish: true,
        },
    )
    .await;
    assert!(
        elapsed < Duration::from_millis(1_000),
        "abort must return before the slow tail ends; elapsed {elapsed:?}, chunks {wrote}, events {events:?}"
    );
    assert!(
        wrote < 5,
        "the client must drop the SSE connection before the tail finishes, wrote {wrote}"
    );
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::Thinking(t) if t == "think")),
        "reasoning must not abort the round: {events:?}"
    );
    assert!(
        !events.iter().any(|e| matches!(e, Event::TextDelta(_))),
        "the partial message must not be emitted: {events:?}"
    );
    assert!(
        !format!("{events:?}").contains("SLOWTAIL"),
        "slow tail leaked: {events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::Other(s))) if s == StopReason::MESSAGE_BEFORE_TOOL => {}
        other => panic!("expected message_before_tool, got {other:?} from {events:?}"),
    }
}

#[tokio::test]
async fn a_text_delta_before_any_item_also_aborts() {
    let think = reasoning_delta("think");
    let secret = text_delta("SECRET");
    let more = text_delta("MORE");
    let (events, _, _) = drive(
        armed_request(),
        SseScript {
            first: sse(&[think.as_str(), secret.as_str(), more.as_str()]),
            tail: Vec::new(),
            gap: Duration::from_millis(1),
            finish: true,
        },
    )
    .await;
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::Thinking(t) if t == "think")),
        "{events:?}"
    );
    assert!(
        !events.iter().any(|e| matches!(e, Event::TextDelta(_))),
        "the first message delta must not be delivered: {events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::Other(s))) if s == StopReason::MESSAGE_BEFORE_TOOL => {}
        other => panic!("expected message_before_tool, got {other:?}"),
    }
}

#[tokio::test]
async fn message_then_function_call_in_one_chunk_does_not_emit_the_call() {
    let delta = reasoning_delta("think");
    let secret = text_delta("SECRET");
    let (events, _, _) = drive(
        armed_request(),
        SseScript {
            first: sse(&[
                reasoning_added(),
                delta.as_str(),
                message_added(),
                secret.as_str(),
                function_added(),
            ]),
            tail: Vec::new(),
            gap: Duration::from_millis(1),
            finish: true,
        },
    )
    .await;
    assert!(
        !events.iter().any(|e| matches!(e, Event::TextDelta(_))),
        "{events:?}"
    );
    assert!(
        !events
            .iter()
            .any(|e| matches!(e, Event::ToolUseStart { .. } | Event::ToolUseEnd { .. })),
        "a function call after the message must not run: {events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::Other(s))) if s == StopReason::MESSAGE_BEFORE_TOOL => {}
        other => panic!("expected message_before_tool, got {other:?} from {events:?}"),
    }
}

#[tokio::test]
async fn reasoning_items_alone_do_not_abort() {
    let delta = reasoning_delta("only-reasoning");
    let done = completed("reasoning");
    let (events, elapsed, wrote) = drive(
        armed_request(),
        SseScript {
            first: sse(&[reasoning_added(), delta.as_str()]),
            tail: vec![sse(&[done.as_str()])],
            gap: Duration::from_millis(400),
            finish: true,
        },
    )
    .await;
    assert!(
        elapsed >= Duration::from_millis(300),
        "reasoning must keep the stream open until it actually ends; elapsed {elapsed:?}, wrote {wrote}, events {events:?}"
    );
    assert_eq!(wrote, 1, "the terminal frame must be read, not aborted");
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::Thinking(t) if t.contains("only-reasoning"))),
        "{events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::EndTurn)) => {}
        other => panic!("reasoning-only must finish normally, got {other:?}"),
    }
}

#[tokio::test]
async fn function_call_before_a_message_is_not_aborted() {
    let after = text_delta("after-tool");
    let done = completed("function_call");
    let (events, _, _) = drive(
        armed_request(),
        SseScript {
            first: sse(&[
                reasoning_added(),
                function_added(),
                message_added(),
                after.as_str(),
                done.as_str(),
            ]),
            tail: Vec::new(),
            gap: Duration::from_millis(1),
            finish: true,
        },
    )
    .await;
    assert!(
        events.iter().any(|e| matches!(
            e,
            Event::ToolUseStart { name, .. } if name == "server_state"
        )),
        "the function call must be kept: {events:?}"
    );
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::TextDelta(t) if t == "after-tool")),
        "text after a function call is not an early message: {events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::ToolUse)) => {}
        other => panic!("expected ToolUse, got {other:?} from {events:?}"),
    }
}

#[tokio::test]
async fn without_the_abort_flag_a_required_round_still_delivers_the_message() {
    let mut req = armed_request();
    req.abort_message_before_tool = false;
    let hello = text_delta("hello");
    let done = completed("message");
    let (events, _, _) = drive(
        req,
        SseScript {
            first: sse(&[
                reasoning_added(),
                message_added(),
                hello.as_str(),
                done.as_str(),
            ]),
            tail: Vec::new(),
            gap: Duration::from_millis(1),
            finish: true,
        },
    )
    .await;
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::TextDelta(t) if t == "hello")),
        "flag off keeps today's stream: {events:?}"
    );
    match events.last() {
        Some(Event::Done(StopReason::EndTurn)) => {}
        other => panic!("expected EndTurn, got {other:?}"),
    }
}
