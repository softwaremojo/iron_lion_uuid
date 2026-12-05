# Coding standards

The house rules a reviewer holds a change to, beyond what RuboCop enforces.
Each rule is marked **hard** (a breach is a defect) or **judgement** (weigh it
against the surrounding code). Architecture and where things live are in
`CLAUDE.md`; domain vocabulary is in `GLOSSARY.md`.

## Ethos: write for the human eye

AI parses dense, nested code effortlessly; a human returning cold pays a real
working-memory tax on every re-read. Favour technical correctness,
architectural clarity, and the lyrical rhythm of prose-like code over token
compression or clever compactness.

## Tests

**Hard: tests check behaviour.** A spec states what the code does, seen from
outside: what a method returns, what error it raises, what ends up in the
database or generated SQL. It survives any refactor that keeps that behaviour.
A spec that asserts which method or library call the implementation makes
(`have_received`, `receive(...).and_call_original` on a real object) proves
nothing about behaviour and breaks on harmless refactors, so it's a defect.
When a property can't be observed from outside (constant-time comparison, say),
leave it untested and say so in the PR.

**Judgement: a failing spec comes first.** A spec for a fix should fail on the
code before the fix; the PR says so when it matters.

## Reading rhythm and Ruby shape

- **Judgement: give code room to breathe.** Group related lines into small
  conceptual blocks with a blank line between groups, and favour verticality
  over dense, compressed expressions.
- **Judgement: read top-down like a newspaper.** Put the public story at the
  top of a class or module, with private helpers below in roughly the order
  they are called.
- **Judgement: keep the happy path at the left margin.** Handle edge cases and
  rejections with short guard clauses at the top, leave a blank line, then let
  the main flow read straight down without deep `if`/`else` nesting.
- **Judgement: name the intermediate step instead of nesting.** When an
  expression nests transforms inside string interpolation or deep call chains,
  extract a plain local variable so the line reads as a sentence rather than a
  parse stack.
- **Judgement: drop parentheses in LHS declarative phrases.** Omit parens
  around arguments in left-hand-side declarative statements (DSL declarations,
  `attr_reader`, `require_relative`, `raise`, and similar) where the line reads
  as a declaration rather than a nested call.
- **Judgement: avoid numbered block parameters (`_1`).** Prefer `it` or
  explicit named block parameters over the more arcane `_1`.
- **Judgement: use endless methods (`def x = ...`) for simple facts.** Short
  predicates, accessors, and trivial delegates read cleanly as one-liners when
  grouped with breathing room; compressed logic and unbroken walls of
  one-liners do not.
- **Judgement: avoid double negatives.** Prefer positive predicates
  (`select(&:resolver)`) over inverted ones (`reject { it.resolver.nil? }`) so
  the reader doesn't have to flip polarity twice.
- **Judgement: parallel shape for parallel ideas.** When branches of a `case`
  or sibling methods express the same structure across variants, keep the same
  grammatical shape so the eye diffs only what varies.

## Architecture and design

- **Judgement: constants describe code, not data.** A constant that holds what
  should come from a data source is a smell, and wrapping it in a class method
  doesn't fix it. Constants that mirror the code itself can stay.
- **Judgement: interfaces infer what they can.** Derive behaviour from the
  arguments rather than taking a hint parameter. Add an explicit override only
  once something is actually ambiguous.
- **Judgement: a rule enforced in two places has one source.** Keep shared
  rules (validation, lookup order, encoding bounds) in one place so two layers
  cannot disagree.
- **Judgement: own small, well-specified code** over an unmaintained gem.

## Line length

**Judgement: lines aim for 72 characters and stay within 90** in code and
comments. Past 90 is fine when breaking the line would hurt more than its
length does: a long URL in a comment, a string a reader searches for whole, a
sentence that just needs saying. Weigh whether the long line earns it, rather
than counting characters. The limit holds for every line a change adds, even in
a file whose older lines run longer: those predate the rule.

## Names

**Judgement: business classes carry the business's name**, the word in
`GLOSSARY.md`, not a technical stand-in. A term the glossary marks _Avoid_ is a
smell wherever it appears in code, specs or copy.

## Comments

**Judgement: comments explain why**: the reason, the upstream bug, the
trade-off, written as plain sentences. A workaround says what it works around
and when it can go.

## Documentation

**Judgement: under-promise, state mechanics, and let the work speak.** Write
READMEs and docs like a crisp technical reference, not a sales pitch. Lead with
what the software is and a minimal example rather than a pain-point hook. State
behaviour and limits plainly instead of narrating virtues ("never have to…",
"nothing to add…", "maintains itself"). Put release or migration history in
`CHANGELOG.md`, not the main narrative.

## Commits and PRs

**Judgement: titles follow Conventional Commits**, `type(scope): summary`, with
a lower-case type and a plain-English summary.
