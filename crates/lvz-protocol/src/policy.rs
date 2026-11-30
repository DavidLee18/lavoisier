//! Room and member tool permissions shared by the gateways.
//!
//! [`ToolPolicy::tools_for`] is the Matrix rule: `None` means the turn is unconstrained.
//! [`ToolPolicy::closed_tools_for`] is the HTTP and WebSocket rule. A turn with no sender
//! context, or with no applicable map entry, is granted no tools. A caller-supplied list
//! can only narrow that grant.

use std::collections::{HashMap, HashSet};

/// Longest `sender` accepted by [`ToolPolicy::closed_tools_for`], in bytes, after trimming.
const MAX_SENDER_BYTES: usize = 255;

/// Per-room and per-member tool allowlists.
///
/// Room keys are room ids (on the HTTP path, the turn's `session`). Member keys are sender
/// ids. An empty policy has no entries.
#[derive(Debug, Clone, Default)]
pub struct ToolPolicy {
    room_tools: HashMap<String, HashSet<String>>,
    user_tools: HashMap<String, HashSet<String>>,
}

impl ToolPolicy {
    /// Replace the room map. Each room id maps to the tools permitted in that room.
    /// A room absent from the map is unconstrained in [`Self::tools_for`].
    pub fn with_room_tools(mut self, map: impl IntoIterator<Item = (String, Vec<String>)>) -> Self {
        self.room_tools = map
            .into_iter()
            .map(|(room, tools)| (room, tools.into_iter().collect()))
            .collect();
        self
    }

    /// Replace the member map. Each user id maps to the tools permitted to that member.
    ///
    /// An empty map leaves members unconstrained (room policy only). A non-empty map is an
    /// allowlist: a sender it does not name gets no tools. Listed members are intersected
    /// with the room policy. See [`Self::tools_for`].
    pub fn with_user_tools(mut self, map: impl IntoIterator<Item = (String, Vec<String>)>) -> Self {
        self.user_tools = map
            .into_iter()
            .map(|(user, tools)| (user, tools.into_iter().collect()))
            .collect();
        self
    }

    /// How many rooms have an explicit tool set.
    pub fn room_count(&self) -> usize {
        self.room_tools.len()
    }

    /// How many members have an explicit tool set.
    pub fn member_count(&self) -> usize {
        self.user_tools.len()
    }

    /// Sender text [`Self::closed_tools_for`] will treat as a principal.
    ///
    /// Trims `sender`. Returns `None` when it is absent, empty, whitespace-only, or longer
    /// than 255 bytes.
    pub fn accepted_sender(sender: Option<&str>) -> Option<&str> {
        let sender = sender?.trim();
        if sender.is_empty() || sender.len() > MAX_SENDER_BYTES {
            None
        } else {
            Some(sender)
        }
    }

    /// The effective allowlist for a `(room, sender)`, or `None` when the turn is
    /// unconstrained (the agent's full tool set).
    ///
    /// When the member map is empty, a room absent from the room map yields `None`, and a
    /// listed room yields that room's set. When the member map is non-empty and `sender` is
    /// absent from it, the result is `Some(Vec::new())` — no tools, including in a room with
    /// no room entry. A listed member is intersected with the room set when the room is also
    /// listed; otherwise that member's own set is used. An empty `Some` means "no tools".
    pub fn tools_for(&self, room: &str, sender: &str) -> Option<Vec<String>> {
        // A non-empty member map is an allowlist. A sender it does not name must not inherit
        // the room's tools or the unconstrained catalogue.
        if !self.user_tools.is_empty() && !self.user_tools.contains_key(sender) {
            return Some(Vec::new());
        }
        let room_set = self.room_tools.get(room);
        let user_set = self.user_tools.get(sender);
        match (room_set, user_set) {
            (None, None) => None,
            (Some(r), None) => Some(r.iter().cloned().collect()),
            (None, Some(u)) => Some(u.iter().cloned().collect()),
            (Some(r), Some(u)) => Some(r.intersection(u).cloned().collect()),
        }
    }

    /// Tools an HTTP or WebSocket turn may use. Always a concrete list, sorted and
    /// de-duplicated. Never the unconstrained catalogue.
    ///
    /// 1. Trim `sender`. Absent, empty, whitespace-only, or longer than 255 bytes grants
    ///    nothing, even when `requested` names every tool.
    /// 2. Otherwise start from [`Self::tools_for`]. `None` (no entry applies) grants nothing.
    ///    `Some(set)` is that set.
    /// 3. When `requested` is `Some`, intersect with it. The caller can narrow the grant,
    ///    including down to nothing, and cannot add a name the policy did not already allow.
    pub fn closed_tools_for(
        &self,
        room: &str,
        sender: Option<&str>,
        requested: Option<&[String]>,
    ) -> Vec<String> {
        let Some(sender) = Self::accepted_sender(sender) else {
            return Vec::new();
        };
        let Some(mut base) = self.tools_for(room, sender) else {
            return Vec::new();
        };
        if let Some(requested) = requested {
            let allow: HashSet<&str> = requested.iter().map(String::as_str).collect();
            base.retain(|name| allow.contains(name.as_str()));
        }
        base.sort();
        base.dedup();
        base
    }
}

/// Matrix-shaped grant from raw maps. `None` means unconstrained.
///
/// HTTP and WebSocket turns do not call this. They use [`ToolPolicy::closed_tools_for`],
/// which always returns a concrete list. Confirm and cancel call [`effective_tools`] and
/// [`tool_permitted`], which share this decision.
pub fn tools_for(
    room_tools: &HashMap<String, HashSet<String>>,
    user_tools: &HashMap<String, HashSet<String>>,
    room: &str,
    sender: &str,
) -> Option<Vec<String>> {
    if !user_tools.is_empty() && !user_tools.contains_key(sender) {
        return Some(Vec::new());
    }
    let room_set = room_tools.get(room);
    let user_set = user_tools.get(sender);
    match (room_set, user_set) {
        (None, None) => None,
        (Some(r), None) => Some(r.iter().cloned().collect()),
        (None, Some(u)) => Some(u.iter().cloned().collect()),
        (Some(r), Some(u)) => Some(r.intersection(u).cloned().collect()),
    }
}

/// Same decision as [`tools_for`]. The name the confirm gate and the cancel hook use.
pub fn effective_tools(
    room_tools: &HashMap<String, HashSet<String>>,
    user_tools: &HashMap<String, HashSet<String>>,
    room: &str,
    user: &str,
) -> Option<Vec<String>> {
    tools_for(room_tools, user_tools, room, user)
}

/// Whether `tool` is inside a grant. `None` grants every tool.
pub fn tool_permitted(grant: Option<&[String]>, tool: &str) -> bool {
    match grant {
        None => true,
        Some(names) => names.iter().any(|name| name == tool),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn every() -> Vec<String> {
        vec!["read_file".into(), "shell".into(), "write_file".into()]
    }

    fn intersected() -> ToolPolicy {
        ToolPolicy::default()
            .with_room_tools([("!ops:hs".into(), vec!["shell".into(), "read_file".into()])])
            .with_user_tools([(
                "@admin:hs".into(),
                vec!["read_file".into(), "write_file".into()],
            )])
    }

    #[test]
    fn no_sender_context_grants_nothing_even_when_every_tool_is_requested() {
        let policy = intersected();
        let requested = every();
        let long = "x".repeat(256);
        let senders: [Option<&str>; 4] = [None, Some(""), Some("   \t\n"), Some(long.as_str())];
        for sender in senders {
            assert_eq!(
                policy.closed_tools_for("!ops:hs", sender, Some(&requested)),
                Vec::<String>::new(),
                "sender {sender:?}"
            );
        }
        // The boundary is 255 bytes. A listed sender of that length still resolves.
        let sender = "s".repeat(255);
        let policy = ToolPolicy::default()
            .with_user_tools([(sender.clone(), vec!["read_file".into(), "shell".into()])]);
        assert_eq!(
            policy.closed_tools_for("!room", Some(&sender), Some(&every())),
            vec!["read_file".to_string(), "shell".to_string()]
        );
    }

    #[test]
    fn no_policy_and_a_valid_sender_grants_nothing() {
        let policy = ToolPolicy::default();
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), Some(&every())),
            Vec::<String>::new()
        );
        assert!(policy.tools_for("!ops:hs", "@admin:hs").is_none());
    }

    #[test]
    fn unlisted_sender_on_a_non_empty_member_map_grants_nothing() {
        let policy = intersected();
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@guest:hs"), None),
            Vec::<String>::new()
        );
        assert_eq!(
            policy.closed_tools_for("!other:hs", Some("@guest:hs"), None),
            Vec::<String>::new()
        );
        assert_eq!(policy.tools_for("!ops:hs", "@guest:hs"), Some(Vec::new()));
        assert_eq!(policy.tools_for("!other:hs", "@guest:hs"), Some(Vec::new()));
    }

    #[test]
    fn listed_sender_gets_the_intersection() {
        let policy = intersected();
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("  @admin:hs\n"), None),
            vec!["read_file".to_string()]
        );
        // Listed member, room absent from the room map: the member's own set.
        assert_eq!(
            policy.closed_tools_for("!other:hs", Some("@admin:hs"), None),
            vec!["read_file".to_string(), "write_file".to_string()]
        );
    }

    #[test]
    fn requested_list_only_narrows() {
        let policy = ToolPolicy::default()
            .with_room_tools([(
                "!ops:hs".into(),
                vec![
                    "write_file".into(),
                    "shell".into(),
                    "read_file".into(),
                    "shell".into(),
                ],
            )])
            .with_user_tools([(
                "@admin:hs".into(),
                vec!["shell".into(), "read_file".into(), "write_file".into()],
            )]);
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), None),
            vec![
                "read_file".to_string(),
                "shell".to_string(),
                "write_file".to_string()
            ]
        );
        let subset = vec!["write_file".into(), "read_file".into(), "read_file".into()];
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), Some(&subset)),
            vec!["read_file".to_string(), "write_file".to_string()]
        );
        let superset = vec![
            "read_file".into(),
            "shell".into(),
            "nope".into(),
            "zzz".into(),
        ];
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), Some(&superset)),
            vec!["read_file".to_string(), "shell".to_string()]
        );
        let unrelated = vec!["nope".into()];
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), Some(&unrelated)),
            Vec::<String>::new()
        );
        assert_eq!(
            policy.closed_tools_for("!ops:hs", Some("@admin:hs"), Some(&[])),
            Vec::<String>::new()
        );
    }

    #[test]
    fn tools_for_is_none_when_neither_map_applies() {
        let room_only = ToolPolicy::default()
            .with_room_tools([("!ops:hs".into(), vec!["shell".into(), "read_file".into()])]);
        assert!(room_only.tools_for("!other:hs", "@guest:hs").is_none());
        let mut room = room_only.tools_for("!ops:hs", "@guest:hs").unwrap();
        room.sort();
        assert_eq!(room, vec!["read_file".to_string(), "shell".to_string()]);
        // Empty member map does not fail closed: the room set still applies.
        assert_eq!(
            room_only.closed_tools_for("!ops:hs", Some("@guest:hs"), None),
            vec!["read_file".to_string(), "shell".to_string()]
        );
        assert!(ToolPolicy::default()
            .tools_for("!ops:hs", "@guest:hs")
            .is_none());
    }

    fn map(pairs: &[(&str, &[&str])]) -> HashMap<String, HashSet<String>> {
        pairs
            .iter()
            .map(|(k, v)| {
                (
                    (*k).to_string(),
                    v.iter().map(|s| (*s).to_string()).collect(),
                )
            })
            .collect()
    }

    fn sorted(grant: Option<Vec<String>>) -> Option<Vec<String>> {
        grant.map(|mut v| {
            v.sort();
            v
        })
    }

    #[test]
    fn free_function_matches_the_matrix_rules() {
        let rooms = map(&[("!ops:hs", &["shell", "read_file"])]);
        let users = map(&[("@admin:hs", &["read_file", "write_file"])]);
        assert_eq!(
            sorted(tools_for(&rooms, &users, "!ops:hs", "@admin:hs")),
            Some(vec!["read_file".into()])
        );
        assert_eq!(
            tools_for(&rooms, &users, "!ops:hs", "@guest:hs"),
            Some(Vec::new())
        );
        assert_eq!(
            tools_for(&rooms, &HashMap::new(), "!other:hs", "@guest:hs"),
            None
        );
        assert!(effective_tools(&rooms, &users, "!ops:hs", "@admin:hs").is_some());
        assert!(tool_permitted(None, "shell"));
        assert!(!tool_permitted(Some(&[]), "shell"));
        assert!(tool_permitted(Some(&["shell".into()]), "shell"));
    }
}
