-- | Lvz.Protocol — the Haskell port of the lvz-protocol crate.
-- Types, JSON codecs, and the pure functions the later stages share.
-- Async traits become records of IO actions. Task-local storage is an
-- IORef filled by the caller: brooks has no tokio task_local.
module Lvz.Protocol
  ( -- event
    Event (..)
  , Usage (..)
  , CostWeights (..)
  , StopReason (..)
  , usageZero
  , usageTotal
  , usageCost
  , usageAccumulate
  , cacheHitRate
  , weightsDefault
  , weightsAnthropic
  , weightsXai
  , weightsGoogle
  , weightsFlat
  , messageBeforeTool
  , eventToJSON
  , eventFromJSON
    -- message
  , ThinkingLevel (..)
  , ToolChoice (..)
  , OutputFormat (..)
  , ServerTool (..)
  , BuiltinTool (..)
  , McpServer (..)
  , ChatRequest (..)
  , SystemPrompt (..)
  , Role (..)
  , Message (..)
  , MediaSource (..)
  , ContentBlock (..)
  , ToolDef (..)
  , chatRequestNew
  , messageUser
  , messageAssistant
  , messageText
  , contentText
  , serverToolName
  , chatRequestToJSON
  , chatRequestFromJSON
    -- provider
  , Capability (..)
  , Capabilities (..)
  , ProviderError (..)
  , capabilityAll
  , capabilityName
  , capabilitiesNone
  , capabilitiesAll
  , capabilitiesFromList
  , capabilitiesSupports
  , serverToolCapability
  , builtinToolCapability
  , negotiate
    -- tool
  , ToolImage (..)
  , Pending (..)
  , ToolOutput (..)
  , ToolError (..)
  , maxToolImageBase64
  , toolOutputOk
  , toolOutputError
  , admitToolImages
    -- policy
  , ToolPolicy (..)
  , emptyPolicy
  , withRoomTools
  , withUserTools
  , acceptedSender
  , toolsFor
  , closedToolsFor
  , toolsForMaps
  , effectiveTools
  , toolPermitted
    -- job
  , JobId
  , JobError (..)
  , AcceptedJob (..)
  , maxJobsPerSession
  , jobIdNew
  , jobIdText
  , jobErrorText
  , reattachFromArtifact
  , failsClosedOnRestart
    -- tune
  , Archetype (..)
  , ModelTier (..)
  , RepoProfile (..)
  , TaskContext (..)
  , Knobs (..)
  , Outcome (..)
  , knobsDefault
  , outcomeDefault
  , noopSelect
  , noopObserve
    -- retry
  , isTransientStatus
  , retryBackoffSeconds
    -- agent / gateway / gate / deliberate / batch / telemetry
  , TurnRequest (..)
  , AgentError (..)
  , turnRequestNew
  , GatewayError (..)
  , ToolDecision (..)
  , Deliberation (..)
  , DeliberateError (..)
  , BatchTask (..)
  , BatchItem (..)
  , batchItem
  , TaskTelemetry (..)
    -- context / confirm / work / scope
  , TurnContext (..)
  , Origin (..)
  , turnContextDefault
  , resolveOrigin
  , Liveness (..)
  , ConfirmedCall (..)
  , ProgressNote (..)
  , HidFault (..)
  , EcsFault (..)
  , WorkError (..)
  , workErrorText
  , ToolGrant (..)
  ) where

import Data.Char (isControl, isSpace)
import Data.JSON (Value (..))
import qualified Data.JSON as J
import Data.List (intercalate, nub, sort)
import Data.Map (Map)
import qualified Data.Map as Map
import Data.Maybe (fromMaybe)
import Data.Set (Set)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

------------------------------------------------------------------------
-- Event
------------------------------------------------------------------------

data Usage = Usage
  { usageInput :: Integer
  , usageOutput :: Integer
  , usageCacheCreation :: Integer
  , usageCacheRead :: Integer
  } deriving (Eq, Show)

usageZero :: Usage
usageZero = Usage 0 0 0 0

data CostWeights = CostWeights
  { weightInput :: Double
  , weightOutput :: Double
  , weightCacheCreation :: Double
  , weightCacheRead :: Double
  } deriving (Eq, Show)

weightsDefault :: CostWeights
weightsDefault = CostWeights 1.0 5.0 1.25 0.1

weightsAnthropic :: CostWeights
weightsAnthropic = weightsDefault

weightsXai :: CostWeights
weightsXai = weightsDefault

weightsGoogle :: CostWeights
weightsGoogle = CostWeights 1.0 8.0 1.0 0.25

weightsFlat :: CostWeights
weightsFlat = CostWeights 1.0 1.0 1.0 1.0

usageTotal :: Usage -> Integer
usageTotal u = usageInput u + usageOutput u

usageCost :: Usage -> CostWeights -> Integer
usageCost u w =
  round
    ( fromInteger (usageInput u) * weightInput w
        + fromInteger (usageOutput u) * weightOutput w
        + fromInteger (usageCacheCreation u) * weightCacheCreation w
        + fromInteger (usageCacheRead u) * weightCacheRead w
    )

usageAccumulate :: Usage -> Usage -> Usage
usageAccumulate a b =
  Usage
    (usageInput a + usageInput b)
    (usageOutput a + usageOutput b)
    (usageCacheCreation a + usageCacheCreation b)
    (usageCacheRead a + usageCacheRead b)

cacheHitRate :: Usage -> Double
cacheHitRate u =
  let billed = usageInput u + usageCacheRead u
  in if billed == 0
       then 0.0
       else fromInteger (usageCacheRead u) / fromInteger billed

data StopReason
  = EndTurn
  | MaxTokens
  | ToolUse
  | StopSequence
  | Refusal
  | PauseTurn
  | OtherStop String
  deriving (Eq, Show)

messageBeforeTool :: String
messageBeforeTool = "message_before_tool"

data ToolImage = ToolImage
  { imageMediaType :: String
  , imageData :: String
  } deriving (Eq, Show)

data Event
  = TextDelta String
  | Thinking String
  | ToolUseStart String String
  | ToolUseDelta String String
  | ToolUseEnd String
  | ServerToolUse String String String
  | ServerToolResult String String
  | Citation String String
  | UsageEvent Usage
  | Notice String
  | ToolResultImages String String [ToolImage]
  | Done StopReason
  | ConfirmRequired String String String Integer
  deriving (Eq, Show)

------------------------------------------------------------------------
-- Message
------------------------------------------------------------------------

data ThinkingLevel = ThinkOff | ThinkLow | ThinkMedium | ThinkHigh
  deriving (Eq, Ord, Show)

data ToolChoice
  = ChoiceAuto
  | ChoiceRequired
  | ChoiceNone
  | ChoiceTool String
  deriving (Eq, Show)

data OutputFormat = JsonSchema Value
  deriving (Eq, Show)

data ServerTool
  = WebSearch (Maybe Integer) [String] [String]
  | WebFetch (Maybe Integer)
  | CodeExecution
  | XSearch [String] [String] (Maybe String) (Maybe String)
  | CollectionsSearch [String] (Maybe Integer)
  | UrlContext
  deriving (Eq, Show)

serverToolName :: ServerTool -> String
serverToolName t = case t of
  WebSearch _ _ _ -> "web_search"
  WebFetch _ -> "web_fetch"
  CodeExecution -> "code_execution"
  XSearch _ _ _ _ -> "x_search"
  CollectionsSearch _ _ -> "collections_search"
  UrlContext -> "url_context"

data BuiltinTool = BuiltinBash | BuiltinTextEditor | BuiltinMemory
  deriving (Eq, Show)

data McpServer = McpServer
  { mcpName :: String
  , mcpUrl :: String
  , mcpToken :: Maybe String
  } deriving (Eq, Show)

data SystemPrompt = SystemPrompt
  { systemText :: String
  , systemCache :: Bool
  } deriving (Eq, Show)

data Role = RoleUser | RoleAssistant
  deriving (Eq, Show)

data MediaSource
  = MediaBase64 String String
  | MediaUrl String
  | MediaFile String
  | MediaPlainText String
  deriving (Eq, Show)

data ContentBlock
  = BlockText String Bool
  | BlockThinking String
  | BlockImage MediaSource
  | BlockDocument MediaSource Bool
  | BlockToolUse String String Value
  | BlockToolResult String String Bool [ToolImage]
  deriving (Eq, Show)

contentText :: String -> ContentBlock
contentText s = BlockText s False

data Message = Message
  { messageRole :: Role
  , messageContent :: [ContentBlock]
  } deriving (Eq, Show)

messageUser :: String -> Message
messageUser s = Message RoleUser [contentText s]

messageAssistant :: String -> Message
messageAssistant s = Message RoleAssistant [contentText s]

messageText :: Message -> String
messageText m = concatMap blockText (messageContent m)
  where
    blockText (BlockText t _) = t
    blockText (BlockThinking t) = t
    blockText _ = ""

data ToolDef = ToolDef
  { toolDefName :: String
  , toolDefDescription :: String
  , toolDefSchema :: Value
  , toolDefCache :: Bool
  , toolDefStrict :: Bool
  } deriving (Eq, Show)

data ChatRequest = ChatRequest
  { reqModel :: String
  , reqSystem :: Maybe SystemPrompt
  , reqMessages :: [Message]
  , reqTools :: [ToolDef]
  , reqMaxTokens :: Integer
  , reqTemperature :: Maybe Double
  , reqThinking :: Maybe ThinkingLevel
  , reqToolChoice :: Maybe ToolChoice
  , reqDisableParallel :: Bool
  , reqTopP :: Maybe Double
  , reqTopK :: Maybe Integer
  , reqStopSequences :: [String]
  , reqOutputFormat :: Maybe OutputFormat
  , reqServerTools :: [ServerTool]
  , reqMcpServers :: [McpServer]
  , reqBuiltinTools :: [BuiltinTool]
  , reqAbortMessageBeforeTool :: Bool
  } deriving (Eq, Show)

chatRequestNew :: String -> ChatRequest
chatRequestNew model =
  ChatRequest
    model
    Nothing
    []
    []
    1024
    Nothing
    Nothing
    Nothing
    False
    Nothing
    Nothing
    []
    Nothing
    []
    []
    []
    False

------------------------------------------------------------------------
-- Provider
------------------------------------------------------------------------

data Capability
  = PromptCaching
  | ExtendedThinking
  | Vision
  | CapWebSearch
  | CapWebFetch
  | CapCodeExecution
  | CapXSearch
  | CapCollectionsSearch
  | CapUrlContext
  | ClientBuiltinTools
  | RemoteMcp
  | Sampling
  | TopK
  | StopSequences
  | StructuredOutput
  | ToolChoiceControl
  deriving (Eq, Ord, Show)

capabilityAll :: [Capability]
capabilityAll =
  [ PromptCaching
  , ExtendedThinking
  , Vision
  , CapWebSearch
  , CapWebFetch
  , CapCodeExecution
  , CapXSearch
  , CapCollectionsSearch
  , CapUrlContext
  , ClientBuiltinTools
  , RemoteMcp
  , Sampling
  , TopK
  , StopSequences
  , StructuredOutput
  , ToolChoiceControl
  ]

capabilityName :: Capability -> String
capabilityName c = case c of
  PromptCaching -> "prompt caching"
  ExtendedThinking -> "extended thinking"
  Vision -> "vision"
  CapWebSearch -> "web search"
  CapWebFetch -> "web fetch"
  CapCodeExecution -> "code execution"
  CapXSearch -> "x search"
  CapCollectionsSearch -> "collections search"
  CapUrlContext -> "url context"
  ClientBuiltinTools -> "client builtin tools"
  RemoteMcp -> "remote MCP"
  Sampling -> "sampling"
  TopK -> "top_k"
  StopSequences -> "stop sequences"
  StructuredOutput -> "structured output"
  ToolChoiceControl -> "tool choice"

newtype Capabilities = Capabilities (Set Capability)
  deriving (Eq, Show)

capabilitiesNone :: Capabilities
capabilitiesNone = Capabilities Set.empty

capabilitiesFromList :: [Capability] -> Capabilities
capabilitiesFromList = Capabilities . Set.fromList

capabilitiesAll :: Capabilities
capabilitiesAll = capabilitiesFromList capabilityAll

capabilitiesSupports :: Capabilities -> Capability -> Bool
capabilitiesSupports (Capabilities s) c = Set.member c s

serverToolCapability :: ServerTool -> Capability
serverToolCapability t = case t of
  WebSearch _ _ _ -> CapWebSearch
  WebFetch _ -> CapWebFetch
  CodeExecution -> CapCodeExecution
  XSearch _ _ _ _ -> CapXSearch
  CollectionsSearch _ _ -> CapCollectionsSearch
  UrlContext -> CapUrlContext

builtinToolCapability :: BuiltinTool -> Capability
builtinToolCapability _ = ClientBuiltinTools

builtinToolName :: BuiltinTool -> String
builtinToolName b = case b of
  BuiltinBash -> "bash"
  BuiltinTextEditor -> "text_editor"
  BuiltinMemory -> "memory"

data ProviderError
  = TransportError String
  | ApiError Integer String
  | DecodeError String
  | Cancelled
  | Unsupported String
  | ConfigError String
  deriving (Eq, Show)

-- | Capability negotiation. Caller knobs degrade with a notice; transcript
-- content and requested tools refuse. Same directions as the Rust crate.
negotiate :: Capabilities -> ChatRequest -> ([String], Either ProviderError ChatRequest)
negotiate caps req0 =
  let (notices, req1) = degradeKnobs caps req0
  in if hasImage req1 && not (capabilitiesSupports caps Vision)
       then
         ( notices
         , Left
             ( Unsupported
                 "the request contains an image block but this provider does not support vision"
             )
         )
       else case unsupportedTool caps req1 of
         Just (name, cap) ->
           ( notices
           , Left
               ( Unsupported
                   ( "tool `"
                       ++ name
                       ++ "` was offered but this provider does not support it ("
                       ++ capabilityName cap
                       ++ ")"
                   )
               )
           )
         Nothing ->
           if not (null (reqMcpServers req1)) && not (capabilitiesSupports caps RemoteMcp)
             then
               ( notices
               , Left
                   ( Unsupported
                       "remote MCP servers were offered but this provider does not connect to them"
                   )
               )
             else (notices, Right req1)

degradeKnobs :: Capabilities -> ChatRequest -> ([String], ChatRequest)
degradeKnobs caps req =
  foldl step ([], req) knobs
  where
    knobs =
      [ ( thinkingAsked req
        , ExtendedThinking
        , "extended thinking"
        , \r -> r {reqThinking = Nothing}
        )
      , ( reqTemperature req /= Nothing || reqTopP req /= Nothing
        , Sampling
        , "temperature/top_p"
        , \r -> r {reqTemperature = Nothing, reqTopP = Nothing}
        )
      , (reqTopK req /= Nothing, TopK, "top_k", \r -> r {reqTopK = Nothing})
      , ( not (null (reqStopSequences req))
        , StopSequences
        , "stop sequences"
        , \r -> r {reqStopSequences = []}
        )
      , ( reqOutputFormat req /= Nothing
        , StructuredOutput
        , "a structured-output schema"
        , \r -> r {reqOutputFormat = Nothing}
        )
      , ( reqToolChoice req /= Nothing
        , ToolChoiceControl
        , "tool choice"
        , \r -> r {reqToolChoice = Nothing}
        )
      ]
    step (ns, r) (asked, cap, what, clear) =
      if asked && not (capabilitiesSupports caps cap)
        then
          ( ns
              ++ [ what
                     ++ " was requested but this provider does not support it; continuing without it"
                 ]
          , clear r
          )
        else (ns, r)

thinkingAsked :: ChatRequest -> Bool
thinkingAsked r = case reqThinking r of
  Just ThinkOff -> False
  Just _ -> True
  Nothing -> False

hasImage :: ChatRequest -> Bool
hasImage r = any messageHasImage (reqMessages r)

messageHasImage :: Message -> Bool
messageHasImage m = any isImage (messageContent m)
  where
    isImage (BlockImage _) = True
    isImage _ = False

unsupportedTool :: Capabilities -> ChatRequest -> Maybe (String, Capability)
unsupportedTool caps r =
  findUnsupported
    ( map (\t -> (serverToolName t, serverToolCapability t)) (reqServerTools r)
        ++ map (\b -> (builtinToolName b, builtinToolCapability b)) (reqBuiltinTools r)
    )
  where
    findUnsupported [] = Nothing
    findUnsupported ((n, c) : rest) =
      if capabilitiesSupports caps c then findUnsupported rest else Just (n, c)

------------------------------------------------------------------------
-- Tool
------------------------------------------------------------------------

data Pending = Pending
  { pendingHandle :: String
  , pendingPollWith :: String
  , pendingEstimate :: Maybe Integer
  } deriving (Eq, Show)

data AcceptedJob = AcceptedJob
  { acceptedId :: JobId
  , acceptedEstimate :: Maybe Integer
  } deriving (Eq, Show)

data ToolOutput = ToolOutput
  { outContent :: String
  , outIsError :: Bool
  , outChanged :: Bool
  , outPending :: Maybe Pending
  , outAccepted :: Maybe AcceptedJob
  , outImages :: [ToolImage]
  } deriving (Eq, Show)

toolOutputOk :: String -> ToolOutput
toolOutputOk s = ToolOutput s False False Nothing Nothing []

toolOutputError :: String -> ToolOutput
toolOutputError s = ToolOutput s True False Nothing Nothing []

data ToolError
  = UnknownTool String
  | InvalidArgs String
  | ExecutionFailed String
  deriving (Eq, Show)

maxToolImageBase64 :: Int
maxToolImageBase64 = 5 * 1024 * 1024

admitToolImages :: String -> [ToolImage] -> (String, [ToolImage])
admitToolImages content images = foldl admit (content, []) images
  where
    admit (c, kept) image
      | length (imageData image) > maxToolImageBase64 =
          ( c
              ++ "\n[image omitted: "
              ++ show (length (imageData image))
              ++ " bytes of "
              ++ imageMediaType image
              ++ " base64 exceeds the "
              ++ show maxToolImageBase64
              ++ " byte limit]"
          , kept
          )
      | null (imageData image) =
          (c ++ "\n[image omitted: empty " ++ imageMediaType image ++ " payload]", kept)
      | otherwise = (c, kept ++ [image])

------------------------------------------------------------------------
-- Policy
------------------------------------------------------------------------

data ToolPolicy = ToolPolicy
  { policyRooms :: Map String (Set String)
  , policyUsers :: Map String (Set String)
  } deriving (Eq, Show)

emptyPolicy :: ToolPolicy
emptyPolicy = ToolPolicy Map.empty Map.empty

withRoomTools :: [(String, [String])] -> ToolPolicy -> ToolPolicy
withRoomTools pairs p =
  p {policyRooms = Map.fromList [(r, Set.fromList ts) | (r, ts) <- pairs]}

withUserTools :: [(String, [String])] -> ToolPolicy -> ToolPolicy
withUserTools pairs p =
  p {policyUsers = Map.fromList [(u, Set.fromList ts) | (u, ts) <- pairs]}

acceptedSender :: Maybe String -> Maybe String
acceptedSender Nothing = Nothing
acceptedSender (Just raw) =
  let sender = trim raw
  in if null sender || length sender > 255 then Nothing else Just sender

trim :: String -> String
trim = dropWhile isSpace . reverse . dropWhile isSpace . reverse

toolsFor :: ToolPolicy -> String -> String -> Maybe [String]
toolsFor p = toolsForMaps (policyRooms p) (policyUsers p)

toolsForMaps ::
  Map String (Set String) ->
  Map String (Set String) ->
  String ->
  String ->
  Maybe [String]
toolsForMaps rooms users room sender =
  if not (Map.null users) && not (Map.member sender users)
    then Just []
    else case (Map.lookup room rooms, Map.lookup sender users) of
      (Nothing, Nothing) -> Nothing
      (Just r, Nothing) -> Just (Set.toList r)
      (Nothing, Just u) -> Just (Set.toList u)
      (Just r, Just u) -> Just (Set.toList (Set.intersection r u))

closedToolsFor :: ToolPolicy -> String -> Maybe String -> Maybe [String] -> [String]
closedToolsFor p room sender requested =
  case acceptedSender sender of
    Nothing -> []
    Just who -> case toolsFor p room who of
      Nothing -> []
      Just base ->
        let narrowed = case requested of
              Nothing -> base
              Just names -> filter (`elem` names) base
        in nub (sort narrowed)

effectiveTools ::
  Map String (Set String) ->
  Map String (Set String) ->
  String ->
  String ->
  Maybe [String]
effectiveTools = toolsForMaps

toolPermitted :: Maybe [String] -> String -> Bool
toolPermitted Nothing _ = True
toolPermitted (Just names) tool = tool `elem` names

------------------------------------------------------------------------
-- Job
------------------------------------------------------------------------

newtype JobId = JobId String
  deriving (Eq, Show)

maxJobsPerSession :: Int
maxJobsPerSession = 4

jobIdNew :: String -> Either JobError JobId
jobIdNew token =
  let bad =
        null token
          || length token > 128
          || any (\c -> isControl c || c == '/' || c == '\\' || c == '.') token
  in if bad
       then
         Left
           ( JobFailed
               "job"
               "job id is empty or not a single path segment"
           )
       else Right (JobId token)

jobIdText :: JobId -> String
jobIdText (JobId s) = s

data JobError
  = JobUnknown JobId
  | JobTimeout String Integer
  | JobCancelled String
  | JobFailed String String
  | JobInterrupted String String
  | JobLost String
  deriving (Eq, Show)

jobErrorText :: JobError -> String
jobErrorText e = case e of
  JobUnknown i -> "unknown job " ++ jobIdText i
  JobTimeout name secs -> name ++ " timed out after " ++ show secs ++ "s"
  JobCancelled name -> name ++ " cancelled"
  JobFailed name message -> name ++ " failed: " ++ message
  JobInterrupted tool step -> tool ++ " interrupted after " ++ step
  JobLost name -> name ++ " lost"

reattachFromArtifact :: String -> Bool
reattachFromArtifact tool = tool == "run_build"

failsClosedOnRestart :: String -> Bool
failsClosedOnRestart tool = not (reattachFromArtifact tool)

------------------------------------------------------------------------
-- Tune
------------------------------------------------------------------------

data Archetype
  = SingleFileEdit
  | Refactor
  | Rename
  | Feature
  | OtherArchetype
  deriving (Eq, Show)

data ModelTier = Fast | Balanced | Deep
  deriving (Eq, Show)

data RepoProfile = RepoProfile
  { repoFileCount :: Integer
  , repoTotalBytes :: Integer
  , repoPrimaryLanguage :: String
  } deriving (Eq, Show)

data TaskContext = TaskContext
  { ctxArchetype :: Archetype
  , ctxRepo :: RepoProfile
  , ctxCaps :: Capabilities
  , ctxModel :: ModelTier
  , ctxModelId :: String
  , ctxRepoId :: String
  } deriving (Eq, Show)

data Knobs = Knobs
  { knobSkeletonRadius :: Integer
  , knobTruncateBytes :: Integer
  , knobCompactAfter :: Integer
  , knobBatchWidth :: Integer
  , knobThinking :: Maybe ThinkingLevel
  } deriving (Eq, Show)

knobsDefault :: Knobs
knobsDefault = Knobs 1 8192 24000 4 Nothing

data Outcome = Outcome
  { outcomeTokens :: Integer
  , outcomeRoundTrips :: Integer
  , outcomeCacheHitRate :: Double
  , outcomeSuccess :: Bool
  , outcomeMaxToolResultBytes :: Maybe Integer
  } deriving (Eq, Show)

outcomeDefault :: Outcome
outcomeDefault = Outcome 0 0 0.0 True Nothing

noopSelect :: TaskContext -> Knobs
noopSelect _ = knobsDefault

noopObserve :: TaskContext -> Knobs -> Outcome -> ()
noopObserve _ _ _ = ()

------------------------------------------------------------------------
-- Retry
------------------------------------------------------------------------

isTransientStatus :: Integer -> Bool
isTransientStatus status = status == 429 || status == 503

-- | Backoff used by retry_transient: 2s, 4s, 8s, … capped at 32s.
-- attempt is 0-based (the first retry uses attempt 0 → 2s).
retryBackoffSeconds :: Integer -> Integer
retryBackoffSeconds attempt =
  let n = pow2 (attempt + 1)
  in if n > 32 then 32 else n

pow2 :: Integer -> Integer
pow2 0 = 1
pow2 n = 2 * pow2 (n - 1)

------------------------------------------------------------------------
-- Agent / gateway / gate / deliberate / batch / telemetry
------------------------------------------------------------------------

data TurnContext = TurnContext
  { turnSender :: String
  , turnEventId :: String
  , turnRoom :: String
  , turnSeq :: Integer
  , turnOriginTsMs :: Integer
  , turnRawInput :: String
  } deriving (Eq, Show)

turnContextDefault :: TurnContext
turnContextDefault = TurnContext "" "" "" 0 0 ""

data Origin
  = OriginChat String String String Integer
  | OriginSchedule String
  | OriginJob String
  | OriginConfirmed String String
  | OriginCli
  deriving (Eq, Show)

resolveOrigin :: Maybe TurnContext -> Maybe Origin -> Origin
resolveOrigin _ (Just explicit) = explicit
resolveOrigin (Just ctx) Nothing =
  OriginChat (turnSender ctx) (turnRoom ctx) (turnEventId ctx) (turnSeq ctx)
resolveOrigin Nothing Nothing = OriginCli

data TurnRequest = TurnRequest
  { turnSession :: String
  , turnInput :: String
  , turnAllowedTools :: Maybe [String]
  , turnModel :: Maybe String
  , turnContext :: Maybe TurnContext
  , turnOrigin :: Maybe Origin
  } deriving (Eq, Show)

turnRequestNew :: String -> String -> TurnRequest
turnRequestNew session input =
  TurnRequest session input Nothing Nothing Nothing Nothing

data AgentError
  = AgentProvider String
  | AgentTool String
  | AgentBudgetExceeded
  | AgentUnknownSession String
  deriving (Eq, Show)

data GatewayError
  = GatewayBind String
  | GatewayIo String
  | GatewayProtocol String
  deriving (Eq, Show)

data ToolDecision = Allow | Deny String
  deriving (Eq, Show)

data Deliberation = Deliberation
  { deliberationPlan :: String
  , deliberationUsage :: Usage
  } deriving (Eq, Show)

data DeliberateError
  = NoPositions
  | JudgeFailed String
  | DeliberateOther String
  deriving (Eq, Show)

data BatchTask = BatchTask
  { batchCustomId :: String
  , batchRequest :: ChatRequest
  } deriving (Eq, Show)

data BatchItem = BatchItem
  { itemCustomId :: String
  , itemText :: String
  , itemUsage :: Usage
  , itemError :: Maybe String
  , itemNotices :: [String]
  } deriving (Eq, Show)

batchItem :: String -> String -> Usage -> Maybe String -> BatchItem
batchItem custom text usage err = BatchItem custom text usage err []

data TaskTelemetry = TaskTelemetry
  { telArchetype :: Archetype
  , telModel :: String
  , telTier :: ModelTier
  , telKnobs :: Knobs
  , telUsage :: Usage
  , telWeights :: CostWeights
  , telRoundTrips :: Integer
  , telSuccess :: Bool
  } deriving (Eq, Show)

------------------------------------------------------------------------
-- Confirm / work / scope
------------------------------------------------------------------------

data Liveness = Live | NotLive | UnknownLive
  deriving (Eq, Show)

data ConfirmedCall = ConfirmedCall
  { confirmedTool :: String
  , confirmedArgsHash :: String
  } deriving (Eq, Show)

data ProgressNote = ProgressNote
  { progressStep :: Integer
  , progressOf :: Integer
  , progressLabel :: String
  } deriving (Eq, Show)

data HidFault
  = HidResetFailed Integer
  | HidTransport
  deriving (Eq, Show)

data EcsFault = EcsStopFailed | EcsDescribeFailed
  deriving (Eq, Show)

data WorkError
  = WorkCancelled String
  | WorkTimeout Integer
  | WorkHid HidFault
  | WorkEcs EcsFault
  | WorkIo String
  deriving (Eq, Show)

workErrorText :: WorkError -> String
workErrorText e = case e of
  WorkCancelled step -> "cancelled at step " ++ step
  WorkTimeout secs -> "timed out after " ++ show secs ++ "s"
  WorkHid (HidResetFailed status) ->
    "hid reset failed (status " ++ show status ++ ")"
  WorkHid HidTransport -> "hid transport failed"
  WorkEcs EcsStopFailed -> "StopTask failed"
  WorkEcs EcsDescribeFailed -> "DescribeTasks failed"
  WorkIo kind -> "io error (" ++ kind ++ ")"

data ToolGrant = GrantAll | GrantOnly [String]
  deriving (Eq, Show)

------------------------------------------------------------------------
-- JSON helpers
------------------------------------------------------------------------

obj :: [(String, Value)] -> Value
obj pairs = J.objectFromList [(T.pack k, v) | (k, v) <- pairs]

jstr :: String -> Value
jstr = String . T.pack

jint :: Integer -> Value
jint n = Number (J.NumInteger n)

jbool :: Bool -> Value
jbool = Bool

asObject :: Value -> Either String (Map Text Value)
asObject (Object m) = Right m
asObject _ = Left "expected Object"

reqStr :: Map Text Value -> String -> Either String String
reqStr m k = case Map.lookup (T.pack k) m of
  Just (String t) -> Right (T.unpack t)
  Just _ -> Left ("expected String for " ++ k)
  Nothing -> Left ("missing key " ++ k)

optStr :: Map Text Value -> String -> Either String (Maybe String)
optStr m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just Null -> Right Nothing
  Just (String t) -> Right (Just (T.unpack t))
  Just _ -> Left ("expected String for " ++ k)

reqInt :: Map Text Value -> String -> Either String Integer
reqInt m k = case Map.lookup (T.pack k) m of
  Just (Number n) -> case J.numberToInteger n of
    Just i -> Right i
    Nothing -> Left ("expected Integer for " ++ k)
  Just _ -> Left ("expected Integer for " ++ k)
  Nothing -> Left ("missing key " ++ k)

optInt :: Map Text Value -> String -> Either String (Maybe Integer)
optInt m k = case Map.lookup (T.pack k) m of
  Nothing -> Right Nothing
  Just Null -> Right Nothing
  Just v -> case reqInt (Map.singleton (T.pack k) v) k of
    Left e -> Left e
    Right i -> Right (Just i)

optBool :: Map Text Value -> String -> Bool -> Either String Bool
optBool m k def = case Map.lookup (T.pack k) m of
  Nothing -> Right def
  Just (Bool b) -> Right b
  Just _ -> Left ("expected Bool for " ++ k)

reqBool :: Map Text Value -> String -> Either String Bool
reqBool m k = case Map.lookup (T.pack k) m of
  Just (Bool b) -> Right b
  Just _ -> Left ("expected Bool for " ++ k)
  Nothing -> Left ("missing key " ++ k)

usageToJSON :: Usage -> Value
usageToJSON u =
  obj
    [ ("input_tokens", jint (usageInput u))
    , ("output_tokens", jint (usageOutput u))
    , ("cache_creation_tokens", jint (usageCacheCreation u))
    , ("cache_read_tokens", jint (usageCacheRead u))
    ]

usageFromJSON :: Value -> Either String Usage
usageFromJSON v = do
  m <- asObject v
  i <- reqInt m "input_tokens"
  o <- reqInt m "output_tokens"
  c <- reqInt m "cache_creation_tokens"
  r <- reqInt m "cache_read_tokens"
  return (Usage i o c r)

stopToJSON :: StopReason -> Value
stopToJSON r = case r of
  EndTurn -> jstr "end_turn"
  MaxTokens -> jstr "max_tokens"
  ToolUse -> jstr "tool_use"
  StopSequence -> jstr "stop_sequence"
  Refusal -> jstr "refusal"
  PauseTurn -> jstr "pause_turn"
  OtherStop s -> obj [("other", jstr s)]

stopFromJSON :: Value -> Either String StopReason
stopFromJSON (String t) = case T.unpack t of
  "end_turn" -> Right EndTurn
  "max_tokens" -> Right MaxTokens
  "tool_use" -> Right ToolUse
  "stop_sequence" -> Right StopSequence
  "refusal" -> Right Refusal
  "pause_turn" -> Right PauseTurn
  other -> Left ("unknown stop reason " ++ other)
stopFromJSON v = do
  m <- asObject v
  s <- reqStr m "other"
  return (OtherStop s)

imageToJSON :: ToolImage -> Value
imageToJSON img =
  obj [("media_type", jstr (imageMediaType img)), ("data", jstr (imageData img))]

imageFromJSON :: Value -> Either String ToolImage
imageFromJSON v = do
  m <- asObject v
  mt <- reqStr m "media_type"
  d <- reqStr m "data"
  return (ToolImage mt d)

eventToJSON :: Event -> Value
eventToJSON ev = case ev of
  TextDelta s -> obj [("kind", jstr "text_delta"), ("data", jstr s)]
  Thinking s -> obj [("kind", jstr "thinking"), ("data", jstr s)]
  ToolUseStart i n ->
    obj [("kind", jstr "tool_use_start"), ("data", obj [("id", jstr i), ("name", jstr n)])]
  ToolUseDelta i j ->
    obj [("kind", jstr "tool_use_delta"), ("data", obj [("id", jstr i), ("json", jstr j)])]
  ToolUseEnd i -> obj [("kind", jstr "tool_use_end"), ("data", obj [("id", jstr i)])]
  ServerToolUse i n h ->
    obj
      [ ("kind", jstr "server_tool_use")
      , ("data", obj [("id", jstr i), ("name", jstr n), ("hint", jstr h)])
      ]
  ServerToolResult i c ->
    obj
      [ ("kind", jstr "server_tool_result")
      , ("data", obj [("id", jstr i), ("content", jstr c)])
      ]
  Citation t s ->
    obj
      [ ("kind", jstr "citation")
      , ("data", obj [("cited_text", jstr t), ("source", jstr s)])
      ]
  UsageEvent u -> obj [("kind", jstr "usage"), ("data", usageToJSON u)]
  Notice s -> obj [("kind", jstr "notice"), ("data", jstr s)]
  ToolResultImages i n imgs ->
    obj
      [ ("kind", jstr "tool_result_images")
      , ( "data"
        , obj
            [ ("id", jstr i)
            , ("name", jstr n)
            , ("images", Array (map imageToJSON imgs))
            ]
        )
      ]
  Done r -> obj [("kind", jstr "done"), ("data", stopToJSON r)]
  ConfirmRequired code room tool exp ->
    obj
      [ ("kind", jstr "confirm_required")
      , ( "data"
        , obj
            [ ("code", jstr code)
            , ("room", jstr room)
            , ("tool", jstr tool)
            , ("expires_s", jint exp)
            ]
        )
      ]

eventFromJSON :: Value -> Either String Event
eventFromJSON v = do
  m <- asObject v
  kind <- reqStr m "kind"
  let dat = Map.lookup (T.pack "data") m
  case (kind, dat) of
    ("text_delta", Just (String t)) -> Right (TextDelta (T.unpack t))
    ("thinking", Just (String t)) -> Right (Thinking (T.unpack t))
    ("notice", Just (String t)) -> Right (Notice (T.unpack t))
    ("tool_use_start", Just d) -> do
      o <- asObject d
      i <- reqStr o "id"
      n <- reqStr o "name"
      return (ToolUseStart i n)
    ("tool_use_delta", Just d) -> do
      o <- asObject d
      i <- reqStr o "id"
      j <- reqStr o "json"
      return (ToolUseDelta i j)
    ("tool_use_end", Just d) -> do
      o <- asObject d
      i <- reqStr o "id"
      return (ToolUseEnd i)
    ("server_tool_use", Just d) -> do
      o <- asObject d
      i <- reqStr o "id"
      n <- reqStr o "name"
      h <- case Map.lookup (T.pack "hint") o of
        Nothing -> Right ""
        Just (String t) -> Right (T.unpack t)
        Just _ -> Left "expected String for hint"
      return (ServerToolUse i n h)
    ("server_tool_result", Just d) -> do
      o <- asObject d
      i <- reqStr o "id"
      c <- reqStr o "content"
      return (ServerToolResult i c)
    ("citation", Just d) -> do
      o <- asObject d
      t <- reqStr o "cited_text"
      s <- reqStr o "source"
      return (Citation t s)
    ("usage", Just d) -> do
      u <- usageFromJSON d
      return (UsageEvent u)
    ("tool_result_images", Just d) -> do
      o <- asObject d
      i <- case Map.lookup (T.pack "id") o of
        Nothing -> Right ""
        Just (String t) -> Right (T.unpack t)
        Just _ -> Left "expected String for id"
      n <- reqStr o "name"
      imgs <- case Map.lookup (T.pack "images") o of
        Nothing -> Right []
        Just (Array xs) -> mapM imageFromJSON xs
        Just _ -> Left "expected Array for images"
      return (ToolResultImages i n imgs)
    ("done", Just d) -> do
      r <- stopFromJSON d
      return (Done r)
    ("confirm_required", Just d) -> do
      o <- asObject d
      code <- reqStr o "code"
      room <- reqStr o "room"
      tool <- reqStr o "tool"
      exp <- reqInt o "expires_s"
      return (ConfirmRequired code room tool exp)
    _ -> Left ("unknown event " ++ kind)

thinkingToJSON :: ThinkingLevel -> Value
thinkingToJSON l = case l of
  ThinkOff -> jstr "off"
  ThinkLow -> jstr "low"
  ThinkMedium -> jstr "medium"
  ThinkHigh -> jstr "high"

thinkingFromJSON :: Value -> Either String ThinkingLevel
thinkingFromJSON (String t) = case T.unpack t of
  "off" -> Right ThinkOff
  "low" -> Right ThinkLow
  "medium" -> Right ThinkMedium
  "high" -> Right ThinkHigh
  other -> Left ("unknown thinking level " ++ other)
thinkingFromJSON _ = Left "expected thinking level"

chatRequestToJSON :: ChatRequest -> Value
chatRequestToJSON r =
  obj (required ++ optionals)
  where
    required =
      [ ("model", jstr (reqModel r))
      , ("messages", Array (map messageToJSON (reqMessages r)))
      , ("max_tokens", jint (reqMaxTokens r))
      ]
    optionals =
      concat
        [ maybe [] (\s -> [("system", systemToJSON s)]) (reqSystem r)
        , if null (reqTools r) then [] else [("tools", Array (map toolDefToJSON (reqTools r)))]
        , maybe [] temperatureField (reqTemperature r)
        , maybe [] (\t -> [("thinking", thinkingToJSON t)]) (reqThinking r)
        , if reqAbortMessageBeforeTool r
            then [("abort_message_before_tool", jbool True)]
            else []
        ]

temperatureField :: Double -> [(String, Value)]
temperatureField t = case J.decimalNumber (T.pack (show t)) of
  Just n -> [("temperature", Number n)]
  Nothing -> []

systemToJSON :: SystemPrompt -> Value
systemToJSON s = obj [("text", jstr (systemText s)), ("cache", jbool (systemCache s))]

messageToJSON :: Message -> Value
messageToJSON m =
  obj
    [ ("role", jstr (if messageRole m == RoleUser then "user" else "assistant"))
    , ("content", Array (map blockToJSON (messageContent m)))
    ]

blockToJSON :: ContentBlock -> Value
blockToJSON b = case b of
  BlockText t c ->
    obj (("type", jstr "text") : ("text", jstr t) : [("cache", jbool True) | c])
  BlockThinking t -> obj [("type", jstr "thinking"), ("text", jstr t)]
  BlockImage src -> obj [("type", jstr "image"), ("source", mediaToJSON src)]
  BlockDocument src cit ->
    obj
      ( [ ("type", jstr "document")
        , ("source", mediaToJSON src)
        ]
          ++ [("citations", jbool True) | cit]
      )
  BlockToolUse i n inp ->
    obj
      [ ("type", jstr "tool_use")
      , ("id", jstr i)
      , ("name", jstr n)
      , ("input", inp)
      ]
  BlockToolResult i c err imgs ->
    obj
      ( [ ("type", jstr "tool_result")
        , ("tool_use_id", jstr i)
        , ("content", jstr c)
        ]
          ++ [("is_error", jbool True) | err]
          ++ if null imgs then [] else [("images", Array (map imageToJSON imgs))]
      )

mediaToJSON :: MediaSource -> Value
mediaToJSON src = case src of
  MediaBase64 mt d ->
    obj [("kind", jstr "base64"), ("media_type", jstr mt), ("data", jstr d)]
  MediaUrl u -> obj [("kind", jstr "url"), ("url", jstr u)]
  MediaFile f -> obj [("kind", jstr "file"), ("file_id", jstr f)]
  MediaPlainText t -> obj [("kind", jstr "plain_text"), ("text", jstr t)]

toolDefToJSON :: ToolDef -> Value
toolDefToJSON t =
  obj
    [ ("name", jstr (toolDefName t))
    , ("description", jstr (toolDefDescription t))
    , ("schema", toolDefSchema t)
    ]

chatRequestFromJSON :: Value -> Either String ChatRequest
chatRequestFromJSON v = do
  m <- asObject v
  model <- reqStr m "model"
  messages <- case Map.lookup (T.pack "messages") m of
    Just (Array xs) -> mapM messageFromJSON xs
    _ -> Left "expected messages Array"
  maxTok <- case Map.lookup (T.pack "max_tokens") m of
    Nothing -> Right 1024
    Just _ -> reqInt m "max_tokens"
  sys <- case Map.lookup (T.pack "system") m of
    Nothing -> Right Nothing
    Just Null -> Right Nothing
    Just sv -> do
      s <- systemFromJSON sv
      return (Just s)
  abort <- optBool m "abort_message_before_tool" False
  return
    ( (chatRequestNew model)
        { reqSystem = sys
        , reqMessages = messages
        , reqMaxTokens = maxTok
        , reqAbortMessageBeforeTool = abort
        }
    )

systemFromJSON :: Value -> Either String SystemPrompt
systemFromJSON v = do
  m <- asObject v
  t <- reqStr m "text"
  c <- optBool m "cache" False
  return (SystemPrompt t c)

messageFromJSON :: Value -> Either String Message
messageFromJSON v = do
  m <- asObject v
  role <- reqStr m "role"
  r <- case role of
    "user" -> Right RoleUser
    "assistant" -> Right RoleAssistant
    other -> Left ("unknown role " ++ other)
  blocks <- case Map.lookup (T.pack "content") m of
    Just (Array xs) -> mapM blockFromJSON xs
    _ -> Left "expected content Array"
  return (Message r blocks)

blockFromJSON :: Value -> Either String ContentBlock
blockFromJSON v = do
  m <- asObject v
  typ <- reqStr m "type"
  case typ of
    "text" -> do
      t <- reqStr m "text"
      c <- optBool m "cache" False
      return (BlockText t c)
    "thinking" -> do
      t <- reqStr m "text"
      return (BlockThinking t)
    other -> Left ("unsupported content block " ++ other)

-- silence unused import if intercalate unused
_keep :: String
_keep = intercalate "," []
