# Live-demo cue card

After merging the implementation PR, start from an up-to-date `main` branch
and a fresh disposable Kind cluster. Then run these in order:

```sh
./demo/00-prepare.sh
./demo/10-bootstrap.sh
./demo/10-bootstrap.sh
./demo/20-day2-version.sh
./demo/30-day2-config.sh
```

Keep this running in a second terminal during Day 1:

```sh
./demo/90-status.sh --watch
```

To demonstrate removal instead of the configuration update, run this after the
version update:

```sh
./demo/30-day2-remove-instead.sh
```

The stage scripts show the cluster, context, branch, release transition, and
draft PR before changing anything; preparation prints the PR it creates. Press
Enter to continue. `--yes` skips that prompt after rehearsal. `--dry-run`
performs no Git, GitHub, or cluster mutation, but still requires the reachable
demo cluster as a safety check. `--skip-preview` is available only for an outage
of GitHub Actions; normally every Day-2 change temporarily suspends delivery
and waits for the existing Flate workflow.

If a Day-2 script is interrupted while preview is running, the root
Kustomization and scheduled delivery stay suspended on purpose. Fix the problem
and rerun the same numbered stage; it will reuse the commit, wait for preview,
and resume both reconciliation paths.

No script prints a token or reads a Kubernetes Secret. The local demo uses the
token already in `FLUX_GITHUB_TOKEN`, or a process-only `gh auth token`
fallback.
