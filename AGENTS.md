# Agents

- `bin/setup --skip-server` installs gems and prepares the database.
- `bin/ci` runs the lint, security and test checks. CI also builds and boots the production Docker image.
- Tests replay DNS responses from `test/dns_recordings`. Run them with `RECORD_DNS=1` to query the live servers and re-record.

## Worktrees

The [offshoot](https://github.com/jclusso/offshoot) gem gives each git worktree its own development and test databases, port and session cookie, so several can run at once. The first `bin/setup` or `bin/dev` in a worktree copies the main checkout's development database into it and runs the branch's migrations. `bin/dev` prints the address when it starts.

- `bin/rails worktree:clone` copies the main checkout's data again.
- `bin/rails worktree:prune` drops the databases of deleted worktrees. `bin/dev` and `bin/rails db:prepare` do this too.

## Dependabot review workflow

`.github/workflows/dependabot-review.md` runs in a sandbox where:

- Postgres is running and `DATABASE_URL` points at it.
- Public DNS is blocked. Tests replay recorded DNS responses, so they still run.
- System tests can't start a browser. CI runs them on the same commit.
- `playwright-cli` can drive the running app in a browser.
