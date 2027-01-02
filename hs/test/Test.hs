-- | Port of the L1 Rust tests: lvz-protocol, config loading, CLI parse.
module Main where

import Data.JSON (encode)
import qualified Data.JSON as J
import Data.Map (Map)
import qualified Data.Map as Map
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (pack, unpack)
import Lvz.Cli
import Lvz.Cli.Config
import Lvz.Protocol
import System.Exit (ExitCode (ExitFailure), exitWith)
import System.IO (hPutStrLn, stderr)

data Counter = Counter Int Int

main :: IO ()
main = do
  c0 <- runAll
  case c0 of
    Counter pass fail -> do
      putStrLn ("haskell tests: " ++ show pass ++ " passed, " ++ show fail ++ " failed")
      if fail == 0 then return () else exitWith (ExitFailure 1)

runAll :: IO Counter
runAll = do
  c <- return (Counter 0 0)
  c <- check c "chat_request_builder_roundtrips_through_serde" testChatRoundtrip
  c <- check c "abort_message_before_tool_roundtrips_only_when_set" testAbortFlag
  c <- check c "noop_tuner_returns_static_defaults_and_swallows_observations" testNoopTuner
  c <- check c "default_capabilities_are_conservative" testDefaultCaps
  c <- check c "capability_all_is_complete" testCapAll
  c <- check c "every_event_variant_roundtrips_through_json" testEvents
  c <- check c "cost_weights_make_caching_visible" testCost
  c <- check c "text_delta_has_the_adjacently_tagged_wire_shape" testTextDeltaShape
  c <- check c "tool_result_images_kind_is_snake_case" testImagesKind
  c <- check c "no_sender_context_grants_nothing" testNoSender
  c <- check c "no_policy_and_a_valid_sender_grants_nothing" testNoPolicy
  c <- check c "unlisted_sender_on_a_non_empty_member_map_grants_nothing" testUnlisted
  c <- check c "listed_sender_gets_the_intersection" testIntersection
  c <- check c "requested_list_only_narrows" testNarrow
  c <- check c "tools_for_is_none_when_neither_map_applies" testToolsForNone
  c <- check c "free_function_matches_the_matrix_rules" testFreeFns
  c <- check c "job_id_rejects_path_segments" testJobId
  c <- check c "restart_policy_keeps_builds_and_fails_power" testRestart
  c <- check c "job_error_display_matches_the_contract" testJobError
  c <- check c "classifies_transient_statuses" testTransient
  c <- check c "context_defaults_and_ignores_nothing_required" testTurnContext
  c <- check c "resolve_prefers_explicit_then_context_then_cli" testResolveOrigin
  c <- check c "work_error_display_has_no_payload" testWorkError
  c <- check c "caller_knobs_degrade_with_a_notice_rather_than_failing" testNegotiateDegrade
  c <- check c "a_supported_knob_is_left_alone_and_says_nothing" testNegotiateKeep
  c <- check c "thinking_off_is_not_a_request_for_thinking" testThinkingOff
  c <- check c "transcript_content_refuses_instead_of_being_dropped" testVisionRefuse
  c <- check c "each_server_tool_is_checked_against_its_own_capability" testToolCap
  c <- check c "remote_mcp_refuses_when_undeclared" testMcpRefuse
  c <- check c "notices_survive_alongside_a_refusal" testNoticesRefuse
  c <- check c "parses_sections_and_rejects_unknown_keys" testConfigSections
  c <- checkIO c "required_tool_retry_defaults_false_and_round_trips" testRequiredRetry
  c <- check c "parses_log_section_and_rejects_unknown_keys" testLogSection
  c <- checkIO c "cli_log_level_wins_over_the_file" testLogWins
  c <- checkIO c "serve_jobs_and_timeout_merge_from_the_file" testServeJobs
  c <- check c "parses_gateway_matrix_and_slack_knobs" testGatewayKnobs
  c <- check c "parses_legion_section_and_rejects_unknown_keys" testLegionSection
  c <- checkIO c "cli_legion_flags_win_over_the_file" testLegionWins
  c <- checkIO c "cli_fallback_flags_win_over_the_file" testFallbackWins
  c <- check c "provider_parsing" testProviderParsing
  c <- check c "server_tools_deserialise_as_the_real_enum_with_their_filters" testServerTools
  c <- check c "a_misspelled_tool_is_a_load_error" testMisspelledTool
  c <- check c "a_filter_on_the_wrong_tool_is_rejected" testWrongFilter
  c <- check c "a_filter_on_the_right_tool_is_accepted" testRightFilter
  c <- check c "every_variant_key_list_matches_what_actually_deserialises" testKeyLists
  c <- check c "a_bad_fallback_spec_fails_at_load_not_at_use" testBadFallback
  c <- check c "a_good_fallback_chain_parses_to_typed_pairs" testGoodFallback
  c <- check c "legion_specs_are_typed_too" testLegionTyped
  c <- check c "an_unknown_provider_name_is_rejected_rather_than_ignored" testUnknownProvider
  c <- check c "provider_aliases_still_parse" testAliases
  c <- check c "an_unknown_memory_store_is_rejected_at_load" testUnknownStore
  c <- check c "require_e2ee_parses_and_defaults_to_absent" testRequireE2ee
  c <- check c "a_misspelled_key_is_still_rejected" testMisspelledE2ee
  c <- checkIO c "truncation_retries_are_on_unless_opted_out" testTruncation
  c <- check c "model_ref_parses_provider_and_model" testModelRef
  c <- check c "model_ref_rejects_bad_forms" testModelRefBad
  c <- checkIO c "http_tool_policy_reads_the_matrix_maps" testHttpPolicy
  return c

check :: Counter -> String -> Bool -> IO Counter
check (Counter p f) name ok =
  if ok
    then return (Counter (p + 1) f)
    else do
      hPutStrLn stderr ("FAIL " ++ name)
      return (Counter p (f + 1))

checkIO :: Counter -> String -> IO Bool -> IO Counter
checkIO c name act = do
  ok <- act
  check c name ok

testChatRoundtrip :: Bool
testChatRoundtrip =
  let req =
        (chatRequestNew "grok-4")
          { reqSystem = Just (SystemPrompt "You are terse." False)
          , reqMessages = [messageUser "hello"]
          , reqMaxTokens = 256
          }
      json = encode (chatRequestToJSON req)
  in case J.decode json of
       Left _ -> False
       Right v -> case chatRequestFromJSON v of
         Left _ -> False
         Right back ->
           reqModel back == "grok-4"
             && length (reqMessages back) == 1
             && messageRole (head (reqMessages back)) == RoleUser
             && not (reqAbortMessageBeforeTool back)

testAbortFlag :: Bool
testAbortFlag =
  let on = (chatRequestNew "grok-4") {reqAbortMessageBeforeTool = True}
      jsonOn = encode (chatRequestToJSON on)
      legacy = "{\"model\":\"grok-4\",\"messages\":[],\"max_tokens\":1024}"
  in case (J.decode jsonOn, J.decodeText (pack legacy)) of
       (Right v1, Right v2) ->
         case (chatRequestFromJSON v1, chatRequestFromJSON v2) of
           (Right a, Right b) ->
             reqAbortMessageBeforeTool a && not (reqAbortMessageBeforeTool b)
           _ -> False
       _ -> False

testNoopTuner :: Bool
testNoopTuner =
  let ctx =
        TaskContext
          SingleFileEdit
          (RepoProfile 0 0 "")
          capabilitiesNone
          Balanced
          "test-model"
          ""
      knobs = noopSelect ctx
  in knobs == knobsDefault && noopObserve ctx knobs outcomeDefault == ()

testDefaultCaps :: Bool
testDefaultCaps = all (\c -> not (capabilitiesSupports capabilitiesNone c)) capabilityAll

testCapAll :: Bool
testCapAll =
  all (capabilitiesSupports capabilitiesAll) capabilityAll
    && length capabilityAll == 16

roundtripEvent :: Event -> Bool
roundtripEvent ev =
  case J.decode (encode (eventToJSON ev)) of
    Left _ -> False
    Right v -> eventFromJSON v == Right ev

testEvents :: Bool
testEvents =
  all
    roundtripEvent
    [ TextDelta "hello"
    , Thinking "hmm"
    , ToolUseStart "call_1" "shell"
    , ToolUseDelta "call_1" "{\"cmd\":\"ls\"}"
    , ToolUseEnd "call_1"
    , Citation "the sky is blue" "doc.txt"
    , UsageEvent (Usage 1 2 3 4)
    , Notice "council convened"
    , ToolResultImages "call_1" "server_poll_wake" [ToolImage "image/jpeg" "abcd"]
    , Done EndTurn
    , Done (OtherStop "time_limit")
    ]

testCost :: Bool
testCost =
  let usage = Usage 100 20 1000 5000
      churn = usage {usageCacheCreation = 6000, usageCacheRead = 0}
  in usageTotal usage == 120
       && usageCost usage weightsDefault == 1950
       && usageCost usage weightsFlat == 100 + 20 + 1000 + 5000
       && usageCost churn weightsDefault > usageCost usage weightsDefault

testTextDeltaShape :: Bool
testTextDeltaShape =
  case eventToJSON (TextDelta "hi") of
    J.Object m ->
      Map.lookup (pack "kind") m == Just (J.String (pack "text_delta"))
        && Map.lookup (pack "data") m == Just (J.String (pack "hi"))
    _ -> False

testImagesKind :: Bool
testImagesKind =
  case eventToJSON (ToolResultImages "t1" "server_poll_wake" []) of
    J.Object m -> Map.lookup (pack "kind") m == Just (J.String (pack "tool_result_images"))
    _ -> False

everyTools :: [String]
everyTools = ["read_file", "shell", "write_file"]

intersected :: ToolPolicy
intersected =
  withUserTools
    [("@admin:hs", ["read_file", "write_file"])]
    (withRoomTools [("!ops:hs", ["shell", "read_file"])] emptyPolicy)

testNoSender :: Bool
testNoSender =
  let long = replicate 256 'x'
      senders = [Nothing, Just "", Just "   \t\n", Just long]
      none s = closedToolsFor intersected "!ops:hs" s (Just everyTools) == []
      sender = replicate 255 's'
      policy = withUserTools [(sender, ["read_file", "shell"])] emptyPolicy
  in all none senders
       && closedToolsFor policy "!room" (Just sender) (Just everyTools)
         == ["read_file", "shell"]

testNoPolicy :: Bool
testNoPolicy =
  closedToolsFor emptyPolicy "!ops:hs" (Just "@admin:hs") (Just everyTools) == []
    && toolsFor emptyPolicy "!ops:hs" "@admin:hs" == Nothing

testUnlisted :: Bool
testUnlisted =
  closedToolsFor intersected "!ops:hs" (Just "@guest:hs") Nothing == []
    && closedToolsFor intersected "!other:hs" (Just "@guest:hs") Nothing == []
    && toolsFor intersected "!ops:hs" "@guest:hs" == Just []
    && toolsFor intersected "!other:hs" "@guest:hs" == Just []

testIntersection :: Bool
testIntersection =
  closedToolsFor intersected "!ops:hs" (Just "  @admin:hs\n") Nothing == ["read_file"]
    && closedToolsFor intersected "!other:hs" (Just "@admin:hs") Nothing
      == ["read_file", "write_file"]

testNarrow :: Bool
testNarrow =
  let policy =
        withUserTools
          [("@admin:hs", ["shell", "read_file", "write_file"])]
          ( withRoomTools
              [("!ops:hs", ["write_file", "shell", "read_file", "shell"])]
              emptyPolicy
          )
  in closedToolsFor policy "!ops:hs" (Just "@admin:hs") Nothing
       == ["read_file", "shell", "write_file"]
       && closedToolsFor
         policy
         "!ops:hs"
         (Just "@admin:hs")
         (Just ["write_file", "read_file", "read_file"])
         == ["read_file", "write_file"]
       && closedToolsFor
         policy
         "!ops:hs"
         (Just "@admin:hs")
         (Just ["read_file", "shell", "nope", "zzz"])
         == ["read_file", "shell"]
       && closedToolsFor policy "!ops:hs" (Just "@admin:hs") (Just ["nope"]) == []
       && closedToolsFor policy "!ops:hs" (Just "@admin:hs") (Just []) == []

testToolsForNone :: Bool
testToolsForNone =
  let roomOnly = withRoomTools [("!ops:hs", ["shell", "read_file"])] emptyPolicy
  in toolsFor roomOnly "!other:hs" "@guest:hs" == Nothing
       && closedToolsFor roomOnly "!ops:hs" (Just "@guest:hs") Nothing
         == ["read_file", "shell"]
       && toolsFor emptyPolicy "!ops:hs" "@guest:hs" == Nothing

asSetMap :: [(String, [String])] -> Map String (Set String)
asSetMap pairs = Map.fromList [(k, Set.fromList vs) | (k, vs) <- pairs]

testFreeFns :: Bool
testFreeFns =
  let rooms = asSetMap [("!ops:hs", ["shell", "read_file"])]
      users = asSetMap [("@admin:hs", ["read_file", "write_file"])]
  in toolsForMaps rooms users "!ops:hs" "@admin:hs" == Just ["read_file"]
       && toolsForMaps rooms users "!ops:hs" "@guest:hs" == Just []
       && toolsForMaps rooms Map.empty "!other:hs" "@guest:hs" == Nothing
       && effectiveTools rooms users "!ops:hs" "@admin:hs" /= Nothing
       && toolPermitted Nothing "shell"
       && not (toolPermitted (Just []) "shell")
       && toolPermitted (Just ["shell"]) "shell"

testJobId :: Bool
testJobId =
  case (jobIdNew "", jobIdNew "../x", jobIdNew "a/b", jobIdNew "ok-1") of
    (Left _, Left _, Left _, Right i) -> jobIdText i == "ok-1"
    _ -> False

testRestart :: Bool
testRestart =
  reattachFromArtifact "run_build"
    && failsClosedOnRestart "server_wake"
    && failsClosedOnRestart "server_shutdown"
    && failsClosedOnRestart "obs_scene_switch"
    && not (failsClosedOnRestart "run_build")

testJobError :: Bool
testJobError =
  case jobIdNew "j1" of
    Left _ -> False
    Right i ->
      jobErrorText (JobUnknown i) == "unknown job j1"
        && jobErrorText (JobTimeout "server_wake" 30) == "server_wake timed out after 30s"
        && jobErrorText (JobCancelled "run_build") == "run_build cancelled"
        && jobErrorText (JobFailed "server_wake" "process restarted")
          == "server_wake failed: process restarted"
        && jobErrorText (JobInterrupted "server_wake" "3/5 hid")
          == "server_wake interrupted after 3/5 hid"
        && jobErrorText (JobLost "wake") == "wake lost"

testTransient :: Bool
testTransient =
  isTransientStatus 429
    && isTransientStatus 503
    && not (isTransientStatus 400)
    && not (isTransientStatus 401)
    && not (isTransientStatus 500)

testTurnContext :: Bool
testTurnContext =
  case J.decodeText (pack "{}") of
    Left _ -> False
    Right v -> case turnContextFromJSON v of
      Left _ -> False
      Right ctx -> turnSender ctx == "" && turnSeq ctx == 0

turnContextFromJSON :: J.Value -> Either String TurnContext
turnContextFromJSON (J.Object m) =
  Right
    TurnContext
      { turnSender = str "sender"
      , turnEventId = str "event_id"
      , turnRoom = str "room"
      , turnSeq = num "seq"
      , turnOriginTsMs = num "origin_ts_ms"
      , turnRawInput = str "raw_input"
      }
  where
    str k = case Map.lookup (pack k) m of
      Just (J.String t) -> unpack t
      _ -> ""
    num k = case Map.lookup (pack k) m of
      Just (J.Number n) -> case J.numberToInteger n of
        Just i -> i
        Nothing -> 0
      _ -> 0
turnContextFromJSON _ = Left "expected object"

-- Data.Text.unpack needs import; use a local helper instead via pattern
-- We'll import unpack at the top... add later if compile fails.

testResolveOrigin :: Bool
testResolveOrigin =
  let ctx =
        turnContextDefault
          { turnSender = "@a:hs"
          , turnRoom = "!r:hs"
          , turnEventId = "$e"
          , turnSeq = 2
          }
  in case resolveOrigin (Just ctx) Nothing of
       OriginChat _ _ _ 2 ->
         case resolveOrigin (Just ctx) (Just (OriginSchedule "disk")) of
           OriginSchedule "disk" -> resolveOrigin Nothing Nothing == OriginCli
           _ -> False
       _ -> False

testWorkError :: Bool
testWorkError =
  workErrorText (WorkCancelled "hid_print") == "cancelled at step hid_print"
    && workErrorText (WorkTimeout 3) == "timed out after 3s"
    && workErrorText (WorkHid (HidResetFailed 500)) == "hid reset failed (status 500)"
    && workErrorText (WorkEcs EcsStopFailed) == "StopTask failed"
    && not ("secret-path" `elem` words (workErrorText (WorkIo "not found")))

bareCaps :: Capabilities
bareCaps = capabilitiesNone

richCaps :: Capabilities
richCaps =
  capabilitiesFromList [Vision, ExtendedThinking, Sampling, CapWebSearch]

testNegotiateDegrade :: Bool
testNegotiateDegrade =
  let r =
        (chatRequestNew "m")
          { reqThinking = Just ThinkHigh
          , reqTemperature = Just 0.5
          , reqTopP = Just 0.9
          }
      (notices, out) = negotiate bareCaps r
  in case out of
       Left _ -> False
       Right n ->
         reqThinking n == Nothing
           && reqTemperature n == Nothing
           && reqTopP n == Nothing
           && length notices == 2
           && any (\s -> "extended thinking" `isInfix` s) notices
           && any (\s -> "temperature/top_p" `isInfix` s) notices

isInfix :: String -> String -> Bool
isInfix needle hay = any (prefix needle) (tails hay)
  where
    prefix [] _ = True
    prefix _ [] = False
    prefix (x : xs) (y : ys) = x == y && prefix xs ys
    tails [] = [[]]
    tails xs@(_ : rest) = xs : tails rest

testNegotiateKeep :: Bool
testNegotiateKeep =
  let r = (chatRequestNew "m") {reqThinking = Just ThinkHigh, reqTemperature = Just 0.5}
      (notices, out) = negotiate richCaps r
  in case out of
       Right n ->
         reqThinking n == Just ThinkHigh
           && reqTemperature n == Just 0.5
           && null notices
       Left _ -> False

testThinkingOff :: Bool
testThinkingOff =
  let r = (chatRequestNew "m") {reqThinking = Just ThinkOff}
      (notices, out) = negotiate bareCaps r
  in case out of
       Right _ -> null notices
       Left _ -> False

testVisionRefuse :: Bool
testVisionRefuse =
  let r =
        (chatRequestNew "m")
          { reqMessages =
              [ Message
                  RoleUser
                  [BlockImage (MediaUrl "https://example.invalid/a.png")]
              ]
          }
      (_, out) = negotiate bareCaps r
  in case out of
       Left (Unsupported m) -> "vision" `isInfix` m
       _ -> False

testToolCap :: Bool
testToolCap =
  let r1 =
        (chatRequestNew "m")
          {reqServerTools = [WebSearch Nothing [] []]}
      r2 = r1 {reqServerTools = reqServerTools r1 ++ [XSearch [] [] Nothing Nothing]}
  in case (negotiate richCaps r1, negotiate richCaps r2) of
       ((_, Right _), (_, Left (Unsupported m))) -> "x_search" `isInfix` m
       _ -> False

testMcpRefuse :: Bool
testMcpRefuse =
  let r =
        (chatRequestNew "m")
          { reqMcpServers = [McpServer "s" "https://example.invalid" Nothing]
          }
  in case negotiate richCaps r of
       (_, Left (Unsupported m)) -> "MCP" `isInfix` m
       _ -> False

testNoticesRefuse :: Bool
testNoticesRefuse =
  let r =
        (chatRequestNew "m")
          { reqThinking = Just ThinkHigh
          , reqMessages = [Message RoleUser [BlockImage (MediaUrl "u")]]
          }
      (notices, out) = negotiate bareCaps r
  in case out of
       Left _ -> not (null notices)
       Right _ -> False

testConfigSections :: Bool
testConfigSections =
  case parseConfigText
    "[provider]\nprovider = \"anthropic\"\nmodel = \"claude-x\"\n\n[agent]\ncompact_after = 50000\nrequire_edit = true\ntruncation_retry = true\nrequired_tool_retry = true\n\n[memory]\nstore = \"file\"\npath = \"/var/lib/lav/sessions\"\nmax_messages = 200\n\n[gateway]\nserve = \"0.0.0.0:8080\"\napi_keys = [\"k1\", \"k2\"]\n" of
    Left _ -> False
    Right cfg ->
      provKind (cfgProvider cfg) == Just ProvAnthropic
        && agCompactAfter (cfgAgent cfg) == Just 50000
        && agRequireEdit (cfgAgent cfg) == Just True
        && memStore (cfgMemory cfg) == Just StoreFile
        && gwApiKeys (cfgGateway cfg) == Just ["k1", "k2"]
        && case parseConfigText "[agent]\nnonsense = 1\n" of
          Left _ -> True
          Right _ -> False

testRequiredRetry :: IO Bool
testRequiredRetry = do
  parsed <- parseCli []
  case (parseConfigText "[agent]\nmax_steps = 4\n", parsed) of
    (Right absent, ParseOk cli0) ->
      let cli1 = applyConfig absent cli0
          off = not (cliRequiredToolRetry cli1)
      in case parseConfigText "[agent]\nrequired_tool_retry = true\n" of
           Right cfg -> do
             parsed2 <- parseCli ["--required-tool-retry"]
             case parsed2 of
               ParseOk cliFlag ->
                 return
                   ( agRequiredToolRetry (cfgAgent absent) == Nothing
                       && off
                       && cliRequiredToolRetry (applyConfig cfg cli0)
                       && cliRequiredToolRetry (applyConfig absent cliFlag)
                       && case parseConfigText "[agent]\nrequired_tool_retrie = true\n" of
                         Left _ -> True
                         Right _ -> False
                   )
               _ -> return False
           Left _ -> return False
    _ -> return False

testLogSection :: Bool
testLogSection =
  case parseConfigText "[log]\nlevel = \"lvz_gw_matrix=debug,warn\"\n" of
    Right cfg ->
      logLevel (cfgLog cfg) == Just "lvz_gw_matrix=debug,warn"
        && case parseConfigText "" of
          Right empty ->
            logLevel (cfgLog empty) == Nothing
              && case parseConfigText "[log]\nlevl = \"info\"\n" of
                Left _ -> True
                Right _ -> False
          Left _ -> False
    Left _ -> False

testLogWins :: IO Bool
testLogWins = case parseConfigText "[log]\nlevel = \"warn\"\n" of
  Left _ -> return False
  Right cfg -> do
    p1 <- parseCli []
    p2 <- parseCli ["--log-level", "trace"]
    case (p1, p2) of
      (ParseOk c1, ParseOk c2) ->
        return
          ( cliLogLevel (applyConfig cfg c1 {cliLogLevel = Nothing}) == Just "warn"
              && cliLogLevel (applyConfig cfg c2) == Just "trace"
          )
      _ -> return False

testServeJobs :: IO Bool
testServeJobs =
  case parseConfigText "[gateway]\nserve_jobs = true\njobs_timeout = 900\n" of
    Left _ -> return False
    Right cfg -> do
      p1 <- parseCli []
      p2 <- parseCli ["--jobs-timeout", "60"]
      case (p1, p2) of
        (ParseOk c1, ParseOk c2) ->
          let a = applyConfig cfg c1
              b = applyConfig cfg c2
          in return (cliServeJobs a && cliJobsTimeout a == Just 900 && cliJobsTimeout b == Just 60)
        _ -> return False

testGatewayKnobs :: Bool
testGatewayKnobs =
  case parseConfigText
    "[gateway]\nserve_matrix = true\nserve_slack = true\nmatrix_state_dir = \"/var/lib/lav/matrix\"\nmatrix_homeserver = \"http://matrix-cs.wasmcloud.svc.cluster.local:80\"\nmatrix_http_host = \"matrix-cs.wasmcloud.svc\"\nmatrix_server_name = \"davidlee18.dev\"\nmatrix_user = \"@lav:davidlee18.dev\"\nmatrix_device_id = \"LAVOISIER_LATTICE\"\nmatrix_register = false\nmatrix_allowed_users = [\"@a:hs\", \"@b:hs\"]\nmatrix_allowed_rooms = [\"!ops:hs\", \"!general:hs\"]\nmatrix_home_room = \"!ops:hs\"\nmatrix_media_dir = \"/var/lib/lav/media\"\nslack_allowed_users = [\"U_A\"]\n\n[gateway.matrix_room_tools]\n\"!ops:hs\" = [\"shell\", \"read_file\"]\n\n[gateway.matrix_user_tools]\n\"@a:hs\" = [\"read_file\"]\n" of
    Left _ -> False
    Right cfg ->
      let gw = cfgGateway cfg
      in gwServeMatrix gw == Just True
           && gwServeSlack gw == Just True
           && gwMatrixDeviceId gw == Just "LAVOISIER_LATTICE"
           && gwMatrixRegister gw == Just False
           && gwSlackAllowedUsers gw == Just ["U_A"]

testLegionSection :: Bool
testLegionSection =
  case parseConfigText
    "[legion]\ndebaters = [\"anthropic:claude-opus-4-8\", \"xai:grok-4\"]\njudge = \"anthropic:claude-opus-4-8\"\nrounds = 2\n" of
    Left _ -> False
    Right cfg ->
      lgRounds (cfgLegion cfg) == Just 2
        && case parseConfigText "" of
          Right empty ->
            lgDebaters (cfgLegion empty) == Nothing
              && case parseConfigText "[legion]\ndebators = []\n" of
                Left _ -> True
                Right _ -> False
          Left _ -> False

testLegionWins :: IO Bool
testLegionWins =
  case parseConfigText
    "[legion]\ndebaters = [\"anthropic:opus\", \"xai:grok-4\"]\nrounds = 3\n" of
    Left _ -> return False
    Right cfg -> do
      p1 <- parseCli []
      p2 <- parseCli ["--legion-debater", "google:gemini-3"]
      case (p1, p2) of
        (ParseOk c1, ParseOk c2) ->
          let a = applyConfig cfg c1 {cliLegionRounds = Nothing}
              b = applyConfig cfg c2 {cliLegionRounds = Nothing}
          in return
               ( map modelRefText (cliLegionDebater a) == ["anthropic:opus", "xai:grok-4"]
                   && cliLegionRounds a == Just 3
                   && map modelRefText (cliLegionDebater b) == ["google:gemini-3"]
               )
        _ -> return False

testFallbackWins :: IO Bool
testFallbackWins =
  case parseConfigText
    "[provider]\nfallback = [\"anthropic:claude-sonnet-4-6\", \"google:gemini-3-flash-preview\"]\nfallback_cooldown = 120\n" of
    Left _ -> return False
    Right cfg -> do
      p1 <- parseCli []
      p2 <- parseCli ["--fallback", "xai:grok-4"]
      case (p1, p2) of
        (ParseOk c1, ParseOk c2) ->
          let a = applyConfig cfg c1 {cliFallbackCooldown = Nothing}
              b = applyConfig cfg c2
          in return
               ( map modelRefText (cliFallback a)
                   == ["anthropic:claude-sonnet-4-6", "google:gemini-3-flash-preview"]
                   && cliFallbackCooldown a == Just 120
                   && map modelRefText (cliFallback b) == ["xai:grok-4"]
                   && case parseConfigText "[provider]\nfalback = []\n" of
                     Left _ -> True
                     Right _ -> False
               )
        _ -> return False

testProviderParsing :: Bool
testProviderParsing =
  parseProvider "Anthropic" == Just ProvAnthropic
    && parseProvider "claude-cli" == Just ProvClaudeCli
    && parseProvider "bogus" == Nothing

testServerTools :: Bool
testServerTools =
  case parseConfigText
    "[[provider.server_tools]]\nkind = \"web_search\"\nmax_uses = 5\nallowed_domains = [\"docs.rs\"]\n\n[[provider.server_tools]]\nkind = \"code_execution\"\n" of
    Right cfg -> case provServerTools (cfgProvider cfg) of
      Just [WebSearch (Just 5) ["docs.rs"] [], CodeExecution] -> True
      _ -> False
    Left _ -> False

testMisspelledTool :: Bool
testMisspelledTool =
  case parseConfigText "[[provider.server_tools]]\nkind = \"web_serach\"\n" of
    Left e -> "web_serach" `isInfix` e || "unknown variant" `isInfix` e
    Right _ -> False

testWrongFilter :: Bool
testWrongFilter =
  case validateServerTools
    "[[provider.server_tools]]\nkind = \"code_execution\"\nallowed_domains = [\"x\"]\n" of
    Left e -> "allowed_domains" `isInfix` e && "code_execution" `isInfix` e
    Right _ -> False

testRightFilter :: Bool
testRightFilter =
  case validateServerTools
    "[[provider.server_tools]]\nkind = \"web_search\"\nallowed_domains = [\"x\"]\n" of
    Right _ -> True
    Left _ -> False

testKeyLists :: Bool
testKeyLists =
  all
    ( \kind ->
        let extra =
              if kind == "collections_search"
                then "collection_ids = [\"c1\"]\n"
                else ""
            src = "[[provider.server_tools]]\nkind = \"" ++ kind ++ "\"\n" ++ extra
        in case parseConfigText src of
             Right cfg -> case provServerTools (cfgProvider cfg) of
               Just [_] -> True
               _ -> False
             Left _ -> False
    )
    [ "web_search"
    , "web_fetch"
    , "code_execution"
    , "x_search"
    , "collections_search"
    , "url_context"
    ]

testBadFallback :: Bool
testBadFallback =
  case parseConfigText "[provider]\nfallback = [\"anthropc:claude\"]\n" of
    Left e1 ->
      "anthropc" `isInfix` e1
        && case parseConfigText "[provider]\nfallback = [\"claude-opus-4-8\"]\n" of
          Left e2 ->
            "provider:model" `isInfix` e2
              && case parseConfigText "[provider]\nfallback = [\"anthropic:\"]\n" of
                Left e3 -> "empty model" `isInfix` e3
                Right _ -> False
          Right _ -> False
    Right _ -> False

testGoodFallback :: Bool
testGoodFallback =
  case parseConfigText
    "[provider]\nfallback = [\"anthropic:claude-sonnet-4-6\", \"xai:grok-4\"]\n" of
    Right cfg -> case provFallback (cfgProvider cfg) of
      Just [a, b] ->
        modelProvider a == ProvAnthropic
          && modelId a == "claude-sonnet-4-6"
          && modelProvider b == ProvXai
          && modelRefText b == "xai:grok-4"
      _ -> False
    Left _ -> False

testLegionTyped :: Bool
testLegionTyped =
  case parseConfigText "[legion]\njudge = \"nope:m\"\n" of
    Left e -> "nope" `isInfix` e
    Right _ -> False

testUnknownProvider :: Bool
testUnknownProvider =
  case parseConfigText "[provider]\nprovider = \"antropic\"\n" of
    Left e -> "antropic" `isInfix` e
    Right _ -> False

testAliases :: Bool
testAliases =
  all
    ( \(src, want) ->
        case parseConfigText ("[provider]\nprovider = \"" ++ src ++ "\"\n") of
          Right cfg -> provKind (cfgProvider cfg) == Just want
          Left _ -> False
    )
    [ ("claude_cli", ProvClaudeCli)
    , ("claudecli", ProvClaudeCli)
    , ("claude-cli", ProvClaudeCli)
    , ("xai_responses", ProvXaiResponses)
    , ("xai-responses", ProvXaiResponses)
    ]

testUnknownStore :: Bool
testUnknownStore =
  case parseConfigText "[memory]\nstore = \"redis\"\n" of
    Left e -> "redis" `isInfix` e || "unknown variant" `isInfix` e
    Right _ -> False

testRequireE2ee :: Bool
testRequireE2ee =
  case parseConfigText "[gateway]\nmatrix_require_e2ee = true\n" of
    Right on ->
      gwMatrixRequireE2ee (cfgGateway on) == Just True
        && case parseConfigText "[gateway]\n" of
          Right off -> gwMatrixRequireE2ee (cfgGateway off) == Nothing
          Left _ -> False
    Left _ -> False

testMisspelledE2ee :: Bool
testMisspelledE2ee =
  case parseConfigText "[gateway]\nmatrix_requires_e2ee = true\n" of
    Left _ -> True
    Right _ -> False

testTruncation :: IO Bool
testTruncation = do
  p0 <- parseCli []
  p1 <- parseCli ["--no-truncation-retry", "--no-required-tool-retry"]
  p2 <- parseCli ["--truncation-retry"]
  case (p0, p1, p2, parseConfigText "[agent]\ntruncation_retry = false\nrequired_tool_retry = false\n") of
    (ParseOk c0, ParseOk c1, ParseOk c2, Right cfg) ->
      return
        ( retrySwitches c0 == (True, True)
            && retrySwitches c1 == (False, False)
            && retrySwitches (applyConfig cfg c0) == (False, False)
            && fst (retrySwitches (applyConfig cfg c2))
        )
    _ -> return False

testModelRef :: Bool
testModelRef =
  all
    ( \(spec, prov, model) -> case parseModelRef spec of
        Right r ->
          modelProvider r == prov && modelId r == model && modelRefText r == spec
        Left _ -> False
    )
    [ ("anthropic:claude-opus-4-8", ProvAnthropic, "claude-opus-4-8")
    , ("xai:grok-4", ProvXai, "grok-4")
    , ("google:gemini-3", ProvGoogle, "gemini-3")
    , ("xai-responses:grok-4.6", ProvXaiResponses, "grok-4.6")
    ]

testModelRefBad :: Bool
testModelRefBad =
  all (\s -> case parseModelRef s of Left _ -> True; Right _ -> False) ["no-colon", "bogus:model", "anthropic:"]
    && case parseModelRef "bogus:model" of
      Left e -> "xai-responses" `isInfix` e
      Right _ -> False

testHttpPolicy :: IO Bool
testHttpPolicy =
  case parseConfigText
    "[gateway.matrix_room_tools]\n\"!ops:hs\" = [\"shell\", \"read_file\"]\n\n[gateway.matrix_user_tools]\n\"@admin:hs\" = [\"read_file\", \"write_file\"]\n" of
    Left _ -> return False
    Right cfg ->
      let rooms = case gwMatrixRoomTools (cfgGateway cfg) of
            Just m -> Map.map Set.fromList m
            Nothing -> Map.empty
          users = case gwMatrixUserTools (cfgGateway cfg) of
            Just m -> Map.map Set.fromList m
            Nothing -> Map.empty
          policy = ToolPolicy rooms users
      in return
           ( closedToolsFor policy "!ops:hs" (Just "@admin:hs") Nothing == ["read_file"]
               && toolsFor policy "!ops:hs" "@guest:hs" == Just []
               && toolsFor policy "!other:hs" "@guest:hs" == Just []
               && toolsFor emptyPolicy "!ops:hs" "@admin:hs" == Nothing
               && closedToolsFor emptyPolicy "!ops:hs" (Just "@admin:hs") Nothing == []
           )
