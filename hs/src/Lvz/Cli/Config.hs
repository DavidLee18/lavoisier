-- | TOML configuration, matching crates/lvz-cli/src/config.rs.
-- Precedence is applied later: CLI/env win over the file.
module Lvz.Cli.Config
  ( Config (..)
  , ProviderSection (..)
  , AgentSection (..)
  , MemorySection (..)
  , GatewaySection (..)
  , LegionSection (..)
  , McpSection (..)
  , LogSection (..)
  , JobsSection (..)
  , TraceSection (..)
  , ConfirmSection (..)
  , ConfirmRule (..)
  , ModelRef (..)
  , ProviderKind (..)
  , StoreKind (..)
  , FsKind (..)
  , defaultConfig
  , parseProvider
  , parseProviderCli
  , providerName
  , parseModelRef
  , modelRefText
  , parseConfigText
  , loadConfig
  , validateServerTools
  ) where

import Data.Char (toLower)
import Data.List (intercalate)
import Data.Map (Map)
import qualified Data.Map as Map
import Data.Maybe (isJust)
import Data.Text (Text)
import qualified Data.Text as T
import Data.TOML (Value (..))
import qualified Data.TOML as Toml
import Directory (doesFileExist)
import Lvz.Protocol (ServerTool (..))
import System.IO (readFile)
import System.IO.Error (catchIOError, ioeGetErrorString)

data ProviderKind
  = ProvXai
  | ProvXaiResponses
  | ProvAnthropic
  | ProvGoogle
  | ProvClaudeCli
  deriving (Eq, Show)

data ModelRef = ModelRef
  { modelProvider :: ProviderKind
  , modelId :: String
  } deriving (Eq, Show)

data StoreKind = StoreMemory | StoreFile
  deriving (Eq, Show)

data FsKind = FsLocal | FsObject
  deriving (Eq, Show)

data ProviderSection = ProviderSection
  { provKind :: Maybe ProviderKind
  , provModel :: Maybe String
  , provFallback :: Maybe [ModelRef]
  , provFallbackCooldown :: Maybe Integer
  , provServerTools :: Maybe [ServerTool]
  } deriving (Eq, Show)

data AgentSection = AgentSection
  { agSummaryModel :: Maybe String
  , agCompactAfter :: Maybe Integer
  , agContextLimit :: Maybe Integer
  , agMaxSteps :: Maybe Integer
  , agMaxTokens :: Maybe Integer
  , agBudget :: Maybe Integer
  , agCheapModel :: Maybe String
  , agEscalateAfter :: Maybe Integer
  , agAdvisorModel :: Maybe String
  , agRepoSkeleton :: Maybe Integer
  , agThinking :: Maybe String
  , agPersona :: Maybe String
  , agSystem :: Maybe String
  , agRequireEdit :: Maybe Bool
  , agTruncationRetry :: Maybe Bool
  , agRequiredToolRetry :: Maybe Bool
  , agVerifyAndFix :: Maybe Bool
  , agVerifyCmd :: Maybe String
  } deriving (Eq, Show)

data MemorySection = MemorySection
  { memStore :: Maybe StoreKind
  , memPath :: Maybe String
  , memFs :: FsKind
  , memMaxMessages :: Maybe Integer
  , memMaxSessions :: Maybe Integer
  } deriving (Eq, Show)

data GatewaySection = GatewaySection
  { gwServe :: Maybe String
  , gwServeMatrix :: Maybe Bool
  , gwServeSlack :: Maybe Bool
  , gwServeJobs :: Maybe Bool
  , gwJobsTimeout :: Maybe Integer
  , gwServeA2a :: Maybe String
  , gwAcp :: Maybe Bool
  , gwTui :: Maybe Bool
  , gwTuiAutoApprove :: Maybe Bool
  , gwApiKeys :: Maybe [String]
  , gwRateLimit :: Maybe Integer
  , gwMatrixAutoJoin :: Maybe Bool
  , gwMatrixAllowedUsers :: Maybe [String]
  , gwMatrixStateDir :: Maybe String
  , gwMatrixHomeserver :: Maybe String
  , gwMatrixHttpHost :: Maybe String
  , gwMatrixServerName :: Maybe String
  , gwMatrixUser :: Maybe String
  , gwMatrixDeviceId :: Maybe String
  , gwMatrixRegister :: Maybe Bool
  , gwMatrixRequireE2ee :: Maybe Bool
  , gwMatrixAllowedRooms :: Maybe [String]
  , gwMatrixRoomTools :: Maybe (Map String [String])
  , gwMatrixUserTools :: Maybe (Map String [String])
  , gwMatrixHomeRoom :: Maybe String
  , gwMatrixMediaDir :: Maybe String
  , gwSlackAllowedUsers :: Maybe [String]
  , gwCronRetryMax :: Maybe Integer
  , gwCronRetryWait :: Maybe Integer
  , gwScheduleFile :: Maybe String
  , gwScheduleRoom :: Maybe String
  , gwScheduleRetryMax :: Maybe Integer
  , gwScheduleRetryWait :: Maybe Integer
  , gwSchedulePendingTimeout :: Maybe Integer
  } deriving (Eq, Show)

data LegionSection = LegionSection
  { lgDebaters :: Maybe [ModelRef]
  , lgJudge :: Maybe ModelRef
  , lgRounds :: Maybe Integer
  } deriving (Eq, Show)

data McpSection = McpSection
  { mcpServers :: Maybe [String]
  } deriving (Eq, Show)

data LogSection = LogSection
  { logLevel :: Maybe String
  } deriving (Eq, Show)

data JobsSection = JobsSection
  { jobsDetached :: Bool
  , jobsRecoverOnSignal :: Bool
  , jobsUserTools :: Bool
  , jobsCancelCommand :: Bool
  , jobsAliases :: Map String String
  } deriving (Eq, Show)

data TraceSection = TraceSection
  { traceEnabled :: Bool
  , traceKeep :: Integer
  } deriving (Eq, Show)

data ConfirmRule = ConfirmRule
  { ruleTool :: String
  , ruleActions :: Maybe [String]
  , ruleWhenLive :: Bool
  } deriving (Eq, Show)

data ConfirmSection = ConfirmSection
  { confirmExpiry :: Integer
  , confirmRules :: [ConfirmRule]
  } deriving (Eq, Show)

data Config = Config
  { cfgProvider :: ProviderSection
  , cfgAgent :: AgentSection
  , cfgMemory :: MemorySection
  , cfgGateway :: GatewaySection
  , cfgLegion :: LegionSection
  , cfgMcp :: McpSection
  , cfgLog :: LogSection
  , cfgJobs :: JobsSection
  , cfgTrace :: TraceSection
  , cfgConfirm :: ConfirmSection
  , cfgSource :: Maybe String
  } deriving (Eq, Show)

defaultConfig :: Config
defaultConfig =
  Config
    (ProviderSection Nothing Nothing Nothing Nothing Nothing)
    ( AgentSection
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing
    )
    (MemorySection Nothing Nothing FsLocal Nothing Nothing)
    ( GatewaySection
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing
        Nothing Nothing
    )
    (LegionSection Nothing Nothing Nothing)
    (McpSection Nothing)
    (LogSection Nothing)
    (JobsSection False False False False Map.empty)
    (TraceSection False 200)
    (ConfirmSection 300 [])
    Nothing

providerName :: ProviderKind -> String
providerName p = case p of
  ProvXai -> "xai"
  ProvXaiResponses -> "xai-responses"
  ProvAnthropic -> "anthropic"
  ProvGoogle -> "google"
  ProvClaudeCli -> "claude-cli"

-- | Config-file provider names, including the historical aliases.
parseProvider :: String -> Maybe ProviderKind
parseProvider s = case map toLower s of
  "xai" -> Just ProvXai
  "xai-responses" -> Just ProvXaiResponses
  "xai_responses" -> Just ProvXaiResponses
  "xairesponses" -> Just ProvXaiResponses
  "anthropic" -> Just ProvAnthropic
  "google" -> Just ProvGoogle
  "claude-cli" -> Just ProvClaudeCli
  "claude_cli" -> Just ProvClaudeCli
  "claudecli" -> Just ProvClaudeCli
  _ -> Nothing

-- | CLI --provider names. clap ValueEnum is case-insensitive and accepts
-- the same aliases as the config parser for this enum.
parseProviderCli :: String -> Maybe ProviderKind
parseProviderCli = parseProvider

parseModelRef :: String -> Either String ModelRef
parseModelRef spec = case break (== ':') spec of
  (_, []) ->
    Left
      ( "bad spec "
          ++ show spec
          ++ ": expected `provider:model` (e.g. `anthropic:claude-opus-4-8`)"
      )
  (prov, ':' : model)
    | null model -> Left ("bad spec " ++ show spec ++ ": empty model after `:`")
    | otherwise -> case parseProviderCli prov of
        Nothing ->
          Left
            ( "bad spec "
                ++ show spec
                ++ ": unknown provider "
                ++ show prov
                ++ " (expected xai|xai-responses|anthropic|google|claude-cli)"
            )
        Just p -> Right (ModelRef p model)
  _ -> Left ("bad spec " ++ show spec ++ ": expected `provider:model`")

modelRefText :: ModelRef -> String
modelRefText r = providerName (modelProvider r) ++ ":" ++ modelId r

------------------------------------------------------------------------
-- TOML walk
------------------------------------------------------------------------

parseConfigText :: String -> Either String Config
parseConfigText text = case Toml.parseTOMLText (T.pack text) of
  Left e -> Left (show e)
  Right v -> case v of
    Table root -> do
      denyUnknown
        root
        [ "provider"
        , "agent"
        , "memory"
        , "gateway"
        , "legion"
        , "mcp"
        , "log"
        , "jobs"
        , "trace"
        , "confirm"
        ]
        "top level"
      provider <- parseProviderSection (lookupTable root "provider")
      agent <- parseAgentSection (lookupTable root "agent")
      memory <- parseMemorySection (lookupTable root "memory")
      gateway <- parseGatewaySection (lookupTable root "gateway")
      legion <- parseLegionSection (lookupTable root "legion")
      mcp <- parseMcpSection (lookupTable root "mcp")
      logS <- parseLogSection (lookupTable root "log")
      jobs <- parseJobsSection (lookupTable root "jobs")
      trace <- parseTraceSection (lookupTable root "trace")
      confirm <- parseConfirmSection root
      validateServerTools text
      return
        ( defaultConfig
            { cfgProvider = provider
            , cfgAgent = agent
            , cfgMemory = memory
            , cfgGateway = gateway
            , cfgLegion = legion
            , cfgMcp = mcp
            , cfgLog = logS
            , cfgJobs = jobs
            , cfgTrace = trace
            , cfgConfirm = confirm
            }
        )
    _ -> Left "config root must be a table"

lookupTable :: Map Text Value -> String -> Map Text Value
lookupTable m k = case Map.lookup (T.pack k) m of
  Just (Table t) -> t
  _ -> Map.empty

denyUnknown :: Map Text Value -> [String] -> String -> Either String ()
denyUnknown m allowed where_ =
  case filter (\k -> T.unpack k `notElem` allowed) (Map.keys m) of
    [] -> Right ()
    (k : _) ->
      Left
        ( "unknown field `"
            ++ T.unpack k
            ++ "` in "
            ++ where_
            ++ ", expected one of "
            ++ intercalate ", " ["`" ++ a ++ "`" | a <- allowed]
        )

needTable :: Map Text Value -> String -> Either String (Map Text Value)
needTable m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Map.empty
  Just (Table t) -> Right t
  Just _ -> Left (k ++ " must be a table")

optString :: Map Text Value -> String -> Either String (Maybe String)
optString m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (String t) -> Right (Just (T.unpack t))
  Just _ -> Left (k ++ " must be a string")

optBool :: Map Text Value -> String -> Either String (Maybe Bool)
optBool m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (Bool b) -> Right (Just b)
  Just _ -> Left (k ++ " must be a boolean")

optInt :: Map Text Value -> String -> Either String (Maybe Integer)
optInt m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (Integer n) -> Right (Just n)
  Just _ -> Left (k ++ " must be an integer")

optStrings :: Map Text Value -> String -> Either String (Maybe [String])
optStrings m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (Array xs) -> do
    ss <- mapM asString xs
    return (Just ss)
  Just _ -> Left (k ++ " must be an array of strings")
  where
    asString (String t) = Right (T.unpack t)
    asString _ = Left (k ++ " must be an array of strings")

optModelRefs :: Map Text Value -> String -> Either String (Maybe [ModelRef])
optModelRefs m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (Array xs) -> do
    rs <- mapM parseOne xs
    return (Just rs)
  Just _ -> Left (k ++ " must be an array of provider:model strings")
  where
    parseOne (String t) = parseModelRef (T.unpack t)
    parseOne _ = Left (k ++ " entries must be strings")

optModelRef :: Map Text Value -> String -> Either String (Maybe ModelRef)
optModelRef m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (String t) -> do
    r <- parseModelRef (T.unpack t)
    return (Just r)
  Just _ -> Left (k ++ " must be a provider:model string")

stringMap :: Map Text Value -> String -> Either String (Maybe (Map String [String]))
stringMap m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just (Table t) -> do
    pairs <- mapM one (Map.toList t)
    return (Just (Map.fromList pairs))
  Just _ -> Left (k ++ " must be a table")
  where
    one (key, Array xs) = do
      ss <- mapM asStr xs
      return (T.unpack key, ss)
    one (key, _) = Left (T.unpack key ++ " must be an array of strings")
    asStr (String t) = Right (T.unpack t)
    asStr _ = Left "tool names must be strings"

aliasMap :: Map Text Value -> String -> Either String (Map String String)
aliasMap m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Map.empty
  Just (Table t) -> do
    pairs <- mapM one (Map.toList t)
    return (Map.fromList pairs)
  Just _ -> Left (k ++ " must be a table")
  where
    one (key, String t) = Right (T.unpack key, T.unpack t)
    one (key, _) = Left (T.unpack key ++ " must be a string")

parseProviderSection :: Map Text Value -> Either String ProviderSection
parseProviderSection m = do
  denyUnknown
    m
    ["provider", "model", "fallback", "fallback_cooldown", "server_tools"]
    "[provider]"
  kind <- case Map.lookup (T.pack "provider") m of
    Nothing -> Right Nothing
    Just (String t) -> case parseProvider (T.unpack t) of
      Nothing ->
        Left
          ( "unknown provider "
              ++ show (T.unpack t)
              ++ " (expected xai|xai-responses|anthropic|google|claude-cli)"
          )
      Just p -> Right (Just p)
    Just _ -> Left "provider must be a string"
  model <- optString m "model"
  fallback <- optModelRefs m "fallback"
  cooldown <- optInt m "fallback_cooldown"
  tools <- parseServerTools m
  return (ProviderSection kind model fallback cooldown tools)

parseServerTools :: Map Text Value -> Either String (Maybe [ServerTool])
parseServerTools m = case Map.lookup (T.pack "server_tools") m of
  Nothing -> Right Nothing
  Just (Array xs) -> do
    ts <- mapM parseServerTool xs
    return (Just ts)
  Just _ -> Left "server_tools must be an array of tables"

parseServerTool :: Value -> Either String ServerTool
parseServerTool (Table t) = do
  kind <- case Map.lookup (T.pack "kind") t of
    Just (String s) -> Right (T.unpack s)
    _ -> Left "[[provider.server_tools]] needs kind"
  case kind of
    "web_search" -> do
      maxUses <- optInt t "max_uses"
      allowed <- fromMaybeList (optStrings t "allowed_domains")
      blocked <- fromMaybeList (optStrings t "blocked_domains")
      return (WebSearch maxUses allowed blocked)
    "web_fetch" -> do
      maxUses <- optInt t "max_uses"
      return (WebFetch maxUses)
    "code_execution" -> Right CodeExecution
    "x_search" -> do
      allowed <- fromMaybeList (optStrings t "allowed_handles")
      blocked <- fromMaybeList (optStrings t "blocked_handles")
      fromD <- optString t "from_date"
      toD <- optString t "to_date"
      return (XSearch allowed blocked fromD toD)
    "collections_search" -> do
      ids <- optStrings t "collection_ids"
      case ids of
        Nothing -> Left "collections_search requires collection_ids"
        Just xs -> do
          lim <- optInt t "limit"
          return (CollectionsSearch xs lim)
    "url_context" -> Right UrlContext
    other -> Left ("unknown variant `" ++ other ++ "`")
parseServerTool _ = Left "server tool must be a table"

fromMaybeList :: Either String (Maybe [String]) -> Either String [String]
fromMaybeList e = case e of
  Left err -> Left err
  Right Nothing -> Right []
  Right (Just xs) -> Right xs

parseAgentSection :: Map Text Value -> Either String AgentSection
parseAgentSection m = do
  denyUnknown
    m
    [ "summary_model"
    , "compact_after"
    , "context_limit"
    , "max_steps"
    , "max_tokens"
    , "budget"
    , "cheap_model"
    , "escalate_after"
    , "advisor_model"
    , "repo_skeleton"
    , "thinking"
    , "persona"
    , "system"
    , "require_edit"
    , "truncation_retry"
    , "required_tool_retry"
    , "verify_and_fix"
    , "verify_cmd"
    ]
    "[agent]"
  summary <- optString m "summary_model"
  compact <- optInt m "compact_after"
  ctx <- optInt m "context_limit"
  steps <- optInt m "max_steps"
  tokens <- optInt m "max_tokens"
  budget <- optInt m "budget"
  cheap <- optString m "cheap_model"
  escalate <- optInt m "escalate_after"
  advisor <- optString m "advisor_model"
  skel <- optInt m "repo_skeleton"
  thinking <- optString m "thinking"
  persona <- optString m "persona"
  system <- optString m "system"
  reqEdit <- optBool m "require_edit"
  trunc <- optBool m "truncation_retry"
  reqTool <- optBool m "required_tool_retry"
  vaf <- optBool m "verify_and_fix"
  vcmd <- optString m "verify_cmd"
  return
    ( AgentSection
        summary compact ctx steps tokens budget cheap escalate advisor skel
        thinking persona system reqEdit trunc reqTool vaf vcmd
    )

parseMemorySection :: Map Text Value -> Either String MemorySection
parseMemorySection m = do
  denyUnknown m ["store", "path", "fs", "max_messages", "max_sessions"] "[memory]"
  store <- case Map.lookup (T.pack "store") m of
    Nothing -> Right Nothing
    Just (String t) -> case T.unpack t of
      "memory" -> Right (Just StoreMemory)
      "file" -> Right (Just StoreFile)
      other -> Left ("unknown variant `" ++ other ++ "`")
    Just _ -> Left "store must be a string"
  path <- optString m "path"
  fs <- case Map.lookup (T.pack "fs") m of
    Nothing -> Right FsLocal
    Just (String t) -> case T.unpack t of
      "local" -> Right FsLocal
      "object" -> Right FsObject
      other -> Left ("unknown variant `" ++ other ++ "`")
    Just _ -> Left "fs must be a string"
  maxM <- optInt m "max_messages"
  maxS <- optInt m "max_sessions"
  return (MemorySection store path fs maxM maxS)

parseGatewaySection :: Map Text Value -> Either String GatewaySection
parseGatewaySection m = do
  denyUnknown
    m
    [ "serve"
    , "serve_matrix"
    , "serve_slack"
    , "serve_jobs"
    , "jobs_timeout"
    , "serve_a2a"
    , "acp"
    , "tui"
    , "tui_auto_approve"
    , "api_keys"
    , "rate_limit"
    , "matrix_auto_join"
    , "matrix_allowed_users"
    , "matrix_state_dir"
    , "matrix_homeserver"
    , "matrix_http_host"
    , "matrix_server_name"
    , "matrix_user"
    , "matrix_device_id"
    , "matrix_register"
    , "matrix_require_e2ee"
    , "matrix_allowed_rooms"
    , "matrix_room_tools"
    , "matrix_user_tools"
    , "matrix_home_room"
    , "matrix_media_dir"
    , "slack_allowed_users"
    , "cron_retry_max"
    , "cron_retry_wait"
    , "schedule_file"
    , "schedule_room"
    , "schedule_retry_max"
    , "schedule_retry_wait"
    , "schedule_pending_timeout"
    ]
    "[gateway]"
  serve <- optString m "serve"
  serveMatrix <- optBool m "serve_matrix"
  serveSlack <- optBool m "serve_slack"
  serveJobs <- optBool m "serve_jobs"
  jobsTimeout <- optInt m "jobs_timeout"
  serveA2a <- optString m "serve_a2a"
  acp <- optBool m "acp"
  tui <- optBool m "tui"
  tuiAuto <- optBool m "tui_auto_approve"
  apiKeys <- optStrings m "api_keys"
  rate <- optInt m "rate_limit"
  autoJoin <- optBool m "matrix_auto_join"
  allowedUsers <- optStrings m "matrix_allowed_users"
  stateDir <- optString m "matrix_state_dir"
  homeserver <- optString m "matrix_homeserver"
  httpHost <- optString m "matrix_http_host"
  serverName <- optString m "matrix_server_name"
  user <- optString m "matrix_user"
  device <- optString m "matrix_device_id"
  register <- optBool m "matrix_register"
  requireE2ee <- optBool m "matrix_require_e2ee"
  allowedRooms <- optStrings m "matrix_allowed_rooms"
  roomTools <- stringMap m "matrix_room_tools"
  userTools <- stringMap m "matrix_user_tools"
  home <- optString m "matrix_home_room"
  media <- optString m "matrix_media_dir"
  slackUsers <- optStrings m "slack_allowed_users"
  cronMax <- optInt m "cron_retry_max"
  cronWait <- optInt m "cron_retry_wait"
  schedFile <- optString m "schedule_file"
  schedRoom <- optString m "schedule_room"
  schedMax <- optInt m "schedule_retry_max"
  schedWait <- optInt m "schedule_retry_wait"
  pending <- optInt m "schedule_pending_timeout"
  return
    ( GatewaySection
        serve serveMatrix serveSlack serveJobs jobsTimeout serveA2a acp tui
        tuiAuto apiKeys rate autoJoin allowedUsers stateDir homeserver httpHost
        serverName user device register requireE2ee allowedRooms roomTools
        userTools home media slackUsers cronMax cronWait schedFile schedRoom
        schedMax schedWait pending
    )

parseLegionSection :: Map Text Value -> Either String LegionSection
parseLegionSection m = do
  denyUnknown m ["debaters", "judge", "rounds"] "[legion]"
  debaters <- optModelRefs m "debaters"
  judge <- optModelRef m "judge"
  rounds <- optInt m "rounds"
  return (LegionSection debaters judge rounds)

parseMcpSection :: Map Text Value -> Either String McpSection
parseMcpSection m = do
  denyUnknown m ["servers"] "[mcp]"
  servers <- optStrings m "servers"
  return (McpSection servers)

parseLogSection :: Map Text Value -> Either String LogSection
parseLogSection m = do
  denyUnknown m ["level"] "[log]"
  level <- optString m "level"
  return (LogSection level)

parseJobsSection :: Map Text Value -> Either String JobsSection
parseJobsSection m = do
  denyUnknown
    m
    [ "detached"
    , "recover_on_signal"
    , "user_tools"
    , "cancel_command"
    , "aliases"
    ]
    "[jobs]"
  detached <- boolDef m "detached" False
  recover <- boolDef m "recover_on_signal" False
  userTools <- boolDef m "user_tools" False
  cancel <- boolDef m "cancel_command" False
  aliases <- aliasMap m "aliases"
  return (JobsSection detached recover userTools cancel aliases)

boolDef :: Map Text Value -> String -> Bool -> Either String Bool
boolDef m k def = case Map.lookup (T.pack k) m of
  Nothing -> Right def
  Just (Bool b) -> Right b
  Just _ -> Left (k ++ " must be a boolean")

parseTraceSection :: Map Text Value -> Either String TraceSection
parseTraceSection m = do
  denyUnknown m ["enabled", "keep"] "[trace]"
  enabled <- boolDef m "enabled" False
  keep <- case Map.lookup (T.pack "keep") m of
    Nothing -> Right 200
    Just (Integer n) -> Right n
    Just _ -> Left "keep must be an integer"
  return (TraceSection enabled keep)

parseConfirmSection :: Map Text Value -> Either String ConfirmSection
parseConfirmSection root = case Map.lookup (T.pack "confirm") root of
  Nothing -> Right (ConfirmSection 300 [])
  Just (Table m) -> do
    denyUnknown m ["expiry_s", "rule"] "[confirm]"
    expiry <- case Map.lookup (T.pack "expiry_s") m of
      Nothing -> Right 300
      Just (Integer n) -> Right n
      Just _ -> Left "expiry_s must be an integer"
    rules <- case Map.lookup (T.pack "rule") m of
      Nothing -> Right []
      Just (Array xs) -> mapM parseRule xs
      Just _ -> Left "confirm.rule must be an array of tables"
    return (ConfirmSection expiry rules)
  Just _ -> Left "[confirm] must be a table"

parseRule :: Value -> Either String ConfirmRule
parseRule (Table t) = do
  denyUnknown t ["tool", "when", "when_live"] "[[confirm.rule]]"
  tool <- case Map.lookup (T.pack "tool") t of
    Just (String s) -> Right (T.unpack s)
    _ -> Left "confirm.rule needs tool"
  actions <- case Map.lookup (T.pack "when") t of
    Nothing -> Right Nothing
    Just (Table w) -> do
      denyUnknown w ["action"] "confirm.rule.when"
      case Map.lookup (T.pack "action") w of
        Just (String s) -> Right (Just [T.unpack s])
        Just (Array xs) -> do
          ss <- mapM asStr xs
          return (Just ss)
        _ -> Left "when.action must be a string or array of strings"
    Just _ -> Left "when must be a table"
  live <- boolDef t "when_live" False
  return (ConfirmRule tool actions live)
  where
    asStr (String s) = Right (T.unpack s)
    asStr _ = Left "action entries must be strings"
parseRule _ = Left "confirm.rule must be a table"

serverToolKeys :: String -> Maybe [String]
serverToolKeys kind = case kind of
  "web_search" -> Just ["kind", "max_uses", "allowed_domains", "blocked_domains"]
  "web_fetch" -> Just ["kind", "max_uses"]
  "code_execution" -> Just ["kind"]
  "x_search" ->
    Just ["kind", "allowed_handles", "blocked_handles", "from_date", "to_date"]
  "collections_search" -> Just ["kind", "collection_ids", "limit"]
  "url_context" -> Just ["kind"]
  _ -> Nothing

validateServerTools :: String -> Either String ()
validateServerTools text = case Toml.parseTOMLText (T.pack text) of
  Left _ -> Right ()
  Right (Table root) -> case Map.lookup (T.pack "provider") root of
    Just (Table p) -> case Map.lookup (T.pack "server_tools") p of
      Just (Array entries) -> mapM_ check entries
      _ -> Right ()
    _ -> Right ()
  Right _ -> Right ()
  where
    check (Table t) = case Map.lookup (T.pack "kind") t of
      Just (String k) -> case serverToolKeys (T.unpack k) of
        Nothing -> Right ()
        Just allowed ->
          case filter (\key -> T.unpack key `notElem` allowed) (Map.keys t) of
            [] -> Right ()
            (bad : _) ->
              Left
                ( "[[provider.server_tools]] kind = \""
                    ++ T.unpack k
                    ++ "\" has no `"
                    ++ T.unpack bad
                    ++ "` (accepted: "
                    ++ intercalate ", " allowed
                    ++ ")"
                )
      _ -> Right ()
    check _ = Right ()

-- | brooks reports a missing file as `openFile: errno 2`. The Rust CLI
-- prints the OS string `No such file or directory (os error 2)`.
rewriteIo :: String -> String
rewriteIo err =
  if err == "openFile: errno 2"
    then "No such file or directory (os error 2)"
    else err

loadConfig :: Maybe String -> IO (Either String Config)
loadConfig explicit = do
  path <- case explicit of
    Just p -> return (Just p)
    Nothing -> do
      exists <- doesFileExist "lavoisier.toml"
      return (if exists then Just "lavoisier.toml" else Nothing)
  case path of
    Nothing -> return (Right defaultConfig)
    Just p -> do
      textOrErr <- catchIOError (fmap Right (readFile p)) (\e -> return (Left (ioeGetErrorString e)))
      case textOrErr of
        Left err -> return (Left ("reading config " ++ p ++ ": " ++ rewriteIo err))
        Right text -> case parseConfigText text of
          Left err -> return (Left ("parsing config " ++ p ++ ": " ++ err))
          Right cfg -> return (Right cfg {cfgSource = Just p})

-- silence unused
_unused :: Bool
_unused = isJust (Nothing :: Maybe Int)
