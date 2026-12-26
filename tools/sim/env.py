"""Writes the TEST_RUNNER_ settings into the test plan, where the tests find them whatever Xcode passes on."""
import os
import plistlib
import sys

prefix = "TEST_RUNNER_"
settings = {k[len(prefix):]: v for k, v in os.environ.items() if k.startswith(prefix)}
with open(sys.argv[1], "rb") as f:
    plan = plistlib.load(f)
if "TestConfigurations" in plan:
    targets = [t for c in plan["TestConfigurations"] for t in c["TestTargets"]]
else:
    targets = [v for k, v in plan.items() if k != "__xctestrun_metadata__"]
for target in targets:
    target.setdefault("EnvironmentVariables", {}).update(settings)
with open(sys.argv[1], "wb") as f:
    plistlib.dump(plan, f)
print(len(targets), "test target(s) set up")
