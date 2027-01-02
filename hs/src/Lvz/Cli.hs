-- | CLI argument parsing and config merge for the Haskell L1 port.
module Lvz.Cli
  ( Cli (..)
  , ParseResult (..)
  , defaultCli
  , parseCli
  , applyConfig
  , validateOrphans
  , validateServerToolsResolved
  , retrySwitches
  , resolveL1
  ) where

import Data.Char (toLower)
import Data.List (intercalate, isPrefixOf)
import Data.Maybe (fromMaybe)
import Lvz.Cli.Config
import Lvz.Cli.Help (versionText)
import Lvz.Protocol (ServerTool (..))
import System.Environment (lookupEnv)

data Cli = Cli
  { cliPrompt :: [String]
  , cliAgent :: Bool
  , cliConfig :: Maybe String
  , cliTrace :: Maybe String
  , cliTraceLast :: Integer
  , cliProvider :: Maybe ProviderKind
  , cliModel :: Maybe String
  , cliMaxTokens :: Maybe Integer
  , cliSystem :: Maybe String
  , cliPersona :: Maybe String
  , cliNoPersona :: Bool
  , cliTemperature :: Maybe Double
  , cliThinking :: Maybe String
  , cliThinkingBudget :: Maybe String
  , cliBudget :: Maybe Integer
  , cliSummaryModel :: Maybe String
  , cliCompactAfter :: Maybe Integer
  , cliContextLimit :: Maybe Integer
  , cliMaxSteps :: Maybe Integer
  , cliInLoopVerify :: Bool
  , cliNoProgressLimit :: Maybe Integer
  , cliBudgetAwareness :: Bool
  , cliNoConverge :: Bool
  , cliRequireEdit :: Bool
  , cliTruncationRetry :: Bool
  , cliNoTruncationRetry :: Bool
  , cliRequiredToolRetry :: Bool
  , cliNoRequiredToolRetry :: Bool
  , cliTruncationRetryFile :: Maybe Bool
  , cliRequiredToolRetryFile :: Maybe Bool
  , cliVerifyAndFix :: Bool
  , cliCheapModel :: Maybe String
  , cliEscalateAfter :: Maybe Integer
  , cliAdvisorModel :: Maybe String
  , cliLegionDebater :: [ModelRef]
  , cliLegionJudge :: Maybe ModelRef
  , cliFallback :: [ModelRef]
  , cliFallbackCooldown :: Maybe Integer
  , cliLegionRounds :: Maybe Integer
  , cliMcpServer :: [String]
  , cliServerTools :: [ServerTool]
  , cliRequireE2ee :: Bool
  , cliResolvedServerTools :: [ServerTool]
  , cliLang :: Maybe String
  , cliServe :: Maybe String
  , cliApiKey :: [String]
  , cliRateLimit :: Maybe Integer
  , cliServeMatrix :: Bool
  , cliMatrixProbe :: Bool
  , cliMatrixNoAutoJoin :: Bool
  , cliMatrixMediaDir :: Maybe String
  , cliServeSlack :: Bool
  , cliServeA2a :: Maybe String
  , cliAcp :: Bool
  , cliTui :: Bool
  , cliTuiAutoApprove :: Bool
  , cliCron :: [String]
  , cliCronFile :: Maybe String
  , cliCronRetryMax :: Maybe Integer
  , cliCronRetryWait :: Maybe Integer
  , cliScheduleFile :: Maybe String
  , cliScheduleRoom :: Maybe String
  , cliScheduleRetryMax :: Maybe Integer
  , cliScheduleRetryWait :: Maybe Integer
  , cliSchedulePendingTimeout :: Maybe Integer
  , cliServeJobs :: Bool
  , cliJobsTimeout :: Maybe Integer
  , cliTune :: Bool
  , cliTuneBayes :: Bool
  , cliVerifyCmd :: Maybe String
  , cliTuneState :: Maybe String
  , cliTuneDecay :: Maybe Double
  , cliRadiusCounterfactual :: Bool
  , cliRadiusRisk :: Maybe Double
  , cliTelemetry :: Bool
  , cliLogLevel :: Maybe String
  , cliClassifyWithModel :: Bool
  , cliRepoSkeleton :: Maybe Integer
  , cliNoBatchEdit :: Bool
  } deriving (Eq, Show)

defaultCli :: Cli
defaultCli =
  Cli
    { cliPrompt = [],
    cliAgent = False,
    cliConfig = Nothing,
    cliTrace = Nothing,
    cliTraceLast = 20,
    cliProvider = Nothing,
    cliModel = Nothing,
    cliMaxTokens = Nothing,
    cliSystem = Nothing,
    cliPersona = Nothing,
    cliNoPersona = False,
    cliTemperature = Nothing,
    cliThinking = Nothing,
    cliThinkingBudget = Nothing,
    cliBudget = Nothing,
    cliSummaryModel = Nothing,
    cliCompactAfter = Nothing,
    cliContextLimit = Nothing,
    cliMaxSteps = Nothing,
    cliInLoopVerify = False,
    cliNoProgressLimit = Nothing,
    cliBudgetAwareness = False,
    cliNoConverge = False,
    cliRequireEdit = False,
    cliTruncationRetry = False,
    cliNoTruncationRetry = False,
    cliRequiredToolRetry = False,
    cliNoRequiredToolRetry = False,
    cliTruncationRetryFile = Nothing,
    cliRequiredToolRetryFile = Nothing,
    cliVerifyAndFix = False,
    cliCheapModel = Nothing,
    cliEscalateAfter = Nothing,
    cliAdvisorModel = Nothing,
    cliLegionDebater = [],
    cliLegionJudge = Nothing,
    cliFallback = [],
    cliFallbackCooldown = Nothing,
    cliLegionRounds = Nothing,
    cliMcpServer = [],
    cliServerTools = [],
    cliRequireE2ee = False,
    cliResolvedServerTools = [],
    cliLang = Nothing,
    cliServe = Nothing,
    cliApiKey = [],
    cliRateLimit = Nothing,
    cliServeMatrix = False,
    cliMatrixProbe = False,
    cliMatrixNoAutoJoin = False,
    cliMatrixMediaDir = Nothing,
    cliServeSlack = False,
    cliServeA2a = Nothing,
    cliAcp = False,
    cliTui = False,
    cliTuiAutoApprove = False,
    cliCron = [],
    cliCronFile = Nothing,
    cliCronRetryMax = Nothing,
    cliCronRetryWait = Nothing,
    cliScheduleFile = Nothing,
    cliScheduleRoom = Nothing,
    cliScheduleRetryMax = Nothing,
    cliScheduleRetryWait = Nothing,
    cliSchedulePendingTimeout = Nothing,
    cliServeJobs = False,
    cliJobsTimeout = Nothing,
    cliTune = False,
    cliTuneBayes = False,
    cliVerifyCmd = Nothing,
    cliTuneState = Nothing,
    cliTuneDecay = Nothing,
    cliRadiusCounterfactual = False,
    cliRadiusRisk = Nothing,
    cliTelemetry = False,
    cliLogLevel = Nothing,
    cliClassifyWithModel = False,
    cliRepoSkeleton = Nothing,
    cliNoBatchEdit = False
    }

set_cliPrompt :: Cli -> [String] -> Cli
set_cliPrompt c v = case c of
  Cli _ f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli v f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliAgent :: Cli -> Bool -> Cli
set_cliAgent c v = case c of
  Cli f0 _ f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 v f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliConfig :: Cli -> Maybe String -> Cli
set_cliConfig c v = case c of
  Cli f0 f1 _ f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 v f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTrace :: Cli -> Maybe String -> Cli
set_cliTrace c v = case c of
  Cli f0 f1 f2 _ f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 v f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTraceLast :: Cli -> Integer -> Cli
set_cliTraceLast c v = case c of
  Cli f0 f1 f2 f3 _ f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 v f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliProvider :: Cli -> Maybe ProviderKind -> Cli
set_cliProvider c v = case c of
  Cli f0 f1 f2 f3 f4 _ f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 v f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliModel :: Cli -> Maybe String -> Cli
set_cliModel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 _ f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 v f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMaxTokens :: Cli -> Maybe Integer -> Cli
set_cliMaxTokens c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 _ f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 v f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliSystem :: Cli -> Maybe String -> Cli
set_cliSystem c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 _ f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 v f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliPersona :: Cli -> Maybe String -> Cli
set_cliPersona c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 _ f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 v f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliNoPersona :: Cli -> Bool -> Cli
set_cliNoPersona c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 _ f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 v f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTemperature :: Cli -> Maybe Double -> Cli
set_cliTemperature c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 _ f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 v f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliThinking :: Cli -> Maybe String -> Cli
set_cliThinking c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 _ f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 v f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliThinkingBudget :: Cli -> Maybe String -> Cli
set_cliThinkingBudget c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 _ f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 v f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliBudget :: Cli -> Maybe Integer -> Cli
set_cliBudget c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 _ f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 v f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliSummaryModel :: Cli -> Maybe String -> Cli
set_cliSummaryModel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 _ f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 v f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCompactAfter :: Cli -> Maybe Integer -> Cli
set_cliCompactAfter c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 _ f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 v f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliContextLimit :: Cli -> Maybe Integer -> Cli
set_cliContextLimit c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 _ f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 v f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMaxSteps :: Cli -> Maybe Integer -> Cli
set_cliMaxSteps c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 _ f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 v f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliInLoopVerify :: Cli -> Bool -> Cli
set_cliInLoopVerify c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 _ f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 v f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliNoProgressLimit :: Cli -> Maybe Integer -> Cli
set_cliNoProgressLimit c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 _ f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 v f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliBudgetAwareness :: Cli -> Bool -> Cli
set_cliBudgetAwareness c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 _ f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 v f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliNoConverge :: Cli -> Bool -> Cli
set_cliNoConverge c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 _ f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 v f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliRequireEdit :: Cli -> Bool -> Cli
set_cliRequireEdit c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 _ f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 v f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTruncationRetry :: Cli -> Bool -> Cli
set_cliTruncationRetry c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 _ f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 v f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliNoTruncationRetry :: Cli -> Bool -> Cli
set_cliNoTruncationRetry c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 _ f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 v f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliRequiredToolRetry :: Cli -> Bool -> Cli
set_cliRequiredToolRetry c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 _ f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 v f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliNoRequiredToolRetry :: Cli -> Bool -> Cli
set_cliNoRequiredToolRetry c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 _ f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 v f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTruncationRetryFile :: Cli -> Maybe Bool -> Cli
set_cliTruncationRetryFile c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 _ f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 v f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliRequiredToolRetryFile :: Cli -> Maybe Bool -> Cli
set_cliRequiredToolRetryFile c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 _ f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 v f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliVerifyAndFix :: Cli -> Bool -> Cli
set_cliVerifyAndFix c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 _ f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 v f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCheapModel :: Cli -> Maybe String -> Cli
set_cliCheapModel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 _ f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 v f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliEscalateAfter :: Cli -> Maybe Integer -> Cli
set_cliEscalateAfter c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 _ f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 v f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliAdvisorModel :: Cli -> Maybe String -> Cli
set_cliAdvisorModel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 _ f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 v f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliLegionDebater :: Cli -> [ModelRef] -> Cli
set_cliLegionDebater c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 _ f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 v f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliLegionJudge :: Cli -> Maybe ModelRef -> Cli
set_cliLegionJudge c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 _ f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 v f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliFallback :: Cli -> [ModelRef] -> Cli
set_cliFallback c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 _ f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 v f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliFallbackCooldown :: Cli -> Maybe Integer -> Cli
set_cliFallbackCooldown c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 _ f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 v f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliLegionRounds :: Cli -> Maybe Integer -> Cli
set_cliLegionRounds c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 _ f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 v f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMcpServer :: Cli -> [String] -> Cli
set_cliMcpServer c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 _ f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 v f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServerTools :: Cli -> [ServerTool] -> Cli
set_cliServerTools c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 _ f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 v f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliRequireE2ee :: Cli -> Bool -> Cli
set_cliRequireE2ee c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 _ f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 v f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliResolvedServerTools :: Cli -> [ServerTool] -> Cli
set_cliResolvedServerTools c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 _ f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 v f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliLang :: Cli -> Maybe String -> Cli
set_cliLang c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 _ f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 v f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServe :: Cli -> Maybe String -> Cli
set_cliServe c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 _ f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 v f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliApiKey :: Cli -> [String] -> Cli
set_cliApiKey c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 _ f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 v f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliRateLimit :: Cli -> Maybe Integer -> Cli
set_cliRateLimit c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 _ f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 v f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServeMatrix :: Cli -> Bool -> Cli
set_cliServeMatrix c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 _ f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 v f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMatrixProbe :: Cli -> Bool -> Cli
set_cliMatrixProbe c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 _ f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 v f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMatrixNoAutoJoin :: Cli -> Bool -> Cli
set_cliMatrixNoAutoJoin c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 _ f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 v f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliMatrixMediaDir :: Cli -> Maybe String -> Cli
set_cliMatrixMediaDir c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 _ f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 v f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServeSlack :: Cli -> Bool -> Cli
set_cliServeSlack c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 _ f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 v f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServeA2a :: Cli -> Maybe String -> Cli
set_cliServeA2a c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 _ f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 v f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliAcp :: Cli -> Bool -> Cli
set_cliAcp c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 _ f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 v f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTui :: Cli -> Bool -> Cli
set_cliTui c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 _ f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 v f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTuiAutoApprove :: Cli -> Bool -> Cli
set_cliTuiAutoApprove c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 _ f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 v f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCron :: Cli -> [String] -> Cli
set_cliCron c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 _ f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 v f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCronFile :: Cli -> Maybe String -> Cli
set_cliCronFile c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 _ f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 v f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCronRetryMax :: Cli -> Maybe Integer -> Cli
set_cliCronRetryMax c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 _ f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 v f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliCronRetryWait :: Cli -> Maybe Integer -> Cli
set_cliCronRetryWait c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 _ f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 v f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliScheduleFile :: Cli -> Maybe String -> Cli
set_cliScheduleFile c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 _ f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 v f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliScheduleRoom :: Cli -> Maybe String -> Cli
set_cliScheduleRoom c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 _ f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 v f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliScheduleRetryMax :: Cli -> Maybe Integer -> Cli
set_cliScheduleRetryMax c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 _ f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 v f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliScheduleRetryWait :: Cli -> Maybe Integer -> Cli
set_cliScheduleRetryWait c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 _ f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 v f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliSchedulePendingTimeout :: Cli -> Maybe Integer -> Cli
set_cliSchedulePendingTimeout c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 _ f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 v f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliServeJobs :: Cli -> Bool -> Cli
set_cliServeJobs c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 _ f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 v f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliJobsTimeout :: Cli -> Maybe Integer -> Cli
set_cliJobsTimeout c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 _ f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 v f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTune :: Cli -> Bool -> Cli
set_cliTune c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 _ f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 v f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTuneBayes :: Cli -> Bool -> Cli
set_cliTuneBayes c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 _ f69 f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 v f69 f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliVerifyCmd :: Cli -> Maybe String -> Cli
set_cliVerifyCmd c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 _ f70 f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 v f70 f71 f72 f73 f74 f75 f76 f77 f78

set_cliTuneState :: Cli -> Maybe String -> Cli
set_cliTuneState c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 _ f71 f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 v f71 f72 f73 f74 f75 f76 f77 f78

set_cliTuneDecay :: Cli -> Maybe Double -> Cli
set_cliTuneDecay c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 _ f72 f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 v f72 f73 f74 f75 f76 f77 f78

set_cliRadiusCounterfactual :: Cli -> Bool -> Cli
set_cliRadiusCounterfactual c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 _ f73 f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 v f73 f74 f75 f76 f77 f78

set_cliRadiusRisk :: Cli -> Maybe Double -> Cli
set_cliRadiusRisk c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 _ f74 f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 v f74 f75 f76 f77 f78

set_cliTelemetry :: Cli -> Bool -> Cli
set_cliTelemetry c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 _ f75 f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 v f75 f76 f77 f78

set_cliLogLevel :: Cli -> Maybe String -> Cli
set_cliLogLevel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 _ f76 f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 v f76 f77 f78

set_cliClassifyWithModel :: Cli -> Bool -> Cli
set_cliClassifyWithModel c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 _ f77 f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 v f77 f78

set_cliRepoSkeleton :: Cli -> Maybe Integer -> Cli
set_cliRepoSkeleton c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 _ f78 -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 v f78

set_cliNoBatchEdit :: Cli -> Bool -> Cli
set_cliNoBatchEdit c v = case c of
  Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 _ -> Cli f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 f25 f26 f27 f28 f29 f30 f31 f32 f33 f34 f35 f36 f37 f38 f39 f40 f41 f42 f43 f44 f45 f46 f47 f48 f49 f50 f51 f52 f53 f54 f55 f56 f57 f58 f59 f60 f61 f62 f63 f64 f65 f66 f67 f68 f69 f70 f71 f72 f73 f74 f75 f76 f77 v

data ParseResult
  = ParseHelp
  | ParseVersion
  | ParseError String
  | ParseOk Cli
  deriving (Eq, Show)

parseCli :: [String] -> IO ParseResult
parseCli args = do
  envCli <- applyEnv defaultCli
  return (parseArgs envCli args)

applyEnv :: Cli -> IO Cli
applyEnv cli = do
  provider <- envMaybe "LVZ_PROVIDER"
  model <- envMaybe "LVZ_MODEL"
  thinking <- envMaybe "GOOGLE_THINKING"
  cooldown <- envInt "LVZ_FALLBACK_COOLDOWN"
  rounds <- envInt "LVZ_LEGION_ROUNDS"
  e2ee <- envBool "LVZ_REQUIRE_E2EE"
  lang <- envMaybe "LANG"
  serve <- envMaybe "LVZ_SERVE_ADDR"
  keys <- envList "LVZ_API_KEYS"
  rate <- envInt "LVZ_RATE_LIMIT"
  media <- envMaybe "MATRIX_MEDIA_DIR"
  a2a <- envMaybe "LVZ_SERVE_A2A"
  cronMax <- envInt "LVZ_CRON_RETRY_MAX"
  cronWait <- envInt "LVZ_CRON_RETRY_WAIT"
  schedRoom <- envMaybe "LVZ_SCHEDULE_ROOM"
  schedMax <- envInt "LVZ_SCHEDULE_RETRY_MAX"
  schedWait <- envInt "LVZ_SCHEDULE_RETRY_WAIT"
  pending <- envInt "LVZ_SCHEDULE_PENDING_TIMEOUT"
  serveJobs <- envBool "LVZ_SERVE_JOBS"
  jobsTimeout <- envInt "LVZ_JOBS_TIMEOUT"
  logLevel <- envMaybe "LVZ_LOG_LEVEL"
  let prov = case provider of
        Nothing -> Nothing
        Just s -> parseProviderCli s
  return
    (set_cliLogLevel (set_cliJobsTimeout (set_cliServeJobs (set_cliSchedulePendingTimeout (set_cliScheduleRetryWait (set_cliScheduleRetryMax (set_cliScheduleRoom (set_cliCronRetryWait (set_cliCronRetryMax (set_cliServeA2a (set_cliMatrixMediaDir (set_cliRateLimit (set_cliApiKey (set_cliServe (set_cliLang (set_cliRequireE2ee (set_cliLegionRounds (set_cliFallbackCooldown (set_cliThinking (set_cliModel (set_cliProvider cli (prov)) (model)) (thinking)) (cooldown)) (rounds)) (fromMaybe False e2ee)) (lang)) (serve)) (keys)) (rate)) (media)) (a2a)) (cronMax)) (cronWait)) (schedRoom)) (schedMax)) (schedWait)) (pending)) (fromMaybe False serveJobs)) (jobsTimeout)) (logLevel))

envMaybe :: String -> IO (Maybe String)
envMaybe name = do
  v <- lookupEnv name
  return (case v of
    Just "" -> Nothing
    other -> other)

envInt :: String -> IO (Maybe Integer)
envInt name = do
  v <- envMaybe name
  return (case v of
    Nothing -> Nothing
    Just s -> readInt s)

envBool :: String -> IO (Maybe Bool)
envBool name = do
  v <- envMaybe name
  return (case fmap (map toLower) v of
    Nothing -> Nothing
    Just "1" -> Just True
    Just "true" -> Just True
    Just "yes" -> Just True
    Just "0" -> Just False
    Just "false" -> Just False
    Just "no" -> Just False
    Just _ -> Just True)

envList :: String -> IO [String]
envList name = do
  v <- envMaybe name
  return (case v of
    Nothing -> []
    Just s -> splitComma s)

readInt :: String -> Maybe Integer
readInt s = case reads s of
  [(n, "")] -> Just n
  _ -> Nothing

readDouble :: String -> Maybe Double
readDouble s = case reads s of
  [(n, "")] -> Just n
  _ -> Nothing

splitComma :: String -> [String]
splitComma s = case break (== ',') s of
  (a, ',' : rest) -> a : splitComma rest
  (a, _) -> [a | not (null a)]

parseArgs :: Cli -> [String] -> ParseResult
parseArgs cli [] = ParseOk cli
parseArgs cli (a : rest)
  | a == "--help" || a == "-h" = ParseHelp
  | a == "--version" || a == "-V" = ParseVersion
  | a == "--" = ParseOk (set_cliPrompt cli (cliPrompt cli ++ rest))
  | "--" `isPrefixOf` a =
      let (name, inline) = splitEq a
      in parseLong cli name inline rest
  | otherwise = parseArgs (set_cliPrompt cli (cliPrompt cli ++ [a])) rest

splitEq :: String -> (String, Maybe String)
splitEq s = case break (== '=') s of
  (n, '=' : v) -> (n, Just v)
  (n, _) -> (n, Nothing)

needValue :: String -> Maybe String -> [String] -> Either String (String, [String])
needValue flag inline rest = case inline of
  Just v -> Right (v, rest)
  Nothing -> case rest of
    [] ->
      Left
        ( "error: a value is required for '"
            ++ flag
            ++ "' but none was supplied\n\nFor more information, try '--help'.\n"
        )
    (v : vs) -> Right (v, vs)

parseLong :: Cli -> String -> Maybe String -> [String] -> ParseResult
parseLong cli name inline rest = case name of
  "--agent" -> flagBool cli rest (\c -> (set_cliAgent c (True)))
  "--no-persona" -> flagBool cli rest (\c -> (set_cliNoPersona c (True)))
  "--in-loop-verify" -> flagBool cli rest (\c -> (set_cliInLoopVerify c (True)))
  "--budget-awareness" -> flagBool cli rest (\c -> (set_cliBudgetAwareness c (True)))
  "--no-converge" -> flagBool cli rest (\c -> (set_cliNoConverge c (True)))
  "--require-edit" -> flagBool cli rest (\c -> (set_cliRequireEdit c (True)))
  "--truncation-retry" -> flagBool cli rest (\c -> (set_cliTruncationRetry c (True)))
  "--no-truncation-retry" -> flagBool cli rest (\c -> (set_cliNoTruncationRetry c (True)))
  "--required-tool-retry" -> flagBool cli rest (\c -> (set_cliRequiredToolRetry c (True)))
  "--no-required-tool-retry" ->
    flagBool cli rest (\c -> (set_cliNoRequiredToolRetry c (True)))
  "--verify-and-fix" -> flagBool cli rest (\c -> (set_cliVerifyAndFix c (True)))
  "--require-e2ee" -> flagBool cli rest (\c -> (set_cliRequireE2ee c (True)))
  "--serve-matrix" -> flagBool cli rest (\c -> (set_cliServeMatrix c (True)))
  "--matrix-probe" -> flagBool cli rest (\c -> (set_cliMatrixProbe c (True)))
  "--matrix-no-auto-join" -> flagBool cli rest (\c -> (set_cliMatrixNoAutoJoin c (True)))
  "--serve-slack" -> flagBool cli rest (\c -> (set_cliServeSlack c (True)))
  "--acp" -> flagBool cli rest (\c -> (set_cliAcp c (True)))
  "--tui" -> flagBool cli rest (\c -> (set_cliTui c (True)))
  "--tui-auto-approve" -> flagBool cli rest (\c -> (set_cliTuiAutoApprove c (True)))
  "--serve-jobs" -> flagBool cli rest (\c -> (set_cliServeJobs c (True)))
  "--tune" -> flagBool cli rest (\c -> (set_cliTune c (True)))
  "--tune-bayes" -> flagBool cli rest (\c -> (set_cliTuneBayes c (True)))
  "--radius-counterfactual" ->
    flagBool cli rest (\c -> (set_cliRadiusCounterfactual c (True)))
  "--telemetry" -> flagBool cli rest (\c -> (set_cliTelemetry c (True)))
  "--classify-with-model" ->
    flagBool cli rest (\c -> (set_cliClassifyWithModel c (True)))
  "--no-batch-edit" -> flagBool cli rest (\c -> (set_cliNoBatchEdit c (True)))
  "--config" -> takeStr "--config <PATH>" inline rest (\c v -> (set_cliConfig c (Just v))) cli
  "--trace" -> takeStr "--trace <SESSION>" inline rest (\c v -> (set_cliTrace c (Just v))) cli
  "--trace-last" ->
    takeInt "--trace-last <TRACE_LAST>" inline rest (\c v -> (set_cliTraceLast c (v))) cli
  "--provider" -> takeProvider inline rest cli
  "--model" -> takeStr "--model <MODEL>" inline rest (\c v -> (set_cliModel c (Just v))) cli
  "--max-tokens" ->
    takeInt "--max-tokens <MAX_TOKENS>" inline rest (\c v -> (set_cliMaxTokens c (Just v))) cli
  "--system" -> takeStr "--system <SYSTEM>" inline rest (\c v -> (set_cliSystem c (Just v))) cli
  "--persona" -> takeStr "--persona <PATH>" inline rest (\c v -> (set_cliPersona c (Just v))) cli
  "--temperature" ->
    takeDouble "--temperature <TEMPERATURE>" inline rest (\c v -> (set_cliTemperature c (Just v))) cli
  "--thinking" ->
    takeStr "--thinking <LEVEL>" inline rest (\c v -> (set_cliThinking c (Just v))) cli
  "--thinking-budget" -> takeThinkingBudget inline rest cli
  "--budget" -> takeInt "--budget <BUDGET>" inline rest (\c v -> (set_cliBudget c (Just v))) cli
  "--summary-model" ->
    takeStr "--summary-model <SUMMARY_MODEL>" inline rest (\c v -> (set_cliSummaryModel c (Just v))) cli
  "--compact-after" ->
    takeInt "--compact-after <COMPACT_AFTER>" inline rest (\c v -> (set_cliCompactAfter c (Just v))) cli
  "--context-limit" ->
    takeInt "--context-limit <CONTEXT_LIMIT>" inline rest (\c v -> (set_cliContextLimit c (Just v))) cli
  "--max-steps" -> takeInt "--max-steps <N>" inline rest (\c v -> (set_cliMaxSteps c (Just v))) cli
  "--no-progress-limit" ->
    takeInt "--no-progress-limit <N>" inline rest (\c v -> (set_cliNoProgressLimit c (Just v))) cli
  "--cheap-model" ->
    takeStr "--cheap-model <MODEL>" inline rest (\c v -> (set_cliCheapModel c (Just v))) cli
  "--escalate-after" ->
    takeInt "--escalate-after <N>" inline rest (\c v -> (set_cliEscalateAfter c (Just v))) cli
  "--advisor-model" ->
    takeStr "--advisor-model <MODEL>" inline rest (\c v -> (set_cliAdvisorModel c (Just v))) cli
  "--legion-debater" -> takeModelRef "--legion-debater <PROVIDER:MODEL>" inline rest cli True
  "--legion-judge" -> takeJudge inline rest cli
  "--fallback" -> takeModelRef "--fallback <PROVIDER:MODEL>" inline rest cli False
  "--fallback-cooldown" ->
    takeInt
      "--fallback-cooldown <SECONDS>"
      inline
      rest
      (\c v -> (set_cliFallbackCooldown c (Just v)))
      cli
  "--legion-rounds" ->
    takeInt "--legion-rounds <N>" inline rest (\c v -> (set_cliLegionRounds c (Just v))) cli
  "--mcp-server" ->
    takeStr
      "--mcp-server <LABEL:TARGET>"
      inline
      rest
      (\c v -> (set_cliMcpServer c (cliMcpServer c ++ [v])))
      cli
  "--server-tools" -> takeServerTools inline rest cli
  "--lang" -> takeStr "--lang <LOCALE>" inline rest (\c v -> (set_cliLang c (Just v))) cli
  "--serve" -> takeStr "--serve <ADDR>" inline rest (\c v -> (set_cliServe c (Just v))) cli
  "--api-key" ->
    takeStr
      "--api-key <KEY>"
      inline
      rest
      (\c v -> (set_cliApiKey c (cliApiKey c ++ splitComma v)))
      cli
  "--rate-limit" ->
    takeInt "--rate-limit <N>" inline rest (\c v -> (set_cliRateLimit c (Just v))) cli
  "--matrix-media-dir" ->
    takeStr "--matrix-media-dir <DIR>" inline rest (\c v -> (set_cliMatrixMediaDir c (Just v))) cli
  "--serve-a2a" ->
    takeStr "--serve-a2a <ADDR>" inline rest (\c v -> (set_cliServeA2a c (Just v))) cli
  "--cron" ->
    takeStr "--cron <SPEC>" inline rest (\c v -> (set_cliCron c (cliCron c ++ [v]))) cli
  "--cron-file" ->
    takeStr "--cron-file <PATH>" inline rest (\c v -> (set_cliCronFile c (Just v))) cli
  "--cron-retry-max" ->
    takeInt "--cron-retry-max <N>" inline rest (\c v -> (set_cliCronRetryMax c (Just v))) cli
  "--cron-retry-wait" ->
    takeInt "--cron-retry-wait <SECS>" inline rest (\c v -> (set_cliCronRetryWait c (Just v))) cli
  "--schedule-file" ->
    takeStr "--schedule-file <PATH>" inline rest (\c v -> (set_cliScheduleFile c (Just v))) cli
  "--schedule-room" ->
    takeStr "--schedule-room <ROOM>" inline rest (\c v -> (set_cliScheduleRoom c (Just v))) cli
  "--schedule-retry-max" ->
    takeInt
      "--schedule-retry-max <N>"
      inline
      rest
      (\c v -> (set_cliScheduleRetryMax c (Just v)))
      cli
  "--schedule-retry-wait" ->
    takeInt
      "--schedule-retry-wait <SECS>"
      inline
      rest
      (\c v -> (set_cliScheduleRetryWait c (Just v)))
      cli
  "--schedule-pending-timeout" ->
    takeInt
      "--schedule-pending-timeout <SECS>"
      inline
      rest
      (\c v -> (set_cliSchedulePendingTimeout c (Just v)))
      cli
  "--jobs-timeout" ->
    takeInt "--jobs-timeout <SECS>" inline rest (\c v -> (set_cliJobsTimeout c (Just v))) cli
  "--verify-cmd" ->
    takeStr "--verify-cmd <CMD>" inline rest (\c v -> (set_cliVerifyCmd c (Just v))) cli
  "--tune-state" ->
    takeStr "--tune-state <PATH>" inline rest (\c v -> (set_cliTuneState c (Just v))) cli
  "--tune-decay" ->
    takeDouble "--tune-decay <F>" inline rest (\c v -> (set_cliTuneDecay c (Just v))) cli
  "--radius-risk" ->
    takeDouble "--radius-risk <RADIUS_RISK>" inline rest (\c v -> (set_cliRadiusRisk c (Just v))) cli
  "--log-level" ->
    takeStr "--log-level <FILTER>" inline rest (\c v -> (set_cliLogLevel c (Just v))) cli
  "--repo-skeleton" ->
    takeInt "--repo-skeleton <TOKENS>" inline rest (\c v -> (set_cliRepoSkeleton c (Just v))) cli
  _ ->
    ParseError
      ( "error: unexpected argument '"
          ++ name
          ++ "' found\n\n  tip: to pass '"
          ++ name
          ++ "' as a value, use '-- "
          ++ name
          ++ "'\n\nUsage: lavoisier [OPTIONS] [PROMPT]...\n\nFor more information, try '--help'.\n"
      )

flagBool :: Cli -> [String] -> (Cli -> Cli) -> ParseResult
flagBool cli rest f = parseArgs (f cli) rest

takeStr ::
  String ->
  Maybe String ->
  [String] ->
  (Cli -> String -> Cli) ->
  Cli ->
  ParseResult
takeStr flag inline rest f cli = case needValue flag inline rest of
  Left e -> ParseError e
  Right (v, vs) -> parseArgs (f cli v) vs

takeInt ::
  String ->
  Maybe String ->
  [String] ->
  (Cli -> Integer -> Cli) ->
  Cli ->
  ParseResult
takeInt flag inline rest f cli = case needValue flag inline rest of
  Left e -> ParseError e
  Right (v, vs) -> case readInt v of
    Nothing ->
      ParseError
        ( "error: invalid value '"
            ++ v
            ++ "' for '"
            ++ flag
            ++ "'\n\nFor more information, try '--help'.\n"
        )
    Just n -> parseArgs (f cli n) vs

takeDouble ::
  String ->
  Maybe String ->
  [String] ->
  (Cli -> Double -> Cli) ->
  Cli ->
  ParseResult
takeDouble flag inline rest f cli = case needValue flag inline rest of
  Left e -> ParseError e
  Right (v, vs) -> case readDouble v of
    Nothing ->
      ParseError
        ( "error: invalid value '"
            ++ v
            ++ "' for '"
            ++ flag
            ++ "'\n\nFor more information, try '--help'.\n"
        )
    Just n -> parseArgs (f cli n) vs

takeProvider :: Maybe String -> [String] -> Cli -> ParseResult
takeProvider inline rest cli = case needValue "--provider <PROVIDER>" inline rest of
  Left e -> ParseError e
  Right (v, vs) -> case parseProviderCli v of
    Nothing ->
      ParseError
        ( "error: invalid value '"
            ++ v
            ++ "' for '--provider <PROVIDER>'\n  [possible values: xai, xai-responses, anthropic, google, claude-cli]\n\nFor more information, try '--help'.\n"
        )
    Just p -> parseArgs (set_cliProvider cli (Just p)) vs

takeThinkingBudget :: Maybe String -> [String] -> Cli -> ParseResult
takeThinkingBudget inline rest cli =
  case needValue "--thinking-budget <LEVEL>" inline rest of
    Left e -> ParseError e
    Right (v, vs) ->
      if map toLower v `elem` ["off", "low", "medium", "high"]
        then parseArgs (set_cliThinkingBudget cli (Just (map toLower v))) vs
        else
          ParseError
            ( "error: invalid value '"
                ++ v
                ++ "' for '--thinking-budget <LEVEL>'\n  [possible values: off, low, medium, high]\n\nFor more information, try '--help'.\n"
            )

takeModelRef :: String -> Maybe String -> [String] -> Cli -> Bool -> ParseResult
takeModelRef flag inline rest cli legion =
  case needValue flag inline rest of
    Left e -> ParseError e
    Right (v, vs) -> case parseModelRef v of
      Left err -> ParseError ("error: " ++ err ++ "\n")
      Right r ->
        if legion
          then parseArgs (set_cliLegionDebater cli (cliLegionDebater cli ++ [r])) vs
          else parseArgs (set_cliFallback cli (cliFallback cli ++ [r])) vs

takeJudge :: Maybe String -> [String] -> Cli -> ParseResult
takeJudge inline rest cli =
  case needValue "--legion-judge <PROVIDER:MODEL>" inline rest of
    Left e -> ParseError e
    Right (v, vs) -> case parseModelRef v of
      Left err -> ParseError ("error: " ++ err ++ "\n")
      Right r -> parseArgs (set_cliLegionJudge cli (Just r)) vs

serverToolNames :: [String]
serverToolNames =
  [ "web_search"
  , "web_fetch"
  , "code_execution"
  , "x_search"
  , "collections_search"
  , "url_context"
  ]

parseServerToolName :: String -> Maybe ServerTool
parseServerToolName n = case n of
  "web_search" -> Just (WebSearch Nothing [] [])
  "web_fetch" -> Just (WebFetch Nothing)
  "code_execution" -> Just CodeExecution
  "x_search" -> Just (XSearch [] [] Nothing Nothing)
  "collections_search" -> Just (CollectionsSearch [] Nothing)
  "url_context" -> Just UrlContext
  _ -> Nothing

takeServerTools :: Maybe String -> [String] -> Cli -> ParseResult
takeServerTools inline rest cli = case needValue "--server-tools <NAMES>" inline rest of
  Left e -> ParseError e
  Right (v, vs) ->
    let names = splitComma v
        bad = filter (\n -> parseServerToolName n == Nothing) names
    in case bad of
      (b : _) ->
        ParseError
          ( "error: invalid value '"
              ++ b
              ++ "' for '--server-tools <NAMES>'\n  [possible values: "
              ++ intercalate ", " serverToolNames
              ++ "]\n"
              ++ similarTip b
              ++ "\nFor more information, try '--help'.\n"
          )
      [] ->
        parseArgs
          (set_cliServerTools cli (cliServerTools cli ++ [t | n <- names, Just t <- [parseServerToolName n]]))
          vs

similarTip :: String -> String
similarTip b =
  if b == "web_serach"
    then "\n  tip: a similar value exists: 'web_search'\n"
    else "\n"

mergeMaybe :: Maybe a -> Maybe a -> Maybe a
mergeMaybe cli file = case cli of
  Just x -> Just x
  Nothing -> file

applyConfig :: Config -> Cli -> Cli
applyConfig cfg cli0 =
  let cli1 =
        (set_cliVerifyAndFix (set_cliRequiredToolRetry (set_cliTruncationRetry (set_cliRequiredToolRetryFile (set_cliTruncationRetryFile (set_cliRequireEdit (set_cliVerifyCmd (set_cliSystem (set_cliPersona (set_cliThinking (set_cliRepoSkeleton (set_cliAdvisorModel (set_cliEscalateAfter (set_cliCheapModel (set_cliBudget (set_cliMaxTokens (set_cliMaxSteps (set_cliContextLimit (set_cliCompactAfter (set_cliSummaryModel (set_cliResolvedServerTools (set_cliFallbackCooldown (set_cliFallback (set_cliModel (set_cliProvider cli0 (mergeMaybe (cliProvider cli0) (provKind (cfgProvider cfg)))) (mergeMaybe (cliModel cli0) (provModel (cfgProvider cfg)))) (if null (cliFallback cli0)
                then fromMaybe [] (provFallback (cfgProvider cfg))
                else cliFallback cli0)) (mergeMaybe (cliFallbackCooldown cli0) (provFallbackCooldown (cfgProvider cfg)))) (if null (cliServerTools cli0)
                then fromMaybe [] (provServerTools (cfgProvider cfg))
                else cliServerTools cli0)) (mergeMaybe (cliSummaryModel cli0) (agSummaryModel (cfgAgent cfg)))) (mergeMaybe (cliCompactAfter cli0) (agCompactAfter (cfgAgent cfg)))) (mergeMaybe (cliContextLimit cli0) (agContextLimit (cfgAgent cfg)))) (mergeMaybe (cliMaxSteps cli0) (agMaxSteps (cfgAgent cfg)))) (mergeMaybe (cliMaxTokens cli0) (agMaxTokens (cfgAgent cfg)))) (mergeMaybe (cliBudget cli0) (agBudget (cfgAgent cfg)))) (mergeMaybe (cliCheapModel cli0) (agCheapModel (cfgAgent cfg)))) (mergeMaybe (cliEscalateAfter cli0) (agEscalateAfter (cfgAgent cfg)))) (mergeMaybe (cliAdvisorModel cli0) (agAdvisorModel (cfgAgent cfg)))) (mergeMaybe (cliRepoSkeleton cli0) (agRepoSkeleton (cfgAgent cfg)))) (mergeMaybe (cliThinking cli0) (agThinking (cfgAgent cfg)))) (mergeMaybe (cliPersona cli0) (agPersona (cfgAgent cfg)))) (mergeMaybe (cliSystem cli0) (agSystem (cfgAgent cfg)))) (mergeMaybe (cliVerifyCmd cli0) (agVerifyCmd (cfgAgent cfg)))) (cliRequireEdit cli0 || fromMaybe False (agRequireEdit (cfgAgent cfg)))) (agTruncationRetry (cfgAgent cfg))) (agRequiredToolRetry (cfgAgent cfg))) (cliTruncationRetry cli0 || agTruncationRetry (cfgAgent cfg) == Just True)) (cliRequiredToolRetry cli0 || agRequiredToolRetry (cfgAgent cfg) == Just True)) (cliVerifyAndFix cli0 || fromMaybe False (agVerifyAndFix (cfgAgent cfg))))
      gw = cfgGateway cfg
      cli2 =
        (set_cliRequireE2ee (set_cliMatrixMediaDir (set_cliApiKey (set_cliSchedulePendingTimeout (set_cliScheduleRetryWait (set_cliScheduleRetryMax (set_cliScheduleRoom (set_cliScheduleFile (set_cliCronRetryWait (set_cliCronRetryMax (set_cliRateLimit (set_cliTuiAutoApprove (set_cliTui (set_cliAcp (set_cliServeA2a (set_cliJobsTimeout (set_cliServeJobs (set_cliServeSlack (set_cliServeMatrix (set_cliServe cli1 (mergeMaybe (cliServe cli1) (gwServe gw))) (cliServeMatrix cli1 || fromMaybe False (gwServeMatrix gw))) (cliServeSlack cli1 || fromMaybe False (gwServeSlack gw))) (cliServeJobs cli1 || fromMaybe False (gwServeJobs gw))) (mergeMaybe (cliJobsTimeout cli1) (gwJobsTimeout gw))) (mergeMaybe (cliServeA2a cli1) (gwServeA2a gw))) (cliAcp cli1 || fromMaybe False (gwAcp gw))) (cliTui cli1 || fromMaybe False (gwTui gw))) (cliTuiAutoApprove cli1 || fromMaybe False (gwTuiAutoApprove gw))) (mergeMaybe (cliRateLimit cli1) (gwRateLimit gw))) (mergeMaybe (cliCronRetryMax cli1) (gwCronRetryMax gw))) (mergeMaybe (cliCronRetryWait cli1) (gwCronRetryWait gw))) (mergeMaybe (cliScheduleFile cli1) (gwScheduleFile gw))) (mergeMaybe (cliScheduleRoom cli1) (gwScheduleRoom gw))) (mergeMaybe (cliScheduleRetryMax cli1) (gwScheduleRetryMax gw))) (mergeMaybe (cliScheduleRetryWait cli1) (gwScheduleRetryWait gw))) (mergeMaybe (cliSchedulePendingTimeout cli1) (gwSchedulePendingTimeout gw))) (if null (cliApiKey cli1)
                then fromMaybe [] (gwApiKeys gw)
                else cliApiKey cli1)) (mergeMaybe (cliMatrixMediaDir cli1) (gwMatrixMediaDir gw))) (cliRequireE2ee cli1 || fromMaybe False (gwMatrixRequireE2ee gw)))
      lg = cfgLegion cfg
      cli3 =
        (set_cliLogLevel (set_cliMcpServer (set_cliLegionRounds (set_cliLegionJudge (set_cliLegionDebater cli2 (if null (cliLegionDebater cli2)
                then fromMaybe [] (lgDebaters lg)
                else cliLegionDebater cli2)) (mergeMaybe (cliLegionJudge cli2) (lgJudge lg))) (mergeMaybe (cliLegionRounds cli2) (lgRounds lg))) (if null (cliMcpServer cli2)
                then fromMaybe [] (mcpServers (cfgMcp cfg))
                else cliMcpServer cli2)) (mergeMaybe (cliLogLevel cli2) (logLevel (cfgLog cfg))))
  in cli3

retrySwitches :: Cli -> (Bool, Bool)
retrySwitches cli = (truncationOn, requiredOn)
  where
    truncationOn
      | cliNoTruncationRetry cli = False
      | cliTruncationRetry cli = True
      | otherwise = case cliTruncationRetryFile cli of
          Just b -> b
          Nothing -> True
    requiredOn
      | cliNoRequiredToolRetry cli = False
      | cliRequiredToolRetry cli = True
      | otherwise = case cliRequiredToolRetryFile cli of
          Just b -> b
          Nothing -> True

validateOrphans :: Cli -> Either String ()
validateOrphans cli = do
  if not (cliTune cli) && not (cliTuneBayes cli)
    then
      let orphans =
            [ "--tune-state" | cliTuneState cli /= Nothing ]
              ++ [ "--tune-decay" | cliTuneDecay cli /= Nothing ]
      in if null orphans
           then Right ()
           else
             Left
               ( intercalate " and " orphans
                   ++ " set without --tune or --tune-bayes: there is no learner to persist or decay"
               )
    else Right ()
  if null (cliLegionDebater cli)
    then
      let orphans =
            [ "--legion-judge" | cliLegionJudge cli /= Nothing ]
              ++ [ "--legion-rounds" | cliLegionRounds cli /= Nothing ]
      in if null orphans
           then Right ()
           else
             Left
               ( intercalate " and " orphans
                   ++ " set without any --legion-debater: a council needs at least 2 debaters"
               )
    else Right ()

validateServerToolsResolved :: [ServerTool] -> Either String ()
validateServerToolsResolved tools =
  case [() | CollectionsSearch ids _ <- tools, null ids] of
    [] -> Right ()
    _ ->
      Left
        "--server-tools collections_search needs collection ids, which the flag cannot express; set it in the config file instead:\n\n  [[provider.server_tools]]\n  kind = \"collections_search\"\n  collection_ids = [\"...\"]"

-- | Full L1 resolution: parse, load config, merge, validate.
-- Returns Left (stderr, exit) or Right cli. Help/version are Left with exit 0
-- encoded as a distinguished message handled by Main.
resolveL1 :: [String] -> IO (Either (String, String, Int) Cli)
resolveL1 args = do
  parsed <- parseCli args
  case parsed of
    ParseHelp -> return (Left ("HELP", "", 0))
    ParseVersion -> return (Left (versionText, "", 0))
    ParseError e -> return (Left ("", e, 2))
    ParseOk cli0 -> do
      loaded <- loadConfig (cliConfig cli0)
      case loaded of
        Left err -> return (Left ("", "lavoisier: error: " ++ err ++ "\n", 1))
        Right cfg ->
          let cli = applyConfig cfg cli0
          in case validateServerToolsResolved (cliResolvedServerTools cli) of
            Left err -> return (Left ("", "lavoisier: error: " ++ err ++ "\n", 1))
            Right _ -> case validateOrphans cli of
              Left err -> return (Left ("", "lavoisier: error: " ++ err ++ "\n", 1))
              Right _ -> return (Right cli)
