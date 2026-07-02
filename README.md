# skills — a collection of Claude Code skills

Self-contained [Claude Code](https://docs.claude.com/en/docs/claude-code) skills,
one directory per skill. Each skill is a folder holding a `SKILL.md` (frontmatter
+ instructions) and any scripts it bundles; nothing here depends on anything
outside its own directory.

## Layout

```
<skill-name>/
  SKILL.md        # frontmatter (name, description) + how-to
  *.sh, ...       # bundled scripts, referenced from SKILL.md as ${CLAUDE_SKILL_DIR}/…
```

## Skills

- **`lndhub-pay/`** — pay a Lightning (BOLT11) invoice and inspect balance/history
  through an LNbits-LNDHub wallet. Bundles a self-contained `lndhub.sh`
  (`smoke`/`balance`/`getinfo`/`txs`/`decode`/`pay`/`pay-wait`); paying spends real
  money and is guarded behind an explicit `--yes`.

## Installing a skill

Copy the skill directory into a discoverable skills location — user-level
`~/.claude/skills/<skill-name>/` or project-level `.claude/skills/<skill-name>/`.
**Copy, don't symlink**: symlinked skill directories are skipped by discovery.
`${CLAUDE_SKILL_DIR}` resolves to wherever the skill is installed, so bundled
scripts keep working after the copy.
