"""Writes the settings build 41 keeps, as on an iPhone it has run on for weeks. All of it made up.   settings41.py <plist>"""
import json
import plistlib
import sys
import time
import uuid

now = time.time()
since2001 = now - 978307200  # how Swift's JSONEncoder writes dates


def coded(value):
    return json.dumps(value).encode()


faces = [5, 1, 3, 8, 13, 19, 21, 24, 25, 33, 35, 2]
settings = {
    "onboarding.done": True,
    "profile.v1": coded({"name": "Sam Example", "birthYear": 1990, "birthMonth": 5, "birthDay": 17, "sex": "male",
                         "heightCm": 174, "weightKg": 71.5, "sleepGoalMinutes": 450, "maxHeartRate": 188}),
    "goal.steps": 7500, "goal.activeMinutes": 60, "goal.calories": 450,
    "goal.revision": now - 3 * 86400, "goal.sentRevision": now - 3 * 86400, "goal.recordId": str(uuid.uuid4()).upper(),
    "relay.status": coded({"lastAt": since2001 - 1500, "lastApp": "whatsapp", "today": 12,
                           "verifiedAt": since2001 - 3 * 86400}),
    "band.id": str(uuid.uuid4()).upper(), "band.name": "Galaxy Fit3 (4E2A)",
    "band.faces": coded({"currentId": 5, "maximum": 24, "faces": [
        {"id": i, "wireId": i, "sampler": 0, "name": "wf_name-%05d" % i, "current": i == 5} for i in faces]}),
    "keepAlive.enabled": True,
    "doctorReport.days": 14,
    "update.checkedAt": now - 600, "update.latestBuild": 41,
    "reminder.installPostedFor": now + 6 * 86400, "reminder.batteryDay": "2026-12-20",
    "weather.place": coded({"latitude": 52.52, "longitude": 13.4, "city": "Berlin", "region": "Berlin",
                            "country": "Germany"}),
}
with open(sys.argv[1], "wb") as f:
    plistlib.dump(settings, f, fmt=plistlib.FMT_BINARY)
print(len(settings), "settings")
