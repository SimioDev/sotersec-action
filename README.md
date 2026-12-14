# SoterSec PR verdict

A GitHub Action that tells you whether a dependency-update pull request is **safe to merge**. It compares each changed dependency manifest against the base branch, asks [SoterSec](https://sotersec.gopenux.com) which CVEs the change fixes and which it introduces, and posts one comment on the pull request that is updated on every push.

Dependabot, Renovate or an AI agent opens the PR. This is the part that says whether it makes you safer or just moves the risk around.

## Usage

```yaml
name: SoterSec PR verdict
on:
  pull_request:
    paths: ["**/package-lock.json", "**/requirements.txt", "**/poetry.lock", "**/go.mod"]

permissions:
  contents: read
  pull-requests: write

jobs:
  verdict:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - uses: SimioDev/sotersec-action@v1
        with:
          api-key: ${{ secrets.SOTERSEC_API_KEY }}
```

Create the API key in the SoterSec dashboard (project actions, API, MCP and CI/CD) and store it as the `SOTERSEC_API_KEY` repository secret. `fetch-depth: 0` is required so the base branch is available.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `api-key` | required | SoterSec project API key. |
| `fail-on` | `block` | `block` fails the job on a block or an incomplete analysis. `review` also fails on review. `never` never fails. |
| `comment` | `true` | Post and update the pull request comment. |
| `api-url` | `https://sotersec.gopenux.com` | Base URL of the API. |

## Output

`verdict`: `safe`, `review`, `block`, `unknown`, or `none` when no manifest changed.

## Verdicts

- **safe**: introduces no CVE of medium severity or above.
- **review**: introduces high or medium CVEs. A person should take a look.
- **block**: introduces a critical CVE, for example one already listed in CISA KEV.
- **unknown**: a data source did not answer, so the analysis is incomplete. It is never treated as a pass.

## Supported manifests

`package.json`, `package-lock.json`, `pnpm-lock.yaml`, `requirements.txt`, `poetry.lock`, `Pipfile.lock`, `pom.xml`, `go.mod`, `Cargo.toml`, `Gemfile`, `Gemfile.lock`. When a lockfile changed in the same directory, it is used instead of the declaration file. Up to five manifests per pull request.

## What leaves your repository

Only the content of the manifests that changed, base and head versions. Nothing else is read or sent.

## Plans

Community includes one API key and 100 calls per month (each manifest checked counts as one). Pro and Enterprise have no limit.

Forks get a read-only token, so the comment cannot be posted there; the job still reports the verdict and fails according to `fail-on`.

MIT licensed.
