# Cutting / WIP idempotency — verification 2026-12-18

## Change
`post_cutting` and `post_wip_to_ready` now require a document number and follow
the existing `post_purchase` / `post_expense` pattern:

- document number required, trimmed, never empty;
- uniqueness enforced by a unique index
  (`cutting_operations_document_number_key`, and a partial
  `ready_lots_document_number_key` because `post_return` and
  `post_opening_balance` also write `ready_lots`);
- a duplicate is raised with `errcode = '23505'` so the client can tell a retry
  from a real failure.

`cutting_operations.document_number` is `NOT NULL`; existing rows were
backfilled as `CUT-LEGACY-<id>`.

## How it was verified
The migration and `supabase/tests/cutting_idempotency_test.sql` were executed
together in one transaction that ended in `ROLLBACK`, against the live project
`Factory System V1` (`favitcmfzdlvgtwicxmb`). Result: **ALL CHECKS PASSED**.

The test asserts:
- the first `post_cutting` deducts fabric exactly once and creates one
  cutting operation and one WIP lot;
- a second call with the same document number is rejected with
  `unique_violation`;
- the rejected retry changes no stock and creates no second cutting operation;
- `post_wip_to_ready` moves WIP once, and a retry moves nothing and creates no
  second READY lot.

After the rollback the live schema was re-checked: no `document_number` column,
`post_cutting(uuid,date,integer,jsonb,text)` and
`post_wip_to_ready(uuid,integer)` unchanged, row counts unchanged.

## State
- Migration is **not applied** to the live database. It needs an explicit
  go-ahead before it is applied.
- Front-end change (document number field on the cutting screen, one number per
  WIP transfer attempt, duplicate treated as success and re-read) is
  syntax-checked only; it has not been exercised in a browser.
- Removing the returns module is the next change and is deliberately not part
  of this one.
