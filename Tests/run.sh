#!/bin/zsh
set -euo pipefail
root=${0:A:h:h}
export CLANG_MODULE_CACHE_PATH="$root/.build/module-cache"
export SWIFT_MODULECACHE_PATH="$root/.build/module-cache"
mkdir -p "$root/.build/module-cache"
python3 - "$root" <<'PY'
import sys
from pathlib import Path
root=Path(sys.argv[1]); s=(root/'NotchDesk.swift').read_text()
a=s.index('struct MusicSnapshot {'); b=s.index('\nprivate enum MusicBridge',a)
(root/'.build/MusicSnapshot.swift').write_text('import Foundation\n'+s[a:b])
PY
swiftc "$root/NowPlaying.swift" "$root/PanelAnimation.swift" "$root/.build/MusicSnapshot.swift" "$root/Tests/main.swift" -o "$root/.build/music-tests"
"$root/.build/music-tests"

swiftc "$root/CodexApproval.swift" "$root/Tests/Approval/main.swift" -o "$root/.build/approval-tests"
"$root/.build/approval-tests"
