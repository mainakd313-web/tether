"""Prints the parts to run as a matrix for the workflow: all of them, or those named "[only ...]" in the message."""
import json
import re
import sys

PARTS = {
    "light-today": "Tour/testLight",
    "light-health": "Tour/testLightHealth",
    "light-band": "Tour/testLightBand",
    "dark-today": "Tour/testDark",
    "dark-health": "Tour/testDarkHealth",
    "dark-band": "Tour/testDarkBand",
    "large-today": "Tour/testLargeText",
    "large-health": "Tour/testLargeTextHealth",
    "large-band": "Tour/testLargeTextBand",
    "india": "Tour/testIndia Tour/testIndiaHealth Tour/testIndiaBand",
    "germany": "Tour/testGermany Tour/testGermanyHealth",
    "states-band": "Tour/testBandStates",
    "states-install": "Tour/testInstallStates",
    "states-data": "Tour/testDataStates",
    "audit": "Tour/testAudit",
    "dark-audit": "Tour/testAudit",
    "apple-health": "Tour/testAppleHealth",
    "update": "Tour/testUpdated",
    "old-today": "Tour/testLight",
    "old-large-today": "Tour/testLargeTodayScroll",
    "old-large-health": "Tour/testLargeTextHealth",
    "old-large-band": "Tour/testLargeTextBand",
    "first": "Tour/testFirstStart Tour/testWithoutData",
    "monkey": "Monkey/testMonkey",
    "renew": "Renew/testRenew",
}
only = re.search(r"\[only ([a-z0-9 -]+)\]", sys.argv[1] if len(sys.argv) > 1 else "")
names = [n for n in only.group(1).split() if n in PARTS] if only else list(PARTS)
parts = []
for n in names:
    # The parts called old-... run on iOS 26, the oldest iOS Tether opens on; the others on 27.2, the owner's.
    old = n.startswith("old-")
    parts.append({"name": n, "tests": PARTS[n],
                  "runner": "macos-26" if old else "xcode-27", "xcode": "26.6" if old else "27.2"})
print(json.dumps(parts))
