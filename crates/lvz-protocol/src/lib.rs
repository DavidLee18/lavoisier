//! `lvz-protocol` — the only stable public contract in Lavoisier.
//!
//! It defines the normalised [`Event`] stream plus the [`Provider`], [`Tool`],
//! [`Gateway`], [`Tuner`], and [`Deliberator`] traits and their supporting types. It performs **no I/O**
//! and has **zero** provider- or gateway-specific knowledge: every other crate depends on
//! it, and it depends on nothing of theirs. Swapping a transport, adding a provider, or
//! adding a gateway never touches this crate (see §3–§5).
//!
//! ```text
//!   gateways ─┐
//!   providers ┼─► lvz-protocol ◄─ lvz-agent / lvz-context / lvz-tools
//!   tuner ────┘
//! ```

#![warn(missing_docs)]

mod agent;
mod batch;
mod confirm;
mod context;
mod deliberate;
mod event;
mod gate;
mod gateway;
mod job;
mod message;
mod policy;
mod provider;
mod retry;
mod scope;
mod telemetry;
mod tool;
mod tune;
mod work;

pub use agent::{AgentError, AgentHandle, TurnRequest};
pub use batch::{batch_item, BatchItem, BatchProvider, BatchTask};
pub use confirm::{
    confirmed_call, enter_confirmed, live_probe, set_live_probe, ConfirmedCall, LiveProbe, Liveness,
};
pub use context::{enter_turn, origin, resolve_origin, turn_context, Origin, TurnContext};
pub use deliberate::{DeliberateError, Deliberation, DeliberationContext, Deliberator};
pub use event::{CostWeights, Event, StopReason, Usage};
pub use gate::{ToolDecision, ToolGate};
pub use gateway::{Gateway, GatewayError};
pub use job::{
    fails_closed_on_restart, reattach_from_artifact, AcceptedJob, JobError, JobId, LongTool,
    MAX_JOBS_PER_SESSION,
};
pub use message::{
    BuiltinTool, ChatRequest, ContentBlock, McpServer, MediaSource, Message, OutputFormat, Role,
    ServerTool, SystemPrompt, ThinkingLevel, ToolChoice, ToolDef,
};
pub use policy::{effective_tools, tool_permitted, tools_for, ToolPolicy};
pub use provider::{
    builtin_tool_capability, negotiate, server_tool_capability, with_negotiated, Capabilities,
    Capability, Negotiated, Provider, ProviderCaps, ProviderError,
};
pub use retry::{is_transient_status, retry_transient};
pub use scope::{
    enter_tool_grant, enter_work_scope, tool_grant, tool_grant_slice, work_scope, ToolGrant,
    WorkScope,
};
pub use telemetry::{TaskTelemetry, TelemetrySink};
pub use tool::{
    admit_tool_images, Pending, Tool, ToolError, ToolImage, ToolOutput, MAX_TOOL_IMAGE_BASE64,
};
pub use tune::{Archetype, Knobs, ModelTier, NoopTuner, Outcome, RepoProfile, TaskContext, Tuner};
pub use work::{EcsFault, HidFault, ProgressNote, ProgressTx, WorkError, WorkLease};

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chat_request_builder_roundtrips_through_serde() {
        let req = ChatRequest::new("grok-4")
            .system("You are terse.")
            .push(Message::user("hello"))
            .max_tokens(256);

        let json = serde_json::to_string(&req).expect("serialize");
        let back: ChatRequest = serde_json::from_str(&json).expect("deserialize");
        assert_eq!(back.model, "grok-4");
        assert_eq!(back.messages.len(), 1);
        assert!(matches!(back.messages[0].role, Role::User));
        assert!(!back.abort_message_before_tool);
        assert!(
            !json.contains("abort_message_before_tool"),
            "the default flag stays off the serialized request: {json}"
        );
    }

    #[test]
    fn abort_message_before_tool_roundtrips_only_when_set() {
        let mut on = ChatRequest::new("grok-4");
        on.abort_message_before_tool = true;
        let json = serde_json::to_string(&on).expect("serialize");
        let back: ChatRequest = serde_json::from_str(&json).expect("deserialize");
        assert!(back.abort_message_before_tool);
        let legacy: ChatRequest =
            serde_json::from_str(r#"{"model":"grok-4","messages":[],"max_tokens":1024}"#)
                .expect("old requests omit the flag");
        assert!(!legacy.abort_message_before_tool);
    }

    #[test]
    fn noop_tuner_returns_static_defaults_and_swallows_observations() {
        let tuner = NoopTuner;
        let ctx = TaskContext {
            archetype: Archetype::SingleFileEdit,
            repo: RepoProfile::default(),
            caps: Capabilities::default(),
            model: ModelTier::Balanced,
            model_id: "test-model".to_string(),
            repo_id: String::new(),
        };
        let knobs = tuner.select(&ctx);
        assert_eq!(knobs, Knobs::default());
        // observe() must never panic or mutate observable state.
        tuner.observe(&ctx, &knobs, &Outcome::default());
    }

    #[test]
    fn default_capabilities_are_conservative() {
        let caps = Capabilities::default();
        for c in Capability::ALL {
            assert!(!caps.supports(*c), "{c:?} should not be on by default");
        }
    }

    #[test]
    fn capability_all_is_complete() {
        // `Capabilities::all()` is built from `Capability::ALL`, so a variant missing from that
        // list would silently never be advertised by anything. Round-trip catches the omission.
        let all = Capabilities::all();
        for c in Capability::ALL {
            assert!(all.supports(*c));
        }
        assert_eq!(Capability::ALL.len(), 16);
    }
}
