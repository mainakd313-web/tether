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
    "scroll-as-it-is": "Tour/testLargeTodayScroll",
    "scroll-vstack": "Tour/testLargeTodayScroll",
    "scroll-plain": "Tour/testLargeTodayScroll",
    "first": "Tour/testFirstStart Tour/testWithoutData",
    "monkey": "Monkey/testMonkey",
    "renew": "Renew/testRenew",
}
only = re.search(r"\[only ([a-z0-9 -]+)\]", sys.argv[1] if len(sys.argv) > 1 else "")
names = [n for n in only.group(1).split() if n in PARTS] if only else list(PARTS)
print(json.dumps([{"name": n, "tests": PARTS[n], "today": n[7:] if n.startswith("scroll-") else ""} for n in names]))
