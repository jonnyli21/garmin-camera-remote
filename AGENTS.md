## Implementation testing

Use only the Connect IQ simulator and Android emulator as test seams during implementation. Select virtual targets explicitly when deploying or running tests.

End every implementation handoff with manual test steps for the user to run on the physical Garmin watch and Android phone. Include any required install and setup steps, the actions to perform, and the expected results for the changed behavior. If no physical-device check applies, say so in the handoff.

## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues for `jonnyli21/garmin-camera-remote`. See `docs/agents/issue-tracker.md`.

### Triage labels

This repository uses the five default triage labels. See `docs/agents/triage-labels.md`.

### Domain docs

This repository uses a single-context layout with `GLOSSARY.md` at the root and ADRs in `docs/adr/`. See `docs/agents/domain.md`.
