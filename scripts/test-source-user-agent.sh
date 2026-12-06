#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
swiftc -module-cache-path "$test_dir/module-cache" RyukSign/Backend/Observable/SourceUserAgent.swift \
    scripts/tests/SourceUserAgentTests.swift -o "$test_dir/source-user-agent-tests"
"$test_dir/source-user-agent-tests"

# Compile the production storage and download entry point with small platform stubs.
# Storage tests use an in-memory CoreData store and an in-memory preference recorder.
python3 - "$test_dir" <<'PY'
from pathlib import Path
import sys

out = Path(sys.argv[1])
storage = Path("RyukSign/Backend/Storage/Storage+Sources.swift").read_text()
storage = storage.replace("import AltSourceKit\n", "").replace("import UIKit.UIImpactFeedbackGenerator\n", "")
(out / "Storage+Sources.swift").write_text(storage)
manager = Path("RyukSign/Backend/Observable/DownloadManager.swift").read_text()
start = manager.index("\t@MainActor\n\tfunc startDownload(\n")
end = manager.index("\n\t@discardableResult\n\tfunc startArchive", start)
lookup_start = manager.index("\tfunc getDownload(by")
lookup_end = manager.index("\n\tfunc getDownloadIndex", lookup_start)
source_start = manager.index("// MARK: - Source Apps")
(out / "DownloadStart.swift").write_text("import Foundation\nextension DownloadManager {\n" + manager[start:end] + manager[lookup_start:lookup_end] + "\n}\n" + manager[source_start:])
download = Path("RyukSign/Backend/Observable/Download.swift").read_text()
download = download[:download.index("\nstruct DownloadProgressSummary")]
for module in ["UIKit", "UserNotifications", "BackgroundTasks", "ActivityKit"]:
    download = download.replace(f"import {module}\n", "")
(out / "Download.swift").write_text(download)
formatting = Path("RyukSign/Views/Download/DownloadFormatting.swift").read_text()
navigation_start = formatting.index("struct DownloadNavigationHelper {")
navigation_end = formatting.index("\nextension Double {", navigation_start)
(out / "DownloadNavigation.swift").write_text(formatting[navigation_start:navigation_end])
premium = Path("RyukSign/Backend/Observable/PremiumManager.swift").read_text().replace("import AltSourceKit\n", "import Combine\n")
assert premium.count("URLSession.shared.data(for: request)") == 1, "Premium API transport must be intercepted"
premium = premium.replace("URLSession.shared.data(for: request)", "TestNetwork.session.data(for: request)")
(out / "PremiumManager.swift").write_text(premium)
PY

swiftc -module-cache-path "$test_dir/module-cache" "$test_dir/Storage+Sources.swift" \
    scripts/tests/SourcePersistenceTests.swift -o "$test_dir/source-persistence-tests"
"$test_dir/source-persistence-tests"
swiftc -module-cache-path "$test_dir/module-cache" "$test_dir/DownloadStart.swift" \
    "$test_dir/Download.swift" RyukSign/Backend/Observable/DownloadManager+History.swift \
    RyukSign/Backend/Storage/AppOrigins.swift "$test_dir/DownloadNavigation.swift" \
    scripts/tests/SourceDownloadTests.swift -o "$test_dir/source-download-tests"
"$test_dir/source-download-tests" "$test_dir/staging"
swiftc -module-cache-path "$test_dir/module-cache" "$test_dir/PremiumManager.swift" \
    RyukSign/Backend/Observable/SourceUserAgent.swift scripts/tests/SourcePremiumTests.swift \
    -o "$test_dir/source-premium-tests"
"$test_dir/source-premium-tests"
