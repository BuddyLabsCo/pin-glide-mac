# Domain docs

## Layout and reading rules

This repository uses a single-context layout:

- Shared Receiver Core domain definitions (`Account`, `Service`, `Sender`, `Receiver`,
  `Host`, `Pairing`, `Provisional Pairing`, `Enrollment`, `Receiver Recovery`,
  `Delivery`, `Receipt`, `Original`, `Latest OTP`, `Unlock Candidate`, `AI Extraction`,
  `Service Contract`, `Core FFI Artifact`, `Swift Bindings Archive`, `Release Manifest`,
  and `Release Proposal`) live in [`BuddyLabsCo/pin-glide-receiver-core`'s
  `GLOSSARY.md`](https://github.com/BuddyLabsCo/pin-glide-receiver-core/blob/main/GLOSSARY.md)
  and are not duplicated here.
- Host-specific glossary additions (if needed) live in `GLOSSARY.md` at the repository root.
- Architecture decision records live under `docs/adr/`.

Before exploring the codebase, read relevant glossaries and ADRs.
If local `GLOSSARY.md` or `docs/adr/` do not exist yet, proceed silently.
Create domain documents through domain-modeling when terms or decisions
get resolved.

## Vocabulary

Use glossary terms in issue titles, proposals, hypotheses, and test names.
Reconsider unfamiliar terms; note real vocabulary gaps for domain-modeling.

## Decisions

Explicitly surface any conflict with an existing ADR, identifying the ADR
and explaining why the decision may need revisiting.
