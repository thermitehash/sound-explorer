# Notes for Claude

## Voice lines

`docs/VOICE-LINES.md` is the working script of every line the narrator speaks, kept for
recording later. Whenever you add, remove or reword a spoken line (`enum Lines` in
`EchoCave/Feedback/Narrator.swift`, or any `narrator.say(...)`), update that file in the
same commit: ID, when it plays, and the exact wording. Check with:

```bash
grep -oE '"[A-Z][^"]+[.?]"' EchoCave/Feedback/Narrator.swift | tr -d '"' | while read -r l; do grep -qF "$l" docs/VOICE-LINES.md || echo "MISSING: $l"; done
```

Temporary test readouts (like the locked-screen report) go under "Not for recording".

## Public repo

Never commit personal info, emails, Team IDs or keys. `Config/Local.xcconfig` stays untracked.
