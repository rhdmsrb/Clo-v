# Local migration harness

Runs `20261103000100_harden_security.sql` against a throwaway Postgres with
stubbed tables (no Supabase needed). The stubs are NOT the real schema, so a pass
proves the new SQL's logic, not that it fits the live database.

    initdb -D /tmp/pgt -U postgres && pg_ctl -D /tmp/pgt -o "-p 54399" start
    createdb -h 127.0.0.1 -p 54399 -U postgres t
    for f in tests/local/00_stub.sql migrations/20261103000100_harden_security.sql tests/local/10_harden_security.sql; do
      psql -h 127.0.0.1 -p 54399 -U postgres -d t -v ON_ERROR_STOP=1 -f supabase/$f; done

Expect the last line to read `ALL PASS`.

## Phase 2 against the checked-in snapshot

Use a **disposable PostgreSQL cluster**, not a linked or production project.
`00_snapshot_bootstrap.sql` supplies minimal Supabase roles, `auth.uid()`, an
`auth.users` table, and pgcrypto. The snapshot itself supplies the application
schema, policies and RPCs. The test inserts storage metadata to represent uploads;
it does not exercise the Storage API, PostgREST, or an iOS binary. It also does
not establish that the 2026-11-03 snapshot matches the current live schema.

For PostgreSQL 17 or later, with a fresh empty database at `DB_URL`:

```sh
psql "$DB_URL" -v ON_ERROR_STOP=1 \
  -f supabase/tests/local/00_snapshot_bootstrap.sql \
  -f supabase/baseline/remote_schema_2026-11-03.sql \
  -f supabase/tests/local/60_phase2_snapshot.sql
```

PostgreSQL 16 does not support the snapshot's `MAINTAIN` table privilege. For
that version only, copy the snapshot to a temporary file with `,MAINTAIN`
removed and use that copy in the command above. No table, policy or function is
changed by that compatibility adjustment. The last line should be `ALL PASS`.
The test applies the Phase 2 migrations and the later audience migration locally,
checks legacy and current posting, and exercises the migration rollbacks.

## Runtime reads and draft cleanup

On a fresh disposable database with the snapshot loaded, apply the
`20261107000100`, `20261107000200`, `20261107000500` and
`20261108000100` migrations before the two runtime migrations. Then run
`70_runtime_read_paths.sql` and `80_claim_draft_cleanup.sql` with
`psql -v ON_ERROR_STOP=1`. Both tests roll back their fixtures.

The assertions cover audience and comment visibility, vote privacy, cursor
ties and timestamp precision, bounded group previews, and publishing after
a cleanup claim. The checks use Storage metadata to model uploaded objects.

## Security attack suite (live snapshot)

`90_security_attacks.sql` probes the schema as signed-out and signed-in users
(attacker, victim, bystander) with forged JWT subjects, the way PostgREST runs
queries: audience and draft visibility, vote privacy and integrity, profile,
wardrobe, notification and group isolation, blocks, invite-code rate limiting,
and the 2026-12-06 fixes (device-token takeover, friend-request rate limits,
anon write grants, block-status oracle). It seeds rows, so use a disposable PostgreSQL 17 cluster.

`supabase/baseline/remote_schema_2026-12-06.sql` is a schema-only dump of the
live project (no data) taken that day; it includes the remote-only migration
`20261119000100`.

```sh
psql "$DB_URL" -v ON_ERROR_STOP=1 \
  -f supabase/tests/local/00_snapshot_bootstrap.sql \
  -f supabase/tests/local/05_storage_stub.sql
psql "$DB_URL" -f supabase/baseline/remote_schema_2026-12-06.sql   # pg_cron, vault and realtime errors are expected
for m in 20261109000100_feed_engagement_fields 20261206000100_device_token_no_takeover 20261206000200_friend_request_rate_limit \
         20261206000300_revoke_anon_table_writes 20261206000400_hide_block_helpers; do
  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/$m.sql; done
psql "$DB_URL" -f supabase/tests/local/90_security_attacks.sql
```

The last line should read `69 passed, 0 failed`. Without the four 20261206
migrations, 9 checks fail (the issues they fix). The snapshot predates
20261109000100, which was applied to the live project the same day.

## Search functions (trending_tags, search_fit_checks, search_tags, search_people)

On a fresh disposable PostgreSQL 17 database, set up exactly as for the attack
suite above (bootstrap, storage stub, the 2026-12-06 snapshot and its five
migrations), then:

```sh
for m in 20261206100100_trending_tags 20261206100200_search_functions; do
  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/$m.sql; done
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/local/95_search.sql
```

Expect `ALL PASS`. It checks visibility (friends-only, blocks, ended, private),
LIKE escaping, tag matching, sort order, people search limits, that anon can't
call the functions, and both rollbacks.

## Account quotas

On a fresh disposable PostgreSQL 17 database, set up exactly as for the attack
suite above (bootstrap, storage stub, the 2026-12-06 snapshot and its five
migrations), then:

```sh
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/local/96_account_quotas.sql
```

Expect `ALL PASS`. It applies the migration itself (twice), checks the daily and
total file limits per bucket and the daily `feed_events` limit, and runs the rollback.
