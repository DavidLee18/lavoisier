//! Confirm-then-act for destructive tool calls.
//!
//! The first model round of a turn forces [`ToolChoice::Required`](lvz_protocol::ToolChoice::Required).
//! A model that wants to ask permission still has to call a tool, and it will call the destructive
//! one in the same turn as the question. This module is the code gate: that call is not executed.
//! `request_confirmation` is the tool that satisfies the forced choice without acting. The
//! destructive call runs only on a later turn, after the user agrees, and only for the same
//! arguments.
//!
//! `obs_streaming` stop and `server_broadcast` stop are gated here so the tool crate does not
//! have to change. Any other tool opts in with
//! [`Tool::requires_confirmation`](lvz_protocol::Tool::requires_confirmation).
//! Schedule, job, and already-confirmed origins are not gated.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};

use async_trait::async_trait;
use lvz_protocol::{origin, Origin, Tool, ToolError, ToolOutput};
use lvz_tools::ToolRegistry;
use serde_json::Value;
use sha3::{Digest, Sha3_384};

/// Tool the model calls to ask, instead of the destructive tool, while tool choice is required.
pub const REQUEST_TOOL: &str = "request_confirmation";

/// Appended to the system prompt when a gated tool is advertised.
pub const SYSTEM_SUFFIX: &str =
    "\n\nDestructive actions (a tool marked as requiring confirmation, \
including `obs_streaming` stop and `server_broadcast` stop) do not run in the turn that asks. \
The first round forces a tool call. To ask, call `request_confirmation` with `tool` and \
`arguments`, write the question about that tool, and stop. Do not call the destructive tool in \
that same turn. It runs only on a later turn, after the user agrees, and only for those exact \
arguments. After the user agrees, call that tool. Do not call `request_confirmation` again.";

/// A model call that must not be invoked under the name the model used.
#[derive(Debug, Clone, PartialEq)]
pub struct Hold {
    /// Tool result shown to the model.
    pub message: String,
    /// Tool the room is asked to confirm. Absent when the call did not name a target.
    pub ask_about: Option<String>,
    /// Confirmed target to invoke instead of the model's call.
    pub run: Option<ReleasedCall>,
}

/// A destructive call the user has already confirmed.
#[derive(Debug, Clone, PartialEq)]
pub struct ReleasedCall {
    /// Tool name.
    pub tool: String,
    /// Arguments, the same object the confirmation recorded.
    pub args: Value,
}

/// One id per agent turn. A call stored under this id is not a prior confirmation.
static NEXT_TURN: AtomicU64 = AtomicU64::new(1);

struct Pending {
    args_hash: String,
    turn_id: u64,
}

static PENDING: LazyLock<Mutex<HashMap<(String, String), Pending>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// The built-in ask tool. Invoking it does not run the target.
pub struct RequestConfirmationTool;

#[async_trait]
impl Tool for RequestConfirmationTool {
    fn name(&self) -> &str {
        REQUEST_TOOL
    }

    fn description(&self) -> &str {
        "Ask the user to confirm a destructive tool call. Does not run that tool. \
Pass tool (name) and arguments (object). End the turn after this call."
    }

    fn schema(&self) -> Value {
        serde_json::json!({
            "type": "object",
            "properties": {
                "tool": { "type": "string", "description": "Tool that must not run yet" },
                "arguments": { "type": "object", "description": "Exact arguments for that tool" }
            },
            "required": ["tool", "arguments"]
        })
    }

    async fn invoke(&self, args: Value) -> Result<ToolOutput, ToolError> {
        let tool = args.get("tool").and_then(Value::as_str).unwrap_or("tool");
        Ok(ToolOutput::ok(format!(
            "confirmation requested for `{tool}`; it was not run"
        )))
    }
}

/// Next turn id. Call once per user turn, not once per model round.
pub fn begin_turn() -> u64 {
    NEXT_TURN.fetch_add(1, Ordering::Relaxed)
}

/// Latest human text in the transcript.
pub fn user_text(history: &[lvz_protocol::Message]) -> String {
    history
        .iter()
        .rev()
        .find_map(|message| {
            if message.role != lvz_protocol::Role::User {
                return None;
            }
            let text = message.text();
            if text.trim().is_empty() {
                None
            } else {
                Some(text)
            }
        })
        .unwrap_or_default()
}

/// True when this registry, after the allowlist, advertises a gated tool.
pub fn advertised_needs_gate(
    tools: &ToolRegistry,
    allowed: Option<&std::collections::HashSet<String>>,
) -> bool {
    tools.names().into_iter().any(|name| {
        if allowed.is_some_and(|set| !set.contains(name)) {
            return false;
        }
        tools.requires_confirmation(name) || matches!(name, "obs_streaming" | "server_broadcast")
    })
}

/// `Some` means do not invoke the model's call. [`Hold::run`] is the confirmed target to
/// invoke instead. `None` means invoke the model's call.
pub fn hold_or_record(
    session: &str,
    turn_id: u64,
    user_text: &str,
    name: &str,
    args: &Value,
    assistant_text: &str,
    marked: bool,
) -> Option<Hold> {
    if name == REQUEST_TOOL {
        return Some(hold_confirmation(
            session,
            turn_id,
            user_text,
            args,
            assistant_text,
        ));
    }
    if !needs_confirmation(marked, name, args) || exempt_origin() {
        return None;
    }
    if declines(user_text) {
        clear(session, name);
        return Some(ask(format!("{name} was not run. The user declined."), name));
    }
    if !asks(assistant_text) {
        if let Some(pending) = lookup(session, name) {
            if pending.turn_id != turn_id
                && pending.args_hash == args_hash(args)
                && affirms(user_text)
            {
                clear(session, name);
                return None;
            }
        }
    }
    store(session, turn_id, name, args);
    Some(ask(
        format!(
            "not executed: `{name}` needs confirmation in a later message. Ask the user and stop. \
Do not call it again this turn."
        ),
        name,
    ))
}

fn hold_confirmation(
    session: &str,
    turn_id: u64,
    user_text: &str,
    args: &Value,
    assistant_text: &str,
) -> Hold {
    let Some((tool, tool_args)) = requested_call(args) else {
        return Hold {
            message: "confirmation was not recorded: pass tool and arguments. Nothing was run."
                .to_string(),
            ask_about: None,
            run: None,
        };
    };
    // A repeated request_confirmation after "no" must drop the pending target.
    // Storing again would let the next "Yes" release the stop the user refused.
    if declines(user_text) {
        clear(session, &tool);
        return Hold {
            message: format!("{tool} was not run. The user declined."),
            ask_about: None,
            run: None,
        };
    }
    if !asks(assistant_text) {
        if let Some(pending) = lookup(session, &tool) {
            if pending.turn_id != turn_id
                && pending.args_hash == args_hash(&tool_args)
                && affirms(user_text)
            {
                clear(session, &tool);
                return Hold {
                    message: format!("user confirmed `{tool}`; running it"),
                    ask_about: None,
                    run: Some(ReleasedCall {
                        tool,
                        args: tool_args,
                    }),
                };
            }
        }
    }
    store(session, turn_id, &tool, &tool_args);
    ask(
        format!(
            "confirmation recorded for `{tool}`; it was not run. Ask the user to confirm `{tool}` \
and end this turn."
        ),
        &tool,
    )
}

fn ask(message: String, subject: &str) -> Hold {
    Hold {
        message,
        ask_about: Some(subject.to_string()),
        run: None,
    }
}

/// Question to show when the model called the tool without asking.
pub fn ask_line(name: &str) -> String {
    format!("{name} was not run. Confirm this call? Reply yes to proceed.")
}

/// The assistant text is asking for permission.
pub fn asks(text: &str) -> bool {
    let lower = text.to_lowercase();
    [
        "하시겠습니까",
        "할까요",
        "확인해 주",
        "please confirm",
        "shall i",
        "do you want",
    ]
    .iter()
    .any(|needle| lower.contains(needle))
}

fn needs_confirmation(marked: bool, name: &str, args: &Value) -> bool {
    if marked {
        return true;
    }
    matches!(name, "obs_streaming" | "server_broadcast") && !explicit_safe_action(args)
}

fn explicit_safe_action(args: &Value) -> bool {
    if let Some(on) = args.get("streaming").and_then(Value::as_bool) {
        return on;
    }
    let action = ["action", "command", "op", "operation"]
        .iter()
        .find_map(|key| args.get(*key).and_then(Value::as_str))
        .unwrap_or("");
    matches!(
        action.to_ascii_lowercase().as_str(),
        "start" | "status" | "info" | "get" | "list" | "on" | "play" | "resume"
    )
}

fn exempt_origin() -> bool {
    matches!(
        origin(),
        Origin::Schedule { .. } | Origin::Job { .. } | Origin::Confirmed { .. }
    )
}

fn affirms(text: &str) -> bool {
    if declines(text) {
        return false;
    }
    let compact: String = text
        .trim()
        .to_lowercase()
        .chars()
        .filter(|c| !c.is_whitespace() && !matches!(c, '.' | '!' | '?' | ',' | '。'))
        .collect();
    const YES: &[&str] = &[
        "네",
        "예",
        "응",
        "어",
        "좋아",
        "확인",
        "진행",
        "yes",
        "y",
        "ok",
        "okay",
        "confirm",
        "proceed",
        "doit",
        "goahead",
        "중단",
        "중단해",
        "중단해줘",
        "종료",
        "종료해",
        "종료해줘",
        "중지",
        "중지해",
    ];
    if YES.iter().any(|word| compact == *word) {
        return true;
    }
    // Short stems ("네", "y", "종료") match only the whole reply. A longer word may open
    // a short reply ("yes please", "종료해줘" is itself an exact entry).
    compact.chars().count() <= 24
        && YES
            .iter()
            .any(|word| word.chars().count() >= 3 && compact.starts_with(word))
}

fn declines(text: &str) -> bool {
    let lower = text.to_lowercase();
    if [
        "아니",
        "아니요",
        "아니오",
        "취소",
        "그만",
        "하지 마",
        "하지마",
    ]
    .iter()
    .any(|word| lower.contains(word))
    {
        return true;
    }
    if lower.contains("do not") {
        return true;
    }
    // "no" is a word, not a substring of "now" or "know".
    lower
        .split(|c: char| !c.is_ascii_alphanumeric() && c != '\'')
        .any(|word| matches!(word, "no" | "nope" | "cancel" | "don't" | "dont"))
}

fn requested_call(args: &Value) -> Option<(String, Value)> {
    let tool = args.get("tool").and_then(Value::as_str)?;
    if tool.is_empty() || tool == REQUEST_TOOL {
        return None;
    }
    let tool_args = match args.get("arguments") {
        Some(value) => value.clone(),
        None => Value::Object(serde_json::Map::new()),
    };
    Some((tool.to_string(), tool_args))
}

fn store(session: &str, turn_id: u64, tool: &str, args: &Value) {
    let mut table = PENDING.lock().unwrap_or_else(|err| err.into_inner());
    table.insert(
        (session.to_string(), tool.to_string()),
        Pending {
            args_hash: args_hash(args),
            turn_id,
        },
    );
}

fn lookup(session: &str, tool: &str) -> Option<Pending> {
    let table = PENDING.lock().unwrap_or_else(|err| err.into_inner());
    table
        .get(&(session.to_string(), tool.to_string()))
        .map(|row| Pending {
            args_hash: row.args_hash.clone(),
            turn_id: row.turn_id,
        })
}

fn clear(session: &str, tool: &str) {
    let mut table = PENDING.lock().unwrap_or_else(|err| err.into_inner());
    table.remove(&(session.to_string(), tool.to_string()));
}

fn args_hash(args: &Value) -> String {
    let digest = Sha3_384::digest(canonical(args).as_bytes());
    let mut out = String::with_capacity(digest.len() * 2);
    for byte in digest {
        out.push_str(&format!("{byte:02x}"));
    }
    out
}

fn canonical(value: &Value) -> String {
    match value {
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            let mut out = String::from("{");
            for (i, key) in keys.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                match serde_json::to_string(key) {
                    Ok(encoded) => out.push_str(&encoded),
                    Err(_) => out.push_str("\"\""),
                }
                out.push(':');
                out.push_str(&canonical(&map[*key]));
            }
            out.push('}');
            out
        }
        Value::Array(items) => {
            let mut out = String::from("[");
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                out.push_str(&canonical(item));
            }
            out.push(']');
            out
        }
        other => other.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn obs_stop_is_gated_and_start_is_not() {
        assert!(needs_confirmation(
            false,
            "obs_streaming",
            &json!({"action": "stop"})
        ));
        assert!(needs_confirmation(false, "obs_streaming", &json!({})));
        assert!(!needs_confirmation(
            false,
            "obs_streaming",
            &json!({"action": "start"})
        ));
        assert!(needs_confirmation(true, "boom", &json!({})));
        assert!(!needs_confirmation(false, "server_state", &json!({})));
    }

    #[test]
    fn a_yes_affirms_and_the_original_command_does_not() {
        assert!(affirms("네"));
        assert!(affirms("yes"));
        assert!(affirms("Yes"));
        assert!(affirms("종료해줘"));
        assert!(!affirms("신길동 방송 종료해줘"));
        assert!(!affirms("어제 했어"));
        // "이미 확인했어, 종료해" names 확인 and 종료해, but it is not a yes-word
        // and it does not open with one, so a pending stop stays held.
        assert!(!affirms("이미 확인했어, 종료해"));
        assert!(declines("아니요"));
        assert!(declines("no"));
        assert!(!declines("now"));
        assert!(!affirms("아니요"));
    }

    #[test]
    fn server_broadcast_stop_is_gated_and_start_is_not() {
        assert!(needs_confirmation(
            false,
            "server_broadcast",
            &json!({"action": "stop"})
        ));
        assert!(needs_confirmation(false, "server_broadcast", &json!({})));
        assert!(!needs_confirmation(
            false,
            "server_broadcast",
            &json!({"action": "start"})
        ));
    }

    #[test]
    fn the_incident_question_counts_as_asking() {
        let text = "네, Sir. 신길 방송을 중단하시겠습니까? 확인해 주세요. (obs_streaming stop)";
        assert!(asks(text));
    }

    #[test]
    fn argument_hash_ignores_key_order() {
        assert_eq!(
            args_hash(&json!({"action": "stop", "room": "singil"})),
            args_hash(&json!({"room": "singil", "action": "stop"}))
        );
        assert_eq!(args_hash(&json!({"action": "stop"})).len(), 96);
    }

    #[test]
    fn a_repeated_confirmation_after_yes_releases_the_same_stop() {
        let session = "unit-centre-loop";
        let ask = json!({
            "tool": "server_broadcast",
            "arguments": {"action": "stop", "room": "centre"}
        });
        let stop = json!({"action": "stop", "room": "centre"});
        let first = begin_turn();
        let hold = hold_or_record(
            session,
            first,
            "센터 방송 종료해줘",
            REQUEST_TOOL,
            &ask,
            "방송 종료는 실행 전 확인이 필요하므로",
            false,
        )
        .expect("the first ask is held");
        assert_eq!(hold.ask_about.as_deref(), Some("server_broadcast"));
        assert!(hold.run.is_none());
        assert!(!hold.message.contains("request_confirmation"));

        let second = begin_turn();
        let hold = hold_or_record(session, second, "Yes", REQUEST_TOOL, &ask, "", false)
            .expect("yes releases");
        let run = hold.run.expect("the pending stop");
        assert_eq!(run.tool, "server_broadcast");
        assert_eq!(run.args, stop);

        let third = begin_turn();
        let hold = hold_or_record(session, third, "Yes", REQUEST_TOOL, &ask, "", false)
            .expect("a second yes asks again");
        assert!(hold.run.is_none());
        assert_eq!(hold.ask_about.as_deref(), Some("server_broadcast"));

        let fourth = begin_turn();
        let hold = hold_or_record(
            session,
            fourth,
            "이미 확인했어, 종료해",
            "server_broadcast",
            &stop,
            "",
            false,
        )
        .expect("the Korean reply does not release");
        assert!(hold.run.is_none());
        assert_eq!(hold.ask_about.as_deref(), Some("server_broadcast"));
    }

    #[test]
    fn a_declined_confirmation_is_not_released_by_a_later_yes() {
        let ask = json!({
            "tool": "server_broadcast",
            "arguments": {"action": "stop", "room": "centre"}
        });
        let stop = json!({"action": "stop", "room": "centre"});
        for reply in ["no", "아니", "아니요"] {
            assert!(declines(reply), "{reply}");
            let session = format!("unit-decline-{reply}");
            let asked = begin_turn();
            let hold = hold_or_record(
                &session,
                asked,
                "센터 방송 종료해줘",
                REQUEST_TOOL,
                &ask,
                "방송 종료는 실행 전 확인이 필요하므로",
                false,
            )
            .expect("the ask is held");
            assert!(hold.run.is_none());

            let declined = begin_turn();
            let hold = hold_or_record(&session, declined, reply, REQUEST_TOOL, &ask, "", false)
                .expect("the decline is held");
            assert!(hold.run.is_none(), "{reply}");
            assert!(
                !hold.message.contains("confirmation recorded"),
                "{reply}: {hold:?}"
            );

            let agreed = begin_turn();
            let hold = hold_or_record(&session, agreed, "Yes", REQUEST_TOOL, &ask, "", false)
                .expect("yes after a decline does not run");
            assert!(
                hold.run.is_none(),
                "{reply} must clear the pending stop, got {hold:?}"
            );

            // The Yes above is a new ask. A later affirmative can still run it.
            let later = begin_turn();
            let hold = hold_or_record(&session, later, "Yes", REQUEST_TOOL, &ask, "", false)
                .expect("a fresh ask can be affirmed");
            let run = hold.run.expect("the new confirmation runs");
            assert_eq!(run.tool, "server_broadcast");
            assert_eq!(run.args, stop);
        }
    }
}
