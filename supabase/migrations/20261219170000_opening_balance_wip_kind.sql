-- Adds the WIP kind to the opening balance enum.
-- Must run in its own transaction: a new enum value cannot be used in the
-- same transaction that adds it.
alter type public.opening_balance_kind add value if not exists 'wip';
