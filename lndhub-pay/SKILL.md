---
name: lndhub-pay
description: >-
  Pay a Lightning invoice (BOLT11) and check a Lightning wallet's balance and
  history through an LNbits-LNDHub wallet. Use when the user wants to pay a
  Lightning/BOLT11 invoice, settle an LN payment, check their Lightning wallet
  balance, or review recent Lightning transactions — e.g. paying a VPS renewal
  invoice, a service invoice, or a lnurl-pay-minted invoice. Paying spends real
  money and is guarded behind an explicit confirmation.
---

# lndhub-pay — pay & inspect a Lightning wallet over LNDHub

Thin, self-contained client for an **LNbits-LNDHub** wallet. One bundled script,
`lndhub.sh`, does everything: authenticate, read balance/history, decode an
invoice, and pay one — either fire-and-forget or waiting for settlement.

The script is the containment boundary for the wallet secret: the connection
string never leaves its process (not into argv, env, logs, or your context).

## 0. Run the smoke check FIRST

Before anything else, confirm the wallet is configured and reachable:

```bash
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" smoke
```

A healthy wallet prints `smoke OK …` with the balance. Any failure (missing
config, malformed connection string, auth failure, host unreachable) prints a
specific diagnostic and exits non-zero — fix that before proceeding. Do not run
`pay` until `smoke` is green.

## Configuration (prerequisite)

The script reads a connection string from `~/.config/lndhub/lnvps.env`
(override the path with the `LNDHUB_ENV` env var). The file is a single line:

```
LNDHUB_URL=lndhub://LOGIN:PASSWORD@https://your-lnbits-host/lndhub/ext
```

This is exactly the LNDHub connection URL LNbits exports for a wallet. If the
file is absent, `smoke` tells you what to create.

## Read verbs (no spend)

```bash
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" balance          # available balance in sats
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" getinfo          # node alias / info (JSON)
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" txs              # recent transactions (JSON)
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" decode <bolt11>  # amount, description, payment_hash
```

`decode` is worth running before a pay so the user can see the amount and memo
they are about to spend on.

## Paying an invoice (SPENDS REAL MONEY)

Paying is real, irreversible spending. Two modes:

```bash
# Fire-and-forget: submit the payment, print the wallet's response, return.
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" pay <bolt11> --yes

# Wait for settlement: submit, then poll wallet history until the payment is
# confirmed settled or the timeout (default 120s) elapses.
bash "${CLAUDE_SKILL_DIR}/lndhub.sh" pay-wait <bolt11> --yes --timeout 180
```

Choose `pay` when you only need to hand the payment off; choose `pay-wait` when
the caller needs to know the payment actually settled before continuing (e.g.
before checking that a VPS renewal took effect).

### Spend guard — do not bypass casually

Both pay verbs **refuse to run** unless `--yes` is passed (or `LNDHUB_CONFIRM=1`
is set). This is deliberate. Treat a real payment as requiring the user's
explicit go:

- Never pay on your own initiative. Only pay when the user has clearly asked to
  pay *this* invoice.
- Show the user the decoded amount/description (`decode`) and get their
  confirmation before adding `--yes`.
- On failure the pay verbs surface the wallet's error and exit non-zero; nothing
  is retried automatically.

## Sandbox note

Every verb makes an HTTPS request to the wallet host (the `BASEURL` in the
connection string). If you run under a network sandbox, that host must be on the
egress allowlist, or the calls fail with a connection error rather than an auth
error.
