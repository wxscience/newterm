#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --force-resolved-versions -Xswiftc -DNEWTERM_SMOKE
bin=$(swift build -c release --show-bin-path)
"$bin/NewTerm" -textSize 15 -typeface "" -originalPrompt NO -NSQuitAlwaysKeepsWindows NO
