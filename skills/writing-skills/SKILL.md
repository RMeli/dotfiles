---
name: writing-skills
description: Guides the creation of well-structured agent skills (SKILL.md files with bundled references and scripts). Use when writing a new skill, improving or reviewing an existing skill, restructuring skill instructions for any agent, or working out why a skill does not trigger or is misread.
license: MIT
---

# Writing Agent Skills

A skill is a directory containing a `SKILL.md` file with YAML frontmatter
(`name`, `description`) and a markdown body, plus optional bundled files.
Skills are loaded progressively: at startup only `name` and `description` are
visible to the agent; the body is read when the skill is triggered; bundled
files are read only when the body points to them.

Bundled files go in three standard subdirectories; create only the ones
needed:

```
<skill-name>/
├── SKILL.md
├── references/   # docs the agent reads into context on demand
├── scripts/      # code the agent runs (or reads, if stated)
└── assets/       # templates, images, data used in the output
```

## Quick start

1. Create the directory: `skills/<skill-name>/SKILL.md` (directory name = skill name).
2. Write frontmatter and body following the rules below.
3. Run the mechanical checks and the checklist at the bottom of this file; fix and re-check until all pass.
4. Test with fresh agent sessions on real tasks before sharing (see Testing).

To review an existing skill, start at step 3, then read the description on
its own: would it alone make an agent load the skill for the tasks it covers?

## Frontmatter

```yaml
---
name: processing-pdfs
description: Extracts text and tables from PDF files and fills forms. Use when working with PDF files, forms, or document extraction.
---
```

Requirements:

- `name`: lowercase letters, numbers, hyphens only (`^[a-z0-9]+(-[a-z0-9]+)*$`),
  max 64 characters, must match the directory name. Avoid the reserved words
  `anthropic` and `claude` (some platforms reject them).
- `description`: non-empty, max 1024 characters, **third person**, no XML tags.
  State **what the skill does** and **when to use it**, including the key terms
  a user would mention ("PDF", "spreadsheet", "commit message"). This is the
  only text the agent sees when deciding whether to load the skill, so all
  "when to use" information belongs here: a "When to use" section in the body
  is read only after the decision is made. Put the most distinctive terms
  first; some agents truncate long descriptions in their skill listing.
- Other fields: `license`, `compatibility` (environment needs, e.g. network
  access or a CLI), and `metadata` (string key-value pairs) are portable.
  `allowed-tools` and any other field are agent-specific; omit them unless
  the skill targets one agent only.

Good: `description: Generates descriptive commit messages by analyzing git diffs. Use when the user asks for commit messages or reviews staged changes.`

Bad: `description: Helps with documents` (vague), `description: I can help process Excel files` (first person), `description: You can use this to analyze data` (second person).

## Naming

Prefer the gerund form (verb + -ing): `processing-pdfs`, `writing-documentation`,
`testing-code`. Acceptable alternatives: noun phrases (`pdf-processing`) or
action form (`process-pdfs`). Avoid vague names (`helper`, `utils`, `tools`,
`data`, `files`). Use one pattern consistently across your skill collection.

## Body principles

Keep the body under 500 lines (roughly 5,000 tokens). Assume the model is
already smart: include only what it does not know — conventions, constraints,
preferences, exact commands. Cut background explanations, definitions, and
filler. Where output format matters, show one concrete input/output example
rather than describing the format.

### Degrees of freedom

Match instruction specificity to how fragile the task is:

- **High freedom** (goals and heuristics, e.g. code review steps): multiple
  valid approaches, decisions depend on context.
- **Medium freedom** (templates and parameterized scripts): a preferred pattern
  exists but variation is acceptable.
- **Low freedom** (exact commands, "run exactly this, do not modify"): the
  operation is fragile, must be repeatable, or must follow a fixed sequence.

### Progressive disclosure

`SKILL.md` is a table of contents, not an encyclopedia:

- Keep references **one level deep** from `SKILL.md`; never link files that
  link other files. All reference files must be pointed to directly from
  `SKILL.md` with relative paths and forward slashes: `references/forms.md`.
  A "see `references/b.md`" inside `references/a.md` is nesting too: inline the
  one fact needed, or leave the routing to `SKILL.md`. Links within the same
  file (`#section`) are fine.
- Split multi-domain content by domain (`references/finance.md`,
  `references/sales.md`) so only the relevant file is loaded.
- Give reference files longer than 100 lines a table of contents at the top.
  Every TOC entry and `file.md#anchor` link must match an existing heading;
  re-check after renaming or merging sections.
- Name files descriptively: `form_validation_rules.md`, not `doc2.md`.

### Consistency

Choose one term and use it everywhere ("API endpoint", never mixing with
"URL" or "route"). Never encode time-sensitive information ("after August
2025 use..."); put superseded material under an explicit "Old patterns"
section instead.

### Workflows and feedback loops

For multi-step tasks, provide a checklist the agent can copy and tick off,
then a validation loop:

1. Perform the step.
2. Run the validator (script or checklist) immediately.
3. If it fails, fix and re-validate; proceed only when it passes.

State clearly whether a bundled script should be **run**
(`python scripts/analyze_form.py input.pdf` — most common) or **read as
reference** ("see `scripts/analyze_form.py` for the extraction algorithm").

## Portability rules

Skills should work across agents (Claude Code, OpenCode, Codex, and others):

- Use **relative paths with forward slashes** only, from the skill directory,
  in every file: a link inside `references/a.md` is still written
  `references/b.md` or `scripts/x.py`.
- Never name agent-specific tools ("the `skill` tool", "the `Task` tool",
  "Read/Bash tools"). Write "read the file" / "run the command" instead.
- List required packages with install commands (`pip install pypdf`); never
  assume anything is installed. Prefer standard-library-only scripts.
- Put essential instructions in prose, not in tool-call syntax, so the skill
  still guides agents without code execution.

## Anti-patterns

- Vague or first-person `description` — breaks skill discovery.
- Windows-style backslash paths — break on Unix.
- Offering many equivalent options; give one default plus an escape hatch
  ("For scanned PDFs requiring OCR, use X instead").
- Deeply nested references (SKILL.md → advanced.md → details.md) — agents may
  preview instead of fully reading them.
- Magic constants in scripts; document why each value is what it is.
- Scripts that fail and defer error handling to the agent; handle errors and
  print helpful messages.
- Interactive scripts (prompts, pagers, editors); agents cannot answer them.
  Take input from arguments and support `--help`.
- Templates that contradict the prose around them (a rule says "bind to
  cores", the example binds to sockets); agents copy the template.

## Testing

1. Before writing much, run 3 realistic tasks with a fresh agent **without**
   the skill and note where it fails or wastes effort. The skill exists to
   fix exactly those gaps.
2. Run the same tasks with the skill. Watch which files the agent reads and
   in what order: files never opened, repeated re-reads, or ignored rules
   point to structure or wording problems.
3. Test triggering with prompts that should load the skill (including
   paraphrases without the obvious keyword) and near-misses that should not.
   Fix trigger failures in the description, not the body.
4. Test with each model you intend to support; smaller models may need more
   explicit steps. Keep the tasks and re-run them after every change.

## Mechanical checks

Run from the skill directory (the `awk` filters read the frontmatter only):

```bash
basename "$PWD"                                          # must equal name:
awk '/^---$/{n++} n==1 && sub(/^name: /,"")' SKILL.md
awk '/^---$/{n++} n==1 && sub(/^description: /,"")' SKILL.md | wc -c  # <= 1024
wc -l SKILL.md references/*.md                           # body < 500; > 100 needs a TOC
grep -nE '(references?|scripts|assets)/' references/*.md # nested references: expect none
```

## Checklist

Copy this checklist and track progress when creating or reviewing a skill:

```
Skill Progress:
- [ ] Directory name matches kebab-case skill name
- [ ] description: third person, what + when, specific trigger terms first
- [ ] Body under 500 lines; only context the model lacks
- [ ] Freedom level matches task fragility
- [ ] Bundled files only in references/, scripts/, assets/
- [ ] References one level deep, relative paths, forward slashes
- [ ] Reference files >100 lines have a table of contents
- [ ] Every TOC entry and anchor link resolves to a heading
- [ ] Templates and examples agree with the rules around them
- [ ] One term per concept; no time-sensitive statements
- [ ] Dependencies listed with install commands
- [ ] Workflows have checklist steps and a validation loop
- [ ] No agent-specific tool names; portable frontmatter only
- [ ] Tested with fresh agent sessions: tasks and triggering
```
