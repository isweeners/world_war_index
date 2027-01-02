# World War Risk Index

Self-hosted, evidence-weighted index of relative major-power escalation risk over the next 12 months. The November 21, 2026 reference is 5.00. The canonical JSON uses the original stability scale (lower = greater relative risk); the V3 dashboard and Risk Monitor display risk = 10 − stored stability score, with changes sign-reversed. Neither scale is a calibrated probability, and endpoints do not establish whether war has started.

## Publishing and synchronization

- `main/index.json` is the authoritative public dataset. The dashboard host retrieves it every 15 minutes using `setup-world-war-index-https.sh`, validates the candidate against local history, and installs it atomically. The existing standalone dashboard and Global Risk Monitor consume the same installed data.
- The **Daily Global Conflict Watch** runs at 8 AM Pacific each day. It appends one dated `dailyLog` entry with direction, confidence, summary, details and public source links, leaving the weekly score, `asOf`, assessment and observations unchanged. The daily log is an additive optional field in schemaVersion 1; it is visible in the source JSON. The current V3 dashboard presents scored assessments rather than the daily research log.
- The **Weekly World War Risk Review** runs Sundays at 8 AM Pacific. It uses independently corroborated new evidence since the last scored date, preserves existing observations and daily logs, appends one scored observation, and refreshes the assessment and `asOf`.
- Both tasks publish to GitHub first, validate, and read back the committed data. Any secondary ChatGPT Page mirror must not block publication. Never publish private notes, links, user information or credentials.
- Polymarket is supplemental evidence only; it never directly determines the score. See the [Risk Monitor](https://github.com/isweeners/Risk-Monitor) repository for the separate read-only collector.

## Validation

Validate a candidate without making any host changes:

```bash
bash setup-world-war-index-https.sh validate candidate.json previous.json
```

Preserve all previously published observations and dates exactly, including provisional provenance. Daily updates must additionally preserve every non-daily field and all earlier daily entries. Each daily entry must have a unique ascending ISO date, nonempty direction, confidence, summary and details, and public HTTPS sources with label and URL; it must not contain a new score.

The V3 installer is a visual-only upgrade and must not replace the data or change the sync schedule. Existing host sync and proxy configuration are not changed by new JSON commits.

## Existing installation

On the dashboard host, use the installed sync script's `status` command to check the local dataset and tagged cron job, or its `sync` command to fetch and validate the latest public data immediately. A committed GitHub update is not proof that an individual host has synchronized.
