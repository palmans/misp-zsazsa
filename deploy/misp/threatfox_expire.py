"""Runs inside misp-core; scripts/threatfox-expire.sh pipes it in.

abuse.ch advises to remove the IDS flag (to_ids) from the IOCs of ThreatFox
events older than 6 months, to avoid false positives. This finds the events of
the ThreatFox MISP feed dated before the cut-off and turns off to_ids on their
attributes, one request per event. An event that was published is published
again, without e-mail alerts, so it keeps showing up as before. Events that
have no IDS-flagged attribute left are skipped, so running it daily only
touches the day that crossed the cut-off.

Environment (set by scripts/threatfox-expire.sh; ADMIN_KEY comes from misp-core):
    MISP_URL    MISP as seen from misp-core, e.g. https://misp-nginx:8443
    DAYS        age in days after which the IDS flag goes
    EVENT_INFO  title pattern of the ThreatFox events, % as wildcard; the feed
                names them "ThreatFox IOCs for YYYY-MM-DD"
    ORG         creator organisation of the events (the feed's is abuse.ch);
                an event of another one is left alone
    APPLY       "1": change them; otherwise only report what would change
"""

import datetime
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.request
from collections import Counter

URL = os.environ["MISP_URL"].rstrip("/")
ADMIN_KEY = os.environ["ADMIN_KEY"]
DAYS = int(os.environ.get("DAYS") or 180)
EVENT_INFO = os.environ.get("EVENT_INFO") or "ThreatFox IOCs for %"
ORG = os.environ.get("ORG") or "abuse.ch"
APPLY = os.environ.get("APPLY") == "1"
# misp-nginx has a self-signed certificate.
CONTEXT = ssl._create_unverified_context()


def call(path, data=None):
    request = urllib.request.Request(
        URL + path,
        data=None if data is None else json.dumps(data).encode(),
        method="GET" if data is None else "POST",
        headers={"Authorization": ADMIN_KEY, "Accept": "application/json",
                 "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, context=CONTEXT, timeout=600) as response:
            body = response.read()
    except urllib.error.HTTPError as error:
        detail = error.read()[:2000].decode(errors="replace")
        title = re.search(r"<title>(.*?)</title>", detail, re.S)
        sys.exit(f"{request.method} {path}: HTTP {error.code} {title.group(1).strip() if title else detail[:500]}")
    return json.loads(body) if body else None


def events(cutoff):
    """The ThreatFox events dated on or before the cut-off, without attributes."""
    query = {"returnFormat": "json", "eventinfo": EVENT_INFO, "date_to": cutoff.isoformat(),
             "metadata": True, "limit": 200}
    page = 1
    while True:
        found = call("/events/restSearch", {**query, "page": page})
        if isinstance(found, dict):
            found = found.get("response")
        if not found:
            return
        for item in found:
            yield item["Event"]
        page += 1


def flagged(event_id):
    """Ids of the event's attributes that still have the IDS flag, object attributes included."""
    found = call("/attributes/restSearch", {"returnFormat": "json", "eventid": event_id, "to_ids": 1,
                                            "includeEventTags": False, "deleted": False})
    return [a["id"] for a in found["response"].get("Attribute", [])]


def clear_ids(event_id, attribute_ids):
    """The bulk edit of MISP's "Edit selected": 2 and 6 leave the other fields alone."""
    result = call(f"/attributes/editSelected/{event_id}", {"Attribute": {
        "attribute_ids": json.dumps(attribute_ids), "to_ids": 0, "distribution": 6, "comment": None,
        "disable_correlation": 2, "is_proposal": 0, "tags_ids_remove": "[]", "tags_ids_add": "[]",
        "clusters_ids_remove": "[]", "clusters_ids_add": "[]"}})
    if not (isinstance(result, dict) and result.get("saved")):
        sys.exit(f"event {event_id}: MISP did not save the change: {result}")


cutoff = datetime.date.today() - datetime.timedelta(days=DAYS)
print(f"ThreatFox events ('{EVENT_INFO}', by {ORG}) dated on or before {cutoff}"
      f"{'' if APPLY else ' (dry run: nothing is changed)'}")

orgs = Counter()
changed_events = changed_attributes = 0
for event in events(cutoff):
    creator = event.get("Orgc", {}).get("name", "?")
    orgs[creator] += 1
    if creator != ORG:
        continue
    ids = flagged(event["id"])
    if not ids:
        continue
    changed_events += 1
    changed_attributes += len(ids)
    print(f"  event {event['id']} {event['date']}: {len(ids)} IDS flag(s)  {event['info'][:60]}")
    if APPLY:
        clear_ids(event["id"], ids)
        # Editing unpublishes the event; publish (unlike alert) sends no e-mail.
        if event.get("published"):
            call(f"/events/publish/{event['id']}", {})

print(f"Events found: {sum(orgs.values())}, by creator: {dict(orgs) or '-'} (only {ORG}'s are changed)")
print(f"{'Removed' if APPLY else 'Would remove'} the IDS flag of {changed_attributes} attribute(s) "
      f"in {changed_events} event(s).")
