-- | Haskell L1 lav binary. Parses flags and config, then stops before
-- provider construction (L2).
module Main where

import Lvz.Cli (resolveL1)
import Lvz.Cli.Help (helpLines)
import System.Environment (getArgs)
import System.Exit (ExitCode (ExitFailure, ExitSuccess), exitWith)
import System.IO (hPutStr, hPutStrLn, stderr, stdout)

main :: IO ()
main = do
  args <- getArgs
  result <- resolveL1 args
  case result of
    Left (out, err, code) -> do
      if out == "HELP"
        then mapM_ (hPutStrLn stdout) helpLines
        else if null out then return () else hPutStr stdout out
      if null err then return () else hPutStr stderr err
      exitWith (if code == 0 then ExitSuccess else ExitFailure code)
    Right _cli -> do
      hPutStr
        stderr
        "lavoisier: error: Haskell L1 stops after protocol, config, and CLI parse; provider clients land in L2\n"
      exitWith (ExitFailure 1)
